import XCTest
@testable import LandlordCore

final class PreferencesAndPathTests: XCTestCase {
    func testPreferencesDefaultsAndPersistenceInUserDefaults() {
        let suiteName = "com.landlord.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let prefs = LandlordPreferences(defaults: defaults)
        // Defaults: devOnly = true, terminal = .terminal, theme = .light, language = .english
        XCTAssertTrue(prefs.devOnly)
        XCTAssertEqual(prefs.terminalApp, .terminal)
        XCTAssertEqual(prefs.theme, .light)
        XCTAssertEqual(prefs.language, .english)

        prefs.devOnly = false
        prefs.terminalApp = .iterm
        prefs.theme = .dark
        prefs.language = .chinese

        let reloaded = LandlordPreferences(defaults: defaults)
        XCTAssertFalse(reloaded.devOnly)
        XCTAssertEqual(reloaded.terminalApp, .iterm)
        XCTAssertEqual(reloaded.theme, .dark)
        XCTAssertEqual(reloaded.language, .chinese)
    }

    func testTerminalAppDetectsSystemTerminal() {
        XCTAssertTrue(TerminalApp.terminal.isInstalled())
        let url = TerminalApp.terminal.installedAppURL()
        XCTAssertNotNil(url)
        XCTAssertTrue(url?.path.hasSuffix("Terminal.app") == true)
    }

    func testChineseAndSpaceDirectoryURLHandling() throws {
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("landlord_path_test_\(UUID().uuidString.prefix(6))", isDirectory: true)
        let dir = base.appendingPathComponent("中文 目录 with spaces", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }

        let cwdURL = URL(fileURLWithPath: dir.path, isDirectory: true)
        XCTAssertTrue(FileManager.default.fileExists(atPath: cwdURL.path))
        XCTAssertEqual(cwdURL.lastPathComponent, "中文 目录 with spaces")
        XCTAssertNotNil(URL(string: "http://localhost:3000"))
    }
}
