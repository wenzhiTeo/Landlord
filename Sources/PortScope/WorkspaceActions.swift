import AppKit
import Foundation
import PortScopeCore

/// Local system actions using AppKit APIs directly (no shell string interpolation, no AppleScript, no network requests).
@MainActor
enum WorkspaceActions {
    /// Delegates `http://localhost:<port>` to the user's default web browser.
    @discardableResult
    static func openInBrowser(port: Int) -> Bool {
        guard (1...65535).contains(port),
              let url = URL(string: "http://localhost:\(port)") else {
            return false
        }
        return NSWorkspace.shared.open(url)
    }

    /// Reveals the service's working directory in Finder (handles spaces and Unicode paths natively).
    @discardableResult
    static func openInFinder(cwd: String) -> Bool {
        guard !cwd.isEmpty, FileManager.default.fileExists(atPath: cwd) else {
            return false
        }
        let url = URL(fileURLWithPath: cwd, isDirectory: true)
        NSWorkspace.shared.activateFileViewerSelecting([url])
        return true
    }

    /// Opens the service's working directory in the chosen terminal app without AppleScript/Automation prompts.
    static func openInTerminal(
        cwd: String,
        preferred: TerminalApp,
        completion: (@MainActor (Result<TerminalApp, WorkspaceActionError>) -> Void)? = nil
    ) {
        guard !cwd.isEmpty, FileManager.default.fileExists(atPath: cwd) else {
            completion?(.failure(.directoryNotFound(cwd)))
            return
        }

        let resolvedApp: TerminalApp
        let appURL: URL
        if let preferredURL = preferred.installedAppURL() {
            resolvedApp = preferred
            appURL = preferredURL
        } else if let fallbackURL = TerminalApp.terminal.installedAppURL() {
            resolvedApp = .terminal
            appURL = fallbackURL
        } else {
            completion?(.failure(.terminalNotFound))
            return
        }

        let cwdURL = URL(fileURLWithPath: cwd, isDirectory: true)
        let config = NSWorkspace.OpenConfiguration()
        config.activates = true

        NSWorkspace.shared.open([cwdURL], withApplicationAt: appURL, configuration: config) { _, error in
            Task { @MainActor in
                if let error {
                    completion?(.failure(.launchFailed(error.localizedDescription)))
                } else {
                    completion?(.success(resolvedApp))
                }
            }
        }
    }

    static func copyToClipboard(_ text: String) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
    }

    /// Native macOS directory chooser for configuring Saved Services.
    static func chooseDirectory(initialPath: String?) -> String? {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = true
        if let initialPath, !initialPath.isEmpty, FileManager.default.fileExists(atPath: initialPath) {
            panel.directoryURL = URL(fileURLWithPath: initialPath, isDirectory: true)
        }
        NSApplication.shared.activate(ignoringOtherApps: true)
        return panel.runModal() == .OK ? panel.url?.path : nil
    }
}

enum WorkspaceActionError: LocalizedError {
    case directoryNotFound(String)
    case terminalNotFound
    case launchFailed(String)

    func localizedMessage(language: AppLanguage) -> String {
        switch (self, language) {
        case (.directoryNotFound(let path), .english): return "Directory not found: \(path)"
        case (.directoryNotFound(let path), .chinese): return "目录不存在: \(path)"
        case (.terminalNotFound, .english): return "No supported terminal app found"
        case (.terminalNotFound, .chinese): return "未找到可用的终端应用"
        case (.launchFailed(let msg), .english): return "Failed to open terminal: \(msg)"
        case (.launchFailed(let msg), .chinese): return "打开终端失败: \(msg)"
        }
    }

    var errorDescription: String? {
        localizedMessage(language: .english)
    }
}
