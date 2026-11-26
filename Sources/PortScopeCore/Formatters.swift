import Foundation

public enum ElapsedTimeParser {
    /// Parses `ps -o etime=` output:
    /// - `MM:SS`
    /// - `HH:MM:SS`
    /// - `DD-HH:MM:SS`
    public static func parseSeconds(_ raw: String) -> TimeInterval? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        var days = 0
        var timePart = trimmed

        if let dashIndex = trimmed.firstIndex(of: "-") {
            let dayStr = String(trimmed[..<dashIndex])
            guard let parsedDays = Int(dayStr), parsedDays >= 0 else { return nil }
            days = parsedDays
            timePart = String(trimmed[trimmed.index(after: dashIndex)...])
        }

        let components = timePart.split(separator: ":").compactMap { Int($0) }
        switch components.count {
        case 2:
            let minutes = components[0]
            let seconds = components[1]
            return TimeInterval(days * 86_400 + minutes * 60 + seconds)
        case 3:
            let hours = components[0]
            let minutes = components[1]
            let seconds = components[2]
            return TimeInterval(days * 86_400 + hours * 3_600 + minutes * 60 + seconds)
        default:
            return nil
        }
    }

    /// Formats elapsed seconds into compact human-readable form (e.g., "42s", "15m", "2h 18m", "3d 7h").
    public static func format(seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds.rounded(.down)))
        if total < 60 {
            return "\(total)s"
        }
        let minutes = (total / 60) % 60
        let hours = (total / 3_600) % 24
        let days = total / 86_400

        if days > 0 {
            return hours > 0 ? "\(days)d \(hours)h" : "\(days)d"
        }
        if hours > 0 {
            return minutes > 0 ? "\(hours)h \(minutes)m" : "\(hours)h"
        }
        return "\(minutes)m"
    }

    public static func parseAndFormat(_ raw: String) -> (seconds: TimeInterval?, formatted: String) {
        guard let seconds = parseSeconds(raw) else {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            return (nil, trimmed.isEmpty ? "-" : trimmed)
        }
        return (seconds, format(seconds: seconds))
    }
}

public enum JavaDisplayNameExtractor {
    /// Extracts `-jar xxx.jar` filename or main class simple name from a `java` command line.
    public static func extract(from command: String) -> String? {
        let tokens = CommandLineTokenizer.split(command)
        guard tokens.count >= 2 else { return nil }

        // 1. Check explicit `-jar <path>`
        var i = 1
        while i < tokens.count {
            let token = tokens[i]
            if token == "-jar", i + 1 < tokens.count {
                let jarPath = tokens[i + 1]
                let jarName = URL(fileURLWithPath: jarPath).lastPathComponent
                if !jarName.isEmpty {
                    return jarName
                }
            }
            if token == "-m" || token == "--module", i + 1 < tokens.count {
                let moduleSpec = tokens[i + 1]
                if let slashIdx = moduleSpec.lastIndex(of: "/") {
                    let mainClass = String(moduleSpec[moduleSpec.index(after: slashIdx)...])
                    return simplifyClassName(mainClass)
                }
                return moduleSpec
            }
            i += 1
        }

        // 2. Find main class token (first non-option argument after skipping option values)
        let optionsTakingValue: Set<String> = [
            "-cp", "-classpath", "--class-path",
            "-p", "--module-path",
            "--upgrade-module-path", "--add-modules", "--add-opens",
            "--add-exports", "--add-reads", "--patch-module",
            "-splash", "--limit-modules", "--source"
        ]

        i = 1
        while i < tokens.count {
            let token = tokens[i]
            if token == "--" {
                if i + 1 < tokens.count {
                    return simplifyClassName(tokens[i + 1])
                }
                break
            }
            if optionsTakingValue.contains(token) {
                i += 2
                continue
            }
            if token.hasPrefix("-") || token.hasPrefix("@") {
                i += 1
                continue
            }
            // Found positional main class or `.java` source file
            if token.hasSuffix(".jar") {
                return URL(fileURLWithPath: token).lastPathComponent
            }
            if token.hasSuffix(".java") {
                return URL(fileURLWithPath: token).lastPathComponent
            }
            let simplified = simplifyClassName(token)
            if !simplified.isEmpty {
                return simplified
            }
            break
        }

        return nil
    }

    private static func simplifyClassName(_ raw: String) -> String {
        // For Spring Boot fat jars launched via JarLauncher/PropertiesLauncher, return as-is or last component
        if let dotIdx = raw.lastIndex(of: ".") {
            let simple = String(raw[raw.index(after: dotIdx)...])
            return simple.isEmpty ? raw : simple
        }
        return raw
    }
}

public enum CommandLineTokenizer {
    /// Splits a command string into whitespace-delimited tokens while respecting basic single/double quotes.
    public static func split(_ command: String) -> [String] {
        var tokens: [String] = []
        var current = ""
        var inSingle = false
        var inDouble = false
        var escaped = false

        for ch in command {
            if escaped {
                current.append(ch)
                escaped = false
                continue
            }
            if ch == "\\" && !inSingle {
                escaped = true
                continue
            }
            if ch == "'" && !inDouble {
                inSingle.toggle()
                continue
            }
            if ch == "\"" && !inSingle {
                inDouble.toggle()
                continue
            }
            if ch.isWhitespace && !inSingle && !inDouble {
                if !current.isEmpty {
                    tokens.append(current)
                    current = ""
                }
            } else {
                current.append(ch)
            }
        }
        if !current.isEmpty {
            tokens.append(current)
        }
        return tokens
    }
}
