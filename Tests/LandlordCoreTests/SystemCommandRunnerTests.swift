import XCTest
@testable import LandlordCore

final class SystemCommandRunnerTests: XCTestCase {
    func testHungCommandTimesOutInsteadOfBlockingForever() async {
        // `lsof -r 1` repeats forever until killed: stands in for lsof stuck on an unresponsive mount.
        let runner = LiveSystemCommandRunner(timeout: 0.5)
        let start = Date()
        do {
            _ = try await runner.run(.lsof, arguments: ["-r", "1", "-nP", "-iTCP:1"])
            XCTFail("expected a timeout")
        } catch SystemCommandError.timedOut {
            XCTAssertLessThan(Date().timeIntervalSince(start), 3)
        } catch {
            XCTFail("unexpected error: \(error)")
        }
    }

    func testFastCommandStillReturnsOutput() async throws {
        let runner = LiveSystemCommandRunner(timeout: 5)
        let result = try await runner.run(.ps, arguments: ["-o", "pid=", "-p", "\(getpid())"])
        XCTAssertEqual(result.stdout.trimmingCharacters(in: .whitespacesAndNewlines), "\(getpid())")
    }
}

final class LocalizedErrorMessageTests: XCTestCase {
    func testErrorsFollowTheUILanguage() {
        let timeout = SystemCommandError.timedOut(command: "/usr/sbin/lsof -nP", seconds: 10)
        XCTAssertEqual(timeout.localizedMessage(language: .english), "System command timed out (10s): /usr/sbin/lsof -nP")
        XCTAssertEqual(timeout.localizedMessage(language: .chinese), "系统命令超时 (10s): /usr/sbin/lsof -nP")
        XCTAssertEqual(timeout.errorDescription, timeout.localizedMessage(language: .english))

        let launch = ServiceLaunchError.invalidDirectory("/nope")
        XCTAssertEqual(launch.localizedMessage(language: .english), "Working directory does not exist: /nope")
        XCTAssertEqual(launch.localizedMessage(language: .chinese), "工作目录不存在: /nope")

        XCTAssertNil(TerminationOutcome.stopped.reason(language: .chinese))
    }
}
