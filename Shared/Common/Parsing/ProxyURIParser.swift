import Foundation

/// Parses individual proxy share URIs (`vless://`, `vmess://`, `ss://`, `trojan://`, `hy2://`, `tuic://`,
/// `anytls://`, `wireguard://`, `socks://`, `http://`, `ssh://`, `naive+*://`, `throne://`, etc.)
/// into `ProxyProfile` records.
public enum ProxyURIParser {
    public static func parseURI(_ raw: String, xrayPreference: Int = 1) -> ProxyProfile? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let schemeRange = trimmed.range(of: "://") else { return nil }
        let scheme = trimmed[..<schemeRange.lowerBound].lowercased()

        if scheme == "throne" || scheme == "sing-box" {
            return parseDeepLinkWrapper(trimmed, xrayPreference: xrayPreference)
        }
        if scheme == "vmess" {
            return parseVMess(trimmed)
        }
        if scheme == "ss" {
            return parseShadowsocks(trimmed)
        }

        guard let components = URLComponents(string: trimmed) ?? fallbackURLComponents(trimmed) else {
            return nil
        }

        let query = queryDict(components)
        let fragment = components.fragment ?? ""

        switch scheme {
        case "vless":
            return parseVLESS(components, query: query, fragment: fragment, xrayPreference: xrayPreference)
        case "trojan":
            return parseTrojan(components, query: query, fragment: fragment)
        case "hysteria", "hy":
            return parseHysteriaV1(components, query: query, fragment: fragment)
        case "hysteria2", "hy2":
            return parseHysteriaV2(components, query: query, fragment: fragment)
        case "tuic":
            return parseTUIC(components, query: query, fragment: fragment)
        case "anytls":
            return parseAnyTLS(components, query: query, fragment: fragment)
        case "wireguard", "wg", "awg":
            return parseWireGuard(components, query: query, fragment: fragment)
        case "socks", "socks5", "socks4", "socks4a":
            return parseSocks(scheme: scheme, components, query: query, fragment: fragment)
        case "http", "https":
            guard SubscriptionLink(trimmed, automatic: true) == nil else { return nil }
            return parseHTTP(scheme: scheme, components, query: query, fragment: fragment)
        case "ssh":
            return parseSSH(components, query: query, fragment: fragment)
        case "naive+https", "naive+quic", "naive":
            return parseNaive(scheme: scheme, components, query: query, fragment: fragment)
        case "shadowtls", "snell", "mieru", "trusttunnel", "tt", "masque", "dnstt", "masterdns", "openconnect":
            return parseExtendedURI(scheme: scheme, components, query: query, fragment: fragment)
        default:
            return nil
        }
    }

    // MARK: - Deep Link Wrapper

    private static func parseDeepLinkWrapper(_ raw: String, xrayPreference: Int) -> ProxyProfile? {
        guard let components = URLComponents(string: raw) else { return nil }
        let query = queryDict(components)
        for key in ["url", "link", "uri", "config", "profile"] {
            if let value = query[key], !value.isEmpty {
                if let p = ProxyLinkParser.parse(text: value, xrayVlessPreference: xrayPreference).first {
                    return p
                }
            }
        }
        return nil
    }

    // MARK: - VLESS / Xray VLESS

    private static func parseVLESS(_ c: URLComponents, query: [String: String], fragment: String, xrayPreference: Int) -> ProxyProfile? {
        guard let host = c.host, !host.isEmpty else { return nil }
        let uuid = c.user?.removingPercentEncoding ?? ""
        var cfg = OutboundConfig(type: .vless, name: fragment.isEmpty ? "VLESS \(host)" : fragment)
        cfg.server = host
        cfg.serverPort = c.port ?? 443
        cfg.uuid = uuid
        cfg.flow = query["flow"] ?? ""
        cfg.encryption = query["encryption"] ?? "none"
        cfg.packetEncoding = query["packetencoding"] ?? query["packet_encoding"] ?? ""

        applyCommonTransport(&cfg, query: query)
        applyCommonTLS(&cfg, query: query, defaultSecurity: "none")

        if ProxyLinkParser.shouldUseXray(cfg, preference: xrayPreference) {
            cfg.type = .xrayvless
        }
        return ProxyProfile(type: cfg.type, name: cfg.name, outboundJSON: cfg.encodeJSON())
    }

    // MARK: - VMess

    private static func parseVMess(_ raw: String) -> ProxyProfile? {
        let payload = String(raw.dropFirst("vmess://".count))
        // Standard URI style: vmess://uuid@host:port?...#name
        if payload.contains("@"), let c = URLComponents(string: raw) ?? fallbackURLComponents(raw),
           let host = c.host, !host.isEmpty {
            let q = queryDict(c)
            let name = c.fragment.flatMap { $0.isEmpty ? nil : $0 } ?? "VMess \(host)"
            var cfg = OutboundConfig(type: .vmess, name: name)
            cfg.server = host
            cfg.serverPort = c.port ?? 443
            cfg.uuid = c.user?.removingPercentEncoding ?? ""
            cfg.alterId = Int(q["aid"] ?? q["alterid"] ?? "0") ?? 0
            cfg.method = q["scy"] ?? q["security"] ?? "auto"
            applyCommonTransport(&cfg, query: q)
            applyCommonTLS(&cfg, query: q, defaultSecurity: "none")
            return ProxyProfile(type: .vmess, name: cfg.name, outboundJSON: cfg.encodeJSON())
        }

        // v2rayN Base64 JSON format: vmess://<base64>
        let base64Part = payload.split(separator: "#", maxSplits: 1).first.map(String.init) ?? payload
        guard let jsonText = ProxyLinkParser.decodeBase64Flexible(base64Part),
              let data = jsonText.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let add = obj["add"] as? String, !add.isEmpty else {
            return nil
        }

        let ps = (obj["ps"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        var cfg = OutboundConfig(type: .vmess, name: (ps?.isEmpty == false ? ps! : "VMess \(add)"))
        cfg.server = add
        if let p = obj["port"] as? Int { cfg.serverPort = p }
        else if let psStr = obj["port"] as? String, let p = Int(psStr) { cfg.serverPort = p }
        cfg.uuid = (obj["id"] as? String) ?? ""
        if let aid = obj["aid"] as? Int { cfg.alterId = aid }
        else if let aidStr = obj["aid"] as? String, let aid = Int(aidStr) { cfg.alterId = aid }
        cfg.method = (obj["scy"] as? String) ?? "auto"

        let net = ((obj["net"] as? String) ?? "").lowercased()
        cfg.transport.type = (net == "tcp" || net == "none") ? "" : net
        cfg.transport.host = (obj["host"] as? String) ?? ""
        cfg.transport.path = (obj["path"] as? String) ?? ""
        if net == "grpc", !cfg.transport.path.isEmpty {
            cfg.transport.serviceName = cfg.transport.path
        }

        let tlsVal = ((obj["tls"] as? String) ?? "").lowercased()
        cfg.tls.enabled = (tlsVal == "tls" || tlsVal == "true" || tlsVal == "1")
        cfg.tls.serverName = (obj["sni"] as? String) ?? ""
        if cfg.tls.serverName.isEmpty && !cfg.transport.host.isEmpty {
            cfg.tls.serverName = cfg.transport.host
        }
        if let alpn = obj["alpn"] as? String, !alpn.isEmpty {
            cfg.tls.alpn = alpn.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
        }
        cfg.tls.utlsFingerprint = (obj["fp"] as? String) ?? ""
        if let skip = obj["skip-cert-verify"] as? Bool { cfg.tls.insecure = skip }
        return ProxyProfile(type: .vmess, name: cfg.name, outboundJSON: cfg.encodeJSON())
    }

    // MARK: - Shadowsocks (SIP002 & Legacy)

    private static func parseShadowsocks(_ raw: String) -> ProxyProfile? {
        let withoutScheme = String(raw.dropFirst("ss://".count))
        let fragParts = withoutScheme.split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
        guard let mainPart = fragParts.first, !mainPart.isEmpty else { return nil }
        let name = fragParts.count > 1 ? (fragParts[1].removingPercentEncoding ?? fragParts[1]) : ""

        let queryParts = mainPart.split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
        guard let authorityPart = queryParts.first, !authorityPart.isEmpty else { return nil }
        let queryString = queryParts.count > 1 ? queryParts[1] : ""
        let query = parseQueryString(queryString)

        var method = ""
        var password = ""
        var host = ""
        var port = 8388

        if let atIdx = authorityPart.lastIndex(of: "@") {
            let userInfo = String(authorityPart[..<atIdx])
            let hostPort = String(authorityPart[authorityPart.index(after: atIdx)...].prefix { $0 != "/" })
            (host, port) = ProxyLinkParser.splitHostPort(hostPort, defaultPort: 8388)
            let decodedInfo = ProxyLinkParser.decodeBase64Flexible(userInfo) ?? (userInfo.removingPercentEncoding ?? userInfo)
            let creds = decodedInfo.split(separator: ":", maxSplits: 1).map(String.init)
            guard creds.count == 2 else { return nil }
            method = creds[0]
            password = creds[1]
        } else {
            // Legacy: ss://base64(method:password@host:port)
            guard let decoded = ProxyLinkParser.decodeBase64Flexible(authorityPart),
                  let atIdx = decoded.lastIndex(of: "@") else { return nil }
            let userInfo = String(decoded[..<atIdx])
            let hostPort = String(decoded[decoded.index(after: atIdx)...])
            (host, port) = ProxyLinkParser.splitHostPort(hostPort, defaultPort: 8388)
            let creds = userInfo.split(separator: ":", maxSplits: 1).map(String.init)
            guard creds.count == 2 else { return nil }
            method = creds[0]
            password = creds[1]
        }

        guard !host.isEmpty else { return nil }
        var cfg = OutboundConfig(type: .shadowsocks, name: name.isEmpty ? "SS \(host)" : name)
        cfg.server = host
        cfg.serverPort = port
        cfg.method = method
        cfg.password = password
        if let pluginVal = query["plugin"], !pluginVal.isEmpty {
            let decodedPlugin = pluginVal.removingPercentEncoding ?? pluginVal
            let pluginParts = decodedPlugin.split(separator: ";", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
            cfg.plugin = pluginParts[0]
            if pluginParts.count > 1 { cfg.pluginOpts = pluginParts[1] }
        }
        cfg.uot = isTruthy(query["uot"])
        return ProxyProfile(type: .shadowsocks, name: cfg.name, outboundJSON: cfg.encodeJSON())
    }

    // MARK: - Trojan

    private static func parseTrojan(_ c: URLComponents, query: [String: String], fragment: String) -> ProxyProfile? {
        guard let host = c.host, !host.isEmpty else { return nil }
        var cfg = OutboundConfig(type: .trojan, name: fragment.isEmpty ? "Trojan \(host)" : fragment)
        cfg.server = host
        cfg.serverPort = c.port ?? 443
        cfg.password = c.user?.removingPercentEncoding ?? ""
        applyCommonTransport(&cfg, query: query)
        applyCommonTLS(&cfg, query: query, defaultSecurity: "tls")
        return ProxyProfile(type: .trojan, name: cfg.name, outboundJSON: cfg.encodeJSON())
    }

    // MARK: - Hysteria v1 / v2

    private static func parseHysteriaV1(_ c: URLComponents, query: [String: String], fragment: String) -> ProxyProfile? {
        guard let host = c.host, !host.isEmpty else { return nil }
        var cfg = OutboundConfig(type: .hysteria, name: fragment.isEmpty ? "Hysteria \(host)" : fragment)
        cfg.hysteriaVersion = 1
        cfg.server = host
        cfg.serverPort = c.port ?? 443
        cfg.password = query["auth"] ?? (c.user?.removingPercentEncoding ?? "")
        cfg.upMbps = Int(query["upmbps"] ?? "0") ?? 0
        cfg.downMbps = Int(query["downmbps"] ?? "0") ?? 0
        cfg.obfsType = query["obfs"] ?? ""
        cfg.obfsPassword = query["obfsparam"] ?? ""
        cfg.tls.enabled = true
        cfg.tls.serverName = query["peer"] ?? query["sni"] ?? host
        cfg.tls.insecure = isTruthy(query["insecure"]) || isTruthy(query["allowinsecure"])
        if let alpn = query["alpn"], !alpn.isEmpty {
            cfg.tls.alpn = alpn.split(separator: ",").map { String($0) }
        }
        return ProxyProfile(type: .hysteria, name: cfg.name, outboundJSON: cfg.encodeJSON())
    }

    private static func parseHysteriaV2(_ c: URLComponents, query: [String: String], fragment: String) -> ProxyProfile? {
        guard let host = c.host, !host.isEmpty else { return nil }
        var cfg = OutboundConfig(type: .hysteria, name: fragment.isEmpty ? "Hy2 \(host)" : fragment)
        cfg.hysteriaVersion = 2
        cfg.server = host
        cfg.serverPort = c.port ?? 443
        if let user = c.user?.removingPercentEncoding, !user.isEmpty {
            if let pass = c.password?.removingPercentEncoding, !pass.isEmpty {
                cfg.password = "\(user):\(pass)"
            } else {
                cfg.password = user
            }
        }
        cfg.obfsType = query["obfs"] ?? ""
        cfg.obfsPassword = query["obfs-password"] ?? query["obfs_password"] ?? ""
        if let mport = query["mport"], !mport.isEmpty {
            cfg.serverPorts = mport.split(separator: ",").map { $0.replacingOccurrences(of: "-", with: ":") }
        }
        cfg.upMbps = Int((query["up"] ?? "").filter(\.isNumber)) ?? 0
        cfg.downMbps = Int((query["down"] ?? "").filter(\.isNumber)) ?? 0
        cfg.tls.enabled = true
        cfg.tls.serverName = query["sni"] ?? ""
        cfg.tls.insecure = isTruthy(query["insecure"]) || isTruthy(query["allowinsecure"])
        if let alpn = query["alpn"], !alpn.isEmpty {
            cfg.tls.alpn = alpn.split(separator: ",").map { String($0) }
        }
        return ProxyProfile(type: .hysteria, name: cfg.name, outboundJSON: cfg.encodeJSON())
    }

    // MARK: - TUIC & AnyTLS

    private static func parseTUIC(_ c: URLComponents, query: [String: String], fragment: String) -> ProxyProfile? {
        guard let host = c.host, !host.isEmpty else { return nil }
        var cfg = OutboundConfig(type: .tuic, name: fragment.isEmpty ? "TUIC \(host)" : fragment)
        cfg.server = host
        cfg.serverPort = c.port ?? 443
        cfg.uuid = c.user?.removingPercentEncoding ?? ""
        cfg.password = c.password?.removingPercentEncoding ?? ""
        cfg.congestionControl = query["congestion_control"] ?? query["congestion-control"] ?? "bbr"
        cfg.udpRelayMode = query["udp_relay_mode"] ?? query["udp-relay-mode"] ?? "native"
        cfg.zeroRTTHandshake = isTruthy(query["zero_rtt_handshake"]) || isTruthy(query["reduce_rtt"])
        cfg.tls.enabled = true
        cfg.tls.serverName = query["sni"] ?? ""
        cfg.tls.insecure = isTruthy(query["allow_insecure"]) || isTruthy(query["insecure"])
        if let alpn = query["alpn"], !alpn.isEmpty {
            cfg.tls.alpn = alpn.split(separator: ",").map { String($0) }
        }
        return ProxyProfile(type: .tuic, name: cfg.name, outboundJSON: cfg.encodeJSON())
    }

    private static func parseAnyTLS(_ c: URLComponents, query: [String: String], fragment: String) -> ProxyProfile? {
        guard let host = c.host, !host.isEmpty else { return nil }
        var cfg = OutboundConfig(type: .anytls, name: fragment.isEmpty ? "AnyTLS \(host)" : fragment)
        cfg.server = host
        cfg.serverPort = c.port ?? 443
        cfg.password = c.user?.removingPercentEncoding ?? ""
        cfg.idleSessionCheckInterval = query["idle_session_check_interval"] ?? ""
        cfg.idleSessionTimeout = query["idle_session_timeout"] ?? ""
        cfg.minIdleSession = Int(query["min_idle_session"] ?? "0") ?? 0
        applyCommonTLS(&cfg, query: query, defaultSecurity: "tls")
        return ProxyProfile(type: .anytls, name: cfg.name, outboundJSON: cfg.encodeJSON())
    }

    // MARK: - WireGuard / AmneziaWG

    private static func parseWireGuard(_ c: URLComponents, query: [String: String], fragment: String) -> ProxyProfile? {
        guard let host = c.host, !host.isEmpty else { return nil }
        var cfg = OutboundConfig(type: .wireguard, name: fragment.isEmpty ? "WG \(host)" : fragment)
        cfg.server = host
        cfg.serverPort = c.port ?? 51820
        cfg.privateKey = c.user?.removingPercentEncoding ?? (query["privatekey"] ?? "")
        cfg.peerPublicKey = query["publickey"] ?? query["peer_public_key"] ?? ""
        cfg.preSharedKey = query["presharedkey"] ?? query["psk"] ?? ""
        if let addr = query["address"], !addr.isEmpty {
            cfg.localAddress = addr.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
        }
        if let mtu = Int(query["mtu"] ?? ""), mtu > 0 { cfg.mtu = mtu }
        if let res = query["reserved"], !res.isEmpty {
            cfg.reserved = res.split(separator: ",").compactMap { Int($0.trimmingCharacters(in: .whitespaces)) }
        }
        for key in ["jc", "jmin", "jmax", "s1", "s2", "s3", "s4", "h1", "h2", "h3", "h4", "i1", "i2", "i3", "i4", "i5"] {
            if let v = query[key], !v.isEmpty {
                cfg.amnezia.enabled = true
                switch key {
                case "jc": cfg.amnezia.jc = Int(v) ?? 0
                case "jmin": cfg.amnezia.jmin = Int(v) ?? 0
                case "jmax": cfg.amnezia.jmax = Int(v) ?? 0
                case "s1": cfg.amnezia.s1 = Int(v) ?? 0
                case "s2": cfg.amnezia.s2 = Int(v) ?? 0
                case "s3": cfg.amnezia.s3 = Int(v) ?? 0
                case "s4": cfg.amnezia.s4 = Int(v) ?? 0
                case "h1": cfg.amnezia.h1 = v
                case "h2": cfg.amnezia.h2 = v
                case "h3": cfg.amnezia.h3 = v
                case "h4": cfg.amnezia.h4 = v
                case "i1": cfg.amnezia.i1 = v
                case "i2": cfg.amnezia.i2 = v
                case "i3": cfg.amnezia.i3 = v
                case "i4": cfg.amnezia.i4 = v
                case "i5": cfg.amnezia.i5 = v
                default: break
                }
            }
        }
        return ProxyProfile(type: .wireguard, name: cfg.name, outboundJSON: cfg.encodeJSON())
    }

    // MARK: - SOCKS / HTTP / SSH / Naive / Extended

    private static func parseSocks(scheme: String, _ c: URLComponents, query: [String: String], fragment: String) -> ProxyProfile? {
        guard let host = c.host, !host.isEmpty else { return nil }
        var cfg = OutboundConfig(type: .socks, name: fragment.isEmpty ? "SOCKS \(host)" : fragment)
        cfg.server = host
        cfg.serverPort = c.port ?? 1080
        cfg.username = c.user?.removingPercentEncoding ?? ""
        cfg.password = c.password?.removingPercentEncoding ?? ""
        cfg.socksVersion = scheme == "socks4" ? "4" : (scheme == "socks4a" ? "4a" : "5")
        cfg.uot = isTruthy(query["uot"])
        return ProxyProfile(type: .socks, name: cfg.name, outboundJSON: cfg.encodeJSON())
    }

    private static func parseHTTP(scheme: String, _ c: URLComponents, query: [String: String], fragment: String) -> ProxyProfile? {
        guard let host = c.host, !host.isEmpty else { return nil }
        var cfg = OutboundConfig(type: .http, name: fragment.isEmpty ? "HTTP \(host)" : fragment)
        cfg.server = host
        cfg.serverPort = c.port ?? (scheme == "https" ? 443 : 8080)
        cfg.username = c.user?.removingPercentEncoding ?? ""
        cfg.password = c.password?.removingPercentEncoding ?? ""
        if scheme == "https" {
            applyCommonTLS(&cfg, query: query, defaultSecurity: "tls")
        }
        return ProxyProfile(type: .http, name: cfg.name, outboundJSON: cfg.encodeJSON())
    }

    private static func parseSSH(_ c: URLComponents, query: [String: String], fragment: String) -> ProxyProfile? {
        guard let host = c.host, !host.isEmpty else { return nil }
        var cfg = OutboundConfig(type: .ssh, name: fragment.isEmpty ? "SSH \(host)" : fragment)
        cfg.server = host
        cfg.serverPort = c.port ?? 22
        cfg.username = c.user?.removingPercentEncoding ?? "root"
        cfg.password = c.password?.removingPercentEncoding ?? ""
        cfg.privateKey = query["private_key"] ?? query["pk"] ?? ""
        cfg.privateKeyPassphrase = query["passphrase"] ?? ""
        return ProxyProfile(type: .ssh, name: cfg.name, outboundJSON: cfg.encodeJSON())
    }

    private static func parseNaive(scheme: String, _ c: URLComponents, query: [String: String], fragment: String) -> ProxyProfile? {
        guard let host = c.host, !host.isEmpty else { return nil }
        var cfg = OutboundConfig(type: .naive, name: fragment.isEmpty ? "Naive \(host)" : fragment)
        cfg.server = host
        cfg.serverPort = c.port ?? 443
        cfg.username = c.user?.removingPercentEncoding ?? ""
        cfg.password = c.password?.removingPercentEncoding ?? ""
        cfg.naiveQuic = (scheme == "naive+quic") || (query["quic"] == "1")
        cfg.naiveInsecureConcurrency = Int(query["insecure-concurrency"] ?? "0") ?? 0
        applyCommonTLS(&cfg, query: query, defaultSecurity: "tls")
        return ProxyProfile(type: .naive, name: cfg.name, outboundJSON: cfg.encodeJSON())
    }

    private static func parseExtendedURI(scheme: String, _ c: URLComponents, query: [String: String], fragment: String) -> ProxyProfile? {
        guard let host = c.host, !host.isEmpty else { return nil }
        let type = OutboundType.canonical(scheme)
        var cfg = OutboundConfig(type: type, name: fragment.isEmpty ? "\(type.displayName) \(host)" : fragment)
        cfg.server = host
        cfg.serverPort = c.port ?? 443
        cfg.username = c.user?.removingPercentEncoding ?? ""
        cfg.password = c.password?.removingPercentEncoding ?? (query["password"] ?? "")
        cfg.shadowTLSVersion = Int(query["version"] ?? "3") ?? 3
        cfg.snellVersion = Int(query["version"] ?? "4") ?? 4
        cfg.mieruTransport = (query["transport"] ?? "TCP").uppercased()
        cfg.mieruMultiplexing = query["multiplexing"] ?? "MULTIPLEXING_LOW"
        cfg.mieruPortRange = query["port_range"] ?? ""
        cfg.trustTunnelProtocol = query["protocol"] ?? "http2"
        cfg.dnsTunnelDomain = query["domain"] ?? ""
        cfg.dnsTunnelPubKey = query["pubkey"] ?? ""
        if let resolvers = query["resolvers"], !resolvers.isEmpty {
            cfg.dnsTunnelResolvers = resolvers.split(separator: ",").map { String($0) }
        }
        cfg.openConnectGroup = query["group"] ?? ""
        cfg.openConnectServerCertPin = query["servercert"] ?? ""
        applyCommonTLS(&cfg, query: query, defaultSecurity: cfg.tls.enabled ? "tls" : "none")
        return ProxyProfile(type: type, name: cfg.name, outboundJSON: cfg.encodeJSON())
    }

    // MARK: - Shared Query Helpers

    private static func applyCommonTransport(_ cfg: inout OutboundConfig, query: [String: String]) {
        let rawNet = (query["type"] ?? query["net"] ?? "").lowercased()
        let net = rawNet == "splithttp" ? "xhttp" : (rawNet == "tcp" || rawNet == "none" ? "" : rawNet)
        cfg.transport.type = net
        cfg.transport.host = query["host"] ?? ""
        cfg.transport.path = query["path"] ?? ""
        cfg.transport.serviceName = query["servicename"] ?? query["service_name"] ?? ""
        cfg.transport.xhttpMode = query["mode"] ?? ""
        cfg.transport.xhttpExtraJSON = query["extra"] ?? ""
        cfg.transport.kcpHeaderType = query["headertype"] ?? ""
        cfg.transport.kcpSeed = query["seed"] ?? ""
        if let ed = Int(query["ed"] ?? "") { cfg.transport.maxEarlyData = ed }
        if let edh = query["eh"] { cfg.transport.earlyDataHeaderName = edh }
    }

    private static func applyCommonTLS(_ cfg: inout OutboundConfig, query: [String: String], defaultSecurity: String) {
        let sec = (query["security"] ?? defaultSecurity).lowercased()
        cfg.tls.enabled = (sec == "tls" || sec == "reality")
        cfg.tls.realityEnabled = (sec == "reality")
        cfg.tls.serverName = query["sni"] ?? query["servername"] ?? query["peer"] ?? ""
        cfg.tls.utlsFingerprint = query["fp"] ?? query["fingerprint"] ?? ""
        cfg.tls.realityPublicKey = query["pbk"] ?? ""
        cfg.tls.realityShortId = query["sid"] ?? ""
        cfg.tls.insecure = isTruthy(query["allowinsecure"]) || isTruthy(query["insecure"])
        if let alpn = query["alpn"], !alpn.isEmpty {
            cfg.tls.alpn = alpn.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
        }
        cfg.tls.echConfig = query["ech"] ?? ""
        cfg.tls.echEnabled = !cfg.tls.echConfig.isEmpty
    }

    private static func queryDict(_ components: URLComponents) -> [String: String] {
        var result: [String: String] = [:]
        for item in components.queryItems ?? [] {
            result[item.name.lowercased()] = item.value ?? ""
        }
        return result
    }

    private static func parseQueryString(_ queryString: String) -> [String: String] {
        var result: [String: String] = [:]
        for pair in queryString.split(separator: "&") {
            let kv = pair.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
            let k = (kv[0].removingPercentEncoding ?? kv[0]).lowercased()
            let v = kv.count > 1 ? (kv[1].removingPercentEncoding ?? kv[1]) : ""
            result[k] = v
        }
        return result
    }

    private static func fallbackURLComponents(_ raw: String) -> URLComponents? {
        guard let encoded = raw.addingPercentEncoding(withAllowedCharacters: .urlFragmentAllowed.union(.urlQueryAllowed).union(.urlPathAllowed).union(.urlHostAllowed).union(.urlUserAllowed)) else {
            return nil
        }
        return URLComponents(string: encoded)
    }

    private static func isTruthy(_ value: String?) -> Bool {
        guard let v = value?.lowercased() else { return false }
        return v == "1" || v == "true" || v == "yes"
    }
}
