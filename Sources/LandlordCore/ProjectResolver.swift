import Foundation

public struct ProjectInfo: Equatable, Sendable {
    public let name: String
    public let rootPath: String

    public init(name: String, rootPath: String) {
        self.name = name
        self.rootPath = rootPath
    }
}

public protocol FileExistenceChecking: Sendable {
    func fileExists(atPath path: String) -> Bool
}

public final class DefaultFileExistenceChecker: FileExistenceChecking, @unchecked Sendable {
    public init() {}

    public func fileExists(atPath path: String) -> Bool {
        FileManager.default.fileExists(atPath: path)
    }
}

public struct ProjectResolver: Sendable {
    public static let defaultMarkers: [String] = [
        ".git",
        "package.json",
        "go.mod",
        "pyproject.toml",
        "requirements.txt",
        "pom.xml",
        "build.gradle",
        "build.gradle.kts",
        "Cargo.toml"
    ]

    private let homeDirectory: String
    private let fileChecker: any FileExistenceChecking
    private let markers: [String]

    public init(
        homeDirectory: String = FileManager.default.homeDirectoryForCurrentUser.path,
        fileChecker: any FileExistenceChecking = DefaultFileExistenceChecker(),
        markers: [String] = ProjectResolver.defaultMarkers
    ) {
        self.homeDirectory = URL(fileURLWithPath: homeDirectory).standardizedFileURL.path
        self.fileChecker = fileChecker
        self.markers = markers
    }

    /// Walks upward from `cwd` looking for project markers until reaching `$HOME` or system root boundaries.
    public func resolve(cwd: String?) -> ProjectInfo? {
        guard let cwd, !cwd.isEmpty else { return nil }

        let normalizedCwd = URL(fileURLWithPath: cwd).standardizedFileURL.path
        let stopDirectories: Set<String> = [
            "/",
            "/Users",
            "/tmp",
            "/private/tmp",
            "/var",
            "/private/var",
            "/Applications",
            homeDirectory
        ]

        var currentURL = URL(fileURLWithPath: normalizedCwd, isDirectory: true).standardizedFileURL
        var visited: Set<String> = []

        while true {
            let currentPath = currentURL.path
            if visited.contains(currentPath) || stopDirectories.contains(currentPath) {
                return nil
            }
            visited.insert(currentPath)

            for marker in markers {
                let candidate = currentURL.appendingPathComponent(marker).path
                if fileChecker.fileExists(atPath: candidate) {
                    let projectName = currentURL.lastPathComponent
                    if !projectName.isEmpty && projectName != "/" {
                        return ProjectInfo(name: projectName, rootPath: currentPath)
                    }
                }
            }

            let parentURL = currentURL.deletingLastPathComponent().standardizedFileURL
            if parentURL.path == currentPath {
                return nil
            }
            currentURL = parentURL
        }
    }
}
