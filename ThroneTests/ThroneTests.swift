import XCTest

final class ThroneTests: XCTestCase {
    func testAppEnvironmentDerivation() {
        XCTAssertFalse(AppEnvironment.mainBundleIdentifier.isEmpty)
        XCTAssertTrue(AppEnvironment.tunnelBundleIdentifier.hasSuffix(".tunnel"))
        XCTAssertTrue(AppEnvironment.appGroupIdentifier.hasPrefix("group."))
    }

    func testProvisionedAppGroupsExtraction() {
        let plistXML = """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0">
        <dict>
            <key>Entitlements</key>
            <dict>
                <key>com.apple.security.application-groups</key>
                <array>
                    <string>group.com.cert.shared</string>
                    <string>group.*</string>
                    <string>group.com.vendor.*</string>
                </array>
            </dict>
        </dict>
        </plist>
        """
        var cmsData = Data([0x30, 0x82, 0x01, 0x02, 0x06, 0x09, 0x2A, 0x86])
        cmsData.append(Data(plistXML.utf8))
        cmsData.append(Data([0x31, 0x00, 0x04, 0x02, 0xAA, 0xBB]))

        let extracted = AppEnvironment.extractProvisionedAppGroups(from: cmsData, mainBundleId: "com.example.throne")
        XCTAssertEqual(extracted, [
            "group.com.cert.shared",
            "group.com.example.throne",
            "group.com.vendor.com.example.throne",
            "group.com.vendor.throne"
        ])
    }

    func testDatabaseCRUDAndDeduplication() throws {
        let dbURL = FileManager.default.temporaryDirectory.appendingPathComponent("throne_test_\(UUID().uuidString).db")
        defer { try? FileManager.default.removeItem(at: dbURL) }

        let db = try ThroneDatabase(path: dbURL.path)
        defer { db.connection.close() }

        let group = try db.saveGroup(ProxyGroup(name: "Sub Group", url: "https://example.com/sub"))
        XCTAssertGreaterThan(group.id, 0)

        var cfg = OutboundConfig(type: .vless, name: "Node A")
        cfg.server = "example.com"
        cfg.serverPort = 443
        cfg.uuid = "11111111-1111-1111-1111-111111111111"
        let p1 = ProxyProfile(type: .vless, name: "Node A", groupId: group.id, outboundJSON: cfg.encodeJSON())
        let p2 = ProxyProfile(type: .vless, name: "Node A Dup", groupId: group.id, outboundJSON: cfg.encodeJSON())
        let saved = try db.saveProfiles([p1, p2], groupId: group.id)
        XCTAssertEqual(saved.count, 2)

        let removed = try db.deduplicateGroup(groupId: group.id)
        XCTAssertEqual(removed, 1)
        XCTAssertEqual(try db.fetchProfiles(groupId: group.id).count, 1)

        var rp = RoutePresets.bypassLanAndRU()
        rp = try db.saveRouteProfile(rp)
        let fetchedRoute = try db.fetchRouteProfile(id: rp.id)
        XCTAssertEqual(fetchedRoute?.rules.count, 2)

        var otp = OTPProfile()
        otp.name = "Work VPN"
        otp.secret = "JBSWY3DPEHPK3PXP"
        otp = try db.saveOTPProfile(otp)
        XCTAssertEqual(try db.fetchOTPProfiles().count, 1)
        try db.deleteOTPProfile(id: otp.id)
        XCTAssertEqual(try db.fetchOTPProfiles().count, 0)

        var settings = db.loadSettings()
        settings.vpnMTU = 1400
        settings.fakeDNS = true
        try db.saveSettings(settings)
        let reloaded = db.loadSettings()
        XCTAssertEqual(reloaded.vpnMTU, 1400)
        XCTAssertTrue(reloaded.fakeDNS)
    }

    func testThrBackupRoundTrip() throws {
        let dir = FileManager.default.temporaryDirectory
        let srcURL = dir.appendingPathComponent("throne_src_\(UUID().uuidString).db")
        let dstURL = dir.appendingPathComponent("throne_dst_\(UUID().uuidString).db")
        defer {
            try? FileManager.default.removeItem(at: srcURL)
            try? FileManager.default.removeItem(at: dstURL)
        }

        let srcDB = try ThroneDatabase(path: srcURL.path)
        defer { srcDB.connection.close() }
        let g = try srcDB.saveGroup(ProxyGroup(name: "Backup Group"))
        var cfg = OutboundConfig(type: .trojan, name: "Trojan Node")
        cfg.server = "trojan.example.com"
        cfg.password = "secret123"
        _ = try srcDB.saveProfile(ProxyProfile(type: .trojan, name: "Trojan Node", groupId: g.id, outboundJSON: cfg.encodeJSON()))

        var settings = ThroneSettings()
        settings.remoteDNS = "https://1.1.1.1/dns-query"
        settings.adblockEnable = true
        try srcDB.saveSettings(settings)

        let archive = try ThrBackupArchive.export(from: srcDB)
        XCTAssertTrue(ThrBackupArchive.hasMagic(archive))
        let info = try ThrBackupArchive.inspect(data: archive)
        XCTAssertEqual(info.formatVersion, 2)
        XCTAssertEqual(info.platform, "ios")

        let dstDB = try ThroneDatabase(path: dstURL.path)
        defer { dstDB.connection.close() }
        _ = try ThrBackupArchive.restore(data: archive, into: dstDB)

        let restoredProfiles = try dstDB.fetchProfiles()
        XCTAssertEqual(restoredProfiles.count, 1)
        XCTAssertEqual(restoredProfiles.first?.name, "Trojan Node")
        XCTAssertTrue(dstDB.loadSettings().adblockEnable)
        XCTAssertEqual(dstDB.loadSettings().remoteDNS, "https://1.1.1.1/dns-query")
    }

    func testParsersAndShareLinkRoundTrip() {
        let vlessReality = "vless://11111111-1111-1111-1111-111111111111@1.2.3.4:443?type=xhttp&security=reality&sni=google.com&fp=chrome&pbk=PUBKEY&sid=abcd#XrayNode"
        let parsedVLESS = ProxyLinkParser.parse(text: vlessReality, xrayVlessPreference: 1)
        XCTAssertEqual(parsedVLESS.count, 1)
        XCTAssertEqual(parsedVLESS[0].type, .xrayvless)
        XCTAssertEqual(parsedVLESS[0].config.tls.realityPublicKey, "PUBKEY")
        let reEncodedVLESS = ProxyShareLinkEncoder.encode(parsedVLESS[0])
        XCTAssertTrue(reEncodedVLESS.hasPrefix("vless://"))
        XCTAssertEqual(ProxyLinkParser.parse(text: reEncodedVLESS, xrayVlessPreference: 1).first?.config.server, "1.2.3.4")

        let vmessJSON = #"{"v":"2","ps":"VMNode","add":"vm.example.com","port":"443","id":"22222222-2222-2222-2222-222222222222","aid":"0","net":"ws","path":"/ws","tls":"tls"}"#
        let vmessURI = "vmess://\(Data(vmessJSON.utf8).base64EncodedString())"
        let parsedVMess = ProxyLinkParser.parse(text: vmessURI)
        XCTAssertEqual(parsedVMess.first?.type, .vmess)
        XCTAssertEqual(parsedVMess.first?.config.transport.path, "/ws")

        let ssSIP002 = "ss://YWVzLTI1Ni1nY206cGFzc3dvcmQ=@ss.example.com:8388#SSNode"
        let ssLegacyCreds = Data("chacha20-ietf-poly1305:secret@legacy.example.com:9000".utf8).base64EncodedString()
        let ssLegacy = "ss://\(ssLegacyCreds)#LegacySS"
        XCTAssertEqual(ProxyLinkParser.parse(text: ssSIP002).first?.config.method, "aes-256-gcm")
        XCTAssertEqual(ProxyLinkParser.parse(text: ssLegacy).first?.config.serverPort, 9000)

        let multiURI = """
        trojan://pass@tr.example.com:443?sni=tr.example.com#Tr
        hy2://hyPass@hy.example.com:443?sni=hy.example.com&obfs=salamander&obfs-password=obfs#Hy2
        tuic://33333333-3333-3333-3333-333333333333:tuicPass@tuic.example.com:443?congestion_control=bbr#TUIC
        anytls://anyPass@any.example.com:443?sni=any.example.com#Any
        """
        let subB64 = Data(multiURI.utf8).base64EncodedString()
        let parsedSub = ProxyLinkParser.parse(text: subB64)
        XCTAssertEqual(parsedSub.map(\.type), [.trojan, .hysteria, .tuic, .anytls])

        let wgINI = """
        [Interface]
        PrivateKey = PRIVKEY
        Address = 10.0.0.2/32
        MTU = 1380
        Jc = 4
        Jmin = 10
        Jmax = 50
        [Peer]
        PublicKey = PUBKEY
        Endpoint = awg.example.com:51820
        """
        let parsedAWG = ProxyLinkParser.parse(text: wgINI).first
        XCTAssertEqual(parsedAWG?.type, .wireguard)
        XCTAssertEqual(parsedAWG?.config.amnezia.enabled, true)
        XCTAssertEqual(parsedAWG?.config.amnezia.jc, 4)

        let ovpn = """
        client
        dev tun
        proto udp
        remote ovpn.example.com 1194
        cipher AES-256-GCM
        """
        let parsedOVPN = ProxyLinkParser.parse(text: ovpn).first
        XCTAssertEqual(parsedOVPN?.type, .openvpn)
        XCTAssertEqual(parsedOVPN?.config.server, "ovpn.example.com")

        let clashYAML = """
        proxies:
          - { name: ClashTrojan, type: trojan, server: cl.example.com, port: 443, password: pw, sni: cl.example.com }
        """
        XCTAssertEqual(ProxyLinkParser.parse(text: clashYAML).first?.type, .trojan)
    }

    func testRuleSetCatalogAndPresets() {
        let mirrored = RuleSetCatalog.mirrorLink("https://raw.githubusercontent.com/SagerNet/sing-geoip/rule-set/geoip-ru.srs", mirror: 1)
        XCTAssertTrue(mirrored.hasPrefix("https://cdn.jsdelivr.net/gh/SagerNet/sing-geoip@rule-set/"))

        let srs = RuleSetCatalog.parseSrsList(#"{"geoip-ru", "https://raw.githubusercontent.com/SagerNet/sing-geoip/rule-set/geoip-ru.srs"}"#)
        XCTAssertEqual(srs.count, 1)
        XCTAssertEqual(srs[0].0, "geoip-ru")

        let preset = RoutePresets.bypassLanAndRU()
        let json = RoutePresets.exportJSON(preset)
        let imported = RoutePresets.importJSON(json)
        XCTAssertEqual(imported?.name, preset.name)
        XCTAssertEqual(imported?.rules.count, preset.rules.count)
    }

    func testSingBoxAndXrayConfigBuildersForAll26Types() throws {
        var settings = ThroneSettings()
        settings.fakeDNS = true
        settings.adblockEnable = true

        let route = RoutePresets.bypassLanAndRU()
        var hop = OutboundConfig(type: .socks, name: "Hop")
        hop.server = "127.0.0.1"
        hop.serverPort = 1080
        let hopProfile = ProxyProfile(id: 100, type: .socks, name: "Hop", groupId: 0, outboundJSON: hop.encodeJSON())

        var member = OutboundConfig(type: .vless, name: "Member")
        member.server = "v.example.com"
        member.uuid = "11111111-1111-1111-1111-111111111111"
        let memberProfile = ProxyProfile(id: 101, type: .vless, name: "Member", groupId: 0, outboundJSON: member.encodeJSON())

        for type in OutboundType.allCases {
            var cfg = OutboundConfig(type: type, name: "Test-\(type.rawValue)")
            cfg.server = "server.example.com"
            cfg.uuid = "11111111-1111-1111-1111-111111111111"
            cfg.password = "pass"
            cfg.privateKey = "priv"
            cfg.peerPublicKey = "pub"
            if type == .chain { cfg.chainProfileIds = [100, 101] }
            if type == .autoselector { cfg.autoSelectorProfileIds = [101] }
            if type == .custom {
                cfg.customKind = "outbound"
                cfg.customConfigJSON = #"{"type":"direct"}"#
            }

            let profile = ProxyProfile(id: 200, type: type, name: cfg.name, groupId: 0, outboundJSON: cfg.encodeJSON())
            let built = try SingBoxConfigBuilder.build(
                profile: profile,
                routeProfile: route,
                settings: settings,
                allProfiles: [hopProfile, memberProfile],
                tunMode: true
            )

            let obj = try JSONSerialization.jsonObject(with: Data(built.singBoxJSON.utf8)) as? [String: Any]
            XCTAssertNotNil(obj?["log"], "Missing log for \(type)")
            XCTAssertNotNil(obj?["dns"], "Missing dns for \(type)")
            XCTAssertNotNil(obj?["inbounds"], "Missing inbounds for \(type)")
            XCTAssertNotNil(obj?["outbounds"], "Missing outbounds for \(type)")
            XCTAssertNotNil(obj?["route"], "Missing route for \(type)")
            XCTAssertNotNil(obj?["experimental"], "Missing experimental for \(type)")

            if type == .xrayvless {
                XCTAssertTrue(built.usesXray)
                XCTAssertNotNil(built.xrayJSON)
                let xObj = try JSONSerialization.jsonObject(with: Data((built.xrayJSON ?? "").utf8)) as? [String: Any]
                XCTAssertNotNil(xObj?["inbounds"])
                XCTAssertNotNil(xObj?["outbounds"])
            }
        }
    }

    func testTunnelIPCMessagesAndSnapshotPersistence() throws {
        let messages: [TunnelIPCMessage] = [
            .status,
            .logs(maxLines: 200),
            .selectOutbound(groupTag: "proxy", outboundTag: "node-1"),
            .setClashMode(mode: "global"),
            .autoSelectorAction(tag: "auto", action: "pin", member: "m1"),
            .testRoute(domain: "example.com", ip: "", port: 443, network: "tcp"),
            .submitVPNChallenge(tag: "ovpn", id: "c1", answerJSON: "{}"),
            .resetNetwork,
            .freeMemory
        ]
        for msg in messages {
            let encoded = try JSONEncoder().encode(msg)
            let decoded = try JSONDecoder().decode(TunnelIPCMessage.self, from: encoded)
            XCTAssertEqual(try JSONEncoder().encode(decoded), encoded)
        }

        let snap = TunnelStatusSnapshot(
            state: .connected,
            activeProfileId: 42,
            activeProfileName: "TestNode",
            activeProfileType: "VLESS",
            activeRouteName: "Bypass LAN & RU",
            uplinkTotalBytes: 1024,
            downlinkTotalBytes: 4096,
            clashMode: "rule",
            clashAPIPort: 9091
        )
        let resp = TunnelIPCResponse(ok: true, status: snap)
        let respData = try JSONEncoder().encode(resp)
        let decodedResp = try JSONDecoder().decode(TunnelIPCResponse.self, from: respData)
        XCTAssertTrue(decodedResp.ok)
        XCTAssertEqual(decodedResp.status?.activeProfileId, 42)
        XCTAssertEqual(decodedResp.status?.activeProfileName, "TestNode")

        SharedTunnelStateStore.saveSnapshot(snap)
        let loaded = SharedTunnelStateStore.loadSnapshot()
        XCTAssertEqual(loaded.activeProfileId, 42)
        XCTAssertEqual(loaded.state, .connected)
    }
}
