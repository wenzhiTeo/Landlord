import XCTest
@testable import LandlordCore

private struct PathSetChecker: FileExistenceChecking {
    let paths: Set<String>
    func fileExists(atPath path: String) -> Bool { paths.contains(path) }
}

private struct StubContextReader: ProcessLaunchContextReading {
    var contexts: [Int32: ProcessLaunchContext] = [:]
    var cwds: [Int32: String] = [:]
    func launchContext(pid: Int32) -> ProcessLaunchContext? { contexts[pid] }
    func workingDirectory(pid: Int32) -> String? { cwds[pid] }
}

final class ProcessLaunchContextTests: XCTestCase {
    // MARK: - KERN_PROCARGS2 parsing

    func testParserPreservesArgumentBoundariesAndEnvironment() {
        let bytes = procArgs2(
            argc: 4,
            execPath: "/Users/dev/.nvm/versions/node/v20/bin/node",
            argvArea: nulTerminated(["node", "server.js", "a b", "*.js"]),
            env: ["PORT=4000", "NODE_ENV=development", "EMPTY=", "EQ=a=b"]
        )

        let ctx = ProcArgs2Parser.parse(bytes)
        XCTAssertEqual(ctx?.executablePath, "/Users/dev/.nvm/versions/node/v20/bin/node")
        XCTAssertEqual(ctx?.arguments, ["node", "server.js", "a b", "*.js"])
        XCTAssertEqual(ctx?.environment, ["PORT": "4000", "NODE_ENV": "development", "EMPTY": "", "EQ": "a=b"])
        XCTAssertEqual(ctx?.psStyleCommand, "node server.js a b *.js")
        XCTAssertEqual(ctx?.hasIntactArguments, true)
        XCTAssertEqual(ctx?.shellCommand, "node server.js 'a b' '*.js'")
    }

    func testParserHandlesTitleRewrittenArgvLikeNpm() {
        // npm/pnpm (libuv) overwrite the argv area with their title and zero-fill the rest of it.
        let original = nulTerminated(["node", "/Users/dev/.nvm/versions/node/v20/bin/npm", "run", "dev"])
        var rewritten = Array("npm run dev".utf8) + [0]
        rewritten += [UInt8](repeating: 0, count: original.count - rewritten.count)

        let bytes = procArgs2(
            argc: 4,
            execPath: "/Users/dev/.nvm/versions/node/v20/bin/node",
            argvArea: rewritten,
            env: ["PORT=5173", "PATH=/Users/dev/.nvm/versions/node/v20/bin:/usr/bin"]
        )

        let ctx = ProcArgs2Parser.parse(bytes)
        XCTAssertEqual(ctx?.arguments.first, "npm run dev")
        XCTAssertEqual(ctx?.psStyleCommand.trimmingCharacters(in: .whitespaces), "npm run dev")
        XCTAssertEqual(ctx?.hasIntactArguments, false, "A rewritten title must not be replayed argument by argument")
        XCTAssertEqual(ctx?.environment?["PORT"], "5173")
        XCTAssertEqual(ctx?.environment?["PATH"], "/Users/dev/.nvm/versions/node/v20/bin:/usr/bin")
        XCTAssertNil(ctx?.environment?["ptr_munge"], "Apple strings after the environment must not leak in")
    }

    func testParserReturnsNilEnvironmentWhenKernelWithholdsIt() {
        // Apple platform binaries (e.g. /bin/sleep) come back with argv only.
        var bytes = withUnsafeBytes(of: Int32(2).littleEndian) { Array($0) }
        bytes += Array("/bin/sleep".utf8) + [0, 0, 0, 0, 0, 0]
        bytes += nulTerminated(["/bin/sleep", "30"])

        let ctx = ProcArgs2Parser.parse(bytes)
        XCTAssertEqual(ctx?.arguments, ["/bin/sleep", "30"])
        XCTAssertNil(ctx?.environment)
    }

    func testParserRejectsTruncatedBuffers() {
        XCTAssertNil(ProcArgs2Parser.parse([]))
        XCTAssertNil(ProcArgs2Parser.parse([3, 0, 0, 0] + Array("/bin/x".utf8) + [0, 0] + nulTerminated(["x"])))
    }

    func testShellQuotingRoundTripsSpecialCharacters() {
        XCTAssertEqual(ShellQuoting.quote("--port=3000"), "--port=3000")
        XCTAssertEqual(ShellQuoting.quote("app:app"), "app:app")
        XCTAssertEqual(ShellQuoting.quote(""), "''")
        XCTAssertEqual(ShellQuoting.quote("a b"), "'a b'")
        XCTAssertEqual(ShellQuoting.quote("it's"), #"'it'\''s'"#)
        XCTAssertEqual(ShellQuoting.quote("$HOME;rm -rf x"), "'$HOME;rm -rf x'")
        XCTAssertEqual(ShellQuoting.quote("=node"), "'=node'")
        XCTAssertEqual(ShellQuoting.quote("~/x"), "'~/x'")
    }

    // MARK: - Restart launch plan

    func testLaunchPlanReplaysExactArgvAndEnvironmentOfDirectCommand() {
        let resolver = RestartCommandResolver(
            fileChecker: PathSetChecker(paths: ["/Users/dev/app"]),
            contextReader: StubContextReader(contexts: [
                1234: ProcessLaunchContext(
                    executablePath: "/usr/local/bin/node",
                    arguments: ["node", "server.js", "a b"],
                    environment: ["PORT": "4000", "PATH": "/Users/dev/.nvm/bin:/usr/bin"]
                )
            ])
        )
        let service = makeService(pid: 1234, command: "node server.js a b", parentCommand: "/bin/zsh -il", cwd: "/Users/dev/app")

        XCTAssertEqual(
            resolver.launchPlan(for: service),
            RestartLaunchPlan(
                command: "node server.js 'a b'",
                cwd: "/Users/dev/app",
                environment: ["PORT": "4000", "PATH": "/Users/dev/.nvm/bin:/usr/bin"]
            )
        )
    }

    func testLaunchPlanForTitleRewrittenSupervisorKeepsPsTextButRestoresEnvAndParentCwd() {
        let resolver = RestartCommandResolver(
            fileChecker: PathSetChecker(paths: ["/Users/dev/mono", "/Users/dev/mono/apps/web"]),
            contextReader: StubContextReader(
                contexts: [
                    1000: ProcessLaunchContext(
                        executablePath: "/usr/local/bin/node",
                        arguments: ["npm run dev", "", ""],
                        environment: ["PORT": "5173"]
                    )
                ],
                cwds: [1000: "/Users/dev/mono"]
            )
        )
        let service = makeService(
            pid: 1234,
            ppid: 1000,
            command: "node /Users/dev/mono/node_modules/.bin/vite",
            parentCommand: "npm run dev",
            cwd: "/Users/dev/mono/apps/web"
        )

        XCTAssertEqual(
            resolver.launchPlan(for: service),
            RestartLaunchPlan(command: "npm run dev", cwd: "/Users/dev/mono", environment: ["PORT": "5173"])
        )
    }

    func testLaunchPlanIgnoresProcessWhoseArgvNoLongerMatchesPs() {
        // Parent exited and its PID now belongs to something else: never borrow that process's env or CWD.
        let resolver = RestartCommandResolver(
            fileChecker: PathSetChecker(paths: ["/Users/dev/app", "/Users/dev/other"]),
            contextReader: StubContextReader(
                contexts: [
                    1000: ProcessLaunchContext(
                        executablePath: "/usr/bin/vim",
                        arguments: ["vim", "notes.txt"],
                        environment: ["SECRET": "x"]
                    )
                ],
                cwds: [1000: "/Users/dev/other"]
            )
        )
        let service = makeService(pid: 1234, ppid: 1000, command: "node index.js", parentCommand: "npm start", cwd: "/Users/dev/app")

        XCTAssertEqual(
            resolver.launchPlan(for: service),
            RestartLaunchPlan(command: "npm start", cwd: "/Users/dev/app", environment: nil)
        )
    }

    func testLaunchPlanFallsBackToPsTextWhenContextUnreadable() {
        let resolver = RestartCommandResolver(
            fileChecker: PathSetChecker(paths: ["/Users/dev/app"]),
            contextReader: StubContextReader()
        )
        let service = makeService(pid: 1234, command: "python app.py", parentCommand: nil, cwd: "/Users/dev/app")

        XCTAssertEqual(
            resolver.launchPlan(for: service),
            RestartLaunchPlan(command: "python app.py", cwd: "/Users/dev/app", environment: nil)
        )
        XCTAssertNil(resolver.launchPlan(for: makeService(pid: 1, command: "x", parentCommand: nil, cwd: "/missing")))
    }

    // MARK: - Live kernel read (own process, no spawning)

    func testLiveReaderReadsOwnArgvAndWorkingDirectory() throws {
        let reader = LiveProcessLaunchContextReader()
        let pid = ProcessInfo.processInfo.processIdentifier

        let ctx = try XCTUnwrap(reader.launchContext(pid: pid))
        XCTAssertEqual(ctx.arguments, CommandLine.arguments)

        let cwd = try XCTUnwrap(reader.workingDirectory(pid: pid))
        XCTAssertEqual(
            SavedService.normalizePath(cwd),
            SavedService.normalizePath(FileManager.default.currentDirectoryPath)
        )

        XCTAssertNil(reader.launchContext(pid: 1), "launchd is owned by root and must not be readable")
        XCTAssertNil(reader.workingDirectory(pid: 1))
    }

    // MARK: - Helpers

    private func nulTerminated(_ strings: [String]) -> [UInt8] {
        strings.flatMap { Array($0.utf8) + [0] }
    }

    /// Mirrors the real layout observed on macOS: header, exec path + padding, argv area, env, NUL, apple strings.
    private func procArgs2(argc: Int32, execPath: String, argvArea: [UInt8], env: [String]) -> [UInt8] {
        var bytes = withUnsafeBytes(of: argc.littleEndian) { Array($0) }
        bytes += Array(execPath.utf8) + [0, 0, 0, 0]
        bytes += argvArea
        bytes += nulTerminated(env)
        bytes += [0, 0, 0]
        bytes += nulTerminated(["ptr_munge=", "executable_path=/x"])
        return bytes
    }

    private func makeService(
        pid: Int32,
        ppid: Int32 = 900,
        command: String,
        parentCommand: String?,
        cwd: String?
    ) -> PortService {
        PortService(
            pid: pid,
            ppid: ppid,
            pgid: pid,
            uid: 504,
            processName: "node",
            displayName: "demo",
            projectName: "demo",
            projectRoot: cwd,
            command: command,
            parentCommand: parentCommand,
            parentProcessName: nil,
            cwd: cwd,
            elapsedRaw: "00:10",
            uptimeSeconds: 10,
            formattedUptime: "10s",
            endpoints: [ListeningEndpoint(port: 3000, addresses: ["127.0.0.1"], ipVersions: [.ipv4])],
            category: .devService,
            isOwnedByCurrentUser: true
        )
    }
}
