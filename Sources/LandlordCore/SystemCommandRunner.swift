import Foundation

/// Strictly whitelisted external binaries invoked via absolute path only (no PATH lookup, no shell).
public enum AllowedSystemCommand: String, Sendable {
    case lsof = "/usr/sbin/lsof"
    case ps = "/bin/ps"

    public var executablePath: String { rawValue }
}

public struct SystemCommandResult: Sendable, Equatable {
    public let stdout: String
    public let stderr: String
    public let exitCode: Int32

    public init(stdout: String, stderr: String, exitCode: Int32) {
        self.stdout = stdout
        self.stderr = stderr
        self.exitCode = exitCode
    }
}

public protocol SystemCommandRunning: Sendable {
    func run(_ command: AllowedSystemCommand, arguments: [String]) async throws -> SystemCommandResult
}

public enum SystemCommandError: Error, LocalizedError, Sendable {
    case launchFailed(String)

    public var errorDescription: String? {
        switch self {
        case .launchFailed(let message):
            return "执行系统命令失败: \(message)"
        }
    }
}

public final class LiveSystemCommandRunner: SystemCommandRunning, @unchecked Sendable {
    public init() {}

    public func run(_ command: AllowedSystemCommand, arguments: [String]) async throws -> SystemCommandResult {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let process = Process()
                process.executableURL = URL(fileURLWithPath: command.executablePath)
                process.arguments = arguments
                process.standardInput = FileHandle.nullDevice

                let stdoutPipe = Pipe()
                let stderrPipe = Pipe()
                process.standardOutput = stdoutPipe
                process.standardError = stderrPipe

                do {
                    try process.run()
                } catch {
                    continuation.resume(throwing: SystemCommandError.launchFailed(error.localizedDescription))
                    return
                }

                // Drain stdout and stderr concurrently to avoid pipe buffer deadlocks on large ps/lsof output.
                var stdoutData = Data()
                var stderrData = Data()
                let readGroup = DispatchGroup()

                readGroup.enter()
                DispatchQueue.global(qos: .userInitiated).async {
                    stdoutData = stdoutPipe.fileHandleForReading.readDataToEndOfFile()
                    readGroup.leave()
                }

                readGroup.enter()
                DispatchQueue.global(qos: .userInitiated).async {
                    stderrData = stderrPipe.fileHandleForReading.readDataToEndOfFile()
                    readGroup.leave()
                }

                readGroup.wait()
                process.waitUntilExit()

                let stdout = String(data: stdoutData, encoding: .utf8)
                    ?? String(decoding: stdoutData, as: UTF8.self)
                let stderr = String(data: stderrData, encoding: .utf8)
                    ?? String(decoding: stderrData, as: UTF8.self)

                continuation.resume(returning: SystemCommandResult(
                    stdout: stdout,
                    stderr: stderr,
                    exitCode: process.terminationStatus
                ))
            }
        }
    }
}
