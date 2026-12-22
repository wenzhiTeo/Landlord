import XCTest
@testable import LandlordCore

final class LaunchOutputUTF8Tests: XCTestCase {
    func testCompletePrefixHoldsBackOnlyUnfinishedSequences() {
        let zhong: [UInt8] = [0xE4, 0xB8, 0xAD] // 中
        let emoji: [UInt8] = [0xF0, 0x9F, 0x9A, 0x80] // 🚀

        XCTAssertEqual(ServiceLauncher.completeUTF8PrefixLength(Data("abc".utf8)), 3)
        XCTAssertEqual(ServiceLauncher.completeUTF8PrefixLength(Data(zhong)), 3)
        XCTAssertEqual(ServiceLauncher.completeUTF8PrefixLength(Data([0x61] + zhong.prefix(1))), 1)
        XCTAssertEqual(ServiceLauncher.completeUTF8PrefixLength(Data([0x61] + zhong.prefix(2))), 1)
        XCTAssertEqual(ServiceLauncher.completeUTF8PrefixLength(Data(emoji.prefix(3))), 0)
        XCTAssertEqual(ServiceLauncher.completeUTF8PrefixLength(Data(zhong + emoji)), 7)
        // Invalid bytes are never held back forever.
        XCTAssertEqual(ServiceLauncher.completeUTF8PrefixLength(Data([0x61, 0xFF])), 2)
        XCTAssertEqual(ServiceLauncher.completeUTF8PrefixLength(Data([0x80, 0x80, 0x80])), 3)
        XCTAssertEqual(ServiceLauncher.completeUTF8PrefixLength(Data()), 0)
    }

    func testPythonOutputShowsUpWhileTheServiceIsStillRunning() async throws {
        let launcher = ServiceLauncher()
        let key = "python-unbuffered-\(UUID().uuidString)"
        let handle = try launcher.launch(
            command: "exec /usr/bin/python3 -c 'import time; print(\"ready\"); time.sleep(30)'",
            cwd: NSTemporaryDirectory(),
            outputKey: key
        )
        defer { kill(handle.pid, SIGTERM) }

        for _ in 0..<50 where launcher.recentOutput(forKey: key)?.lines.contains("ready") != true {
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        let output = try XCTUnwrap(launcher.recentOutput(forKey: key))
        XCTAssertTrue(output.lines.contains("ready"))
        XCTAssertNil(output.exitCode)
    }

    func testFolderAccessOnlyFailsOnPrivacyDenial() async throws {
        try await ServiceLauncher.requestFolderAccess(cwd: NSTemporaryDirectory())
        // A missing folder is left to `launch`, which reports it as such
        try await ServiceLauncher.requestFolderAccess(cwd: "/nonexistent-\(UUID().uuidString)")
    }

    func testCharacterSplitAcrossWritesIsCapturedIntact() async throws {
        let launcher = ServiceLauncher()
        let key = "utf8-split-\(UUID().uuidString)"
        // 中 = E4 B8 AD, 文 = E6 96 87; the first write stops inside 中.
        _ = try launcher.launch(
            command: #"printf '\xe4\xb8'; sleep 0.3; printf '\xad\xe6\x96\x87\n'"#,
            cwd: NSTemporaryDirectory(),
            outputKey: key
        )

        var output: LaunchOutputSnapshot?
        for _ in 0..<50 {
            try await Task.sleep(nanoseconds: 100_000_000)
            output = launcher.recentOutput(forKey: key)
            if output?.exitCode != nil { break }
        }

        let final = try XCTUnwrap(output)
        XCTAssertEqual(final.exitCode, 0)
        XCTAssertEqual(final.lines, ["中文"])
    }
}
