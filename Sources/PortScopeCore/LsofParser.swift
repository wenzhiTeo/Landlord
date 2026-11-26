import Foundation

public struct RawListeningSocket: Hashable, Sendable {
    public let pid: Int32
    public let processName: String
    public let host: String
    public let port: Int
    public let ipVersion: IPVersion

    public init(pid: Int32, processName: String, host: String, port: Int, ipVersion: IPVersion) {
        self.pid = pid
        self.processName = processName
        self.host = host
        self.port = port
        self.ipVersion = ipVersion
    }
}

public struct GroupedListeningProcess: Equatable, Sendable {
    public let pid: Int32
    public let processName: String
    public let endpoints: [ListeningEndpoint]

    public init(pid: Int32, processName: String, endpoints: [ListeningEndpoint]) {
        self.pid = pid
        self.processName = processName
        self.endpoints = endpoints
    }
}

public enum LsofParser {
    /// Parses `lsof -nP -iTCP -sTCP:LISTEN -F pcnt` (or `-F pcn`).
    public static func parseListeningSockets(_ output: String) -> [RawListeningSocket] {
        var sockets: [RawListeningSocket] = []
        var currentPID: Int32?
        var currentProcessName: String = ""
        var currentIPVersion: IPVersion = .unknown

        for rawLine in output.split(whereSeparator: \.isNewline) {
            guard let tag = rawLine.first else { continue }
            let value = String(rawLine.dropFirst())

            switch tag {
            case "p":
                currentPID = Int32(value)
                currentProcessName = ""
                currentIPVersion = .unknown
            case "c":
                currentProcessName = unescapeLsofField(value)
            case "f":
                currentIPVersion = .unknown
            case "t":
                if value == "IPv4" {
                    currentIPVersion = .ipv4
                } else if value == "IPv6" {
                    currentIPVersion = .ipv6
                } else {
                    currentIPVersion = .unknown
                }
            case "n":
                guard let pid = currentPID else { continue }
                guard let parsed = parseEndpointAddress(value) else { continue }
                let inferredVersion: IPVersion
                if currentIPVersion != .unknown {
                    inferredVersion = currentIPVersion
                } else if parsed.host.hasPrefix("[") || parsed.host.contains(":") {
                    inferredVersion = .ipv6
                } else if parsed.host.contains(".") {
                    inferredVersion = .ipv4
                } else {
                    inferredVersion = .unknown
                }
                sockets.append(RawListeningSocket(
                    pid: pid,
                    processName: currentProcessName,
                    host: parsed.host,
                    port: parsed.port,
                    ipVersion: inferredVersion
                ))
            default:
                continue
            }
        }

        return sockets
    }

    /// Deduplicates IPv4/IPv6 sockets by `(pid, port)` and groups multiple ports under one process.
    public static func groupByProcess(_ sockets: [RawListeningSocket]) -> [Int32: GroupedListeningProcess] {
        struct PortBucket {
            var addresses: [String] = []
            var ipVersions: Set<IPVersion> = []
        }
        struct ProcessBucket {
            var processName: String
            var ports: [Int: PortBucket] = [:]
        }

        var byPID: [Int32: ProcessBucket] = [:]

        for socket in sockets {
            var procBucket = byPID[socket.pid] ?? ProcessBucket(processName: socket.processName)
            if procBucket.processName.isEmpty && !socket.processName.isEmpty {
                procBucket.processName = socket.processName
            }
            var portBucket = procBucket.ports[socket.port] ?? PortBucket()
            if !portBucket.addresses.contains(socket.host) {
                portBucket.addresses.append(socket.host)
            }
            if socket.ipVersion != .unknown {
                portBucket.ipVersions.insert(socket.ipVersion)
            }
            procBucket.ports[socket.port] = portBucket
            byPID[socket.pid] = procBucket
        }

        var result: [Int32: GroupedListeningProcess] = [:]
        for (pid, bucket) in byPID {
            let endpoints = bucket.ports.map { port, portBucket in
                ListeningEndpoint(
                    port: port,
                    addresses: portBucket.addresses,
                    ipVersions: portBucket.ipVersions
                )
            }.sorted { $0.port < $1.port }

            if !endpoints.isEmpty {
                result[pid] = GroupedListeningProcess(
                    pid: pid,
                    processName: bucket.processName,
                    endpoints: endpoints
                )
            }
        }
        return result
    }

    /// Parses `lsof -a -d cwd -p <pids> -F pn`.
    public static func parseWorkingDirectories(_ output: String) -> [Int32: String] {
        var cwds: [Int32: String] = [:]
        var currentPID: Int32?
        var isCwdFD = false

        for rawLine in output.split(whereSeparator: \.isNewline) {
            guard let tag = rawLine.first else { continue }
            let value = String(rawLine.dropFirst())

            switch tag {
            case "p":
                currentPID = Int32(value)
                isCwdFD = false
            case "f":
                isCwdFD = (value == "cwd")
            case "n":
                guard let pid = currentPID, isCwdFD else { continue }
                let path = unescapeLsofField(value)
                if path.hasPrefix("/") {
                    cwds[pid] = path
                }
            default:
                continue
            }
        }

        return cwds
    }

    /// Parses lsof `n` network name like `127.0.0.1:8000`, `*:3000`, `[::1]:7679`, `[fe80::1%en0]:8080`.
    public static func parseEndpointAddress(_ raw: String) -> (host: String, port: Int)? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.contains("->") else { return nil }
        guard let lastColon = trimmed.lastIndex(of: ":") else { return nil }

        let portPart = String(trimmed[trimmed.index(after: lastColon)...])
        guard let port = Int(portPart), (1...65535).contains(port) else { return nil }

        let hostPart = String(trimmed[..<lastColon])
        return (host: hostPart.isEmpty ? "*" : hostPart, port: port)
    }

    /// Decodes `\xNN` escape sequences emitted by `lsof` (e.g., `\x20` for space in `c` fields) while preserving UTF-8.
    public static func unescapeLsofField(_ raw: String) -> String {
        guard raw.contains("\\") else { return raw }

        var bytes: [UInt8] = []
        let utf8 = Array(raw.utf8)
        var i = 0

        while i < utf8.count {
            if utf8[i] == 0x5C, i + 3 < utf8.count, utf8[i + 1] == 0x78 { // \xNN
                if let hi = hexValue(utf8[i + 2]), let lo = hexValue(utf8[i + 3]) {
                    bytes.append((hi << 4) | lo)
                    i += 4
                    continue
                }
            }
            bytes.append(utf8[i])
            i += 1
        }

        return String(bytes: bytes, encoding: .utf8) ?? raw
    }

    private static func hexValue(_ ascii: UInt8) -> UInt8? {
        switch ascii {
        case 0x30...0x39: return ascii - 0x30
        case 0x41...0x46: return ascii - 0x41 + 10
        case 0x61...0x66: return ascii - 0x61 + 10
        default: return nil
        }
    }
}
