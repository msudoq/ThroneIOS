import Foundation

/// Builds sing-box JSON outbound dictionaries for all 26 `OutboundType` variants.
public enum SingBoxOutboundBuilder {
    public struct BuildResult {
        public let primaryOutbound: [String: Any]
        public let extraOutbounds: [[String: Any]]
        public let usesXray: Bool
    }

    public static func buildOutbound(
        profile: ProxyProfile,
        tag: String,
        settings: ThroneSettings,
        allProfiles: [ProxyProfile] = [],
        xrayBridgePort: Int = 10818,
        visitedIds: Set<Int64> = []
    ) -> BuildResult {
        let cfg = profile.config
        return buildOutbound(
            config: cfg,
            profileId: profile.id,
            tag: tag,
            settings: settings,
            allProfiles: allProfiles,
            xrayBridgePort: xrayBridgePort,
            visitedIds: visitedIds
        )
    }

    public static func buildOutbound(
        config cfg: OutboundConfig,
        profileId: Int64 = 0,
        tag: String,
        settings: ThroneSettings,
        allProfiles: [ProxyProfile] = [],
        xrayBridgePort: Int = 10818,
        visitedIds: Set<Int64> = []
    ) -> BuildResult {
        switch cfg.type {
        case .xrayvless:
            return BuildResult(
                primaryOutbound: socksBridge(tag: tag, port: xrayBridgePort),
                extraOutbounds: [],
                usesXray: true
            )

        case .custom:
            if cfg.customKind == "xray_outbound" || cfg.customKind == "xray_full" {
                return BuildResult(
                    primaryOutbound: socksBridge(tag: tag, port: xrayBridgePort),
                    extraOutbounds: [],
                    usesXray: true
                )
            }
            if let data = cfg.customConfigJSON.data(using: .utf8),
               var dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                dict["tag"] = tag
                return BuildResult(primaryOutbound: dict, extraOutbounds: [], usesXray: false)
            }
            return BuildResult(primaryOutbound: ["type": "direct", "tag": tag], extraOutbounds: [], usesXray: false)

        case .chain:
            return buildChain(cfg: cfg, profileId: profileId, tag: tag, settings: settings, allProfiles: allProfiles, xrayBridgePort: xrayBridgePort, visitedIds: visitedIds)

        case .autoselector:
            return buildAutoSelector(cfg: cfg, profileId: profileId, tag: tag, settings: settings, allProfiles: allProfiles, xrayBridgePort: xrayBridgePort, visitedIds: visitedIds)

        default:
            let dict = buildLeafOutbound(cfg: cfg, tag: tag, settings: settings)
            return BuildResult(primaryOutbound: dict, extraOutbounds: [], usesXray: false)
        }
    }

    // MARK: - Chain & AutoSelector

    private static func buildChain(
        cfg: OutboundConfig,
        profileId: Int64,
        tag: String,
        settings: ThroneSettings,
        allProfiles: [ProxyProfile],
        xrayBridgePort: Int,
        visitedIds: Set<Int64>
    ) -> BuildResult {
        var nextVisited = visitedIds
        if profileId > 0 { nextVisited.insert(profileId) }
        let byId = Dictionary(uniqueKeysWithValues: allProfiles.map { ($0.id, $0) })
        let hops = cfg.chainProfileIds.compactMap { id -> ProxyProfile? in
            guard !nextVisited.contains(id) else { return nil }
            return byId[id]
        }
        guard !hops.isEmpty else {
            return BuildResult(primaryOutbound: ["type": "direct", "tag": tag], extraOutbounds: [], usesXray: false)
        }

        var extras: [[String: Any]] = []
        var usesXray = false
        var previousTag: String?

        for (idx, hop) in hops.enumerated() {
            let isLast = (idx == hops.count - 1)
            let hopTag = isLast ? tag : "\(tag)-hop-\(idx)"
            let built = buildOutbound(
                profile: hop,
                tag: hopTag,
                settings: settings,
                allProfiles: allProfiles,
                xrayBridgePort: xrayBridgePort,
                visitedIds: nextVisited
            )
            if built.usesXray { usesXray = true }
            extras.append(contentsOf: built.extraOutbounds)
            var hopDict = built.primaryOutbound
            if let prev = previousTag {
                hopDict["detour"] = prev
            }
            if isLast {
                return BuildResult(primaryOutbound: hopDict, extraOutbounds: extras, usesXray: usesXray)
            }
            extras.append(hopDict)
            previousTag = hopTag
        }

        return BuildResult(primaryOutbound: ["type": "direct", "tag": tag], extraOutbounds: extras, usesXray: usesXray)
    }

    private static func buildAutoSelector(
        cfg: OutboundConfig,
        profileId: Int64,
        tag: String,
        settings: ThroneSettings,
        allProfiles: [ProxyProfile],
        xrayBridgePort: Int,
        visitedIds: Set<Int64>
    ) -> BuildResult {
        var nextVisited = visitedIds
        if profileId > 0 { nextVisited.insert(profileId) }
        let groupSet = Set(cfg.autoSelectorGroupIds)
        let idSet = Set(cfg.autoSelectorProfileIds)
        let members = allProfiles.filter { p in
            guard !nextVisited.contains(p.id), p.type != .autoselector else { return false }
            return idSet.contains(p.id) || groupSet.contains(p.groupId)
        }
        guard !members.isEmpty else {
            return BuildResult(primaryOutbound: ["type": "direct", "tag": tag], extraOutbounds: [], usesXray: false)
        }

        var extras: [[String: Any]] = []
        var memberTags: [String] = []
        var usesXray = false

        for (idx, member) in members.enumerated() {
            let memberTag = "\(tag)-m-\(member.id)-\(idx)"
            let built = buildOutbound(
                profile: member,
                tag: memberTag,
                settings: settings,
                allProfiles: allProfiles,
                xrayBridgePort: xrayBridgePort,
                visitedIds: nextVisited
            )
            if built.usesXray { usesXray = true }
            extras.append(contentsOf: built.extraOutbounds)
            extras.append(built.primaryOutbound)
            memberTags.append(memberTag)
        }

        let intervalSec = max(30, cfg.autoSelectorIntervalSec)
        let selector: [String: Any] = [
            "type": "urltest",
            "tag": tag,
            "outbounds": memberTags,
            "url": cfg.autoSelectorURL.isEmpty ? "http://cp.cloudflare.com/" : cfg.autoSelectorURL,
            "interval": "\(intervalSec)s",
            "tolerance": max(10, cfg.autoSelectorToleranceMs)
        ]
        return BuildResult(primaryOutbound: selector, extraOutbounds: extras, usesXray: usesXray)
    }

    // MARK: - Leaf Outbounds (22 Core Types)

    private static func buildLeafOutbound(cfg: OutboundConfig, tag: String, settings: ThroneSettings) -> [String: Any] {
        var d: [String: Any] = ["tag": tag]

        switch cfg.type {
        case .direct:
            d["type"] = "direct"

        case .vless:
            d["type"] = "vless"
            d["server"] = cfg.server
            d["server_port"] = cfg.serverPort
            d["uuid"] = cfg.uuid
            if !cfg.flow.isEmpty { d["flow"] = cfg.flow }
            if !cfg.packetEncoding.isEmpty { d["packet_encoding"] = cfg.packetEncoding }
            if let tls = buildTLS(cfg: cfg, settings: settings) { d["tls"] = tls }
            if let tr = buildTransport(cfg.transport) { d["transport"] = tr }
            if let mux = buildMultiplex(cfg: cfg, settings: settings) { d["multiplex"] = mux }

        case .vmess:
            d["type"] = "vmess"
            d["server"] = cfg.server
            d["server_port"] = cfg.serverPort
            d["uuid"] = cfg.uuid
            d["security"] = cfg.method.isEmpty ? "auto" : cfg.method
            d["alter_id"] = cfg.alterId
            if !cfg.packetEncoding.isEmpty { d["packet_encoding"] = cfg.packetEncoding }
            if let tls = buildTLS(cfg: cfg, settings: settings) { d["tls"] = tls }
            if let tr = buildTransport(cfg.transport) { d["transport"] = tr }
            if let mux = buildMultiplex(cfg: cfg, settings: settings) { d["multiplex"] = mux }

        case .shadowsocks:
            d["type"] = "shadowsocks"
            d["server"] = cfg.server
            d["server_port"] = cfg.serverPort
            d["method"] = cfg.method.isEmpty ? "aes-256-gcm" : cfg.method
            d["password"] = cfg.password
            if !cfg.plugin.isEmpty {
                d["plugin"] = cfg.plugin
                if !cfg.pluginOpts.isEmpty { d["plugin_opts"] = cfg.pluginOpts }
            }
            if cfg.uot { d["udp_over_tcp"] = ["enabled": true] }
            if let mux = buildMultiplex(cfg: cfg, settings: settings) { d["multiplex"] = mux }

        case .trojan:
            d["type"] = "trojan"
            d["server"] = cfg.server
            d["server_port"] = cfg.serverPort
            d["password"] = cfg.password
            if let tls = buildTLS(cfg: cfg, settings: settings, forceEnable: true) { d["tls"] = tls }
            if let tr = buildTransport(cfg.transport) { d["transport"] = tr }
            if let mux = buildMultiplex(cfg: cfg, settings: settings) { d["multiplex"] = mux }

        case .hysteria:
            if cfg.hysteriaVersion == 1 {
                d["type"] = "hysteria"
                d["server"] = cfg.server
                d["server_port"] = cfg.serverPort
                d["auth_str"] = cfg.password
                d["up_mbps"] = max(cfg.upMbps, 10)
                d["down_mbps"] = max(cfg.downMbps, 50)
                if !cfg.obfsPassword.isEmpty { d["obfs"] = cfg.obfsPassword }
            } else {
                d["type"] = "hysteria2"
                d["server"] = cfg.server
                if !cfg.serverPorts.isEmpty {
                    d["server_ports"] = cfg.serverPorts
                    if !cfg.hopInterval.isEmpty { d["hop_interval"] = cfg.hopInterval }
                } else {
                    d["server_port"] = cfg.serverPort
                }
                d["password"] = cfg.password
                if cfg.upMbps > 0 { d["up_mbps"] = cfg.upMbps }
                if cfg.downMbps > 0 { d["down_mbps"] = cfg.downMbps }
                if !cfg.obfsPassword.isEmpty {
                    d["obfs"] = [
                        "type": cfg.obfsType.isEmpty ? "salamander" : cfg.obfsType,
                        "password": cfg.obfsPassword
                    ]
                }
            }
            if let tls = buildTLS(cfg: cfg, settings: settings, forceEnable: true) { d["tls"] = tls }

        case .tuic:
            d["type"] = "tuic"
            d["server"] = cfg.server
            d["server_port"] = cfg.serverPort
            d["uuid"] = cfg.uuid
            d["password"] = cfg.password
            d["congestion_control"] = cfg.congestionControl.isEmpty ? "bbr" : cfg.congestionControl
            d["udp_relay_mode"] = cfg.udpRelayMode.isEmpty ? "native" : cfg.udpRelayMode
            d["zero_rtt_handshake"] = cfg.zeroRTTHandshake
            if !cfg.heartbeat.isEmpty { d["heartbeat"] = cfg.heartbeat }
            if let tls = buildTLS(cfg: cfg, settings: settings, forceEnable: true) { d["tls"] = tls }

        case .anytls:
            d["type"] = "anytls"
            d["server"] = cfg.server
            d["server_port"] = cfg.serverPort
            d["password"] = cfg.password
            if !cfg.idleSessionCheckInterval.isEmpty { d["idle_session_check_interval"] = cfg.idleSessionCheckInterval }
            if !cfg.idleSessionTimeout.isEmpty { d["idle_session_timeout"] = cfg.idleSessionTimeout }
            if cfg.minIdleSession > 0 { d["min_idle_session"] = cfg.minIdleSession }
            if let tls = buildTLS(cfg: cfg, settings: settings, forceEnable: true) { d["tls"] = tls }

        case .wireguard:
            d["type"] = "wireguard"
            d["server"] = cfg.server
            d["server_port"] = cfg.serverPort
            d["local_address"] = cfg.localAddress.isEmpty ? ["10.0.0.2/32"] : cfg.localAddress
            d["private_key"] = cfg.privateKey
            d["peer_public_key"] = cfg.peerPublicKey
            if !cfg.preSharedKey.isEmpty { d["pre_shared_key"] = cfg.preSharedKey }
            if !cfg.reserved.isEmpty { d["reserved"] = cfg.reserved }
            d["mtu"] = cfg.mtu > 0 ? cfg.mtu : 1408
            if cfg.workers > 0 { d["workers"] = cfg.workers }
            if cfg.amnezia.enabled {
                var awg: [String: Any] = [
                    "jc": cfg.amnezia.jc, "jmin": cfg.amnezia.jmin, "jmax": cfg.amnezia.jmax,
                    "s1": cfg.amnezia.s1, "s2": cfg.amnezia.s2, "s3": cfg.amnezia.s3, "s4": cfg.amnezia.s4
                ]
                if !cfg.amnezia.h1.isEmpty { awg["h1"] = cfg.amnezia.h1 }
                if !cfg.amnezia.h2.isEmpty { awg["h2"] = cfg.amnezia.h2 }
                if !cfg.amnezia.h3.isEmpty { awg["h3"] = cfg.amnezia.h3 }
                if !cfg.amnezia.h4.isEmpty { awg["h4"] = cfg.amnezia.h4 }
                if !cfg.amnezia.i1.isEmpty { awg["i1"] = cfg.amnezia.i1 }
                if !cfg.amnezia.i2.isEmpty { awg["i2"] = cfg.amnezia.i2 }
                if !cfg.amnezia.i3.isEmpty { awg["i3"] = cfg.amnezia.i3 }
                if !cfg.amnezia.i4.isEmpty { awg["i4"] = cfg.amnezia.i4 }
                if !cfg.amnezia.i5.isEmpty { awg["i5"] = cfg.amnezia.i5 }
                d["amnezia"] = awg
            }

        case .masque:
            d["type"] = "masque"
            d["server"] = cfg.server
            d["server_port"] = cfg.serverPort
            d["local_address"] = cfg.localAddress.isEmpty ? ["172.16.0.2/32"] : cfg.localAddress
            d["private_key"] = cfg.privateKey
            d["peer_public_key"] = cfg.peerPublicKey
            d["mtu"] = cfg.mtu > 0 ? cfg.mtu : 1280
            if let tls = buildTLS(cfg: cfg, settings: settings, forceEnable: true) { d["tls"] = tls }

        case .shadowtls:
            d["type"] = "shadowtls"
            d["server"] = cfg.server
            d["server_port"] = cfg.serverPort
            d["version"] = cfg.shadowTLSVersion
            if !cfg.password.isEmpty { d["password"] = cfg.password }
            if let tls = buildTLS(cfg: cfg, settings: settings, forceEnable: true) { d["tls"] = tls }

        case .snell:
            d["type"] = "snell"
            d["server"] = cfg.server
            d["server_port"] = cfg.serverPort
            d["psk"] = cfg.password
            d["version"] = cfg.snellVersion

        case .naive:
            d["type"] = "naive"
            d["server"] = cfg.server
            d["server_port"] = cfg.serverPort
            if !cfg.username.isEmpty { d["username"] = cfg.username }
            if !cfg.password.isEmpty { d["password"] = cfg.password }
            if cfg.naiveQuic { d["quic"] = true }
            if cfg.naiveInsecureConcurrency > 0 { d["insecure_concurrency"] = cfg.naiveInsecureConcurrency }
            if let tls = buildTLS(cfg: cfg, settings: settings, forceEnable: true) { d["tls"] = tls }

        case .mieru:
            d["type"] = "mieru"
            d["server"] = cfg.server
            if !cfg.mieruPortRange.isEmpty { d["server_ports"] = [cfg.mieruPortRange] }
            else { d["server_port"] = cfg.serverPort }
            d["username"] = cfg.username
            d["password"] = cfg.password
            d["transport"] = cfg.mieruTransport.isEmpty ? "TCP" : cfg.mieruTransport
            d["multiplexing"] = cfg.mieruMultiplexing.isEmpty ? "MULTIPLEXING_LOW" : cfg.mieruMultiplexing

        case .trusttunnel:
            d["type"] = "trusttunnel"
            d["server"] = cfg.server
            d["server_port"] = cfg.serverPort
            if !cfg.username.isEmpty { d["username"] = cfg.username }
            if !cfg.password.isEmpty { d["password"] = cfg.password }
            d["protocol"] = cfg.trustTunnelProtocol.isEmpty ? "http2" : cfg.trustTunnelProtocol
            if let tls = buildTLS(cfg: cfg, settings: settings, forceEnable: true) { d["tls"] = tls }

        case .ssh:
            d["type"] = "ssh"
            d["server"] = cfg.server
            d["server_port"] = cfg.serverPort
            d["user"] = cfg.username.isEmpty ? "root" : cfg.username
            if !cfg.password.isEmpty { d["password"] = cfg.password }
            if !cfg.privateKey.isEmpty { d["private_key"] = cfg.privateKey }
            if !cfg.privateKeyPassphrase.isEmpty { d["private_key_passphrase"] = cfg.privateKeyPassphrase }
            if !cfg.hostKey.isEmpty { d["host_key"] = cfg.hostKey }
            if !cfg.hostKeyAlgorithms.isEmpty { d["host_key_algorithms"] = cfg.hostKeyAlgorithms }
            if !cfg.clientVersion.isEmpty { d["client_version"] = cfg.clientVersion }

        case .socks:
            d["type"] = "socks"
            d["server"] = cfg.server
            d["server_port"] = cfg.serverPort
            d["version"] = cfg.socksVersion.isEmpty ? "5" : cfg.socksVersion
            if !cfg.username.isEmpty { d["username"] = cfg.username }
            if !cfg.password.isEmpty { d["password"] = cfg.password }
            if cfg.uot { d["udp_over_tcp"] = ["enabled": true] }

        case .http:
            d["type"] = "http"
            d["server"] = cfg.server
            d["server_port"] = cfg.serverPort
            if !cfg.username.isEmpty { d["username"] = cfg.username }
            if !cfg.password.isEmpty { d["password"] = cfg.password }
            if let tls = buildTLS(cfg: cfg, settings: settings) { d["tls"] = tls }

        case .dnstt:
            d["type"] = "dnstt"
            d["domain"] = cfg.dnsTunnelDomain
            d["pubkey"] = cfg.dnsTunnelPubKey
            d["resolvers"] = cfg.dnsTunnelResolvers
            d["transport"] = cfg.dnsTunnelTransport
            if cfg.dnsTunnelMTU > 0 { d["mtu"] = cfg.dnsTunnelMTU }

        case .masterdns:
            d["type"] = "masterdns"
            d["domain"] = cfg.dnsTunnelDomain
            d["pubkey"] = cfg.dnsTunnelPubKey
            d["resolvers"] = cfg.dnsTunnelResolvers
            d["transport"] = cfg.dnsTunnelTransport
            if cfg.dnsTunnelMTU > 0 { d["mtu"] = cfg.dnsTunnelMTU }

        case .openvpn:
            d["type"] = "openvpn"
            if !cfg.server.isEmpty { d["server"] = cfg.server; d["server_port"] = cfg.serverPort }
            if !cfg.ovpnConfig.isEmpty { d["config"] = cfg.ovpnConfig }
            if !cfg.username.isEmpty { d["username"] = cfg.username }
            if !cfg.password.isEmpty { d["password"] = cfg.password }

        case .openconnect:
            d["type"] = "openconnect"
            d["server"] = cfg.server
            d["server_port"] = cfg.serverPort
            if !cfg.username.isEmpty { d["username"] = cfg.username }
            if !cfg.password.isEmpty { d["password"] = cfg.password }
            if !cfg.openConnectGroup.isEmpty { d["group"] = cfg.openConnectGroup }
            if !cfg.openConnectProtocol.isEmpty { d["protocol"] = cfg.openConnectProtocol }
            if !cfg.openConnectServerCertPin.isEmpty { d["server_cert"] = cfg.openConnectServerCertPin }
            if !cfg.openConnectUserAgent.isEmpty { d["user_agent"] = cfg.openConnectUserAgent }
            if let tls = buildTLS(cfg: cfg, settings: settings, forceEnable: true) { d["tls"] = tls }

        case .xrayvless, .chain, .autoselector, .custom:
            d["type"] = "direct"
        }

        if !cfg.network.isEmpty { d["network"] = cfg.network }
        if !cfg.detour.isEmpty { d["detour"] = cfg.detour }
        if cfg.tcpFastOpen { d["tcp_fast_open"] = true }
        if cfg.tcpMultiPath { d["tcp_multi_path"] = true }
        if !cfg.domainStrategy.isEmpty { d["domain_strategy"] = cfg.domainStrategy }
        return d
    }

    // MARK: - Shared Section Builders

    private static func socksBridge(tag: String, port: Int) -> [String: Any] {
        [
            "type": "socks",
            "tag": tag,
            "server": "127.0.0.1",
            "server_port": port,
            "version": "5"
        ]
    }

    public static func buildTLS(cfg: OutboundConfig, settings: ThroneSettings, forceEnable: Bool = false) -> [String: Any]? {
        guard cfg.tls.enabled || forceEnable else { return nil }
        var tls: [String: Any] = ["enabled": true]
        if !cfg.tls.serverName.isEmpty { tls["server_name"] = cfg.tls.serverName }
        if cfg.tls.insecure || settings.skipCertVerify { tls["insecure"] = true }
        if !cfg.tls.alpn.isEmpty { tls["alpn"] = cfg.tls.alpn }
        if !cfg.tls.minVersion.isEmpty { tls["min_version"] = cfg.tls.minVersion }
        if !cfg.tls.maxVersion.isEmpty { tls["max_version"] = cfg.tls.maxVersion }
        if !cfg.tls.certificate.isEmpty { tls["certificate"] = cfg.tls.certificate }
        if cfg.tls.fragment || settings.fragmentDefaultOn {
            tls["fragment"] = true
            let delay = cfg.tls.fragmentFallbackDelay.isEmpty ? "500ms" : cfg.tls.fragmentFallbackDelay
            tls["fragment_fallback_delay"] = delay
        }
        if cfg.tls.recordFragment { tls["record_fragment"] = true }

        let fp = !cfg.tls.utlsFingerprint.isEmpty ? cfg.tls.utlsFingerprint : settings.utlsFingerprint
        if !fp.isEmpty && fp != "none" {
            tls["utls"] = ["enabled": true, "fingerprint": fp]
        }
        if cfg.tls.realityEnabled {
            tls["reality"] = [
                "enabled": true,
                "public_key": cfg.tls.realityPublicKey,
                "short_id": cfg.tls.realityShortId
            ]
        }
        if cfg.tls.echEnabled && !cfg.tls.echConfig.isEmpty {
            tls["ech"] = ["enabled": true, "config": [cfg.tls.echConfig]]
        }
        return tls
    }

    public static func buildTransport(_ tr: TransportConfig) -> [String: Any]? {
        let type = tr.type.lowercased()
        guard !type.isEmpty && type != "tcp" && type != "raw" else { return nil }
        var d: [String: Any] = ["type": type]
        switch type {
        case "ws":
            if !tr.path.isEmpty { d["path"] = tr.path }
            var headers = tr.headers
            if !tr.host.isEmpty && headers["Host"] == nil { headers["Host"] = tr.host }
            if !headers.isEmpty { d["headers"] = headers }
            if tr.maxEarlyData > 0 { d["max_early_data"] = tr.maxEarlyData }
            if !tr.earlyDataHeaderName.isEmpty { d["early_data_header_name"] = tr.earlyDataHeaderName }
        case "grpc":
            if !tr.serviceName.isEmpty { d["service_name"] = tr.serviceName }
            else if !tr.path.isEmpty { d["service_name"] = tr.path }
        case "http":
            if !tr.host.isEmpty { d["host"] = tr.host.split(separator: ",").map { String($0) } }
            if !tr.path.isEmpty { d["path"] = tr.path }
            if !tr.method.isEmpty { d["method"] = tr.method }
            if !tr.headers.isEmpty { d["headers"] = tr.headers }
        case "httpupgrade":
            if !tr.host.isEmpty { d["host"] = tr.host }
            if !tr.path.isEmpty { d["path"] = tr.path }
            if !tr.headers.isEmpty { d["headers"] = tr.headers }
        default:
            break
        }
        return d
    }

    public static func buildMultiplex(cfg: OutboundConfig, settings: ThroneSettings) -> [String: Any]? {
        let mode = cfg.multiplex.mode
        let enabled: Bool
        if mode == 2 { enabled = false }
        else if mode == 1 { enabled = true }
        else { enabled = cfg.multiplex.enabled || settings.muxDefaultOn }

        guard enabled else { return nil }
        var mux: [String: Any] = [
            "enabled": true,
            "protocol": cfg.multiplex.protocolName.isEmpty ? settings.muxProtocol : cfg.multiplex.protocolName,
            "max_connections": cfg.multiplex.maxConnections > 0 ? cfg.multiplex.maxConnections : settings.muxMaxConnections,
            "min_streams": cfg.multiplex.minStreams > 0 ? cfg.multiplex.minStreams : settings.muxMinStreams,
            "padding": cfg.multiplex.padding || settings.muxPadding
        ]
        if cfg.multiplex.maxStreams > 0 { mux["max_streams"] = cfg.multiplex.maxStreams }
        if cfg.multiplex.brutalEnabled {
            mux["brutal"] = [
                "enabled": true,
                "up_mbps": cfg.multiplex.brutalUpMbps,
                "down_mbps": cfg.multiplex.brutalDownMbps
            ]
        }
        return mux
    }
}
