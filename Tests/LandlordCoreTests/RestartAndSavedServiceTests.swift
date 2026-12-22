import XCTest
@testable import LandlordCore

private struct StubFileChecker: FileExistenceChecking {
    let paths: Set<String>
    func fileExists(atPath path: String) -> Bool { paths.contains(path) }
}

final class RestartAndSavedServiceTests: XCTestCase {
    func testRestartCommandResolverPrefersDevSupervisorsAndRejectsEphemeralOrphans() {
        let resolver = RestartCommandResolver(
            fileChecker: StubFileChecker(paths: [
                "/Users/dev/app",
                "/Users/dev/go-svc",
                "/Users/dev/fastapi"
            ])
        )

        // 1. `npm start` parent -> prefers parentCommand
        let npmChild = makeService(
            command: "node index.js",
            parentCommand: "npm start",
            cwd: "/Users/dev/app"
        )
        XCTAssertEqual(
            resolver.resolve(for: npmChild),
            .restartable(command: "npm start", cwd: "/Users/dev/app", source: .parentSupervisor)
        )

        // 2. Direct `python app.py` with interactive zsh parent -> uses direct command (NOT zsh!)
        let pyDirect = makeService(
            processName: "python3.14",
            command: "/Users/dev/.pyenv/versions/3.14.3/bin/python app.py",
            parentCommand: "/bin/zsh -il",
            cwd: "/Users/dev/app"
        )
        XCTAssertEqual(
            resolver.resolve(for: pyDirect),
            .restartable(
                command: "/Users/dev/.pyenv/versions/3.14.3/bin/python app.py",
                cwd: "/Users/dev/app",
                source: .directCommand
            )
        )

        // 3. `go run main.go` parent + ephemeral go-build binary -> prefers parentCommand
        let goChild = makeService(
            processName: "main",
            command: "/var/folders/yw/abc/T/go-build999/b001/exe/main",
            parentCommand: "/usr/local/go/bin/go run main.go",
            cwd: "/Users/dev/go-svc"
        )
        XCTAssertEqual(
            resolver.resolve(for: goChild),
            .restartable(command: "/usr/local/go/bin/go run main.go", cwd: "/Users/dev/go-svc", source: .parentSupervisor)
        )

        // 4. Orphan go-build binary without parent -> NOT restartable
        let orphanGo = makeService(
            processName: "main",
            command: "/var/folders/yw/abc/T/go-build999/b001/exe/main",
            parentCommand: nil,
            cwd: "/Users/dev/go-svc"
        )
        XCTAssertFalse(resolver.resolve(for: orphanGo).isRestartable)

        // 5. `uvicorn --reload` worker -> prefers parent uvicorn command
        let uvWorker = makeService(
            processName: "python3.14",
            command: "/Users/dev/.pyenv/versions/3.14.3/bin/python3 -c from multiprocessing.spawn import spawn_main; spawn_main()",
            parentCommand: "/Users/dev/.pyenv/versions/3.14.3/bin/python3 -m uvicorn app:app --reload --port 8000",
            cwd: "/Users/dev/fastapi"
        )
        XCTAssertEqual(
            resolver.resolve(for: uvWorker),
            .restartable(
                command: "/Users/dev/.pyenv/versions/3.14.3/bin/python3 -m uvicorn app:app --reload --port 8000",
                cwd: "/Users/dev/fastapi",
                source: .parentSupervisor
            )
        )

        // 6. Docker container -> NOT restartable
        let docker = makeService(
            processName: "com.docker.backend",
            command: "/Applications/Docker.app/Contents/MacOS/com.docker.backend services",
            parentCommand: nil,
            cwd: "/Users/dev/app",
            category: .container
        )
        XCTAssertFalse(resolver.resolve(for: docker).isRestartable)
    }

    func testSavedServiceEnvParsingPersistenceAndLiveMatching() {
        let suiteName = "com.landlord.saved.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = SavedServiceStore(defaults: defaults)
        let saved = SavedService(
            name: "Web API",
            cwd: "/tmp/my-api",
            command: "npm run dev",
            expectedPort: 3000,
            environmentText: """
            # Local dev config
            PORT=3000
            API_MODE="staging"
            EMPTY_VAL=
            """
        )

        let env = saved.parsedEnvironment()
        XCTAssertEqual(env["PORT"], "3000")
        XCTAssertEqual(env["API_MODE"], "staging")
        XCTAssertEqual(env["EMPTY_VAL"], "")
        XCTAssertEqual(env.count, 3)

        store.saveAll([saved])
        let reloaded = store.loadAll()
        XCTAssertEqual(reloaded, [saved])

        // Matches running service even with /private/tmp normalization
        let live = makeService(
            command: "node vite",
            parentCommand: "npm run dev",
            cwd: "/private/tmp/my-api",
            port: 3000
        )
        XCTAssertEqual(saved.matchingRunningService(in: [live])?.pid, live.pid)

        // Matches without expectedPort via CWD + parentCommand
        let portless = SavedService(name: "API", cwd: "/tmp/my-api", command: "npm run dev", expectedPort: nil)
        XCTAssertEqual(portless.matchingRunningService(in: [live])?.pid, live.pid)
    }

    func testSavedServiceNeverClaimsUnrelatedListenerOnExpectedPort() {
        let saved = SavedService(name: "A", cwd: "/Users/dev/a", command: "npm run dev", expectedPort: 3000)

        // Another project of the same user holds :3000 -> conflict, not a match (Stop must not target it)
        let otherProject = makeService(pid: 2001, command: "node server.js", parentCommand: "npm start", cwd: "/Users/dev/b")
        XCTAssertNil(saved.matchingRunningService(in: [otherProject]))
        XCTAssertEqual(saved.portConflict(in: [otherProject])?.pid, 2001)

        // Path prefix that is not a subdirectory (`/Users/dev/ab` vs `/Users/dev/a`)
        let siblingPrefix = makeService(pid: 2002, command: "node server.js", parentCommand: nil, cwd: "/Users/dev/ab")
        XCTAssertNil(saved.matchingRunningService(in: [siblingPrefix]))

        // Another user's process in the same folder is never "ours"
        let otherUser = makeService(pid: 2003, command: "node server.js", parentCommand: nil, cwd: "/Users/dev/a", owned: false)
        XCTAssertNil(saved.matchingRunningService(in: [otherUser]))
        XCTAssertEqual(saved.portConflict(in: [otherUser])?.pid, 2003)

        // Container daemon forwarding :3000 (cwd elsewhere) -> conflict
        let docker = makeService(
            pid: 2004,
            processName: "com.docker.backend",
            command: "/Applications/Docker.app/Contents/MacOS/com.docker.backend services",
            parentCommand: nil,
            cwd: "/",
            category: .container
        )
        XCTAssertNil(saved.matchingRunningService(in: [docker]))

        // Monorepo: `npm run dev` at the root runs `vite` inside apps/web -> still this service, no conflict
        let nested = makeService(pid: 2005, command: "node vite", parentCommand: "npm run dev", cwd: "/Users/dev/a/apps/web")
        XCTAssertEqual(saved.matchingRunningService(in: [otherProject, nested])?.pid, 2005)
        XCTAssertNil(saved.portConflict(in: [nested]))

        // Exact CWD wins over a nested one
        let exact = makeService(pid: 2006, command: "node vite", parentCommand: "npm run dev", cwd: "/Users/dev/a")
        XCTAssertEqual(saved.matchingRunningService(in: [nested, exact])?.pid, 2006)
    }

    func testTerminatorProtectsInteractiveShellButAllowsSingleCommandShellWrapper() {
        let terminator = ProcessTerminator(currentUIDProvider: { 504 }, ownPGIDProvider: { 99999 })

        let interactiveZsh = ProcessInfoRecord(pid: 200, ppid: 1, pgid: 200, uid: 504, elapsedRaw: "01:00", command: "/bin/zsh -il")
        let loginZsh = ProcessInfoRecord(pid: 201, ppid: 1, pgid: 201, uid: 504, elapsedRaw: "01:00", command: "-zsh")
        let runnerZsh = ProcessInfoRecord(pid: 202, ppid: 1, pgid: 202, uid: 504, elapsedRaw: "00:10", command: "/bin/zsh -ilc npm run dev")
        let shWrapper = ProcessInfoRecord(pid: 203, ppid: 1, pgid: 203, uid: 504, elapsedRaw: "00:10", command: "/bin/sh -c vite")

        XCTAssertFalse(terminator.isSafeGroupLeaderToKill(interactiveZsh, currentUID: 504))
        XCTAssertFalse(terminator.isSafeGroupLeaderToKill(loginZsh, currentUID: 504))
        XCTAssertTrue(terminator.isSafeGroupLeaderToKill(runnerZsh, currentUID: 504))
        XCTAssertTrue(terminator.isSafeGroupLeaderToKill(shWrapper, currentUID: 504))
    }

    func testMovingSavedServiceToOffset() {
        let list = ["a", "b", "c", "d"].map { SavedService(name: $0, cwd: "/tmp/\($0)", command: "run") }
        func names(_ index: Int, _ offset: Int) -> String? {
            list.moving(id: list[index].id, toOffset: offset)?.map(\.name).joined()
        }

        XCTAssertEqual(names(0, 2), "bacd")
        XCTAssertEqual(names(0, 4), "bcda")
        XCTAssertEqual(names(3, 0), "dabc")
        XCTAssertEqual(names(2, 1), "acbd")

        // The gaps on either side of the item are its current position
        XCTAssertNil(names(1, 1))
        XCTAssertNil(names(1, 2))
        XCTAssertNil(names(0, 5))
        XCTAssertNil(names(0, -1))
        XCTAssertNil(list.moving(id: UUID(), toOffset: 0))
    }

    private func makeService(
        pid: Int32 = 1234,
        processName: String = "node",
        command: String,
        parentCommand: String?,
        cwd: String?,
        port: Int = 3000,
        category: ServiceCategory = .devService,
        owned: Bool = true
    ) -> PortService {
        PortService(
            pid: pid,
            ppid: 1000,
            pgid: 1000,
            uid: owned ? 504 : 0,
            processName: processName,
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
            endpoints: [ListeningEndpoint(port: port, addresses: ["127.0.0.1"], ipVersions: [.ipv4])],
            category: category,
            isOwnedByCurrentUser: owned
        )
    }
}
