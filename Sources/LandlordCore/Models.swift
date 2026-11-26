import Foundation

public enum IPVersion: String, Hashable, Sendable, Comparable {
    case ipv4 = "IPv4"
    case ipv6 = "IPv6"
    case unknown = "TCP"

    public static func < (lhs: IPVersion, rhs: IPVersion) -> Bool {
        lhs.sortRank < rhs.sortRank
    }

    private var sortRank: Int {
        switch self {
        case .ipv4: return 0
        case .ipv6: return 1
        case .unknown: return 2
        }
    }
}

public struct ListeningEndpoint: Hashable, Sendable, Identifiable {
    public let port: Int
    public let addresses: [String]
    public let ipVersions: Set<IPVersion>

    public var id: String { "\(port)" }

    public init(port: Int, addresses: [String], ipVersions: Set<IPVersion>) {
        self.port = port
        self.addresses = addresses
        self.ipVersions = ipVersions
    }

    /// Primary host address (e.g., "127.0.0.1", "*", "[::1]").
    public var primaryAddress: String {
        addresses.first ?? "*"
    }

    /// Whether any bound address exposes this port beyond localhost (LAN-accessible).
    public var isLANVisible: Bool {
        addresses.contains { Self.isAddressLANVisible($0) }
    }

    public static func isAddressLANVisible(_ rawHost: String) -> Bool {
        let host = rawHost
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .trimmingCharacters(in: CharacterSet(charactersIn: "[]"))

        if host.isEmpty || host == "*" || host == "0.0.0.0" || host == "::" {
            return true
        }
        if host == "127.0.0.1" || host == "::1" || host == "localhost" {
            return false
        }
        if host.hasPrefix("127.") {
            return false
        }
        return true
    }

    /// Human-readable bind address for the detail pane.
    public var displayAddress: String {
        let joinedHosts = addresses.joined(separator: ", ")
        let versionNote: String
        let sortedVersions = ipVersions.sorted()
        if sortedVersions.count > 1 {
            versionNote = " (\(sortedVersions.map(\.rawValue).joined(separator: " + ")))"
        } else if let only = sortedVersions.first, only != .unknown {
            versionNote = " (\(only.rawValue))"
        } else {
            versionNote = ""
        }
        return "\(joinedHosts):\(port)\(versionNote)"
    }
}

public enum ServiceCategory: String, Hashable, Sendable, CaseIterable, Comparable {
    case devService
    case container
    case systemAndApp

    public var title: String {
        title(language: .english)
    }

    public func title(language: AppLanguage) -> String {
        switch (self, language) {
        case (.devService, .english): return "Dev Services"
        case (.container, .english): return "Containers"
        case (.systemAndApp, .english): return "System & Apps"
        case (.devService, .chinese): return "开发服务"
        case (.container, .chinese): return "容器"
        case (.systemAndApp, .chinese): return "系统与应用"
        }
    }

    private var sortOrder: Int {
        switch self {
        case .devService: return 0
        case .container: return 1
        case .systemAndApp: return 2
        }
    }

    public static func < (lhs: ServiceCategory, rhs: ServiceCategory) -> Bool {
        lhs.sortOrder < rhs.sortOrder
    }
}

public struct PortService: Identifiable, Hashable, Sendable {
    public let pid: Int32
    public let ppid: Int32
    public let pgid: Int32
    public let uid: UInt32
    public let processName: String
    public let displayName: String
    public let projectName: String?
    public let projectRoot: String?
    public let command: String
    public let parentCommand: String?
    public let parentProcessName: String?
    public let cwd: String?
    public let elapsedRaw: String
    public let uptimeSeconds: TimeInterval?
    public let formattedUptime: String
    public let endpoints: [ListeningEndpoint]
    public let category: ServiceCategory
    public let isOwnedByCurrentUser: Bool

    public var id: Int32 { pid }

    public var ports: [Int] {
        endpoints.map(\.port)
    }

    public var primaryPort: Int {
        endpoints.first?.port ?? 0
    }

    public var isLANVisible: Bool {
        endpoints.contains(where: \.isLANVisible)
    }

    public var canStop: Bool {
        isOwnedByCurrentUser
    }

    public var cannotStopReason: String? {
        cannotStopReason(language: .english)
    }

    public func cannotStopReason(language: AppLanguage) -> String? {
        guard !isOwnedByCurrentUser else { return nil }
        switch language {
        case .english:
            if uid == 0 { return "Root/system process — cannot stop" }
            return "Owned by another user (UID \(uid)) — cannot stop"
        case .chinese:
            if uid == 0 { return "root 系统进程，无法停止" }
            return "其他用户进程 (UID \(uid))，无法停止"
        }
    }

    public init(
        pid: Int32,
        ppid: Int32,
        pgid: Int32,
        uid: UInt32,
        processName: String,
        displayName: String,
        projectName: String?,
        projectRoot: String?,
        command: String,
        parentCommand: String?,
        parentProcessName: String?,
        cwd: String?,
        elapsedRaw: String,
        uptimeSeconds: TimeInterval?,
        formattedUptime: String,
        endpoints: [ListeningEndpoint],
        category: ServiceCategory,
        isOwnedByCurrentUser: Bool
    ) {
        self.pid = pid
        self.ppid = ppid
        self.pgid = pgid
        self.uid = uid
        self.processName = processName
        self.displayName = displayName
        self.projectName = projectName
        self.projectRoot = projectRoot
        self.command = command
        self.parentCommand = parentCommand
        self.parentProcessName = parentProcessName
        self.cwd = cwd
        self.elapsedRaw = elapsedRaw
        self.uptimeSeconds = uptimeSeconds
        self.formattedUptime = formattedUptime
        self.endpoints = endpoints.sorted { $0.port < $1.port }
        self.category = category
        self.isOwnedByCurrentUser = isOwnedByCurrentUser
    }

    /// Matches search query against port, process name, display/project name, command, parent command, CWD, and PID.
    public func matches(query: String) -> Bool {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return true }

        let lowered = trimmed.lowercased()
        let portQuery = lowered.hasPrefix(":") ? String(lowered.dropFirst()) : lowered

        if ports.contains(where: { String($0).contains(portQuery) }) {
            return true
        }
        if String(pid).contains(lowered) {
            return true
        }
        if processName.lowercased().contains(lowered) {
            return true
        }
        if displayName.lowercased().contains(lowered) {
            return true
        }
        if let projectName, projectName.lowercased().contains(lowered) {
            return true
        }
        if command.lowercased().contains(lowered) {
            return true
        }
        if let parentCommand, parentCommand.lowercased().contains(lowered) {
            return true
        }
        if let cwd, cwd.lowercased().contains(lowered) {
            return true
        }
        if endpoints.contains(where: { $0.displayAddress.lowercased().contains(lowered) }) {
            return true
        }
        return false
    }
}

public struct ScanSnapshot: Sendable, Equatable {
    public let services: [PortService]
    public let scannedAt: Date
    public let durationMs: Int
    public let currentUID: UInt32

    public init(
        services: [PortService],
        scannedAt: Date = Date(),
        durationMs: Int = 0,
        currentUID: UInt32
    ) {
        self.services = services
        self.scannedAt = scannedAt
        self.durationMs = durationMs
        self.currentUID = currentUID
    }

    public var devServices: [PortService] {
        services.filter { $0.category == .devService }
    }

    public var containerServices: [PortService] {
        services.filter { $0.category == .container }
    }

    public var systemAndAppServices: [PortService] {
        services.filter { $0.category == .systemAndApp }
    }

    public var devServiceCount: Int {
        devServices.count
    }

    public var nonDevServiceCount: Int {
        services.count - devServiceCount
    }
}

public enum StopPhase: Equatable, Sendable {
    case idle
    case stopping
    case timedOutAwaitingForceKill
    case confirmingForceKill
    case forceKilling
    case failed(String)

    public var isRedAlert: Bool {
        switch self {
        case .timedOutAwaitingForceKill, .confirmingForceKill, .forceKilling, .failed:
            return true
        case .idle, .stopping:
            return false
        }
    }

    public var isBusy: Bool {
        switch self {
        case .stopping, .forceKilling:
            return true
        default:
            return false
        }
    }
}
