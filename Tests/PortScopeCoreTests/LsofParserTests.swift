import XCTest
@testable import PortScopeCore

final class LsofParserTests: XCTestCase {
    func testParseAndDeduplicateIPv4IPv6AndMultiPort() throws {
        let sample = """
        p738
        crapportd
        f12
        tIPv4
        n*:56652
        f14
        tIPv6
        n*:56652
        p752
        cControlCenter
        f9
        tIPv4
        n*:7000
        f10
        tIPv6
        n*:7000
        f11
        tIPv4
        n*:5000
        f12
        tIPv6
        n*:5000
        p33133
        c聊天助手
        f245
        tIPv4
        n127.0.0.1:9884
        p79263
        cGoogle\\x20Drive
        f31
        tIPv6
        n[::1]:7679
        p51730
        cnode
        f15
        tIPv4
        n127.0.0.1:5173
        f16
        tIPv6
        n[::1]:5173
        f17
        tIPv4
        n127.0.0.1:24678
        """

        let sockets = LsofParser.parseListeningSockets(sample)
        XCTAssertEqual(sockets.count, 11)

        let grouped = LsofParser.groupByProcess(sockets)
        XCTAssertEqual(grouped.count, 5)

        // rapportd: IPv4 + IPv6 deduplicated into 1 endpoint
        let rapportd = try XCTUnwrap(grouped[738])
        XCTAssertEqual(rapportd.processName, "rapportd")
        XCTAssertEqual(rapportd.endpoints.count, 1)
        XCTAssertEqual(rapportd.endpoints[0].port, 56652)
        XCTAssertEqual(rapportd.endpoints[0].ipVersions, [.ipv4, .ipv6])
        XCTAssertTrue(rapportd.endpoints[0].isLANVisible)

        // ControlCenter: 2 deduplicated ports sorted ascending (5000, 7000)
        let cc = try XCTUnwrap(grouped[752])
        XCTAssertEqual(cc.endpoints.map(\.port), [5000, 7000])

        // Non-ASCII (CJK) process name preserved
        XCTAssertEqual(grouped[33133]?.processName, "聊天助手")
        XCTAssertEqual(grouped[33133]?.endpoints[0].isLANVisible, false)

        // Hex escaped space unescaped + IPv6 loopback not LAN visible
        let drive = try XCTUnwrap(grouped[79263])
        XCTAssertEqual(drive.processName, "Google Drive")
        XCTAssertEqual(drive.endpoints[0].port, 7679)
        XCTAssertEqual(drive.endpoints[0].primaryAddress, "[::1]")
        XCTAssertFalse(drive.endpoints[0].isLANVisible)

        // Multi-port Vite process: 5173 (IPv4+IPv6 deduped) + 24678
        let vite = try XCTUnwrap(grouped[51730])
        XCTAssertEqual(vite.endpoints.map(\.port), [5173, 24678])
        XCTAssertEqual(vite.endpoints[0].ipVersions, [.ipv4, .ipv6])
        XCTAssertEqual(vite.endpoints[0].addresses, ["127.0.0.1", "[::1]"])
        XCTAssertFalse(vite.endpoints[0].isLANVisible)
    }

    func testParseWorkingDirectoriesWithSpacesAndChinese() {
        let sample = """
        p4525
        fcwd
        n/Users/dev/Documents/my tools/demo-proxy
        p9999
        fcwd
        n/Users/dev/项目 目录/测试服务
        p10000
        ftxt
        n/usr/bin/should-ignore-non-cwd
        fcwd
        n/tmp/real\\x20dir
        """

        let cwds = LsofParser.parseWorkingDirectories(sample)
        XCTAssertEqual(cwds[4525], "/Users/dev/Documents/my tools/demo-proxy")
        XCTAssertEqual(cwds[9999], "/Users/dev/项目 目录/测试服务")
        XCTAssertEqual(cwds[10000], "/tmp/real dir")
    }

    func testLANVisibilityClassification() {
        XCTAssertTrue(ListeningEndpoint.isAddressLANVisible("*"))
        XCTAssertTrue(ListeningEndpoint.isAddressLANVisible("0.0.0.0"))
        XCTAssertTrue(ListeningEndpoint.isAddressLANVisible("[::]"))
        XCTAssertTrue(ListeningEndpoint.isAddressLANVisible("::"))
        XCTAssertTrue(ListeningEndpoint.isAddressLANVisible("192.168.1.50"))
        XCTAssertTrue(ListeningEndpoint.isAddressLANVisible("10.0.0.5"))

        XCTAssertFalse(ListeningEndpoint.isAddressLANVisible("127.0.0.1"))
        XCTAssertFalse(ListeningEndpoint.isAddressLANVisible("127.0.0.2"))
        XCTAssertFalse(ListeningEndpoint.isAddressLANVisible("[::1]"))
        XCTAssertFalse(ListeningEndpoint.isAddressLANVisible("::1"))
        XCTAssertFalse(ListeningEndpoint.isAddressLANVisible("localhost"))
    }
}
