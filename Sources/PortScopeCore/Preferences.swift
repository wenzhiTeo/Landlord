import Foundation

public enum TerminalApp: String, CaseIterable, Identifiable, Sendable {
    case terminal
    case iterm
    case warp
    case ghostty

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .terminal: return "Terminal"
        case .iterm: return "iTerm"
        case .warp: return "Warp"
        case .ghostty: return "Ghostty"
        }
    }

    public var candidateAppPaths: [String] {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        switch self {
        case .terminal:
            return [
                "/System/Applications/Utilities/Terminal.app",
                "/Applications/Utilities/Terminal.app"
            ]
        case .iterm:
            return [
                "/Applications/iTerm.app",
                "\(home)/Applications/iTerm.app"
            ]
        case .warp:
            return [
                "/Applications/Warp.app",
                "\(home)/Applications/Warp.app"
            ]
        case .ghostty:
            return [
                "/Applications/Ghostty.app",
                "\(home)/Applications/Ghostty.app"
            ]
        }
    }

    /// Resolves the installed `.app` URL on this Mac, if present.
    public func installedAppURL(fileManager: FileManager = .default) -> URL? {
        for path in candidateAppPaths {
            if fileManager.fileExists(atPath: path) {
                return URL(fileURLWithPath: path, isDirectory: true)
            }
        }
        return nil
    }

    public func isInstalled(fileManager: FileManager = .default) -> Bool {
        installedAppURL(fileManager: fileManager) != nil
    }
}

public enum AppLanguage: String, CaseIterable, Identifiable, Sendable {
    case english = "en"
    case chinese = "zh"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .english: return "English"
        case .chinese: return "中文"
        }
    }
}

public enum AppThemePreference: String, CaseIterable, Identifiable, Sendable {
    case light
    case system
    case dark

    public var id: String { rawValue }

    public func displayName(language: AppLanguage) -> String {
        switch (self, language) {
        case (.light, .english): return "Light (Default)"
        case (.system, .english): return "System"
        case (.dark, .english): return "Dark"
        case (.light, .chinese): return "浅色（默认）"
        case (.system, .chinese): return "跟随系统"
        case (.dark, .chinese): return "深色"
        }
    }
}

public final class PortScopePreferences {
    public enum Keys {
        public static let devOnly = "portscope.devOnly"
        public static let terminalApp = "portscope.terminalApp"
        public static let theme = "portscope.theme"
        public static let language = "portscope.language"
        public static let savedServices = "portscope.savedServices"
    }

    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    public var devOnly: Bool {
        get {
            if defaults.object(forKey: Keys.devOnly) == nil {
                return true
            }
            return defaults.bool(forKey: Keys.devOnly)
        }
        set {
            defaults.set(newValue, forKey: Keys.devOnly)
        }
    }

    public var terminalApp: TerminalApp {
        get {
            guard let raw = defaults.string(forKey: Keys.terminalApp),
                  let parsed = TerminalApp(rawValue: raw) else {
                return .terminal
            }
            return parsed
        }
        set {
            defaults.set(newValue.rawValue, forKey: Keys.terminalApp)
        }
    }

    public var theme: AppThemePreference {
        get {
            guard let raw = defaults.string(forKey: Keys.theme),
                  let parsed = AppThemePreference(rawValue: raw) else {
                return .light
            }
            return parsed
        }
        set {
            defaults.set(newValue.rawValue, forKey: Keys.theme)
        }
    }

    /// Default language is English; user can toggle between English and Chinese anytime.
    public var language: AppLanguage {
        get {
            guard let raw = defaults.string(forKey: Keys.language),
                  let parsed = AppLanguage(rawValue: raw) else {
                return .english
            }
            return parsed
        }
        set {
            defaults.set(newValue.rawValue, forKey: Keys.language)
        }
    }
}
