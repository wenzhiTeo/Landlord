import Foundation
import Darwin

public struct PortScanner: Sendable {
    private let commandRunner: any SystemCommandRunning
    private let projectResolver: ProjectResolver
    private let classifier: ServiceClassifier
    private let currentUIDProvider: @Sendable () -> UInt32

    public init(
        commandRunner: any SystemCommandRunning = LiveSystemCommandRunner(),
        projectResolver: ProjectResolver = ProjectResolver(),
        classifier: ServiceClassifier = ServiceClassifier(),
        currentUIDProvider: @escaping @Sendable () -> UInt32 = { getuid() }
    ) {
        self.commandRunner = commandRunner
        self.projectResolver = projectResolver
        self.classifier = classifier
        self.currentUIDProvider = currentUIDProvider
    }

    /// Runs the 3-step batch collection completely off the main thread.
    /// 1. `/usr/sbin/lsof -nP -iTCP -sTCP:LISTEN -F pcnt`
    /// 2. `/bin/ps -ww -o pid=,ppid=,pgid=,uid=,etime=,command= -p <pids>`
    /// 3. `/usr/sbin/lsof -a -d cwd -p <pids> -F pn`
    public func scan() async throws -> ScanSnapshot {
        let start = DispatchTime.now()
        let currentUID = currentUIDProvider()

        // Step 1: Discover all listening TCP sockets
        let lsofListenResult = try await commandRunner.run(
            .lsof,
            arguments: ["-nP", "-iTCP", "-sTCP:LISTEN", "-F", "pcnt"]
        )

        let rawSockets = LsofParser.parseListeningSockets(lsofListenResult.stdout)
        let groupedByPID = LsofParser.groupByProcess(rawSockets)

        guard !groupedByPID.isEmpty else {
            let elapsedMs = Int((DispatchTime.now().uptimeNanoseconds - start.uptimeNanoseconds) / 1_000_000)
            return ScanSnapshot(services: [], scannedAt: Date(), durationMs: elapsedMs, currentUID: currentUID)
        }

        let sortedPIDs = groupedByPID.keys.sorted()
        let pidListArg = sortedPIDs.map(String.init).joined(separator: ",")

        // Steps 2 & 3 in parallel: batch `ps` (full command + uid + etime + ppid + pgid) and batch `lsof` (CWD)
        async let psTask = commandRunner.run(
            .ps,
            arguments: ["-ww", "-o", "pid=,ppid=,pgid=,uid=,etime=,command=", "-p", pidListArg]
        )
        async let cwdTask = commandRunner.run(
            .lsof,
            arguments: ["-a", "-d", "cwd", "-p", pidListArg, "-F", "pn"]
        )

        let (psResult, cwdResult) = try await (psTask, cwdTask)
        let psMap = PsParser.parse(psResult.stdout)
        let cwdMap = LsofParser.parseWorkingDirectories(cwdResult.stdout)

        // Optional lightweight parent command lookup for current user's processes (e.g., `npm run dev`, `go run`, `uvicorn --reload`)
        let candidateParentPIDs = Set(
            psMap.values
                .filter { $0.uid == currentUID && $0.ppid > 1 && psMap[$0.ppid] == nil }
                .map(\.ppid)
        ).sorted()

        var parentPsMap: [Int32: ProcessInfoRecord] = psMap
        if !candidateParentPIDs.isEmpty {
            let parentArg = candidateParentPIDs.map(String.init).joined(separator: ",")
            if let parentResult = try? await commandRunner.run(
                .ps,
                arguments: ["-ww", "-o", "pid=,ppid=,pgid=,uid=,etime=,command=", "-p", parentArg]
            ) {
                for (pid, record) in PsParser.parse(parentResult.stdout) {
                    parentPsMap[pid] = record
                }
            }
        }

        var services: [PortService] = []
        services.reserveCapacity(groupedByPID.count)

        for pid in sortedPIDs {
            // Edge case: process exited between step 1 and step 2 -> drop gracefully without error
            guard let grouped = groupedByPID[pid],
                  let psRecord = psMap[pid] else {
                continue
            }

            let cwd = cwdMap[pid]
            let projectInfo = projectResolver.resolve(cwd: cwd)
            let category = classifier.classify(
                uid: psRecord.uid,
                currentUID: currentUID,
                processName: grouped.processName,
                command: psRecord.command,
                projectInfo: projectInfo
            )
            let displayName = classifier.resolveDisplayName(
                processName: grouped.processName,
                command: psRecord.command,
                projectInfo: projectInfo,
                cwd: cwd,
                category: category
            )
            let (uptimeSeconds, formattedUptime) = ElapsedTimeParser.parseAndFormat(psRecord.elapsedRaw)

            let parentRecord = (psRecord.ppid > 1) ? parentPsMap[psRecord.ppid] : nil
            let parentCommand = meaningfulParentCommand(parentRecord)
            let parentProcessName = parentRecord.map {
                URL(fileURLWithPath: classifier.extractExecutablePath(from: $0.command)).lastPathComponent
            }

            let service = PortService(
                pid: pid,
                ppid: psRecord.ppid,
                pgid: psRecord.pgid,
                uid: psRecord.uid,
                processName: grouped.processName,
                displayName: displayName,
                projectName: projectInfo?.name,
                projectRoot: projectInfo?.rootPath,
                command: psRecord.command,
                parentCommand: parentCommand,
                parentProcessName: parentProcessName,
                cwd: cwd,
                elapsedRaw: psRecord.elapsedRaw,
                uptimeSeconds: uptimeSeconds,
                formattedUptime: formattedUptime,
                endpoints: grouped.endpoints,
                category: category,
                isOwnedByCurrentUser: psRecord.uid == currentUID
            )
            services.append(service)
        }

        // Sort deterministically: primary port ascending, then PID ascending
        services.sort { lhs, rhs in
            if lhs.primaryPort != rhs.primaryPort {
                return lhs.primaryPort < rhs.primaryPort
            }
            return lhs.pid < rhs.pid
        }

        let elapsedMs = Int((DispatchTime.now().uptimeNanoseconds - start.uptimeNanoseconds) / 1_000_000)
        return ScanSnapshot(
            services: services,
            scannedAt: Date(),
            durationMs: elapsedMs,
            currentUID: currentUID
        )
    }

    private func meaningfulParentCommand(_ parent: ProcessInfoRecord?) -> String? {
        guard let parent, parent.pid > 1 else { return nil }
        let cmd = parent.command.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cmd.isEmpty else { return nil }
        // Hide generic launchd parent
        if cmd == "/sbin/launchd" || cmd == "launchd" {
            return nil
        }
        return cmd
    }
}
