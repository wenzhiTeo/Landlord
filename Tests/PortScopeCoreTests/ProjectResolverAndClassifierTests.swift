import XCTest
@testable import PortScopeCore

private struct MockFileChecker: FileExistenceChecking {
    let existingPaths: Set<String>

    func fileExists(atPath path: String) -> Bool {
        existingPaths.contains(path)
    }
}

final class ProjectResolverAndClassifierTests: XCTestCase {
    func testProjectResolverFindsNearestMarkerAndStopsAtHome() {
        let checker = MockFileChecker(existingPaths: [
            "/Users/dev/.git",
            "/Users/dev/code/my-go-api/go.mod",
            "/Users/dev/code/my-web/package.json",
            "/Users/dev/code/spring-app/pom.xml"
        ])
        let resolver = ProjectResolver(homeDirectory: "/Users/dev", fileChecker: checker)

        // Nested subdir finds parent project root
        let goProj = resolver.resolve(cwd: "/Users/dev/code/my-go-api/cmd/server")
        XCTAssertEqual(goProj, ProjectInfo(name: "my-go-api", rootPath: "/Users/dev/code/my-go-api"))

        // Direct project root
        let webProj = resolver.resolve(cwd: "/Users/dev/code/my-web")
        XCTAssertEqual(webProj, ProjectInfo(name: "my-web", rootPath: "/Users/dev/code/my-web"))

        // Stops at $HOME (does NOT treat $HOME/.git as a project!)
        XCTAssertNil(resolver.resolve(cwd: "/Users/dev"))
        XCTAssertNil(resolver.resolve(cwd: "/Users/dev/Downloads/random"))
    }

    func testServiceClassifierMatchesDevContainerAndSystemRules() {
        let classifier = ServiceClassifier()
        let currentUID: UInt32 = 504

        // Dev services: Node, Python, uvicorn, Go run, Java, compiled Rust binary in project
        XCTAssertEqual(
            classifier.classify(
                uid: currentUID,
                currentUID: currentUID,
                processName: "node",
                command: "/Users/dev/.nvm/versions/node/v20.19.5/bin/node /Users/dev/web/node_modules/.bin/vite",
                projectInfo: ProjectInfo(name: "web", rootPath: "/Users/dev/web")
            ),
            .devService
        )

        XCTAssertEqual(
            classifier.classify(
                uid: currentUID,
                currentUID: currentUID,
                processName: "python3.14",
                command: "/Users/dev/.pyenv/versions/3.14.3/bin/python -m uvicorn app.main:app --reload",
                projectInfo: ProjectInfo(name: "api", rootPath: "/Users/dev/api")
            ),
            .devService
        )

        let goRunCmd = "/var/folders/yw/abc123/T/go-build987654/b001/exe/main"
        XCTAssertEqual(
            classifier.classify(
                uid: currentUID,
                currentUID: currentUID,
                processName: "main",
                command: goRunCmd,
                projectInfo: nil
            ),
            .devService
        )
        XCTAssertEqual(
            classifier.resolveDisplayName(
                processName: "main",
                command: goRunCmd,
                projectInfo: ProjectInfo(name: "my-go-api", rootPath: "/Users/dev/code/my-go-api"),
                cwd: "/Users/dev/code/my-go-api"
            ),
            "my-go-api"
        )

        // Compiled Go/Rust binary inside project root -> devService via fallback rule 2c
        XCTAssertEqual(
            classifier.classify(
                uid: currentUID,
                currentUID: currentUID,
                processName: "my-rust-api",
                command: "./target/debug/my-rust-api --port 9000",
                projectInfo: ProjectInfo(name: "rust-svc", rootPath: "/Users/dev/code/rust-svc")
            ),
            .devService
        )

        // Java JDK (inside `.jdk/Contents/`, NOT `.app/Contents/`)
        XCTAssertEqual(
            classifier.classify(
                uid: currentUID,
                currentUID: currentUID,
                processName: "java",
                command: "/Library/Java/JavaVirtualMachines/temurin-21.jdk/Contents/Home/bin/java -jar demo.jar",
                projectInfo: ProjectInfo(name: "demo-svc", rootPath: "/Users/dev/code/demo-svc")
            ),
            .devService
        )

        // Containers: Docker Desktop & OrbStack
        XCTAssertEqual(
            classifier.classify(
                uid: currentUID,
                currentUID: currentUID,
                processName: "com.docker.backend",
                command: "/Applications/Docker.app/Contents/MacOS/com.docker.backend services",
                projectInfo: nil
            ),
            .container
        )
        XCTAssertEqual(
            classifier.classify(
                uid: currentUID,
                currentUID: currentUID,
                processName: "OrbStack Helper",
                command: "/Applications/OrbStack.app/Contents/Frameworks/OrbStack Helper.app/Contents/MacOS/OrbStack Helper",
                projectInfo: nil
            ),
            .container
        )

        // Excluded system & desktop apps (including Electron helper mentioning "node" in flags!)
        let excludedCases: [(UInt32, String, String)] = [
            (currentUID, "rapportd", "/usr/libexec/rapportd"),
            (currentUID, "ControlCenter", "/System/Library/CoreServices/ControlCenter.app/Contents/MacOS/ControlCenter"),
            (currentUID, "ExampleIDE Helper (Plugin)", "/Applications/ExampleIDE.app/Contents/Frameworks/ExampleIDE Helper (Plugin).app/Contents/MacOS/ExampleIDE Helper (Plugin) --utility-sub-type=node.mojom.NodeService"),
            (currentUID, "Slack", "/Applications/Slack.app/Contents/MacOS/Slack"),
            (currentUID, "Google Chrome", "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"),
            (currentUID, "HelperApp", "/Users/dev/Library/Application Support/Vendor/helper.app/Contents/MacOS/helper"),
            (0, "node", "/usr/local/bin/node /root/service.js") // root-owned node must NOT be devService
        ]

        for (uid, proc, cmd) in excludedCases {
            XCTAssertEqual(
                classifier.classify(uid: uid, currentUID: currentUID, processName: proc, command: cmd, projectInfo: nil),
                .systemAndApp,
                "Expected \(proc) to be classified as systemAndApp"
            )
        }
    }
}
