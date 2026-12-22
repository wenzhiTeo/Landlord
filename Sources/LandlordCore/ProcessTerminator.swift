import Foundation
import Darwin

public protocol ProcessSignaling: Sendable {
    func sendSignal(_ signal: Int32, toPID pid: Int32) -> Int32
    func sendSignal(_ signal: Int32, toProcessGroup pgid: Int32) -> Int32
}

public struct LiveProcessSignaler: ProcessSignaling {
    public init() {}

    public func sendSignal(_ signal: Int32, toPID pid: Int32) -> Int32 {
        Darwin.kill(pid, signal)
    }

    public func sendSignal(_ signal: Int32, toProcessGroup pgid: Int32) -> Int32 {
        Darwin.killpg(pgid, signal)
    }
}

public enum TerminationOutcome: Equatable, Sendable {
    case stopped
    case alreadyStopped
    case timedOutStillListening
    case pidReusedOrChanged
    case refusedNotOwned(reasonEn: String, reasonZh: String)
    case failed(reasonEn: String, reasonZh: String)

    /// The user-facing reason for `refusedNotOwned` / `failed`; `nil` for the other outcomes.
    public func reason(language: AppLanguage) -> String? {
        switch self {
        case .refusedNotOwned(let en, let zh), .failed(let en, let zh):
            return language == .english ? en : zh
        default:
            return nil
        }
    }

    static func notOwned(_ service: PortService) -> TerminationOutcome {
        .refusedNotOwned(
            reasonEn: service.cannotStopReason(language: .english) ?? "Owned by another user — cannot stop",
            reasonZh: service.cannotStopReason(language: .chinese) ?? "无法停止非当前用户的进程"
        )
    }

    static let ownerChanged = TerminationOutcome.refusedNotOwned(
        reasonEn: "Process owner changed — refusing to send signals",
        reasonZh: "进程所有者已变更，拒绝发送信号"
    )
}

public struct SignalPlan: Equatable, Sendable {
    public let processGroupToSignal: Int32?
    public let pidsToSignal: [Int32]

    public init(processGroupToSignal: Int32?, pidsToSignal: [Int32]) {
        self.processGroupToSignal = processGroupToSignal
        self.pidsToSignal = pidsToSignal
    }
}

public struct ProcessTerminator: Sendable {
    private let commandRunner: any SystemCommandRunning
    private let signaler: any ProcessSignaling
    private let classifier: ServiceClassifier
    private let currentUIDProvider: @Sendable () -> UInt32
    private let ownPGIDProvider: @Sendable () -> Int32
    private let pollIntervalNanoseconds: UInt64
    private let maxGracefulPolls: Int

    /// Interactive shells & terminal multiplexers that must NEVER be targeted by `killpg` as a group leader.
    private static let protectedShellNames: Set<String> = [
        "zsh", "-zsh", "bash", "-bash", "sh", "-sh",
        "fish", "-fish", "tcsh", "-tcsh", "csh", "-csh",
        "dash", "ksh", "nu", "tmux", "screen", "login", "sshd", "launchd"
    ]

    /// Known dev supervisor / reloader / runner executables safe to stop alongside a listening worker.
    private static let devSupervisorNames: Set<String> = [
        "npm", "pnpm", "yarn", "npx", "bun", "deno",
        "go", "nodemon", "air", "uvicorn", "gunicorn",
        "watchexec", "tsx", "ts-node", "concurrently", "turbo",
        "vite", "next", "flask", "cargo"
    ]

    public init(
        commandRunner: any SystemCommandRunning = LiveSystemCommandRunner(),
        signaler: any ProcessSignaling = LiveProcessSignaler(),
        classifier: ServiceClassifier = ServiceClassifier(),
        currentUIDProvider: @escaping @Sendable () -> UInt32 = { getuid() },
        ownPGIDProvider: @escaping @Sendable () -> Int32 = { getpgrp() },
        pollIntervalNanoseconds: UInt64 = 500_000_000, // 0.5 seconds
        maxGracefulPolls: Int = 6 // 6 * 0.5s = 3.0 seconds
    ) {
        self.commandRunner = commandRunner
        self.signaler = signaler
        self.classifier = classifier
        self.currentUIDProvider = currentUIDProvider
        self.ownPGIDProvider = ownPGIDProvider
        self.pollIntervalNanoseconds = pollIntervalNanoseconds
        self.maxGracefulPolls = maxGracefulPolls
    }

    /// Graceful stop: verifies PID+port identity, sends SIGTERM (safely to process group or supervisor+worker),
    /// then polls every 0.5s up to 3.0s to verify the port is released.
    public func stopGracefully(service: PortService) async -> TerminationOutcome {
        let currentUID = currentUIDProvider()
        guard service.uid == currentUID else {
            return .notOwned(service)
        }

        // Step 1: Re-verify PID is still listening on at least one of the expected ports (PID reuse guard)
        let verification = await verifyPIDStillOwnsPort(
            pid: service.pid,
            expectedPorts: Set(service.ports),
            currentUID: currentUID
        )

        let liveRecord: ProcessInfoRecord
        switch verification {
        case .verified(let record):
            liveRecord = record
        case .notListeningAnymore:
            return .alreadyStopped
        case .pidReusedOrMismatch:
            return .pidReusedOrChanged
        case .ownerChanged:
            return .ownerChanged
        }

        // Step 2: Build safe signal plan (`killpg` when group leader is safe, else supervisor chain + PID)
        let plan = await buildSafeSignalPlan(for: liveRecord, currentUID: currentUID)
        executePlan(plan, signal: SIGTERM)

        // Step 3: Poll every 0.5s up to 3.0s
        let expectedPorts = Set(service.ports)
        for _ in 0..<maxGracefulPolls {
            try? await Task.sleep(nanoseconds: pollIntervalNanoseconds)
            let stillListening = await isAnyPortStillListening(
                pid: service.pid,
                pgid: plan.processGroupToSignal,
                ports: expectedPorts
            )
            if !stillListening {
                return .stopped
            }
        }

        return .timedOutStillListening
    }

    /// Force kill: re-verifies PID+port identity, sends SIGKILL, confirms release.
    public func forceKill(service: PortService) async -> TerminationOutcome {
        let currentUID = currentUIDProvider()
        guard service.uid == currentUID else {
            return .notOwned(service)
        }

        let verification = await verifyPIDStillOwnsPort(
            pid: service.pid,
            expectedPorts: Set(service.ports),
            currentUID: currentUID
        )

        let liveRecord: ProcessInfoRecord
        switch verification {
        case .verified(let record):
            liveRecord = record
        case .notListeningAnymore:
            return .alreadyStopped
        case .pidReusedOrMismatch:
            return .pidReusedOrChanged
        case .ownerChanged:
            return .ownerChanged
        }

        let plan = await buildSafeSignalPlan(for: liveRecord, currentUID: currentUID)
        executePlan(plan, signal: SIGKILL)

        let expectedPorts = Set(service.ports)
        for _ in 0..<4 {
            try? await Task.sleep(nanoseconds: min(pollIntervalNanoseconds, 250_000_000))
            let stillListening = await isAnyPortStillListening(
                pid: service.pid,
                pgid: plan.processGroupToSignal,
                ports: expectedPorts
            )
            if !stillListening {
                return .stopped
            }
        }

        return .failed(
            reasonEn: "Port still held after SIGKILL — check PID \(service.pid) manually",
            reasonZh: "发送 SIGKILL 后端口仍未释放，请手动检查进程 PID \(service.pid)"
        )
    }

    // MARK: - Signal Plan & Safety Logic (Internal for Unit Testing)

    public func buildSafeSignalPlan(for target: ProcessInfoRecord, currentUID: UInt32) async -> SignalPlan {
        let ownPGID = ownPGIDProvider()

        // Case 1: Target itself is the process group leader -> safe to killpg(target.pgid)
        if target.pgid > 1 && target.pgid == target.pid && target.pgid != ownPGID {
            // Also check if an immediate parent is a known dev supervisor (e.g., `npm`, `go run`, `uvicorn --reload`)
            let supervisors = await collectDevSupervisors(startingFromPPID: target.ppid, currentUID: currentUID)
            return SignalPlan(processGroupToSignal: target.pgid, pidsToSignal: supervisors)
        }

        // Case 2: Target belongs to another process group -> inspect the PGID leader before deciding on killpg
        if target.pgid > 1 && target.pgid != ownPGID {
            if let leader = await fetchProcessRecord(pid: target.pgid),
               isSafeGroupLeaderToKill(leader, currentUID: currentUID) {
                return SignalPlan(processGroupToSignal: target.pgid, pidsToSignal: [])
            }
        }

        // Case 3: PGID leader is protected (e.g. an IDE like VS Code/Electron, or interactive zsh/bash)
        // Never killpg the protected group! Instead, target known dev supervisor ancestors + target PID.
        var pids = await collectDevSupervisors(startingFromPPID: target.ppid, currentUID: currentUID)
        if !pids.contains(target.pid) {
            pids.append(target.pid)
        }
        return SignalPlan(processGroupToSignal: nil, pidsToSignal: pids)
    }

    public func isSafeGroupLeaderToKill(_ leader: ProcessInfoRecord, currentUID: UInt32) -> Bool {
        guard leader.pid > 1, leader.uid == currentUID else {
            return false
        }

        let execPath = classifier.extractExecutablePath(from: leader.command)
        if classifier.isExcludedSystemOrAppExecutable(executablePath: execPath, command: leader.command) {
            return false
        }

        let baseName = URL(fileURLWithPath: execPath).lastPathComponent.lowercased()
        if Self.protectedShellNames.contains(baseName) {
            // Protect interactive shells (`-zsh`, `/bin/zsh -il`, `bash`, `fish`, `tmux`, `screen`, `login`).
            // Allow single-command runner shells (`zsh -c`, `zsh -lc`, `zsh -ilc`, `sh -c`, `bash -c`)
            // which own only that single launched service (e.g. `npm` wrappers or Landlord-launched services).
            return isSingleCommandShellWrapper(baseName: baseName, command: leader.command)
        }

        return true
    }

    private func isSingleCommandShellWrapper(baseName: String, command: String) -> Bool {
        let shellsSupportingC: Set<String> = ["zsh", "bash", "sh", "dash"]
        guard shellsSupportingC.contains(baseName) else { return false }
        let tokens = CommandLineTokenizer.split(command)
        guard tokens.count >= 3 else { return false }
        for token in tokens.dropFirst() {
            if token == "--" { break }
            if !token.hasPrefix("-") { break }
            // Match `-c`, `-lc`, `-ilc`, etc.
            if token.dropFirst().contains("c") {
                return true
            }
        }
        return false
    }

    private func collectDevSupervisors(startingFromPPID ppid: Int32, currentUID: UInt32) async -> [Int32] {
        var collected: [Int32] = []
        var currentPID = ppid
        var visited: Set<Int32> = []

        for _ in 0..<4 {
            guard currentPID > 1, !visited.contains(currentPID) else { break }
            visited.insert(currentPID)

            guard let record = await fetchProcessRecord(pid: currentPID),
                  record.uid == currentUID else {
                break
            }

            let execPath = classifier.extractExecutablePath(from: record.command)
            if classifier.isExcludedSystemOrAppExecutable(executablePath: execPath, command: record.command) {
                break
            }

            let baseName = URL(fileURLWithPath: execPath).lastPathComponent.lowercased()
            if isDevSupervisor(baseName: baseName, command: record.command) {
                collected.append(record.pid)
                currentPID = record.ppid
            } else if (baseName == "sh" || baseName == "zsh" || baseName == "bash") &&
                        record.command.contains(" -c ") {
                // Only include a non-interactive `-c` shell wrapper if ITS parent is also a dev supervisor (e.g., `npm` -> `sh -c vite` -> `node`)
                if record.ppid > 1,
                   let grandParent = await fetchProcessRecord(pid: record.ppid),
                   grandParent.uid == currentUID {
                    let gpExec = classifier.extractExecutablePath(from: grandParent.command)
                    let gpBase = URL(fileURLWithPath: gpExec).lastPathComponent.lowercased()
                    if isDevSupervisor(baseName: gpBase, command: grandParent.command) {
                        collected.append(record.pid)
                        currentPID = record.ppid
                        continue
                    }
                }
                break
            } else {
                break
            }
        }

        return collected
    }

    private func isDevSupervisor(baseName: String, command: String) -> Bool {
        if Self.devSupervisorNames.contains(baseName) {
            return true
        }
        if baseName.hasPrefix("python") {
            let lower = command.lowercased()
            if lower.contains("uvicorn") || lower.contains("gunicorn") || lower.contains("flask") || lower.contains("--reload") {
                return true
            }
        }
        if baseName == "node" {
            let lower = command.lowercased()
            if lower.contains("nodemon") || lower.contains("npm") || lower.contains("pnpm") || lower.contains("yarn") || lower.contains("vite") || lower.contains("next") || lower.contains("concurrently") {
                return true
            }
        }
        return false
    }

    // MARK: - Verification & Polling Helpers

    private enum PIDVerification {
        case verified(ProcessInfoRecord)
        case notListeningAnymore
        case pidReusedOrMismatch
        case ownerChanged
    }

    private func verifyPIDStillOwnsPort(
        pid: Int32,
        expectedPorts: Set<Int>,
        currentUID: UInt32
    ) async -> PIDVerification {
        guard let liveRecord = await fetchProcessRecord(pid: pid) else {
            return .notListeningAnymore
        }

        guard liveRecord.uid == currentUID else {
            return .ownerChanged
        }

        let liveSockets = await fetchListeningSockets(forPID: pid)
        if liveSockets.isEmpty {
            // PID exists (might have been reused by a non-listening process, or already closed its socket)
            return .pidReusedOrMismatch
        }

        let livePorts = Set(liveSockets.map(\.port))
        if livePorts.isDisjoint(with: expectedPorts) {
            return .pidReusedOrMismatch
        }

        return .verified(liveRecord)
    }

    private func isAnyPortStillListening(pid: Int32, pgid: Int32?, ports: Set<Int>) async -> Bool {
        // Check if original PID still listens on any expected port
        let pidSockets = await fetchListeningSockets(forPID: pid)
        if pidSockets.contains(where: { ports.contains($0.port) }) {
            return true
        }

        // Also verify no watcher/reloader respawned a replacement process on the same port
        for port in ports {
            if let result = try? await commandRunner.run(
                .lsof,
                arguments: ["-nP", "-iTCP:\(port)", "-sTCP:LISTEN", "-F", "pcn"]
            ) {
                let sockets = LsofParser.parseListeningSockets(result.stdout)
                if !sockets.isEmpty {
                    // Check if any listener on this port belongs to our user (respawned worker)
                    let listenerPIDs = Set(sockets.map(\.pid))
                    let pidArg = listenerPIDs.map(String.init).joined(separator: ",")
                    if let psRes = try? await commandRunner.run(
                        .ps,
                        arguments: ["-ww", "-o", "pid=,ppid=,pgid=,uid=,etime=,command=", "-p", pidArg]
                    ) {
                        let records = PsParser.parse(psRes.stdout)
                        let currentUID = currentUIDProvider()
                        for rec in records.values where rec.uid == currentUID {
                            if rec.pid == pid || (pgid != nil && rec.pgid == pgid) {
                                return true
                            }
                        }
                    }
                }
            }
        }

        return false
    }

    private func fetchProcessRecord(pid: Int32) async -> ProcessInfoRecord? {
        guard pid > 0 else { return nil }
        guard let result = try? await commandRunner.run(
            .ps,
            arguments: ["-ww", "-o", "pid=,ppid=,pgid=,uid=,etime=,command=", "-p", "\(pid)"]
        ) else {
            return nil
        }
        return PsParser.parse(result.stdout)[pid]
    }

    private func fetchListeningSockets(forPID pid: Int32) async -> [RawListeningSocket] {
        guard pid > 0 else { return [] }
        guard let result = try? await commandRunner.run(
            .lsof,
            arguments: ["-nP", "-a", "-p", "\(pid)", "-iTCP", "-sTCP:LISTEN", "-F", "pcnt"]
        ) else {
            return []
        }
        return LsofParser.parseListeningSockets(result.stdout).filter { $0.pid == pid }
    }

    private func executePlan(_ plan: SignalPlan, signal: Int32) {
        // Send to supervisors first (so watchers don't respawn children when child exits)
        for pid in plan.pidsToSignal {
            _ = signaler.sendSignal(signal, toPID: pid)
        }
        if let pgid = plan.processGroupToSignal {
            _ = signaler.sendSignal(signal, toProcessGroup: pgid)
        }
    }
}
