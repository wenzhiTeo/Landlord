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
    case timedOut(command: String, seconds: Double)

    public func localizedMessage(language: AppLanguage) -> String {
        switch (self, language) {
        case (.launchFailed(let message), .english): return "Failed to run system command: \(message)"
        case (.launchFailed(let message), .chinese): return "执行系统命令失败: \(message)"
        case (.timedOut(let command, let seconds), .english): return "System command timed out (\(Int(seconds))s): \(command)"
        case (.timedOut(let command, let seconds), .chinese): return "系统命令超时 (\(Int(seconds))s): \(command)"
        }
    }

    public var errorDescription: String? {
        localizedMessage(language: .english)
    }
}

public final class LiveSystemCommandRunner: SystemCommandRunning, @unchecked Sendable {
    /// `lsof` can block indefinitely on an unresponsive mount; never let one call stall a scan forever.
    private let timeout: TimeInterval

    public init(timeout: TimeInterval = 10) {
        self.timeout = timeout
    }

    public func run(_ command: AllowedSystemCommand, arguments: [String]) async throws -> SystemCommandResult {
        let timeout = self.timeout
        return try await withCheckedThrowingContinuation { continuation in
            // Resumed exactly once: by the normal exit path or by the timeout, whichever comes first.
            let resumeLock = NSLock()
            var resumed = false
            func resumeOnce(_ result: Result<SystemCommandResult, Error>) {
                let shouldResume = resumeLock.withLock { () -> Bool in
                    if resumed { return false }
                    resumed = true
                    return true
                }
                if shouldResume { continuation.resume(with: result) }
            }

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
                    resumeOnce(.failure(SystemCommandError.launchFailed(error.localizedDescription)))
                    return
                }

                // Read-only tools: SIGKILL is safe. The caller is released right away even if the process
                // sits in an uninterruptible kernel wait and the reads below only finish later.
                let pid = process.processIdentifier
                DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + timeout) {
                    if process.isRunning { kill(pid, SIGKILL) }
                    resumeOnce(.failure(SystemCommandError.timedOut(
                        command: ([command.executablePath] + arguments).joined(separator: " "),
                        seconds: timeout
                    )))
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

                resumeOnce(.success(SystemCommandResult(
                    stdout: stdout,
                    stderr: stderr,
                    exitCode: process.terminationStatus
                )))
            }
        }
    }
}
