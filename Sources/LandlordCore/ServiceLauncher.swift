import Foundation
import Darwin

public struct LaunchedServiceHandle: Sendable {
    public let pid: Int32
    public let command: String
    public let cwd: String
    public let startedAt: Date

    public init(pid: Int32, command: String, cwd: String, startedAt: Date = Date()) {
        self.pid = pid
        self.command = command
        self.cwd = cwd
        self.startedAt = startedAt
    }
}

public enum ServiceLaunchError: Error, LocalizedError, Sendable {
    case invalidDirectory(String)
    case folderAccessDenied(String)
    case emptyCommand
    case spawnFailed(Int32)

    public func localizedMessage(language: AppLanguage) -> String {
        switch (self, language) {
        case (.invalidDirectory(let path), .english): return "Working directory does not exist: \(path)"
        case (.invalidDirectory(let path), .chinese): return "工作目录不存在: \(path)"
        case (.folderAccessDenied(let path), .english):
            return "macOS denied access to \(path). Allow Landlord in System Settings > Privacy & Security > Files and Folders"
        case (.folderAccessDenied(let path), .chinese):
            return "macOS 拒绝访问 \(path)，请在 系统设置 > 隐私与安全性 > 文件与文件夹 中允许 Landlord"
        case (.emptyCommand, .english): return "Launch command cannot be empty"
        case (.emptyCommand, .chinese): return "启动命令不能为空"
        case (.spawnFailed(let code), .english): return "Failed to launch process (errno \(code))"
        case (.spawnFailed(let code), .chinese): return "启动进程失败 (errno \(code))"
        }
    }

    public var errorDescription: String? {
        localizedMessage(language: .english)
    }
}

public struct LaunchOutputSnapshot: Equatable, Sendable {
    public let lines: [String]
    public let exitCode: Int32?
    public let updatedAt: Date

    public init(lines: [String], exitCode: Int32?, updatedAt: Date = Date()) {
        self.lines = lines
        self.exitCode = exitCode
        self.updatedAt = updatedAt
    }

    public var text: String {
        lines.joined(separator: "\n")
    }
}

/// Launches user-initiated local dev services detached in their own process group via `/bin/zsh -ilc`,
/// capturing bounded recent output strictly in memory (zero log files written to disk).
public final class ServiceLauncher: @unchecked Sendable {
    private static let maxLinesPerService = 80
    private static let maxBytesPerService = 16_384

    private let lock = NSLock()
    private var outputByKey: [String: LaunchOutputSnapshot] = [:]
    private var activeHandles: [Int32: FileHandle] = [:]

    public init() {}

    public func recentOutput(forKey key: String) -> LaunchOutputSnapshot? {
        lock.withLock { outputByKey[key] }
    }

    public func clearOutput(forKey key: String) {
        _ = lock.withLock { outputByKey.removeValue(forKey: key) }
    }

    /// Reads `cwd` once, so that macOS asks for access to a protected folder (Documents, Desktop, Downloads…) now,
    /// and waits for the answer. Otherwise the service itself hangs on its first file read, silent and not
    /// listening, until the prompt is answered. macOS asks again after every update of an ad-hoc signed app.
    public static func requestFolderAccess(cwd: String) async throws {
        let errorCode = await Task.detached { () -> Int32 in
            guard let dir = opendir(cwd) else { return errno }
            closedir(dir)
            return 0
        }.value
        // EPERM is a privacy denial; anything else (e.g. a missing folder) is reported by `launch`
        if errorCode == EPERM {
            throw ServiceLaunchError.folderAccessDenied(cwd)
        }
    }

    /// Spawns `command` in `cwd` via `/bin/zsh -c`, detached in its own process group (`pgid == pid`)
    /// with clean default signal dispositions (`SIGTERM` works properly).
    ///
    /// - Parameter baseEnvironment: the exact environment to start from, used when replaying a running process.
    ///   When `nil`, Landlord's own environment plus an inferred developer `PATH` (`nvm`, `pyenv`, `go`, `homebrew`) is used.
    public func launch(
        command: String,
        cwd: String,
        baseEnvironment: [String: String]? = nil,
        environmentOverrides: [String: String] = [:],
        outputKey: String,
        onOutputUpdated: (@Sendable (LaunchOutputSnapshot) -> Void)? = nil
    ) throws -> LaunchedServiceHandle {
        let trimmedCmd = command.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedCmd.isEmpty else {
            throw ServiceLaunchError.emptyCommand
        }

        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: cwd, isDirectory: &isDir), isDir.boolValue else {
            throw ServiceLaunchError.invalidDirectory(cwd)
        }

        // Recent stdout/stderr is captured strictly in memory (no disk log files), through a relay:
        // service -> servicePipe -> relay -> capturePipe -> Landlord. See `spawnRelay`.
        let servicePipe = try Self.makePipe()
        let capturePipe: (read: Int32, write: Int32)
        do {
            capturePipe = try Self.makePipe()
        } catch {
            Darwin.close(servicePipe.read)
            Darwin.close(servicePipe.write)
            throw error
        }

        // User-initiated command execution under user's own UID via non-interactive `/bin/zsh -c`
        // with enriched developer PATH (avoids TTY SIGTTOU/SIGTTIN stalls & macOS path_helper reordering).
        let shellPath = "/bin/zsh"
        let argv = [shellPath, "-c", trimmedCmd]

        var envDict = baseEnvironment ?? ProcessInfo.processInfo.environment
        let home = envDict["HOME"] ?? FileManager.default.homeDirectoryForCurrentUser.path
        envDict["HOME"] = home
        // A replayed environment already carries the PATH the service originally ran with; keep it verbatim.
        if baseEnvironment == nil || (envDict["PATH"] ?? "").isEmpty {
            envDict["PATH"] = Self.buildDeveloperPATH(home: home, cwd: cwd, existingPATH: envDict["PATH"])
        }
        // Python holds back `print` output when it writes to a pipe, so "Recent Output" would stay empty
        if baseEnvironment == nil, envDict["PYTHONUNBUFFERED"] == nil {
            envDict["PYTHONUNBUFFERED"] = "1"
        }
        for (k, v) in environmentOverrides {
            envDict[k] = v
        }

        let relay = Self.spawnRelay(input: servicePipe.read, output: capturePipe.write)
        let service = relay.errorCode == 0
            ? Self.spawn(argv, environment: envDict, cwd: cwd, stdin: nil, stdout: servicePipe.write, stderr: servicePipe.write)
            : relay

        // Only the children keep these ends, so EOF arrives when the service and its descendants exit
        Darwin.close(servicePipe.read)
        Darwin.close(servicePipe.write)
        Darwin.close(capturePipe.write)

        guard service.errorCode == 0 else {
            Darwin.close(capturePipe.read)
            if relay.errorCode == 0 {
                Self.reap(relay.pid) // its input just closed, so it is already exiting
            }
            throw ServiceLaunchError.spawnFailed(service.errorCode)
        }
        let childPID = service.pid

        // Reset in-memory buffer for this key
        let initial = LaunchOutputSnapshot(lines: [], exitCode: nil)
        lock.withLock {
            outputByKey[outputKey] = initial
        }
        onOutputUpdated?(initial)

        // Drain pipe asynchronously into bounded in-memory ring buffer & reap child cleanly upon exit
        let readHandle = FileHandle(fileDescriptor: capturePipe.read, closeOnDealloc: true)
        lock.withLock {
            activeHandles[childPID] = readHandle
        }

        DispatchQueue.global(qos: .utility).async { [weak self] in
            self?.drainOutputAndReap(
                pid: childPID,
                relayPID: relay.pid,
                readHandle: readHandle,
                outputKey: outputKey,
                onOutputUpdated: onOutputUpdated
            )
        }

        return LaunchedServiceHandle(pid: childPID, command: trimmedCmd, cwd: cwd)
    }

    // MARK: - Process Spawning

    /// Copies `input` to `output` until `input` closes, and keeps reading when `output` breaks.
    ///
    /// Services outlive Landlord. If they wrote straight into Landlord's pipe, quitting or updating the app would
    /// make their next log line fail with `EPIPE` (Node exits, Python raises). The relay outlives Landlord too,
    /// in its own process group so that stopping the service never signals it, and exits with the service.
    static func spawnRelay(input: Int32, output: Int32) -> (pid: pid_t, errorCode: Int32) {
        // An ignored SIGPIPE survives `exec`; `tee` then carries on after a failed write.
        spawn(
            ["/bin/sh", "-c", "trap '' PIPE; exec /usr/bin/tee"],
            environment: [:],
            cwd: "/",
            stdin: input,
            stdout: output,
            stderr: nil
        )
    }

    /// Both ends are close-on-exec: a child only gets the ends it is explicitly given as stdin / stdout / stderr.
    static func makePipe() throws -> (read: Int32, write: Int32) {
        var fds: [Int32] = [0, 0]
        guard Darwin.pipe(&fds) == 0 else {
            throw ServiceLaunchError.spawnFailed(errno)
        }
        for fd in fds {
            _ = fcntl(fd, F_SETFD, FD_CLOEXEC)
        }
        return (fds[0], fds[1])
    }

    /// Spawns `argv` in its own process group (`pgid == pid`) with default signal dispositions.
    /// A `nil` descriptor means `/dev/null`.
    private static func spawn(
        _ argv: [String],
        environment: [String: String],
        cwd: String,
        stdin: Int32?,
        stdout: Int32?,
        stderr: Int32?
    ) -> (pid: pid_t, errorCode: Int32) {
        var fileActions: posix_spawn_file_actions_t?
        posix_spawn_file_actions_init(&fileActions)
        defer { posix_spawn_file_actions_destroy(&fileActions) }
        for (source, target) in [(stdin, STDIN_FILENO), (stdout, STDOUT_FILENO), (stderr, STDERR_FILENO)] {
            if let source {
                posix_spawn_file_actions_adddup2(&fileActions, source, target)
            } else {
                posix_spawn_file_actions_addopen(&fileActions, target, "/dev/null", O_RDWR, 0)
            }
        }
        posix_spawn_file_actions_addchdir_np(&fileActions, cwd)

        var attr: posix_spawnattr_t?
        posix_spawnattr_init(&attr)
        defer { posix_spawnattr_destroy(&attr) }
        var sigDefault = sigset_t()
        sigfillset(&sigDefault)
        var sigEmpty = sigset_t()
        sigemptyset(&sigEmpty)
        posix_spawnattr_setsigdefault(&attr, &sigDefault)
        posix_spawnattr_setsigmask(&attr, &sigEmpty)
        posix_spawnattr_setflags(&attr, Int16(POSIX_SPAWN_SETPGROUP | POSIX_SPAWN_SETSIGDEF | POSIX_SPAWN_SETSIGMASK))
        posix_spawnattr_setpgroup(&attr, 0)

        let cArgs: [UnsafeMutablePointer<CChar>?] = argv.map { strdup($0) } + [nil]
        defer { for ptr in cArgs { free(ptr) } }
        let cEnv: [UnsafeMutablePointer<CChar>?] = environment.map { strdup("\($0.key)=\($0.value)") } + [nil]
        defer { for ptr in cEnv { free(ptr) } }

        var pid: pid_t = 0
        let errorCode = posix_spawn(&pid, argv[0], &fileActions, &attr, cArgs, cEnv)
        return (pid, errorCode)
    }

    /// Waits for a child so no zombie lingers, and returns its raw wait status.
    @discardableResult
    static func reap(_ pid: pid_t) -> Int32 {
        var status: Int32 = 0
        _ = Darwin.waitpid(pid, &status, 0)
        return status
    }

    private func drainOutputAndReap(
        pid: Int32,
        relayPID: Int32,
        readHandle: FileHandle,
        outputKey: String,
        onOutputUpdated: (@Sendable (LaunchOutputSnapshot) -> Void)?
    ) {
        var partial = ""
        var lines: [String] = []
        var totalBytes = 0

        func appendChunk(_ text: String) {
            let combined = partial + text
            let parts = combined.components(separatedBy: .newlines)
            if parts.count > 1 {
                for line in parts.dropLast() {
                    let clean = stripANSI(line)
                    lines.append(clean)
                    totalBytes += clean.utf8.count
                }
                partial = parts.last ?? ""
            } else {
                partial = combined
            }

            while lines.count > Self.maxLinesPerService || totalBytes > Self.maxBytesPerService {
                let removed = lines.removeFirst()
                totalBytes -= removed.utf8.count
            }

            let previewLines = partial.isEmpty ? lines : (lines + [stripANSI(partial)])
            let snap = LaunchOutputSnapshot(lines: previewLines, exitCode: nil)
            lock.withLock {
                outputByKey[outputKey] = snap
            }
            onOutputUpdated?(snap)
        }

        // A read can end in the middle of a multi-byte UTF-8 character (CJK text, emoji); carry those bytes
        // over to the next read instead of decoding them on their own into U+FFFD.
        var pendingBytes = Data()
        while true {
            let data = readHandle.availableData
            if data.isEmpty {
                break
            }
            pendingBytes.append(data)
            let completeCount = Self.completeUTF8PrefixLength(pendingBytes)
            guard completeCount > 0 else { continue }
            let complete = pendingBytes.prefix(completeCount)
            pendingBytes = Data(pendingBytes.dropFirst(completeCount))
            appendChunk(String(decoding: complete, as: UTF8.self))
        }
        if !pendingBytes.isEmpty {
            // Truncated at EOF: decode what is left (invalid bytes become U+FFFD).
            appendChunk(String(decoding: pendingBytes, as: UTF8.self))
        }

        let status = Self.reap(pid)
        Self.reap(relayPID)
        let exitCode: Int32
        if (status & 0x7f) == 0 {
            exitCode = (status >> 8) & 0xff
        } else {
            exitCode = -(status & 0x7f)
        }

        if !partial.isEmpty {
            lines.append(stripANSI(partial))
            partial = ""
        }

        let finalSnap = LaunchOutputSnapshot(lines: lines, exitCode: exitCode)
        lock.withLock {
            outputByKey[outputKey] = finalSnap
            activeHandles.removeValue(forKey: pid)
        }
        onOutputUpdated?(finalSnap)
    }

    /// Length of the longest prefix of `bytes` that does not end inside an unfinished UTF-8 sequence.
    /// Only a lead byte in the last 3 bytes whose sequence is still short is held back; anything else
    /// (including invalid bytes) is passed through for the decoder to handle.
    static func completeUTF8PrefixLength(_ bytes: Data) -> Int {
        let end = bytes.endIndex
        var index = end
        let lowerBound = max(bytes.startIndex, end - 3)
        while index > lowerBound {
            index -= 1
            let byte = bytes[index]
            if byte & 0xC0 == 0x80 { continue } // continuation byte: keep looking for its lead byte
            let needed: Int
            switch byte {
            case 0xC0...0xDF: needed = 2
            case 0xE0...0xEF: needed = 3
            case 0xF0...0xF7: needed = 4
            default: return bytes.count // ASCII or invalid lead: nothing to hold back
            }
            let available = end - index
            return available < needed ? index - bytes.startIndex : bytes.count
        }
        return bytes.count
    }

    private func stripANSI(_ input: String) -> String {
        guard input.contains("\u{001B}") else { return input }
        return input.replacingOccurrences(
            of: #"\u{001B}\[[0-9;?]*[ -/]*[@-~]"#,
            with: "",
            options: .regularExpression
        )
    }

    /// Constructs a reliable developer PATH even when Landlord.app is launched from Finder/Spotlight
    /// with macOS's minimal default GUI PATH (`/usr/bin:/bin:/usr/sbin:/sbin`).
    public static func buildDeveloperPATH(home: String, cwd: String, existingPATH: String?) -> String {
        let fm = FileManager.default
        var candidates: [String] = [
            // Project-local virtualenvs & node binaries
            "\(cwd)/.venv/bin",
            "\(cwd)/venv/bin",
            "\(cwd)/node_modules/.bin",
            // User version managers & shims
            "\(home)/.pyenv/shims",
            "\(home)/.pyenv/bin",
            "\(home)/.volta/bin",
            "\(home)/.fnm/current/bin",
            "\(home)/.asdf/shims",
            "\(home)/.local/share/mise/shims",
            "\(home)/.rbenv/shims",
            "\(home)/.bun/bin",
            "\(home)/.deno/bin",
            "\(home)/.cargo/bin",
            "\(home)/go/bin",
            "\(home)/.local/bin"
        ]

        // Resolve ~/.nvm/versions/node/<default-or-latest>/bin
        if let nvmBin = resolveNvmNodeBin(home: home, fileManager: fm) {
            candidates.insert(nvmBin, at: 3)
        }

        // Standard macOS developer tool paths
        candidates.append(contentsOf: [
            "/opt/homebrew/bin",
            "/opt/homebrew/sbin",
            "/usr/local/go/bin",
            "/usr/local/bin"
        ])

        if let existingPATH, !existingPATH.isEmpty {
            candidates.append(contentsOf: existingPATH.split(separator: ":").map(String.init))
        }

        candidates.append(contentsOf: ["/usr/bin", "/bin", "/usr/sbin", "/sbin"])

        var seen: Set<String> = []
        var result: [String] = []
        for dir in candidates where !dir.isEmpty {
            if seen.insert(dir).inserted {
                var isDir: ObjCBool = false
                if fm.fileExists(atPath: dir, isDirectory: &isDir), isDir.boolValue {
                    result.append(dir)
                }
            }
        }
        return result.joined(separator: ":")
    }

    private static func resolveNvmNodeBin(home: String, fileManager: FileManager) -> String? {
        let versionsDir = "\(home)/.nvm/versions/node"
        guard let entries = try? fileManager.contentsOfDirectory(atPath: versionsDir) else {
            return nil
        }
        let versionDirs = entries
            .filter { $0.hasPrefix("v") }
            .sorted { $0.localizedStandardCompare($1) == .orderedDescending }
        guard !versionDirs.isEmpty else { return nil }

        // Check ~/.nvm/alias/default (e.g. "20", "v20.19.5", "lts/*")
        if let rawAlias = try? String(contentsOfFile: "\(home)/.nvm/alias/default", encoding: .utf8) {
            let alias = rawAlias.trimmingCharacters(in: .whitespacesAndNewlines)
            if !alias.isEmpty {
                let normalizedPrefix = alias.hasPrefix("v") ? alias : "v\(alias)"
                if let matched = versionDirs.first(where: { $0 == normalizedPrefix || $0.hasPrefix("\(normalizedPrefix).") }) {
                    let bin = "\(versionsDir)/\(matched)/bin"
                    if fileManager.fileExists(atPath: bin) {
                        return bin
                    }
                }
            }
        }

        let fallback = "\(versionsDir)/\(versionDirs[0])/bin"
        return fileManager.fileExists(atPath: fallback) ? fallback : nil
    }
}
