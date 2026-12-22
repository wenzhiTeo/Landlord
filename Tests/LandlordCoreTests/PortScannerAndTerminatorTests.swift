import XCTest
import Darwin
@testable import LandlordCore

private final class MockCommandRunner: SystemCommandRunning, @unchecked Sendable {
    private let lock = NSLock()
    private var handler: (AllowedSystemCommand, [String]) -> SystemCommandResult
    private(set) var calls: [(AllowedSystemCommand, [String])] = []

    init(handler: @escaping (AllowedSystemCommand, [String]) -> SystemCommandResult) {
        self.handler = handler
    }

    func updateHandler(_ newHandler: @escaping (AllowedSystemCommand, [String]) -> SystemCommandResult) {
        lock.lock()
        defer { lock.unlock() }
        handler = newHandler
    }

    func run(_ command: AllowedSystemCommand, arguments: [String]) async throws -> SystemCommandResult {
        let currentHandler = lock.withLock {
            calls.append((command, arguments))
            return handler
        }
        return currentHandler(command, arguments)
    }
}

private final class RecordingSignaler: ProcessSignaling, @unchecked Sendable {
    private let lock = NSLock()
    private(set) var pidSignals: [(Int32, Int32)] = []
    private(set) var pgidSignals: [(Int32, Int32)] = []
    var onSignal: ((Int32) -> Void)?

    func sendSignal(_ signal: Int32, toPID pid: Int32) -> Int32 {
        lock.lock()
        pidSignals.append((pid, signal))
        let cb = onSignal
        lock.unlock()
        cb?(signal)
        return 0
    }

    func sendSignal(_ signal: Int32, toProcessGroup pgid: Int32) -> Int32 {
        lock.lock()
        pgidSignals.append((pgid, signal))
        let cb = onSignal
        lock.unlock()
        cb?(signal)
        return 0
    }
}

private struct StaticFileChecker: FileExistenceChecking {
    let existing: Set<String>
    func fileExists(atPath path: String) -> Bool { existing.contains(path) }
}

final class PortScannerAndTerminatorTests: XCTestCase {
    func testScannerHandlesExitedProcessAndAttachesParentCommand() async throws {
        let runner = MockCommandRunner { cmd, args in
            switch cmd {
            case .lsof:
                XCTAssertTrue(args.contains("-iTCP"), "CWD comes from proc_pidinfo, not lsof")
                do {
                    return SystemCommandResult(stdout: """
                    p1001
                    cnode
                    f15
                    tIPv4
                    n127.0.0.1:3000
                    f16
                    tIPv6
                    n[::1]:3000
                    p2002
                    cpython3
                    f10
                    tIPv4
                    n127.0.0.1:8000
                    p9999
                    cshortlived
                    f5
                    tIPv4
                    n127.0.0.1:9999
                    """, stderr: "", exitCode: 0)
                }
            case .ps:
                if let pIdx = args.firstIndex(of: "-p"), pIdx + 1 < args.count {
                    let pidArg = args[pIdx + 1]
                    if pidArg.contains("1001") {
                        // PID 9999 already exited -> missing from ps output
                        return SystemCommandResult(stdout: """
                         1001  1000  1000   504 01:23:45 /Users/dev/.nvm/bin/node /Users/dev/code/web-dashboard/node_modules/.bin/vite --port 3000
                         2002     1  2002   504    05:10 /Users/dev/.pyenv/bin/python3 -m http.server 8000
                        """, stderr: "", exitCode: 0)
                    } else if pidArg == "1000" {
                        return SystemCommandResult(stdout: """
                         1000   500  1000   504 01:23:46 npm run dev
                        """, stderr: "", exitCode: 0)
                    }
                }
                return SystemCommandResult(stdout: "", stderr: "", exitCode: 1)
            }
        }

        let resolver = ProjectResolver(
            homeDirectory: "/Users/dev",
            fileChecker: StaticFileChecker(existing: [
                "/Users/dev/code/web-dashboard/package.json",
                "/Users/dev/code/fastapi-svc/pyproject.toml"
            ])
        )

        let scanner = PortScanner(
            commandRunner: runner,
            projectResolver: resolver,
            currentUIDProvider: { 504 },
            workingDirectoryProvider: { pid in
                // PID 9999 already exited -> no CWD
                [1001: "/Users/dev/code/web-dashboard", 2002: "/Users/dev/code/fastapi-svc"][pid]
            }
        )

        let snapshot = try await scanner.scan()

        // PID 9999 exited between lsof & ps -> dropped cleanly without error
        XCTAssertEqual(snapshot.services.count, 2)
        XCTAssertEqual(snapshot.devServiceCount, 2)

        let vite = try XCTUnwrap(snapshot.services.first(where: { $0.pid == 1001 }))
        XCTAssertEqual(vite.primaryPort, 3000)
        XCTAssertEqual(vite.projectName, "web-dashboard")
        XCTAssertEqual(vite.parentCommand, "npm run dev")
        XCTAssertTrue(vite.matches(query: ":3000"))
        XCTAssertTrue(vite.matches(query: "web-dashboard"))
        XCTAssertTrue(vite.matches(query: "npm run dev"))
    }

    func testSafeKillpgForNpmRunDevAndProtectedIDEGroup() async {
        // Scenario 1: npm run dev (pgid 1000) -> node worker (pid 1001, pgid 1000) => safe to killpg(1000)
        let npmRunner = MockCommandRunner { cmd, args in
            guard cmd == .ps else { return SystemCommandResult(stdout: "", stderr: "", exitCode: 0) }
            if args.last == "1000" {
                return SystemCommandResult(stdout: "1000 500 1000 504 00:10 npm run dev\n", stderr: "", exitCode: 0)
            }
            return SystemCommandResult(stdout: "", stderr: "", exitCode: 1)
        }
        let terminator1 = ProcessTerminator(
            commandRunner: npmRunner,
            signaler: RecordingSignaler(),
            currentUIDProvider: { 504 },
            ownPGIDProvider: { 77777 }
        )
        let worker = ProcessInfoRecord(pid: 1001, ppid: 1000, pgid: 1000, uid: 504, elapsedRaw: "00:09", command: "node vite")
        let plan1 = await terminator1.buildSafeSignalPlan(for: worker, currentUID: 504)
        XCTAssertEqual(plan1.processGroupToSignal, 1000)

        // Scenario 2: IDE (Electron, pgid 21057) -> playwright node worker (pid 12268, pgid 21057) => MUST NOT killpg(21057)!
        let ideRunner = MockCommandRunner { cmd, args in
            guard cmd == .ps else { return SystemCommandResult(stdout: "", stderr: "", exitCode: 0) }
            if args.last == "21057" {
                return SystemCommandResult(stdout: "21057 1 21057 504 01:00:00 /Applications/Visual Studio Code.app/Contents/MacOS/Electron\n", stderr: "", exitCode: 0)
            }
            return SystemCommandResult(stdout: "", stderr: "", exitCode: 1)
        }
        let terminator2 = ProcessTerminator(
            commandRunner: ideRunner,
            signaler: RecordingSignaler(),
            currentUIDProvider: { 504 },
            ownPGIDProvider: { 77777 }
        )
        let ideWorker = ProcessInfoRecord(pid: 12268, ppid: 21057, pgid: 21057, uid: 504, elapsedRaw: "00:10", command: "node playwright.js")
        let plan2 = await terminator2.buildSafeSignalPlan(for: ideWorker, currentUID: 504)
        XCTAssertNil(plan2.processGroupToSignal)
        XCTAssertEqual(plan2.pidsToSignal, [12268])
    }

    func testPIDReuseProtectionAbortsWithoutSignaling() async {
        // Before clicking stop, PID 4000 was on :3000; now PID 4000 was reused and listens on :9999!
        let runner = MockCommandRunner { cmd, _ in
            switch cmd {
            case .ps:
                return SystemCommandResult(stdout: "4000 1 4000 504 00:01 node unrelated.js\n", stderr: "", exitCode: 0)
            case .lsof:
                return SystemCommandResult(stdout: "p4000\ncnode\nf5\ntIPv4\nn127.0.0.1:9999\n", stderr: "", exitCode: 0)
            }
        }
        let signaler = RecordingSignaler()
        let terminator = ProcessTerminator(
            commandRunner: runner,
            signaler: signaler,
            currentUIDProvider: { 504 },
            ownPGIDProvider: { 77777 },
            pollIntervalNanoseconds: 10_000_000,
            maxGracefulPolls: 2
        )

        let staleService = makeTestService(pid: 4000, pgid: 4000, uid: 504, port: 3000)
        let outcome = await terminator.stopGracefully(service: staleService)

        XCTAssertEqual(outcome, .pidReusedOrChanged)
        XCTAssertTrue(signaler.pidSignals.isEmpty)
        XCTAssertTrue(signaler.pgidSignals.isEmpty)
    }

    func testRefusesNonOwnedProcessWithoutSignaling() async {
        let runner = MockCommandRunner { _, _ in
            SystemCommandResult(stdout: "", stderr: "", exitCode: 0)
        }
        let signaler = RecordingSignaler()
        let terminator = ProcessTerminator(
            commandRunner: runner,
            signaler: signaler,
            currentUIDProvider: { 504 },
            ownPGIDProvider: { 77777 }
        )

        let rootService = makeTestService(pid: 88, pgid: 88, uid: 0, port: 80)
        let outcome = await terminator.stopGracefully(service: rootService)

        if case .refusedNotOwned = outcome {
            XCTAssertEqual(outcome.reason(language: .english), "Root/system process — cannot stop")
            XCTAssertEqual(outcome.reason(language: .chinese), "root 系统进程，无法停止")
        } else {
            XCTFail("Expected refusedNotOwned, got \(outcome)")
        }
        XCTAssertTrue(signaler.pidSignals.isEmpty)
        XCTAssertTrue(signaler.pgidSignals.isEmpty)
    }

    func testIgnoreSigtermTimesOutThenForceKillSucceeds() async {
        let stateLock = NSLock()
        var isAlive = true

        let runner = MockCommandRunner { cmd, _ in
            stateLock.lock()
            let alive = isAlive
            stateLock.unlock()

            guard alive else {
                return SystemCommandResult(stdout: "", stderr: "", exitCode: 1)
            }
            switch cmd {
            case .ps:
                return SystemCommandResult(stdout: "5555 1 5555 504 00:30 python3 stubborn.py\n", stderr: "", exitCode: 0)
            case .lsof:
                return SystemCommandResult(stdout: "p5555\ncpython3\nf4\ntIPv4\nn127.0.0.1:8123\n", stderr: "", exitCode: 0)
            }
        }

        let signaler = RecordingSignaler()
        signaler.onSignal = { sig in
            if sig == SIGKILL {
                stateLock.lock()
                isAlive = false
                stateLock.unlock()
            }
        }

        let terminator = ProcessTerminator(
            commandRunner: runner,
            signaler: signaler,
            currentUIDProvider: { 504 },
            ownPGIDProvider: { 77777 },
            pollIntervalNanoseconds: 10_000_000,
            maxGracefulPolls: 3
        )

        let service = makeTestService(pid: 5555, pgid: 5555, uid: 504, port: 8123)

        // SIGTERM ignored -> times out
        let gracefulOutcome = await terminator.stopGracefully(service: service)
        XCTAssertEqual(gracefulOutcome, .timedOutStillListening)
        XCTAssertEqual(signaler.pgidSignals.first?.0, 5555)
        XCTAssertEqual(signaler.pgidSignals.first?.1, SIGTERM)

        // SIGKILL kills it -> stopped
        let killOutcome = await terminator.forceKill(service: service)
        XCTAssertEqual(killOutcome, .stopped)
        XCTAssertEqual(signaler.pgidSignals.last?.1, SIGKILL)
    }

    private func makeTestService(pid: Int32, pgid: Int32, uid: UInt32, port: Int) -> PortService {
        PortService(
            pid: pid,
            ppid: 1,
            pgid: pgid,
            uid: uid,
            processName: "node",
            displayName: "demo",
            projectName: "demo",
            projectRoot: "/Users/dev/demo",
            command: "node server.js",
            parentCommand: nil,
            parentProcessName: nil,
            cwd: "/Users/dev/demo",
            elapsedRaw: "00:30",
            uptimeSeconds: 30,
            formattedUptime: "30s",
            endpoints: [ListeningEndpoint(port: port, addresses: ["127.0.0.1"], ipVersions: [.ipv4])],
            category: .devService,
            isOwnedByCurrentUser: uid == 504
        )
    }
}
