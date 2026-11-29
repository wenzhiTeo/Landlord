import Darwin
import Foundation

/// Launch-time context of a running process (exact argv + environment), read strictly in memory
/// via `sysctl(KERN_PROCARGS2)`. Never persisted. Only works for processes owned by the current user.
public struct ProcessLaunchContext: Equatable, Sendable {
    public let executablePath: String
    /// `argv` with original argument boundaries (spaces, quotes and glob characters preserved).
    public let arguments: [String]
    /// `nil` when the kernel withholds the environment (e.g. Apple platform binaries such as `/bin/sleep`).
    public let environment: [String: String]?

    public init(executablePath: String, arguments: [String], environment: [String: String]?) {
        self.executablePath = executablePath
        self.arguments = arguments
        self.environment = environment
    }

    /// The text `ps -ww -o command=` shows for this process: argv joined by single spaces.
    public var psStyleCommand: String {
        arguments.joined(separator: " ")
    }

    /// `false` when argv no longer holds real argument boundaries. Runners such as `npm` / `pnpm` overwrite their
    /// argv area with a display title (`npm run dev` in argv[0], the remaining arguments zero-filled), so the
    /// title can only be replayed as shell text, not argument by argument.
    public var hasIntactArguments: Bool {
        guard let first = arguments.first, !first.contains(where: \.isWhitespace) else { return false }
        return !arguments.contains(where: \.isEmpty)
    }

    /// A `zsh -c` command line that re-runs `arguments` exactly (each argument single-quoted only when needed).
    public var shellCommand: String {
        arguments.map(ShellQuoting.quote).joined(separator: " ")
    }
}

public enum ShellQuoting {
    private static let safeCharacters = CharacterSet(
        charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_@%+=:,./-"
    )

    /// Quotes `argument` for zsh / POSIX shells. A leading `=` is quoted too (zsh expands `=cmd` to a path).
    public static func quote(_ argument: String) -> String {
        if !argument.isEmpty,
           !argument.hasPrefix("="),
           argument.unicodeScalars.allSatisfy({ safeCharacters.contains($0) }) {
            return argument
        }
        return "'" + argument.replacingOccurrences(of: "'", with: #"'\''"#) + "'"
    }
}

/// Parses the `KERN_PROCARGS2` buffer layout:
/// `[argc: Int32][exec_path\0][\0 padding][argv[0]\0 … argv[argc-1]\0][\0 …][env[0]\0 … env[n]\0][\0][apple strings…]`
public enum ProcArgs2Parser {
    public static func parse(_ bytes: [UInt8]) -> ProcessLaunchContext? {
        let headerSize = MemoryLayout<Int32>.size
        guard bytes.count > headerSize else { return nil }
        let argc = bytes.withUnsafeBytes { $0.loadUnaligned(as: Int32.self) }
        guard argc > 0 else { return nil }

        var index = headerSize
        let end = bytes.count

        func readCString() -> String? {
            guard index < end else { return nil }
            let start = index
            while index < end && bytes[index] != 0 { index += 1 }
            let value = String(decoding: bytes[start..<index], as: UTF8.self)
            if index < end { index += 1 } // consume NUL
            return value
        }

        func skipNULs() {
            while index < end && bytes[index] == 0 { index += 1 }
        }

        guard let executablePath = readCString() else { return nil }
        skipNULs()

        var arguments: [String] = []
        arguments.reserveCapacity(Int(argc))
        for _ in 0..<argc {
            guard let arg = readCString() else { return nil }
            arguments.append(arg)
        }

        // A title-rewritten argv area is zero-filled past the title; the environment starts after that padding.
        skipNULs()

        var environment: [String: String] = [:]
        while let entry = readCString(), !entry.isEmpty {
            guard let eq = entry.firstIndex(of: "="), eq != entry.startIndex else { continue }
            environment[String(entry[..<eq])] = String(entry[entry.index(after: eq)...])
        }

        return ProcessLaunchContext(
            executablePath: executablePath,
            arguments: arguments,
            environment: environment.isEmpty ? nil : environment
        )
    }
}

public protocol ProcessLaunchContextReading: Sendable {
    func launchContext(pid: Int32) -> ProcessLaunchContext?
    func workingDirectory(pid: Int32) -> String?
}

public struct LiveProcessLaunchContextReader: ProcessLaunchContextReading {
    public init() {}

    public func launchContext(pid: Int32) -> ProcessLaunchContext? {
        guard pid > 0 else { return nil }

        var mib: [Int32] = [CTL_KERN, KERN_ARGMAX]
        var argMax: Int32 = 0
        var size = MemoryLayout<Int32>.size
        guard sysctl(&mib, 2, &argMax, &size, nil, 0) == 0, argMax > 0 else { return nil }

        var buffer = [UInt8](repeating: 0, count: Int(argMax))
        mib = [CTL_KERN, KERN_PROCARGS2, pid]
        size = buffer.count
        let rc = buffer.withUnsafeMutableBytes { raw in
            sysctl(&mib, 3, raw.baseAddress, &size, nil, 0)
        }
        guard rc == 0 else { return nil }
        return ProcArgs2Parser.parse(Array(buffer.prefix(size)))
    }

    public func workingDirectory(pid: Int32) -> String? {
        guard pid > 0 else { return nil }
        var info = proc_vnodepathinfo()
        let expected = Int32(MemoryLayout<proc_vnodepathinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, &info, expected) == expected else { return nil }
        let path = withUnsafeBytes(of: &info.pvi_cdir.vip_path) { raw in
            String(decoding: raw.prefix { $0 != 0 }, as: UTF8.self)
        }
        return path.isEmpty ? nil : path
    }
}
