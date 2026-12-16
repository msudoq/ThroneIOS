import XCTest

final class SubscriptionTests: XCTestCase {
    private let address = "https://sub.example.com:8443/api/sub?key=a%2Fb%3D&format=auto"
    private let first = "vless://11111111-1111-1111-1111-111111111111@one.example.com:443?security=tls#One"
    private let second = "trojan://pass@two.example.com:443#Two"

    private func parse(_ body: String, status: Int = 200, headers: [String: String] = [:]) throws -> SubscriptionFetchResult {
        let response = try XCTUnwrap(HTTPURLResponse(
            url: try XCTUnwrap(URL(string: address)), statusCode: status,
            httpVersion: "HTTP/1.1", headerFields: headers
        ))
        return try SubscriptionFetcher.parseResponse(Data(body.utf8), response: response, xrayPreference: 1)
    }

    func testPastedURLAndDeepLinks() throws {
        let link = try XCTUnwrap(SubscriptionLink(" \n\(address)#My%20Plan\r\n", automatic: true))
        XCTAssertEqual(link.url.absoluteString, address)
        XCTAssertEqual(link.name, "My Plan")
        XCTAssertTrue(ProxyLinkParser.parse(text: address).isEmpty)
        for prefix in ["throne://add", "sing-box://import-remote-profile"] {
            let wrapper = prefix + "?url=https%3A%2F%2Fsub.example.com%3A8443%2Fapi%2Fsub%3Fkey%3Da%252Fb%253D%26format%3Dauto&name=My%20Plan"
            XCTAssertEqual(SubscriptionLink(wrapper, automatic: true), link)
        }
        XCTAssertNil(SubscriptionLink("https:///missing-host"))
        XCTAssertNil(SubscriptionLink("file:///tmp/config"))
        XCTAssertNil(SubscriptionLink(first))
        XCTAssertNil(SubscriptionLink("\(address)\n\(first)"))
    }

    func testDirectHTTPProxyAndMixedListsStayLocal() {
        for proxy in ["http://localhost:8080", "https://user:pass@proxy.example.com:443#Proxy"] {
            XCTAssertNil(SubscriptionLink(proxy, automatic: true))
            XCTAssertEqual(ProxyLinkParser.parse(text: proxy).first?.type, .http)
            XCTAssertEqual(ProxyLinkParser.parse(text: "\(proxy)\n\(first)").map(\.type), [.http, .vless])
        }
        XCTAssertNotNil(SubscriptionLink("https://example.com:8443"))
    }

    func testServerListAndHeaders() throws {
        let list = "\(first)\r\n\(second)"
        let title = "Подписка"
        let encoded = Data(list.utf8).base64EncodedString(options: .lineLength64Characters)
        let result = try parse("\u{FEFF}\(encoded)", headers: [
            "Profile-Title": "base64:" + Data(title.utf8).base64EncodedString(),
            "Subscription-Userinfo": "upload=5; download=9; total=100; expire=1900000000"
        ])
        XCTAssertEqual(result.profiles.map(\.name), ["One", "Two"])
        XCTAssertEqual(result.title, title)
        XCTAssertEqual(result.metadata.usedBytes, 14)
        XCTAssertEqual(result.metadata.remainingBytes, 86)
        XCTAssertEqual(try parse("base64:" + encoded).profiles.map(\.outboundJSON), result.profiles.map(\.outboundJSON))
        XCTAssertEqual(try parse("ss://\nss://?\n" + list).profiles.map(\.name), ["One", "Two"])
    }

    func testBadQuotaValuesCannotOverflow() {
        let meta = SubMetadata.parseHeader("total=NaN; expire=1e50; upload=9223372036854775807; download=1")
        XCTAssertEqual(meta.usedBytes, Int64.max)
        XCTAssertEqual(meta.total, 0)
        XCTAssertEqual(meta.expire, 0)
    }

    func testXrayConfigArrayUsesServerNamesAndTransport() throws {
        let body = """
        [
          {"remarks":"One","outbounds":[
            {"protocol":"vless","tag":"proxy","settings":{"vnext":[{"address":"a.example.com","port":443,"users":[{"id":"abc"}]}]},
             "streamSettings":{"network":"xhttp","xhttpSettings":{"path":"/abc","mode":"auto"}}},
            {"protocol":"freedom","tag":"direct"}]},
          {"remarks":"Two","outbounds":[{"type":"trojan","tag":"proxy","server":"two.example.com","server_port":443,"password":"pass"}]}
        ]
        """
        let profiles = try parse(body).profiles
        XCTAssertEqual(profiles.map(\.name), ["One", "Two"])
        XCTAssertEqual(profiles.first?.config.transport.path, "/abc")
        XCTAssertEqual(profiles.first?.config.transport.xhttpMode, "auto")
        XCTAssertEqual(profiles.last?.config.server, "two.example.com")
    }

    func testInvalidResponsesAreErrors() {
        let cases: [(String, Int, SubscriptionFetchError)] = [
            (first, 403, .httpError(403)), (" \n", 200, .emptyResponse),
            ("<!DOCTYPE html>\n\(first)", 200, .webPage),
            ("not a subscription", 200, .noProfiles), (address, 200, .noProfiles),
            (#"{"type":"error","message":"expired"}"#, 200, .noProfiles),
            (#"{"outbounds":[]}"#, 200, .noProfiles)
        ]
        for (body, status, expected) in cases {
            XCTAssertThrowsError(try parse(body, status: status)) { error in
                XCTAssertEqual(error as? SubscriptionFetchError, expected)
            }
        }
    }

    func testRefreshIsAtomicAndReusesGroupAndUnchangedServers() throws {
        let db = try ThroneDatabase(path: ":memory:")
        defer { db.connection.close() }
        let link = try XCTUnwrap(SubscriptionLink(address))
        let group = try db.saveGroup(link.group(in: []), subscription: parse(first))
        XCTAssertTrue(group.isSubscription)
        XCTAssertGreaterThan(group.subLastUpdate, 0)
        let stored = try XCTUnwrap(try db.fetchProfiles(groupId: group.id).first)
        try db.updateProfileTestResult(id: stored.id, latency: 42)

        let sameGroup = try link.group(in: db.fetchGroups())
        XCTAssertEqual(sameGroup.id, group.id)
        try db.saveGroup(sameGroup, subscription: parse("\(first)\n\(first)\n\(second)"))
        let refreshed = try db.fetchProfiles(groupId: group.id)
        XCTAssertEqual(refreshed.map(\.name), ["One", "Two"])
        XCTAssertEqual(refreshed.first?.id, stored.id)
        XCTAssertEqual(refreshed.first?.latency, 42)
        XCTAssertTrue(try db.fetchProfiles(groupId: 0).isEmpty)

        let empty = SubscriptionFetchResult(profiles: [], metadata: SubMetadata(), title: nil, rawText: "")
        XCTAssertThrowsError(try db.saveGroup(group, subscription: empty, clearExisting: true))
        XCTAssertEqual(try db.fetchProfiles(groupId: group.id), refreshed)
        try db.saveGroup(group, subscription: parse(second), clearExisting: true)
        XCTAssertEqual(try db.fetchProfiles(groupId: group.id), Array(refreshed.suffix(1)))

        // A failed insertion must roll back both the preceding deletion and metadata update.
        try db.connection.execute("CREATE TRIGGER fail_insert BEFORE INSERT ON profiles BEGIN SELECT RAISE(ABORT, 'test'); END;")
        let previous = try db.fetchGroup(id: group.id)
        let replacement = try parse(first, headers: ["Subscription-Userinfo": "total=1000"])
        XCTAssertThrowsError(try db.saveGroup(group, subscription: replacement, clearExisting: true))
        XCTAssertEqual(try db.fetchGroup(id: group.id), previous)
        XCTAssertEqual(try db.fetchProfiles(groupId: group.id), Array(refreshed.suffix(1)))
    }
}
