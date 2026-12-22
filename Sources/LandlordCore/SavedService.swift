import Foundation

public struct SavedService: Identifiable, Codable, Hashable, Sendable {
    public let id: UUID
    public var name: String
    public var cwd: String
    public var command: String
    public var expectedPort: Int?
    public var environmentText: String
    public var createdAt: Date

    public init(
        id: UUID = UUID(),
        name: String,
        cwd: String,
        command: String,
        expectedPort: Int? = nil,
        environmentText: String = "",
        createdAt: Date = Date()
    ) {
        self.id = id
        self.name = name
        self.cwd = cwd
        self.command = command
        self.expectedPort = expectedPort
        self.environmentText = environmentText
        self.createdAt = createdAt
    }

    /// Parses multiline `KEY=VALUE` environment variable entries (ignoring blank lines and `#` comments).
    public func parsedEnvironment() -> [String: String] {
        var result: [String: String] = [:]
        for rawLine in environmentText.split(whereSeparator: \.isNewline) {
            let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty, !trimmed.hasPrefix("#") else { continue }
            guard let eqIdx = trimmed.firstIndex(of: "=") else { continue }
            let key = String(trimmed[..<eqIdx]).trimmingCharacters(in: .whitespaces)
            guard !key.isEmpty else { continue }
            var value = String(trimmed[trimmed.index(after: eqIdx)...]).trimmingCharacters(in: .whitespaces)
            // Strip matching surrounding single or double quotes
            if value.count >= 2,
               (value.hasPrefix("\"") && value.hasSuffix("\"")) ||
               (value.hasPrefix("'") && value.hasSuffix("'")) {
                value = String(value.dropFirst().dropLast())
            }
            result[key] = value
        }
        return result
    }

    /// Finds the live running `PortService` corresponding to this saved configuration, if currently active.
    ///
    /// A listener on `expectedPort` only counts as this service when it is owned by the current user and runs
    /// inside this service's working directory tree. Anything else on that port is a conflict
    /// (see `portConflict(in:)`), never a match, so Stop / Restart can't signal an unrelated process.
    public func matchingRunningService(in services: [PortService]) -> PortService? {
        let normalizedSelfCwd = Self.normalizePath(cwd)
        let normalizedSelfCmd = command.trimmingCharacters(in: .whitespacesAndNewlines)

        // 1. expectedPort match within this service's CWD tree (exact CWD first, then subdirectories,
        //    e.g. `pnpm dev` at a monorepo root whose `vite` child runs in `apps/web`)
        if let expectedPort {
            let portMatches = services.filter { svc in
                svc.isOwnedByCurrentUser &&
                svc.ports.contains(expectedPort) &&
                Self.isPath(Self.normalizePath(svc.cwd), inside: normalizedSelfCwd)
            }
            if let sameCwd = portMatches.first(where: { Self.normalizePath($0.cwd) == normalizedSelfCwd }) {
                return sameCwd
            }
            if let nested = portMatches.first {
                return nested
            }
        }

        // 2. Match by normalized CWD + command/parentCommand overlap (for services without fixed expectedPort)
        let cwdMatches = services.filter { svc in
            svc.isOwnedByCurrentUser && Self.normalizePath(svc.cwd) == normalizedSelfCwd
        }
        if let exactCmd = cwdMatches.first(where: { svc in
            svc.command.trimmingCharacters(in: .whitespacesAndNewlines) == normalizedSelfCmd ||
            svc.parentCommand?.trimmingCharacters(in: .whitespacesAndNewlines) == normalizedSelfCmd
        }) {
            return exactCmd
        }

        // 3. Relaxed token match within same CWD (e.g., saved `npm run dev` vs running `node .../vite` with parent `npm run dev`)
        if !normalizedSelfCmd.isEmpty {
            if let containsCmd = cwdMatches.first(where: { svc in
                if let parent = svc.parentCommand, parent.contains(normalizedSelfCmd) {
                    return true
                }
                return svc.command.contains(normalizedSelfCmd)
            }) {
                return containsCmd
            }
        }

        return nil
    }

    /// The process currently holding `expectedPort` when it is NOT this saved service
    /// (another project, another user, or a container daemon). Starting this service would hit `EADDRINUSE`.
    public func portConflict(in services: [PortService]) -> PortService? {
        runningStatus(in: services).conflict
    }

    /// `matchingRunningService(in:)` and `portConflict(in:)` in one pass over `services`.
    public func runningStatus(in services: [PortService]) -> (match: PortService?, conflict: PortService?) {
        let match = matchingRunningService(in: services)
        guard let expectedPort else { return (match, nil) }
        let conflict = services.first { $0.ports.contains(expectedPort) && $0.pid != match?.pid }
        return (match, conflict)
    }

    public func matches(query: String) -> Bool {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return true }
        let lowered = trimmed.lowercased()
        let portQuery = lowered.hasPrefix(":") ? String(lowered.dropFirst()) : lowered

        if name.lowercased().contains(lowered) { return true }
        if cwd.lowercased().contains(lowered) { return true }
        if command.lowercased().contains(lowered) { return true }
        if let expectedPort, String(expectedPort).contains(portQuery) { return true }
        return false
    }

    public static func normalizePath(_ path: String?) -> String {
        guard let path, !path.isEmpty else { return "" }
        let standardized = URL(fileURLWithPath: path).standardizedFileURL.path
        if standardized.hasPrefix("/private/tmp") {
            return String(standardized.dropFirst("/private".count))
        }
        if standardized.hasPrefix("/private/var") {
            return String(standardized.dropFirst("/private".count))
        }
        return standardized
    }

    /// `true` when normalized `path` equals `root` or is a descendant of it (component-wise, so `/a/bc` is not inside `/a/b`).
    static func isPath(_ path: String, inside root: String) -> Bool {
        guard !path.isEmpty, !root.isEmpty else { return false }
        if path == root { return true }
        let prefix = root.hasSuffix("/") ? root : root + "/"
        return path.hasPrefix(prefix)
    }
}

extension Array where Element == SavedService {
    /// Moves the service with `id` into the gap at `offset` (`0` = before the first item, `count` = after the last),
    /// counted in the current order. Returns `nil` when that leaves the order unchanged or `id` is unknown.
    public func moving(id: UUID, toOffset offset: Int) -> [SavedService]? {
        guard let from = firstIndex(where: { $0.id == id }),
              (0...count).contains(offset),
              offset != from, offset != from + 1 else { return nil }
        var result = self
        let item = result.remove(at: from)
        result.insert(item, at: offset > from ? offset - 1 : offset)
        return result
    }
}

/// Persists SavedService entries exclusively inside UserDefaults (zero extra files written to disk).
public final class SavedServiceStore {
    private let defaults: UserDefaults
    private let key: String

    public init(
        defaults: UserDefaults = .standard,
        key: String = LandlordPreferences.Keys.savedServices
    ) {
        self.defaults = defaults
        self.key = key
    }

    public func loadAll() -> [SavedService] {
        guard let data = defaults.data(forKey: key) else { return [] }
        return (try? JSONDecoder().decode([SavedService].self, from: data)) ?? []
    }

    public func saveAll(_ services: [SavedService]) {
        if let data = try? JSONEncoder().encode(services) {
            defaults.set(data, forKey: key)
        }
    }
}
