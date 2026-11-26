import Foundation

public struct ServiceClassifier: Sendable {
    /// Whitelisted developer runtime executable names / prefixes.
    private static let exactDevRuntimes: Set<String> = [
        "node",
        "bun",
        "deno",
        "uvicorn",
        "gunicorn",
        "java",
        "ruby",
        "php",
        "dotnet",
        "air",
        "next-server"
    ]

    private static let prefixDevRuntimes: [String] = [
        "python"
    ]

    /// Container daemon process / command markers (Docker Desktop, OrbStack, Colima/Lima, Podman).
    private static let containerProcessMarkers: [String] = [
        "com.docker.backend",
        "com.docker.vpnkit",
        "com.docker.hyperkit",
        "com.docker.virtualization",
        "docker-proxy",
        "vpnkit-bridge",
        "orbstack helper",
        "orbstack-helper",
        "orbstack",
        "lima-guestagent",
        "gvproxy"
    ]

    private static let excludedSystemPathPrefixes: [String] = [
        "/System/",
        "/usr/libexec/",
        "/usr/sbin/",
        "/sbin/",
        "/Library/Apple/"
    ]

    public init() {}

    public func classify(
        uid: UInt32,
        currentUID: UInt32,
        processName: String,
        command: String,
        projectInfo: ProjectInfo?
    ) -> ServiceCategory {
        // 1. Dedicated container group (Docker Desktop / OrbStack)
        if isContainerProcess(processName: processName, command: command) {
            return .container
        }

        // 2. Condition 1 for Dev Services:
        //    - Owned by current user
        //    - Executable is NOT in /System, /usr/libexec, /usr/sbin, /Applications/*.app, or any *.app/Contents/
        guard uid == currentUID else {
            return .systemAndApp
        }

        let executablePath = extractExecutablePath(from: command)
        if isExcludedSystemOrAppExecutable(executablePath: executablePath, command: command) {
            return .systemAndApp
        }

        // 3. Condition 2 for Dev Services (any of):
        //    a) Process name or command executable/runner hits dev runtime whitelist
        //    b) Executable is inside a go-build temporary directory (`go run`)
        //    c) CWD is inside a detected project root (compiled Go/Rust/etc. binary fallback)
        if matchesDevRuntimeWhitelist(processName: processName, executablePath: executablePath, command: command) {
            return .devService
        }

        if isGoBuildExecutable(executablePath: executablePath, command: command) {
            return .devService
        }

        if projectInfo != nil {
            return .devService
        }

        return .systemAndApp
    }

    public func resolveDisplayName(
        processName: String,
        command: String,
        projectInfo: ProjectInfo?,
        cwd: String?,
        category: ServiceCategory = .devService
    ) -> String {
        if category == .container {
            let lowerProc = processName.lowercased()
            let lowerCmd = command.lowercased()
            if lowerProc.contains("docker") || lowerCmd.contains("docker.app") {
                return "Docker"
            }
            if lowerProc.contains("orbstack") || lowerCmd.contains("orbstack.app") {
                return "OrbStack"
            }
            return processName.isEmpty ? "Container" : processName
        }

        if category == .systemAndApp {
            return processName.isEmpty ? URL(fileURLWithPath: extractExecutablePath(from: command)).lastPathComponent : processName
        }

        let executablePath = extractExecutablePath(from: command)
        let execBase = URL(fileURLWithPath: executablePath).lastPathComponent.lowercased()

        // Java: extract `-jar xxx.jar` or main class name
        if processName.lowercased() == "java" || execBase == "java" {
            if let javaName = JavaDisplayNameExtractor.extract(from: command) {
                if let projectName = projectInfo?.name,
                   projectName.lowercased() != javaName.lowercased() {
                    return "\(projectName) · \(javaName)"
                }
                return javaName
            }
        }

        // `go run` temporary binary: path in /var/folders/.../go-build.../exe/main is meaningless
        if isGoBuildExecutable(executablePath: executablePath, command: command) {
            if let projectName = projectInfo?.name {
                return projectName
            }
            if let cwd, !cwd.isEmpty {
                let folder = URL(fileURLWithPath: cwd).lastPathComponent
                if !folder.isEmpty && folder != "/" {
                    return folder
                }
            }
            return "go run"
        }

        // Standard: prefer detected project name
        if let projectName = projectInfo?.name {
            return projectName
        }

        // Fallback for non-project dev scripts (e.g. `python3 -m http.server 8000` in a plain folder)
        if let scriptHint = extractScriptHint(from: command, processName: processName) {
            return scriptHint
        }

        if !processName.isEmpty {
            return processName
        }

        return execBase.isEmpty ? "unknown" : execBase
    }

    public func isContainerProcess(processName: String, command: String) -> Bool {
        let lowerProc = processName.lowercased()
        let lowerCmd = command.lowercased()

        for marker in Self.containerProcessMarkers {
            if lowerProc == marker || lowerProc.contains(marker) {
                return true
            }
        }

        if lowerCmd.hasPrefix("/applications/docker.app/") || lowerCmd.hasPrefix("/applications/orbstack.app/") {
            return true
        }
        if lowerCmd.contains("/com.docker.backend") || lowerCmd.contains("/orbstack helper") {
            return true
        }
        return false
    }

    public func isGoBuildExecutable(executablePath: String, command: String) -> Bool {
        let lowerExec = executablePath.lowercased()
        let lowerCmd = command.lowercased()
        return lowerExec.contains("/go-build") || lowerCmd.contains("/go-build")
    }

    public func isExcludedSystemOrAppExecutable(executablePath: String, command: String) -> Bool {
        for prefix in Self.excludedSystemPathPrefixes {
            if executablePath.hasPrefix(prefix) || command.hasPrefix(prefix) {
                return true
            }
        }

        // Matches `/Applications/Foo Bar.app/...`, `~/Applications/Foo.app/...`,
        // and helper bundles like `~/Library/Application Support/Claude/.../claude.app/Contents/MacOS/claude`.
        if executablePath.contains(".app/Contents/") {
            return true
        }
        if executablePath.hasPrefix("/Applications/") && executablePath.contains(".app") {
            return true
        }

        return false
    }

    /// Extracts the executable path from `ps` command output, preserving spaces inside macOS `.app/Contents/MacOS/...` paths.
    public func extractExecutablePath(from command: String) -> String {
        let trimmed = command.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }

        // Handle macOS app bundle executables whose paths contain spaces, e.g.:
        // `/Applications/Google Drive.app/Contents/MacOS/Google Drive --flag`
        if let appMarkerRange = trimmed.range(of: ".app/Contents/") {
            let afterContents = trimmed[appMarkerRange.upperBound...]
            if let flagRange = afterContents.range(of: " -") {
                return String(trimmed[..<flagRange.lowerBound])
            }
            // If no flag separator, take up to next path-like argument or end of string
            if let argPathRange = afterContents.range(of: " /") {
                return String(trimmed[..<argPathRange.lowerBound])
            }
            return trimmed
        }

        // Standard token extraction
        let tokens = CommandLineTokenizer.split(trimmed)
        return tokens.first ?? trimmed
    }

    public func matchesDevRuntimeWhitelist(processName: String, executablePath: String, command: String) -> Bool {
        if isRuntimeNameMatch(processName) {
            return true
        }

        let execBase = URL(fileURLWithPath: executablePath).lastPathComponent
        if isRuntimeNameMatch(execBase) {
            return true
        }

        // Handle `/usr/bin/env python3 ...` or `python3 -m uvicorn ...` or direct binary invocation
        let tokens = CommandLineTokenizer.split(command)
        guard !tokens.isEmpty else { return false }

        if execBase == "env", tokens.count >= 2 {
            // Skip env flags like `-S` or `KEY=VALUE` assignments
            for token in tokens.dropFirst() {
                if token.hasPrefix("-") || token.contains("=") { continue }
                let targetBase = URL(fileURLWithPath: token).lastPathComponent
                if isRuntimeNameMatch(targetBase) {
                    return true
                }
                break
            }
        }

        // Check standalone command basename for `uvicorn`, `gunicorn`, `air` when launched via wrapper script
        let runnerWhitelist: Set<String> = ["uvicorn", "gunicorn", "air"]
        for token in tokens.prefix(4) {
            if token.hasPrefix("-") { continue }
            let base = URL(fileURLWithPath: token).lastPathComponent.lowercased()
            if runnerWhitelist.contains(base) {
                return true
            }
        }

        return false
    }

    private func isRuntimeNameMatch(_ rawName: String) -> Bool {
        let name = rawName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !name.isEmpty else { return false }
        if Self.exactDevRuntimes.contains(name) {
            return true
        }
        for prefix in Self.prefixDevRuntimes {
            if name == prefix || name.hasPrefix(prefix) {
                // Ensure e.g. `python`, `python3`, `python3.14`, `pythonw` match, not unrelated words
                let suffix = name.dropFirst(prefix.count)
                if suffix.isEmpty || suffix.first == "w" || suffix.first?.isNumber == true || suffix.first == "." {
                    return true
                }
            }
        }
        return false
    }

    private func extractScriptHint(from command: String, processName: String) -> String? {
        let tokens = CommandLineTokenizer.split(command)
        guard tokens.count >= 2 else { return nil }

        // e.g. `python3 -m http.server 8000` -> `http.server`
        if let mIdx = tokens.firstIndex(of: "-m"), mIdx + 1 < tokens.count {
            return tokens[mIdx + 1]
        }

        // e.g. `node server.js` -> `server.js`
        for token in tokens.dropFirst() {
            if token.hasPrefix("-") { continue }
            let base = URL(fileURLWithPath: token).lastPathComponent
            if !base.isEmpty {
                return base
            }
        }
        return nil
    }
}
