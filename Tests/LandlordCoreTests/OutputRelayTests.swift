import Darwin
import XCTest
@testable import LandlordCore

final class OutputRelayTests: XCTestCase {
    /// Quitting Landlord closes the reading end of its capture pipe. The service must be able to keep writing.
    func testServiceCanKeepWritingAfterLandlordIsGone() throws {
        let service = try ServiceLauncher.makePipe()
        let capture = try ServiceLauncher.makePipe()
        let relay = ServiceLauncher.spawnRelay(input: service.read, output: capture.write)
        XCTAssertEqual(relay.errorCode, 0)
        close(service.read)
        close(capture.write)
        // Report a broken pipe as EPIPE instead of killing the test process
        _ = fcntl(service.write, F_SETNOSIGPIPE, 1)

        XCTAssertEqual(write(service.write, "hello\n", 6), 6)
        var buffer = [UInt8](repeating: 0, count: 64)
        XCTAssertEqual(read(capture.read, &buffer, buffer.count), 6)
        XCTAssertEqual(String(decoding: buffer.prefix(6), as: UTF8.self), "hello\n")

        close(capture.read)

        // Far more than a pipe holds (64 KB): only succeeds if the relay is still draining
        let chunk = [UInt8](repeating: 0x78, count: 4096)
        for _ in 0..<256 {
            XCTAssertEqual(write(service.write, chunk, chunk.count), chunk.count)
        }

        // The relay goes away with the service
        close(service.write)
        ServiceLauncher.reap(relay.pid)
        XCTAssertEqual(kill(relay.pid, 0), -1)
    }
}
