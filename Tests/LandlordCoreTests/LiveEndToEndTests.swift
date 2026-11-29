import XCTest
import Darwin
@testable import LandlordCore

/// Real end-to-end integration tests verifying live macOS `lsof`/`ps` scanning,
/// dev service filtering, multi-runtime detection, Chinese/space CWDs, long commands,
/// process-group termination (npm watcher, uvicorn --reload, go run), and SIGTERM->SIGKILL flow.
///
/// Enable by setting `LANDLORD_RUN_LIVE_E2E=1` (keeps default `swift test` fast and hermetic).
final class LiveEndToEndTests: XCTestCase {
    private var spawnedPGIDs: [Int32] = []
    private var tempDirs: [URL] = []

    override func tearDown() {
        for pgid in spawnedPGIDs {
            _ = Darwin.killpg(pgid, SIGKILL)
            var status: Int32 = 0
            _ = Darwin.waitpid(pgid, &status, 0)
        }
        spawnedPGIDs.removeAll()
        for dir in tempDirs {
            try? FileManager.default.removeItem(at: dir)
        }
        tempDirs.removeAll()
        super.tearDown()
    }

    private func requireLiveE2EEnabled() throws {
        try XCTSkipUnless(
            ProcessInfo.processInfo.environment["LANDLORD_RUN_LIVE_E2E"] == "1",
            "Set LANDLORD_RUN_LIVE_E2E=1 to run live OS process integration tests"
        )
    }

    func testLiveSystemScanExcludesSystemAndDesktopAppsAndIsFast() async throws {
        try requireLiveE2EEnabled()

        let scanner = PortScanner()
        let snapshot = try await scanner.scan()

        print("[E2E] Live scan completed in \(snapshot.durationMs)ms: total=\(snapshot.services.count), dev=\(snapshot.devServiceCount), container=\(snapshot.containerServices.count), system=\(snapshot.systemAndAppServices.count)")
        for svc in snapshot.devServices {
            print("  [DEV] ports=\(svc.ports) display='\(svc.displayName)' proc='\(svc.processName)' cwd='\(svc.cwd ?? "-")'")
        }
        for svc in snapshot.containerServices {
            print("  [CTR] ports=\(svc.ports) display='\(svc.displayName)' proc='\(svc.processName)'")
        }

        // Spec: opening menu to list display <= 1000ms
        XCTAssertLessThan(snapshot.durationMs, 1000, "Live scan took \(snapshot.durationMs)ms, expected < 1000ms")

        let forbiddenDevNames = [
            "rapportd", "ControlCenter", "Slack", "Postman",
            "dbeaver", "Google Drive", "Google Chrome", "Safari",
            "com.docker.backend", "OrbStack Helper"
        ]
        for svc in snapshot.devServices {
            for forbidden in forbiddenDevNames {
                XCTAssertNotEqual(
                    svc.processName.lowercased(),
                    forbidden.lowercased(),
                    "System/App process '\(svc.processName)' leaked into devServices! cmd=\(svc.command)"
                )
            }
        }
    }

    func testPythonLongCommandChineseSpaceCWDAndGracefulStop() async throws {
        try requireLiveE2EEnabled()

        let projectRoot = makeTempDir(named: "landlord_e2e_中文 项目")
        let subDir = projectRoot.appendingPathComponent("服务 子目录", isDirectory: true)
        try FileManager.default.createDirectory(at: subDir, withIntermediateDirectories: true)
        try "[project]\nname = \"demo\"\n".write(
            to: projectRoot.appendingPathComponent("pyproject.toml"),
            atomically: true,
            encoding: .utf8
        )

        let scriptURL = subDir.appendingPathComponent("srv.py")
        let script = """
        import http.server, socketserver, sys
        class ReusableTCPServer(socketserver.TCPServer):
            allow_reuse_address = True
        with ReusableTCPServer(("127.0.0.1", 18761), http.server.SimpleHTTPRequestHandler) as httpd:
            httpd.serve_forever()
        """
        try script.write(to: scriptURL, atomically: true, encoding: .utf8)

        let longTag = String(repeating: "long_flag_segment_", count: 14) // > 250 chars
        let pythonPath = resolveExecutable("python3")
        _ = try launchInOwnProcessGroup(
            executable: pythonPath,
            arguments: [scriptURL.path, "--meta", longTag],
            cwd: subDir
        )

        let service = try await waitForDevService(onPort: 18761, timeoutSeconds: 8)
        XCTAssertEqual(service.projectName, "landlord_e2e_中文 项目")
        XCTAssertTrue(service.cwd?.hasSuffix("/landlord_e2e_中文 项目/服务 子目录") == true, "Unexpected cwd: \(service.cwd ?? "nil")")
        XCTAssertGreaterThan(service.command.count, 200, "Command was truncated: \(service.command)")
        XCTAssertTrue(service.command.contains(longTag))
        XCTAssertTrue(service.matches(query: "18761"))
        XCTAssertTrue(service.matches(query: "中文"))

        let outcome = await ProcessTerminator().stopGracefully(service: service)
        XCTAssertEqual(outcome, .stopped)
    }

    func testNpmRunDevMultiPortWatcherStopsWithoutRespawn() async throws {
        try requireLiveE2EEnabled()

        let npmPath = resolveExecutable("npm")
        let projectDir = makeTempDir(named: "landlord_e2e_vite_app")

        let packageJSON = """
        {
          "name": "landlord-e2e-vite-app",
          "scripts": {
            "dev": "node watcher.js"
          }
        }
        """
        let serverJS = """
        const http = require('http');
        const s1 = http.createServer((req, res) => res.end('ok1')).listen(18762, '127.0.0.1');
        const s2 = http.createServer((req, res) => res.end('ok2')).listen(18763, '127.0.0.1');
        process.on('SIGTERM', () => { s1.close(); s2.close(); process.exit(0); });
        """
        let watcherJS = """
        const { spawn } = require('child_process');
        let stopping = false;
        let child = null;
        function start() {
          child = spawn(process.execPath, ['server.js'], { stdio: 'ignore' });
          child.on('exit', () => { if (!stopping) setTimeout(start, 100); });
        }
        process.on('SIGTERM', () => { stopping = true; if (child) child.kill('SIGTERM'); process.exit(0); });
        start();
        """

        try packageJSON.write(to: projectDir.appendingPathComponent("package.json"), atomically: true, encoding: .utf8)
        try serverJS.write(to: projectDir.appendingPathComponent("server.js"), atomically: true, encoding: .utf8)
        try watcherJS.write(to: projectDir.appendingPathComponent("watcher.js"), atomically: true, encoding: .utf8)

        _ = try launchInOwnProcessGroup(
            executable: npmPath,
            arguments: ["run", "dev"],
            cwd: projectDir
        )

        let service = try await waitForDevService(onPort: 18762, timeoutSeconds: 10)
        XCTAssertEqual(service.projectName, "landlord_e2e_vite_app")
        XCTAssertEqual(service.ports, [18762, 18763])
        XCTAssertEqual(service.primaryPort, 18762)
        XCTAssertNotNil(service.parentCommand, "Expected parent watcher command to be populated")

        let outcome = await ProcessTerminator().stopGracefully(service: service)
        XCTAssertEqual(outcome, .stopped)

        // Wait 1.5s to ensure watcher did NOT respawn the child!
        try await Task.sleep(nanoseconds: 1_500_000_000)
        let afterSnap = try await PortScanner().scan()
        XCTAssertFalse(afterSnap.services.contains(where: { $0.ports.contains(18762) || $0.ports.contains(18763) }), "npm watcher respawned child after stop!")
    }

    func testUvicornReloadStopsWithoutRespawn() async throws {
        try requireLiveE2EEnabled()

        let pythonPath = resolveExecutable("python3")
        let projectDir = makeTempDir(named: "landlord_e2e_fastapi")

        try "[project]\nname = \"fastapi-demo\"\n".write(
            to: projectDir.appendingPathComponent("pyproject.toml"),
            atomically: true,
            encoding: .utf8
        )
        let asgiApp = """
        async def app(scope, receive, send):
            await send({"type": "http.response.start", "status": 200, "headers": []})
            await send({"type": "http.response.body", "body": b"ok"})
        """
        try asgiApp.write(to: projectDir.appendingPathComponent("app.py"), atomically: true, encoding: .utf8)

        _ = try launchInOwnProcessGroup(
            executable: pythonPath,
            arguments: ["-m", "uvicorn", "app:app", "--host", "127.0.0.1", "--port", "18764", "--reload"],
            cwd: projectDir
        )

        let service = try await waitForDevService(onPort: 18764, timeoutSeconds: 10)
        XCTAssertEqual(service.projectName, "landlord_e2e_fastapi")
        XCTAssertTrue(service.cwd?.hasSuffix("/landlord_e2e_fastapi") == true)

        let outcome = await ProcessTerminator().stopGracefully(service: service)
        XCTAssertEqual(outcome, .stopped)

        // Wait 1.5s to ensure uvicorn reloader did NOT respawn worker
        try await Task.sleep(nanoseconds: 1_500_000_000)
        let afterSnap = try await PortScanner().scan()
        XCTAssertFalse(afterSnap.services.contains(where: { $0.ports.contains(18764) }), "uvicorn --reload respawned worker after stop!")
    }

    func testGoRunProjectNameLANBadgeAndStopParent() async throws {
        try requireLiveE2EEnabled()

        let goPath = resolveExecutable("go")
        let projectDir = makeTempDir(named: "landlord_e2e_go_svc")

        try "module example.com/landlord-e2e-go\n\ngo 1.21\n".write(
            to: projectDir.appendingPathComponent("go.mod"),
            atomically: true,
            encoding: .utf8
        )
        let mainGo = """
        package main
        import (
            "net/http"
        )
        func main() {
            http.HandleFunc("/", func(w http.ResponseWriter, r *http.Request) {
                w.Write([]byte("ok"))
            })
            _ = http.ListenAndServe("0.0.0.0:18765", nil)
        }
        """
        try mainGo.write(to: projectDir.appendingPathComponent("main.go"), atomically: true, encoding: .utf8)

        let goRunPID = try launchInOwnProcessGroup(
            executable: goPath,
            arguments: ["run", "main.go"],
            cwd: projectDir
        )

        let service = try await waitForDevService(onPort: 18765, timeoutSeconds: 15)
        XCTAssertEqual(service.projectName, "landlord_e2e_go_svc")
        XCTAssertEqual(service.displayName, "landlord_e2e_go_svc")
        XCTAssertTrue(service.isLANVisible, "0.0.0.0 binding must trigger LAN visibility badge")
        XCTAssertTrue(service.parentCommand?.contains("go") == true, "Expected go run parent command, got: \(service.parentCommand ?? "nil")")

        let outcome = await ProcessTerminator().stopGracefully(service: service)
        XCTAssertEqual(outcome, .stopped)

        // Reap zombie if exited, then verify parent `go run` process is also terminated
        try await Task.sleep(nanoseconds: 400_000_000)
        var status: Int32 = 0
        _ = Darwin.waitpid(goRunPID, &status, WNOHANG)
        XCTAssertNotEqual(Darwin.kill(goRunPID, 0), 0, "Parent `go run` process should also be stopped")
    }

    func testStubbornProcessIgnoringSigtermTimesOutAt3SecondsThenForceKills() async throws {
        try requireLiveE2EEnabled()

        let pythonPath = resolveExecutable("python3")
        let projectDir = makeTempDir(named: "landlord_e2e_stubborn")
        try "[project]\nname = \"stubborn\"\n".write(
            to: projectDir.appendingPathComponent("pyproject.toml"),
            atomically: true,
            encoding: .utf8
        )
        let stubbornScript = """
        import signal, http.server, socketserver
        signal.signal(signal.SIGTERM, signal.SIG_IGN)
        class ReusableTCPServer(socketserver.TCPServer):
            allow_reuse_address = True
        with ReusableTCPServer(("127.0.0.1", 18766), http.server.SimpleHTTPRequestHandler) as httpd:
            httpd.serve_forever()
        """
        let scriptURL = projectDir.appendingPathComponent("stubborn.py")
        try stubbornScript.write(to: scriptURL, atomically: true, encoding: .utf8)

        _ = try launchInOwnProcessGroup(
            executable: pythonPath,
            arguments: [scriptURL.path],
            cwd: projectDir
        )

        let service = try await waitForDevService(onPort: 18766, timeoutSeconds: 8)

        let start = Date()
        let terminator = ProcessTerminator()
        let gracefulOutcome = await terminator.stopGracefully(service: service)
        let elapsed = Date().timeIntervalSince(start)

        XCTAssertEqual(gracefulOutcome, .timedOutStillListening)
        XCTAssertGreaterThanOrEqual(elapsed, 2.7, "Expected ~3.0s grace period before offering force kill")

        let killOutcome = await terminator.forceKill(service: service)
        XCTAssertEqual(killOutcome, .stopped)

        let afterSnap = try await PortScanner().scan()
        XCTAssertFalse(afterSnap.services.contains(where: { $0.ports.contains(18766) }))
    }

    func testServiceLauncherStartRestartAndStopWithRealNodeServer() async throws {
        try requireLiveE2EEnabled()

        let projectDir = makeTempDir(named: "landlord_e2e_重启 测试")
        try "{\"name\":\"restart-test\"}".write(
            to: projectDir.appendingPathComponent("package.json"),
            atomically: true,
            encoding: .utf8
        )
        let serverJS = """
        const http = require('http');
        const port = Number(process.env.TEST_PORT || 18767);
        const srv = http.createServer((req, res) => res.end('ok'));
        srv.listen(port, '127.0.0.1', () => console.log('LISTENING:' + port));
        process.on('SIGTERM', () => { srv.close(); process.exit(0); });
        """
        try serverJS.write(to: projectDir.appendingPathComponent("server.js"), atomically: true, encoding: .utf8)

        let launcher = ServiceLauncher()
        let handle1 = try launcher.launch(
            command: "node server.js",
            cwd: projectDir.path,
            environmentOverrides: ["TEST_PORT": "18767"],
            outputKey: "e2e-restart"
        )
        spawnedPGIDs.append(handle1.pid)

        let running1 = try await waitForDevService(onPort: 18767, timeoutSeconds: 10)
        XCTAssertEqual(running1.projectName, "landlord_e2e_重启 测试")

        // Verify RestartCommandResolver infers a valid command
        let resolved = RestartCommandResolver().resolve(for: running1)
        guard case .restartable(let cmd, let cwd, _) = resolved else {
            XCTFail("Expected restartable service, got \(resolved)")
            return
        }

        // Stop old instance cleanly
        let stop1 = await ProcessTerminator().stopGracefully(service: running1)
        XCTAssertEqual(stop1, .stopped)

        // Relaunch via ServiceLauncher (simulating 1-click Restart!)
        try await Task.sleep(nanoseconds: 150_000_000)
        let handle2 = try launcher.launch(
            command: cmd,
            cwd: cwd,
            environmentOverrides: ["TEST_PORT": "18767"],
            outputKey: "e2e-restart"
        )
        spawnedPGIDs.append(handle2.pid)

        let running2 = try await waitForDevService(onPort: 18767, timeoutSeconds: 10)
        XCTAssertNotEqual(running2.pid, running1.pid, "Restarted service must have a fresh PID")

        // Clean stop
        let stop2 = await ProcessTerminator().stopGracefully(service: running2)
        XCTAssertEqual(stop2, .stopped)

        // Verify in-memory output capture on failing launch
        _ = try launcher.launch(
            command: "echo 'boom_startup_error' >&2; exit 42",
            cwd: projectDir.path,
            outputKey: "e2e-fail"
        )
        try await Task.sleep(nanoseconds: 800_000_000)
        let failOutput = launcher.recentOutput(forKey: "e2e-fail")
        XCTAssertEqual(failOutput?.exitCode, 42)
        XCTAssertTrue(failOutput?.text.contains("boom_startup_error") == true)
    }

    func testRestartPlanPreservesOriginalEnvironmentAndArgumentBoundaries() async throws {
        try requireLiveE2EEnabled()

        let projectDir = makeTempDir(named: "landlord_e2e_env replay")
        try "{\"name\":\"env-replay\"}".write(
            to: projectDir.appendingPathComponent("package.json"),
            atomically: true,
            encoding: .utf8
        )
        let serverJS = """
        const http = require('http');
        const port = Number(process.env.TEST_PORT || 18770);
        console.log('ARGS:' + JSON.stringify(process.argv.slice(2)) + ' PORT:' + port);
        const srv = http.createServer((req, res) => res.end('ok'));
        srv.listen(port, '127.0.0.1');
        process.on('SIGTERM', () => { srv.close(); process.exit(0); });
        """
        try serverJS.write(to: projectDir.appendingPathComponent("server.js"), atomically: true, encoding: .utf8)

        // Started the way a user would in a terminal: env var prefix + an argument containing a space.
        let launcher = ServiceLauncher()
        let handle1 = try launcher.launch(
            command: "TEST_PORT=18771 node server.js 'hello world'",
            cwd: projectDir.path,
            outputKey: "e2e-env-1"
        )
        spawnedPGIDs.append(handle1.pid)
        let running1 = try await waitForDevService(onPort: 18771, timeoutSeconds: 10)

        // `ps` lost both the env var and the argument boundary...
        XCTAssertEqual(RestartCommandResolver().resolve(for: running1).command?.hasSuffix("server.js hello world"), true)

        // ...but the launch plan recovers them from the live process.
        let plan = try XCTUnwrap(RestartCommandResolver().launchPlan(for: running1))
        XCTAssertEqual(plan.environment?["TEST_PORT"], "18771")
        XCTAssertTrue(plan.command.hasSuffix("server.js 'hello world'"), "Unexpected replay command: \(plan.command)")

        let stop1 = await ProcessTerminator().stopGracefully(service: running1)
        XCTAssertEqual(stop1, .stopped)
        try await Task.sleep(nanoseconds: 150_000_000)

        let handle2 = try launcher.launch(
            command: plan.command,
            cwd: plan.cwd,
            baseEnvironment: plan.environment,
            outputKey: "e2e-env-2"
        )
        spawnedPGIDs.append(handle2.pid)

        // Comes back on the ORIGINAL port (not the 18770 default) with the original single argument.
        let running2 = try await waitForDevService(onPort: 18771, timeoutSeconds: 10)
        XCTAssertNotEqual(running2.pid, running1.pid)
        let output = launcher.recentOutput(forKey: "e2e-env-2")?.text ?? ""
        XCTAssertTrue(output.contains(#"ARGS:["hello world"] PORT:18771"#), "Unexpected output: \(output)")

        let stop2 = await ProcessTerminator().stopGracefully(service: running2)
        XCTAssertEqual(stop2, .stopped)
    }

    func testLiveReaderDetectsTitleRewrittenProcessAndKeepsItsEnvironment() async throws {
        try requireLiveE2EEnabled()

        let projectDir = makeTempDir(named: "landlord_e2e_title")
        let launcher = ServiceLauncher()
        let handle = try launcher.launch(
            command: "exec node -e \"process.title='npm run dev'; setTimeout(() => {}, 20000)\"",
            cwd: projectDir.path,
            environmentOverrides: ["LANDLORD_TITLE_PROBE": "1"],
            outputKey: "e2e-title"
        )
        spawnedPGIDs.append(handle.pid)
        try await Task.sleep(nanoseconds: 800_000_000)

        let ctx = try XCTUnwrap(LiveProcessLaunchContextReader().launchContext(pid: handle.pid))
        XCTAssertEqual(ctx.psStyleCommand.trimmingCharacters(in: .whitespaces), "npm run dev")
        XCTAssertFalse(ctx.hasIntactArguments)
        XCTAssertEqual(ctx.environment?["LANDLORD_TITLE_PROBE"], "1")
    }

    // MARK: - Helpers

    private func makeTempDir(named name: String) -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("\(name)_\(UUID().uuidString.prefix(6))", isDirectory: true)
        // Wait: preserve exact expected project folder name by nesting inside a unique parent
        let parent = FileManager.default.temporaryDirectory.appendingPathComponent("ps_e2e_\(UUID().uuidString.prefix(6))", isDirectory: true)
        let exact = parent.appendingPathComponent(name, isDirectory: true)
        try? FileManager.default.createDirectory(at: exact, withIntermediateDirectories: true)
        tempDirs.append(parent)
        _ = dir
        return exact
    }

    private func resolveExecutable(_ name: String) -> String {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let devPath = ServiceLauncher.buildDeveloperPATH(
            home: home,
            cwd: FileManager.default.currentDirectoryPath,
            existingPATH: ProcessInfo.processInfo.environment["PATH"]
        )
        for dir in devPath.split(separator: ":") {
            let candidate = "\(dir)/\(name)"
            if FileManager.default.isExecutableFile(atPath: candidate) {
                return candidate
            }
        }
        return "/usr/bin/\(name)"
    }

    /// Launches a child process in its own process group (`setpgid(0, 0)`) simulating a real terminal launch.
    @discardableResult
    private func launchInOwnProcessGroup(executable: String, arguments: [String], cwd: URL) throws -> Int32 {
        var pid: pid_t = 0
        var attr: posix_spawnattr_t?
        posix_spawnattr_init(&attr)
        // Reset signal dispositions & mask (swift test / xctest ignores SIGTERM via DispatchSource)
        var sigDefault = sigset_t()
        sigfillset(&sigDefault)
        var sigEmpty = sigset_t()
        sigemptyset(&sigEmpty)
        posix_spawnattr_setsigdefault(&attr, &sigDefault)
        posix_spawnattr_setsigmask(&attr, &sigEmpty)
        posix_spawnattr_setflags(&attr, Int16(POSIX_SPAWN_SETPGROUP | POSIX_SPAWN_SETSIGDEF | POSIX_SPAWN_SETSIGMASK))
        posix_spawnattr_setpgroup(&attr, 0)
        defer { posix_spawnattr_destroy(&attr) }

        var fileActions: posix_spawn_file_actions_t?
        posix_spawn_file_actions_init(&fileActions)
        posix_spawn_file_actions_addopen(&fileActions, STDIN_FILENO, "/dev/null", O_RDONLY, 0)
        posix_spawn_file_actions_addopen(&fileActions, STDOUT_FILENO, "/dev/null", O_WRONLY, 0)
        posix_spawn_file_actions_addopen(&fileActions, STDERR_FILENO, "/dev/null", O_WRONLY, 0)
        posix_spawn_file_actions_addchdir_np(&fileActions, cwd.path)
        defer { posix_spawn_file_actions_destroy(&fileActions) }

        let fullArgs = [executable] + arguments
        let cArgs = fullArgs.map { strdup($0) } + [nil]
        defer { for ptr in cArgs { free(ptr) } }

        // Build clean developer PATH including nvm, pyenv, homebrew, and go bins
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        var envDict = ProcessInfo.processInfo.environment
        envDict["PATH"] = ServiceLauncher.buildDeveloperPATH(home: home, cwd: cwd.path, existingPATH: envDict["PATH"])
        let envStrings = envDict.map { "\($0.key)=\($0.value)" }
        let cEnv = envStrings.map { strdup($0) } + [nil]
        defer { for ptr in cEnv { free(ptr) } }

        let rc = posix_spawn(&pid, executable, &fileActions, &attr, cArgs, cEnv)
        guard rc == 0 else {
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(rc), userInfo: [NSLocalizedDescriptionKey: "posix_spawn failed for \(executable): \(rc)"])
        }
        spawnedPGIDs.append(pid)
        return pid
    }

    private func waitForDevService(onPort port: Int, timeoutSeconds: Double) async throws -> PortService {
        let deadline = Date().addingTimeInterval(timeoutSeconds)
        let scanner = PortScanner()
        while Date() < deadline {
            let snap = try await scanner.scan()
            if let match = snap.devServices.first(where: { $0.ports.contains(port) }) {
                return match
            }
            try await Task.sleep(nanoseconds: 250_000_000)
        }
        let finalSnap = try await scanner.scan()
        let allOnPort = finalSnap.services.filter { $0.ports.contains(port) }
        XCTFail("Timed out waiting for devService on port \(port). All services on port: \(allOnPort)")
        throw XCTSkip("Port \(port) did not come up")
    }
}
