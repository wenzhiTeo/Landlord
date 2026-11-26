import Foundation

public enum RestartCommandSource: Equatable, Sendable {
    case directCommand
    case parentSupervisor
}

public enum Restartability: Equatable, Sendable {
    case restartable(command: String, cwd: String, source: RestartCommandSource)
    case notRestartable(reasonEn: String, reasonZh: String)

    public var isRestartable: Bool {
        if case .restartable = self { return true }
        return false
    }

    public var command: String? {
        if case .restartable(let cmd, _, _) = self { return cmd }
        return nil
    }

    public func reason(language: AppLanguage) -> String? {
        guard case .notRestartable(let en, let zh) = self else { return nil }
        return language == .english ? en : zh
    }
}

/// Determines the cleanest shell command to restart or bookmark a currently running `PortService`.
public struct RestartCommandResolver: Sendable {
    private let classifier: ServiceClassifier
    private let fileChecker: any FileExistenceChecking

    /// Runner/supervisor executables whose command should be preferred over their ephemeral child process.
    private static let preferredParentRunners: Set<String> = [
        "npm", "pnpm", "yarn", "npx", "bun", "deno",
        "go", "nodemon", "air", "uvicorn", "gunicorn",
        "watchexec", "tsx", "ts-node", "concurrently", "turbo",
        "vite", "next", "flask", "cargo"
    ]

    public init(
        classifier: ServiceClassifier = ServiceClassifier(),
        fileChecker: any FileExistenceChecking = DefaultFileExistenceChecker()
    ) {
        self.classifier = classifier
        self.fileChecker = fileChecker
    }

    public func resolve(for service: PortService) -> Restartability {
        guard service.isOwnedByCurrentUser else {
            return .notRestartable(
                reasonEn: "Owned by another user — cannot restart",
                reasonZh: "非当前用户进程，无法重启"
            )
        }

        guard service.category == .devService else {
            return .notRestartable(
                reasonEn: "Restart is only enabled for dev services",
                reasonZh: "仅开发服务支持一键重启"
            )
        }

        guard let cwd = service.cwd, !cwd.isEmpty else {
            return .notRestartable(
                reasonEn: "Working directory unavailable",
                reasonZh: "无法获取工作目录，不支持自动重启"
            )
        }

        guard fileChecker.fileExists(atPath: cwd) else {
            return .notRestartable(
                reasonEn: "Working directory no longer exists",
                reasonZh: "工作目录已不存在"
            )
        }

        // 1. Prefer parent supervisor command when parent is a dev runner (`npm run dev`, `go run`, `uvicorn --reload`, etc.)
        if let parentCmd = service.parentCommand?.trimmingCharacters(in: .whitespacesAndNewlines),
           !parentCmd.isEmpty,
           shouldPreferParentCommand(parentCmd) {
            return .restartable(command: parentCmd, cwd: cwd, source: .parentSupervisor)
        }

        let directCmd = service.command.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !directCmd.isEmpty else {
            return .notRestartable(
                reasonEn: "Empty launch command",
                reasonZh: "启动命令为空"
            )
        }

        // 2. Reject non-standalone ephemeral worker commands if no supervisor parent was found
        if isEphemeralWorkerCommand(directCmd) {
            return .notRestartable(
                reasonEn: "Ephemeral child process (no parent runner detected) — save a custom start command instead",
                reasonZh: "临时子进程无法直接重放，建议在「常用服务」中手动配置启动命令"
            )
        }

        return .restartable(command: directCmd, cwd: cwd, source: .directCommand)
    }

    /// Creates a pre-filled `SavedService` draft from a running service (falls back cleanly even for non-restartable ones).
    public func makeSavedServiceDraft(from service: PortService) -> SavedService {
        let inferredCmd: String
        switch resolve(for: service) {
        case .restartable(let cmd, _, _):
            inferredCmd = cmd
        case .notRestartable:
            inferredCmd = service.parentCommand ?? service.command
        }

        return SavedService(
            name: service.displayName,
            cwd: service.cwd ?? FileManager.default.homeDirectoryForCurrentUser.path,
            command: inferredCmd,
            expectedPort: service.primaryPort > 0 ? service.primaryPort : nil,
            environmentText: ""
        )
    }

    private func shouldPreferParentCommand(_ parentCommand: String) -> Bool {
        let execPath = classifier.extractExecutablePath(from: parentCommand)
        if classifier.isExcludedSystemOrAppExecutable(executablePath: execPath, command: parentCommand) {
            return false
        }

        let base = URL(fileURLWithPath: execPath).lastPathComponent.lowercased()
        if Self.preferredParentRunners.contains(base) {
            return true
        }

        // Python reloaders: `python3 -m uvicorn ... --reload`, `python -m flask ...`, gunicorn
        if base.hasPrefix("python") {
            let lower = parentCommand.lowercased()
            if lower.contains("uvicorn") || lower.contains("gunicorn") || lower.contains("flask") || lower.contains("--reload") {
                return true
            }
        }

        // Node runners: `node .../nodemon ...`, `node .../concurrently ...`, `node .../vite ...`
        if base == "node" {
            let lower = parentCommand.lowercased()
            if lower.contains("nodemon") || lower.contains("npm") || lower.contains("pnpm") ||
               lower.contains("yarn") || lower.contains("concurrently") || lower.contains("tsx") ||
               lower.contains("ts-node") || lower.contains("watcher") {
                return true
            }
        }

        return false
    }

    private func isEphemeralWorkerCommand(_ command: String) -> Bool {
        let lower = command.lowercased()
        if lower.contains("/go-build") {
            return true
        }
        if lower.contains("multiprocessing.spawn") && lower.contains("spawn_main") {
            return true
        }
        return false
    }
}
