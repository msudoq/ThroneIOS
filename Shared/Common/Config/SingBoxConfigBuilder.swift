import Foundation

public struct BuiltCoreConfig: Sendable {
    public let singBoxJSON: String
    public let xrayJSON: String?
    public let xrayBridgePort: Int
    public let usesXray: Bool

    public init(singBoxJSON: String, xrayJSON: String?, xrayBridgePort: Int, usesXray: Bool) {
        self.singBoxJSON = singBoxJSON
        self.xrayJSON = xrayJSON
        self.xrayBridgePort = xrayBridgePort
        self.usesXray = usesXray
    }
}

public enum ConfigBuilderError: Error, LocalizedError {
    case serializationFailed

    public var errorDescription: String? {
        "Failed to serialize core configuration to JSON"
    }
}

/// Builds complete sing-box JSON configurations (`log`, `dns`, `inbounds`, `outbounds`, `route`, `experimental`)
/// tuned for iOS `NEPacketTunnelProvider` and compatible with Throne Desktop / Android routing & DNS settings.
public enum SingBoxConfigBuilder {
    public static func build(
        profile: ProxyProfile,
        routeProfile: RouteProfile,
        settings: ThroneSettings,
        allProfiles: [ProxyProfile] = [],
        tunMode: Bool = true,
        xrayBridgePort: Int = 10818
    ) throws -> BuiltCoreConfig {
        let cfg = profile.config

        // Full custom sing-box config passthrough
        if cfg.type == .custom && cfg.customKind == "full" && !cfg.customConfigJSON.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return BuiltCoreConfig(singBoxJSON: cfg.customConfigJSON, xrayJSON: nil, xrayBridgePort: xrayBridgePort, usesXray: false)
        }

        // Build primary outbound ("proxy") and collect any chain/autoselector/xray dependencies
        let builtPrimary = SingBoxOutboundBuilder.buildOutbound(
            profile: profile,
            tag: "proxy",
            settings: settings,
            allProfiles: allProfiles,
            xrayBridgePort: xrayBridgePort
        )
        var usesXray = builtPrimary.usesXray
        var outbounds: [[String: Any]] = []

        var primaryOutbound = builtPrimary.primaryOutbound
        if settings.exitThrough == "warp" {
            if let warpOutbound = buildWARPOutbound(settings: settings) {
                primaryOutbound["detour"] = "warp-exit"
                outbounds.append(warpOutbound)
            }
        }
        outbounds.append(primaryOutbound)
        outbounds.append(contentsOf: builtPrimary.extraOutbounds)
        outbounds.append(["type": "direct", "tag": "direct"])
        outbounds.append(["type": "block", "tag": "block"])

        // Add any profile-specific outbounds referenced by route rules
        let byId = Dictionary(uniqueKeysWithValues: allProfiles.map { ($0.id, $0) })
        var addedTags = Set(outbounds.compactMap { $0["tag"] as? String })
        for rule in routeProfile.rules where !rule.disabled && rule.outboundId > 0 {
            let targetTag = OutboundIds.toName(rule.outboundId)
            if !addedTags.contains(targetTag), let targetProfile = byId[rule.outboundId] {
                let extra = SingBoxOutboundBuilder.buildOutbound(
                    profile: targetProfile,
                    tag: targetTag,
                    settings: settings,
                    allProfiles: allProfiles,
                    xrayBridgePort: xrayBridgePort
                )
                if extra.usesXray { usesXray = true }
                outbounds.append(extra.primaryOutbound)
                for item in extra.extraOutbounds {
                    if let t = item["tag"] as? String, !addedTags.contains(t) {
                        outbounds.append(item)
                        addedTags.insert(t)
                    }
                }
                addedTags.insert(targetTag)
            }
        }

        let root: [String: Any] = [
            "log": buildLog(settings: settings),
            "dns": buildDNS(routeProfile: routeProfile, settings: settings),
            "inbounds": buildInbounds(settings: settings, tunMode: tunMode),
            "outbounds": outbounds,
            "route": buildRoute(routeProfile: routeProfile, settings: settings),
            "experimental": buildExperimental(settings: settings)
        ]

        let data = try JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys])
        guard let json = String(data: data, encoding: .utf8) else {
            throw ConfigBuilderError.serializationFailed
        }

        var xrayJSON: String?
        if usesXray {
            xrayJSON = try XrayConfigBuilder.build(profile: profile, settings: settings, listenPort: xrayBridgePort)
        }

        return BuiltCoreConfig(singBoxJSON: json, xrayJSON: xrayJSON, xrayBridgePort: xrayBridgePort, usesXray: usesXray)
    }

    // MARK: - Sections

    private static func buildLog(settings: ThroneSettings) -> [String: Any] {
        [
            "disabled": settings.logLevel == "none",
            "level": settings.logLevel.isEmpty ? "warn" : settings.logLevel,
            "timestamp": true
        ]
    }

    private static func buildInbounds(settings: ThroneSettings, tunMode: Bool) -> [[String: Any]] {
        var list: [[String: Any]] = []
        if tunMode {
            var addresses = [settings.tunIPv4CIDR.isEmpty ? "172.19.0.1/24" : settings.tunIPv4CIDR]
            if settings.vpnIPv6 {
                addresses.append(settings.tunIPv6CIDR.isEmpty ? "fdfe:dcba:9876::1/96" : settings.tunIPv6CIDR)
            }
            var tun: [String: Any] = [
                "type": "tun",
                "tag": "tun-in",
                "address": addresses,
                "mtu": settings.vpnMTU > 0 ? settings.vpnMTU : 9000,
                "auto_route": settings.autoRoute,
                "strict_route": settings.strictRoute,
                "stack": "gvisor"
            ]
            if !settings.disablePrivateRangeBypass && !settings.privateRanges.isEmpty {
                tun["route_exclude_address"] = settings.privateRanges
            }
            list.append(tun)
        }

        if !settings.disableMixedInbound {
            var mixed: [String: Any] = [
                "type": "mixed",
                "tag": "mixed-in",
                "listen": settings.inboundAddress.isEmpty ? "127.0.0.1" : settings.inboundAddress,
                "listen_port": settings.inboundPort > 0 ? settings.inboundPort : 2080
            ]
            if settings.inboundAuth && !settings.inboundUser.isEmpty {
                mixed["users"] = [["username": settings.inboundUser, "password": settings.inboundPass]]
            }
            list.append(mixed)
        }
        return list
    }

    private static func buildDNS(routeProfile: RouteProfile, settings: ThroneSettings) -> [String: Any] {
        if settings.useCustomDNSObject,
           let data = settings.customDNSObjectJSON.data(using: .utf8),
           let custom = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            return custom
        }

        var routeDNS = RouteDNS()
        if routeProfile.customDNS,
           let data = routeProfile.dnsJSON.data(using: .utf8),
           let decoded = try? JSONDecoder().decode(RouteDNS.self, from: data) {
            routeDNS = decoded
        } else {
            routeDNS.remoteDNS = settings.remoteDNS
            routeDNS.directDNS = settings.directDNS
            routeDNS.finalOut = settings.dnsFinalOut
            routeDNS.enableFakeDNS = settings.fakeDNS
        }

        var servers: [[String: Any]] = [
            makeDNSServer(tag: "remote", address: routeDNS.remoteDNS, detour: "proxy"),
            makeDNSServer(tag: "direct", address: routeDNS.directDNS, detour: "direct")
        ]
        if routeDNS.enableFakeDNS {
            var fake: [String: Any] = [
                "type": "fakeip",
                "tag": "fakeip",
                "inet4_range": "198.18.0.0/15"
            ]
            if settings.vpnIPv6 && !settings.fakeIPDisableIPv6 {
                fake["inet6_range"] = "fc00::/18"
            }
            servers.append(fake)
        }

        if settings.dnsPredefinedEnable && !settings.dnsPredefinedRules.isEmpty {
            var predefined: [String: [String]] = [:]
            for line in settings.dnsPredefinedRules {
                let parts = line.split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init)
                if parts.count >= 2 {
                    predefined[parts[1], default: []].append(parts[0])
                }
            }
            if !predefined.isEmpty {
                servers.append(["type": "hosts", "tag": "hosts", "predefined": predefined])
            }
        }

        var rules: [[String: Any]] = []
        if settings.dnsPredefinedEnable && !settings.dnsPredefinedRules.isEmpty {
            rules.append(["server": "hosts"])
        }
        if settings.enableDNSRouting {
            for rule in routeProfile.rules where !rule.disabled && rule.action == "route" && !rule.isEmptyMatchers {
                if rule.outboundId == OutboundIds.block {
                    var r = buildRuleMatchers(rule)
                    r["action"] = "predefined"
                    r["rcode"] = "NXDOMAIN"
                    rules.append(r)
                } else if rule.outboundId == OutboundIds.direct {
                    var r = buildRuleMatchers(rule)
                    r["server"] = "direct"
                    rules.append(r)
                }
            }
        }
        if routeDNS.enableFakeDNS {
            rules.append(["query_type": ["A", "AAAA"], "server": "fakeip"])
        }

        var dns: [String: Any] = [
            "servers": servers,
            "rules": rules,
            "final": routeDNS.finalOut == "direct" ? "direct" : "remote",
            "disable_cache": settings.dnsDisableCache,
            "reverse_mapping": settings.dnsReverseMapping
        ]
        if !settings.domainStrategy.isEmpty { dns["strategy"] = settings.domainStrategy }
        if settings.dnsCacheCapacity > 0 { dns["cache_capacity"] = settings.dnsCacheCapacity }
        return dns
    }

    private static func makeDNSServer(tag: String, address: String, detour: String) -> [String: Any] {
        let addr = address.trimmingCharacters(in: .whitespacesAndNewlines)
        if addr.hasPrefix("https://"), let url = URL(string: addr), let host = url.host {
            var d: [String: Any] = ["type": "https", "tag": tag, "server": host, "detour": detour]
            if let port = url.port { d["server_port"] = port }
            if !url.path.isEmpty && url.path != "/" { d["path"] = url.path }
            return d
        }
        if addr.hasPrefix("tls://"), let url = URL(string: addr), let host = url.host {
            var d: [String: Any] = ["type": "tls", "tag": tag, "server": host, "detour": detour]
            if let port = url.port { d["server_port"] = port }
            return d
        }
        if addr.hasPrefix("quic://"), let url = URL(string: addr), let host = url.host {
            var d: [String: Any] = ["type": "quic", "tag": tag, "server": host, "detour": detour]
            if let port = url.port { d["server_port"] = port }
            return d
        }
        if addr.lowercased() == "local" {
            return ["type": "local", "tag": tag]
        }
        let cleanIP = addr.replacingOccurrences(of: "udp://", with: "")
        return ["type": "udp", "tag": tag, "server": cleanIP.isEmpty ? "8.8.8.8" : cleanIP, "detour": detour]
    }

    private static func buildRoute(routeProfile: RouteProfile, settings: ThroneSettings) -> [String: Any] {
        var rules: [[String: Any]] = [
            ["action": "sniff"],
            ["protocol": "dns", "action": "hijack-dns"]
        ]

        var ruleSetEntries = Set<String>()
        if settings.adblockEnable {
            rules.append(["rule_set": [RuleSetCatalog.adblockTag], "action": "reject"])
            ruleSetEntries.insert(RuleSetCatalog.adblockTag)
        }

        for rule in routeProfile.rules where !rule.disabled {
            var r = buildRuleMatchers(rule)
            for rs in rule.ruleSet { ruleSetEntries.insert(rs) }
            switch rule.action {
            case "reject", "block":
                r["action"] = "reject"
                if !rule.rejectMethod.isEmpty { r["method"] = rule.rejectMethod }
                if rule.noDrop { r["no_drop"] = true }
            case "hijack-dns":
                r["action"] = "hijack-dns"
            case "sniff":
                r["action"] = "sniff"
            default:
                if rule.outboundId == OutboundIds.block {
                    r["action"] = "reject"
                } else {
                    r["outbound"] = OutboundIds.toName(rule.outboundId)
                }
            }
            rules.append(r)
        }

        let ruleSets: [[String: Any]] = ruleSetEntries.sorted().compactMap { entry in
            guard let url = RuleSetCatalog.shared.resolvedURL(for: entry, mirror: settings.rulesetMirror) else {
                return nil
            }
            return [
                "tag": RuleSetCatalog.tag(for: entry),
                "type": "remote",
                "format": RuleSetCatalog.format(for: url),
                "url": url,
                "download_detour": "proxy"
            ]
        }

        var route: [String: Any] = [
            "rules": rules,
            "final": OutboundIds.toName(routeProfile.defaultOutboundId),
            "auto_detect_interface": false,
            "default_domain_resolver": "direct"
        ]
        if !ruleSets.isEmpty { route["rule_set"] = ruleSets }
        return route
    }

    private static func buildRuleMatchers(_ rule: RouteRule) -> [String: Any] {
        var r: [String: Any] = [:]
        if !rule.ipVersion.isEmpty, let v = Int(rule.ipVersion) { r["ip_version"] = v }
        if !rule.network.isEmpty { r["network"] = rule.network.split(separator: ",").map(String.init) }
        if !rule.protocolNames.isEmpty { r["protocol"] = rule.protocolNames.split(separator: ",").map(String.init) }
        if !rule.inbound.isEmpty { r["inbound"] = rule.inbound }
        if !rule.domain.isEmpty { r["domain"] = rule.domain }
        if !rule.domainSuffix.isEmpty { r["domain_suffix"] = rule.domainSuffix }
        if !rule.domainKeyword.isEmpty { r["domain_keyword"] = rule.domainKeyword }
        if !rule.domainRegex.isEmpty { r["domain_regex"] = rule.domainRegex }
        if !rule.sourceIPCIDR.isEmpty { r["source_ip_cidr"] = rule.sourceIPCIDR }
        if rule.sourceIPIsPrivate { r["source_ip_is_private"] = true }
        if !rule.ipCIDR.isEmpty { r["ip_cidr"] = rule.ipCIDR }
        if rule.ipIsPrivate { r["ip_is_private"] = true }
        if !rule.port.isEmpty { r["port"] = rule.port.compactMap(Int.init) }
        if !rule.portRange.isEmpty { r["port_range"] = rule.portRange }
        if !rule.ruleSet.isEmpty { r["rule_set"] = rule.ruleSet.map(RuleSetCatalog.tag(for:)) }
        if rule.invert { r["invert"] = true }
        return r
    }

    private static func buildExperimental(settings: ThroneSettings) -> [String: Any] {
        var exp: [String: Any] = [
            "cache_file": [
                "enabled": true,
                "store_fakeip": settings.fakeDNS,
                "store_rdrc": true
            ]
        ]
        if settings.enableStats {
            var clash: [String: Any] = [
                "external_controller": "\(settings.clashAPIListenAddr):\(settings.clashAPIPort)"
            ]
            if !settings.clashAPISecret.isEmpty { clash["secret"] = settings.clashAPISecret }
            exp["clash_api"] = clash
        }
        return exp
    }

    private static func buildWARPOutbound(settings: ThroneSettings) -> [String: Any]? {
        guard !settings.warpPrivateKey.isEmpty || !settings.warpMasquePrivateKey.isEmpty else { return nil }
        var cfg = OutboundConfig(type: settings.warpMode == "masque" ? .masque : .wireguard, name: "warp-exit")
        if settings.warpMode == "masque" {
            let (host, port) = ProxyLinkParser.splitHostPort(settings.warpMasqueEndpoint, defaultPort: 443)
            cfg.server = host
            cfg.serverPort = port
            cfg.privateKey = settings.warpMasquePrivateKey
            cfg.peerPublicKey = settings.warpMasquePeerPublicKey
            cfg.localAddress = settings.warpMasqueInterfaceAddrs
            cfg.tls.serverName = settings.warpMasqueSNI
        } else {
            let (host, port) = ProxyLinkParser.splitHostPort(settings.warpEndpoint, defaultPort: 2408)
            cfg.server = host
            cfg.serverPort = port
            cfg.privateKey = settings.warpPrivateKey
            cfg.peerPublicKey = settings.warpPublicKey
            cfg.localAddress = settings.warpInterfaceAddrs
            cfg.reserved = settings.warpReserved.compactMap(Int.init)
        }
        return SingBoxOutboundBuilder.buildOutbound(config: cfg, tag: "warp-exit", settings: settings).primaryOutbound
    }
}
