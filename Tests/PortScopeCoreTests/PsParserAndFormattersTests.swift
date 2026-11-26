import XCTest
@testable import PortScopeCore

final class PsParserAndFormattersTests: XCTestCase {
    func testPsParserPreservesLongUntruncatedCommand() throws {
        let longFlag = String(repeating: "--very-long-argument=value12345 ", count: 10)
        let fullCmd = "/Users/dev/.nvm/versions/node/v20.19.5/bin/node /Users/dev/project/server.js \(longFlag)--port 3000"
        XCTAssertGreaterThan(fullCmd.count, 250)

        let psOutput = """
          738     1   738   504 16-03:14:33 /usr/libexec/rapportd
         4525 89064  4525   504 01-04:32:33 \(fullCmd)
        21068 21972 21068   504    00:45 /Users/dev/.pyenv/versions/3.14.3/bin/python app.py   
        """

        let parsed = PsParser.parse(psOutput)
        XCTAssertEqual(parsed.count, 3)

        let rec = try XCTUnwrap(parsed[4525])
        XCTAssertEqual(rec.pid, 4525)
        XCTAssertEqual(rec.ppid, 89064)
        XCTAssertEqual(rec.pgid, 4525)
        XCTAssertEqual(rec.uid, 504)
        XCTAssertEqual(rec.elapsedRaw, "01-04:32:33")
        XCTAssertEqual(rec.command, fullCmd)
        XCTAssertEqual(parsed[21068]?.command, "/Users/dev/.pyenv/versions/3.14.3/bin/python app.py")
    }

    func testElapsedTimeParsingAndFormatting() {
        XCTAssertEqual(ElapsedTimeParser.parseSeconds("00:42"), 42)
        XCTAssertEqual(ElapsedTimeParser.parseAndFormat("00:42").formatted, "42s")

        XCTAssertEqual(ElapsedTimeParser.parseSeconds("15:08"), 15 * 60 + 8)
        XCTAssertEqual(ElapsedTimeParser.parseAndFormat("15:08").formatted, "15m")

        XCTAssertEqual(ElapsedTimeParser.parseSeconds("04:32:10"), 4 * 3600 + 32 * 60 + 10)
        XCTAssertEqual(ElapsedTimeParser.parseAndFormat("04:32:10").formatted, "4h 32m")

        let expectedSixteenDays: TimeInterval = 1_394_073
        XCTAssertEqual(ElapsedTimeParser.parseSeconds("16-03:14:33"), expectedSixteenDays)
        XCTAssertEqual(ElapsedTimeParser.parseAndFormat("16-03:14:33").formatted, "16d 3h")

        XCTAssertEqual(ElapsedTimeParser.parseAndFormat("02-00:05:00").formatted, "2d")
    }

    func testJavaDisplayNameExtraction() {
        let jarCmd = "/Library/Java/JavaVirtualMachines/temurin-21.jdk/Contents/Home/bin/java -Xms256m -Xmx1g -jar /Users/dev/demo/target/order-api-1.0.0.jar --server.port=8080"
        XCTAssertEqual(JavaDisplayNameExtractor.extract(from: jarCmd), "order-api-1.0.0.jar")

        let mainClassCmd = "java -Dspring.profiles.active=local -cp target/classes:libs/a.jar com.example.billing.BillingApplication --port=8081"
        XCTAssertEqual(JavaDisplayNameExtractor.extract(from: mainClassCmd), "BillingApplication")

        let moduleCmd = "/usr/bin/java --module-path mods -m com.acme.app/com.acme.app.ServerMain"
        XCTAssertEqual(JavaDisplayNameExtractor.extract(from: moduleCmd), "ServerMain")
    }
}
