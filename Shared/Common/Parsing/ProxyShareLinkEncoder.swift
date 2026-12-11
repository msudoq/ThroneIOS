import Foundation

/// Exports `ProxyProfile` records back into standard share URIs (`vless://`, `vmess://`, `ss://`,
/// `trojan://`, `hy2://`, `tuic://`, `anytls://`, `wireguard://`, `socks://`, `http://`, `ssh://`, `naive+https://`)
/// or JSON for complex/custom profiles.
public enum ProxyShareLinkEncoder {
    public static func encode(_ profile: ProxyProfile) -> String {
        let cfg = profile.config
        let fragment = encodeFragment(profile.name.isEmpty ? cfg.name : profile.name)
        let host = formatHost(cfg.server)

        switch profile.type {
        case .vless, .xrayvless:
            var items: [URLQueryItem] = []
            if !cfg.encryption.isEmpty && cfg.encryption != "none" {
                items.append(.init(name: "encryption", value: cfg.encryption))
            }
            if !cfg.flow.isEmpty { items.append(.init(name: "flow", value: cfg.flow)) }
            appendTransportItems(&items, cfg: cfg)
            appendTLSItems(&items, cfg: cfg)
            return buildURI(scheme: "vless", user: cfg.uuid, host: host, port: cfg.serverPort, items: items, fragment: fragment)

        case .vmess:
            var obj: [String: Any] = [
                "v": "2",
                "ps": profile.name.isEmpty ? cfg.name : profile.name,
                "add": cfg.server,
                "port": cfg.serverPort,
                "id": cfg.uuid,
                "aid": cfg.alterId,
                "scy": cfg.method.isEmpty ? "auto" : cfg.method,
                "net": cfg.transport.type.isEmpty ? "tcp" : cfg.transport.type,
                "type": "none",
                "host": cfg.transport.host,
                "path": cfg.transport.type == "grpc" ? cfg.transport.serviceName : cfg.transport.path,
                "tls": cfg.tls.enabled ? "tls" : "",
                "sni": cfg.tls.serverName,
                "alpn": cfg.tls.alpn.joined(separator: ","),
                "fp": cfg.tls.utlsFingerprint
            ]
            if cfg.tls.insecure { obj["skip-cert-verify"] = true }
            if let data = try? JSONSerialization.data(withJSONObject: obj, options: [.sortedKeys]) {
                return "vmess://\(data.base64EncodedString())"
            }
            return profile.outboundJSON

        case .shadowsocks:
            let userInfo = Data("\(cfg.method):\(cfg.password)".utf8).base64EncodedString()
                .replacingOccurrences(of: "=", with: "")
            var items: [URLQueryItem] = []
            if !cfg.plugin.isEmpty {
                let pluginVal = cfg.pluginOpts.isEmpty ? cfg.plugin : "\(cfg.plugin);\(cfg.pluginOpts)"
                items.append(.init(name: "plugin", value: pluginVal))
            }
            if cfg.uot { items.append(.init(name: "uot", value: "1")) }
            return buildURI(scheme: "ss", user: userInfo, host: host, port: cfg.serverPort, items: items, fragment: fragment)

        case .trojan:
            var items: [URLQueryItem] = []
            appendTransportItems(&items, cfg: cfg)
            appendTLSItems(&items, cfg: cfg)
            return buildURI(scheme: "trojan", user: cfg.password, host: host, port: cfg.serverPort, items: items, fragment: fragment)

        case .hysteria:
            if cfg.hysteriaVersion == 1 {
                var items: [URLQueryItem] = [
                    .init(name: "auth", value: cfg.password),
                    .init(name: "upmbps", value: "\(max(cfg.upMbps, 10))"),
                    .init(name: "downmbps", value: "\(max(cfg.downMbps, 50))")
                ]
                if !cfg.obfsType.isEmpty { items.append(.init(name: "obfs", value: cfg.obfsType)) }
                if !cfg.obfsPassword.isEmpty { items.append(.init(name: "obfsParam", value: cfg.obfsPassword)) }
                if !cfg.tls.serverName.isEmpty { items.append(.init(name: "peer", value: cfg.tls.serverName)) }
                if cfg.tls.insecure { items.append(.init(name: "insecure", value: "1")) }
                if !cfg.tls.alpn.isEmpty { items.append(.init(name: "alpn", value: cfg.tls.alpn.joined(separator: ","))) }
                return buildURI(scheme: "hysteria", user: nil, host: host, port: cfg.serverPort, items: items, fragment: fragment)
            }
            var items: [URLQueryItem] = []
            if !cfg.tls.serverName.isEmpty { items.append(.init(name: "sni", value: cfg.tls.serverName)) }
            if cfg.tls.insecure { items.append(.init(name: "insecure", value: "1")) }
            if !cfg.obfsType.isEmpty { items.append(.init(name: "obfs", value: cfg.obfsType)) }
            if !cfg.obfsPassword.isEmpty { items.append(.init(name: "obfs-password", value: cfg.obfsPassword)) }
            if !cfg.serverPorts.isEmpty { items.append(.init(name: "mport", value: cfg.serverPorts.joined(separator: ","))) }
            if !cfg.tls.alpn.isEmpty { items.append(.init(name: "alpn", value: cfg.tls.alpn.joined(separator: ","))) }
            return buildURI(scheme: "hy2", user: cfg.password, host: host, port: cfg.serverPort, items: items, fragment: fragment)

        case .tuic:
            let user = cfg.password.isEmpty ? cfg.uuid : "\(cfg.uuid):\(cfg.password)"
            var items: [URLQueryItem] = [
                .init(name: "congestion_control", value: cfg.congestionControl),
                .init(name: "udp_relay_mode", value: cfg.udpRelayMode)
            ]
            if !cfg.tls.serverName.isEmpty { items.append(.init(name: "sni", value: cfg.tls.serverName)) }
            if !cfg.tls.alpn.isEmpty { items.append(.init(name: "alpn", value: cfg.tls.alpn.joined(separator: ","))) }
            if cfg.tls.insecure { items.append(.init(name: "allow_insecure", value: "1")) }
            if cfg.zeroRTTHandshake { items.append(.init(name: "zero_rtt_handshake", value: "1")) }
            return buildURI(scheme: "tuic", user: user, host: host, port: cfg.serverPort, items: items, fragment: fragment)

        case .anytls:
            var items: [URLQueryItem] = []
            appendTLSItems(&items, cfg: cfg)
            return buildURI(scheme: "anytls", user: cfg.password, host: host, port: cfg.serverPort, items: items, fragment: fragment)

        case .wireguard:
            var items: [URLQueryItem] = []
            if !cfg.peerPublicKey.isEmpty { items.append(.init(name: "publickey", value: cfg.peerPublicKey)) }
            if !cfg.preSharedKey.isEmpty { items.append(.init(name: "presharedkey", value: cfg.preSharedKey)) }
            if !cfg.localAddress.isEmpty { items.append(.init(name: "address", value: cfg.localAddress.joined(separator: ","))) }
            if cfg.mtu > 0 { items.append(.init(name: "mtu", value: "\(cfg.mtu)")) }
            if !cfg.reserved.isEmpty {
                items.append(.init(name: "reserved", value: cfg.reserved.map(String.init).joined(separator: ",")))
            }
            if cfg.amnezia.enabled {
                items.append(.init(name: "jc", value: "\(cfg.amnezia.jc)"))
                items.append(.init(name: "jmin", value: "\(cfg.amnezia.jmin)"))
                items.append(.init(name: "jmax", value: "\(cfg.amnezia.jmax)"))
                items.append(.init(name: "s1", value: "\(cfg.amnezia.s1)"))
                items.append(.init(name: "s2", value: "\(cfg.amnezia.s2)"))
                if !cfg.amnezia.h1.isEmpty { items.append(.init(name: "h1", value: cfg.amnezia.h1)) }
                if !cfg.amnezia.h2.isEmpty { items.append(.init(name: "h2", value: cfg.amnezia.h2)) }
                if !cfg.amnezia.h3.isEmpty { items.append(.init(name: "h3", value: cfg.amnezia.h3)) }
                if !cfg.amnezia.h4.isEmpty { items.append(.init(name: "h4", value: cfg.amnezia.h4)) }
            }
            let scheme = cfg.amnezia.enabled ? "awg" : "wireguard"
            return buildURI(scheme: scheme, user: cfg.privateKey, host: host, port: cfg.serverPort, items: items, fragment: fragment)

        case .socks:
            let scheme = cfg.socksVersion == "4" ? "socks4" : (cfg.socksVersion == "4a" ? "socks4a" : "socks5")
            let auth = cfg.password.isEmpty ? (cfg.username.isEmpty ? nil : cfg.username) : "\(cfg.username):\(cfg.password)"
            return buildURI(scheme: scheme, user: auth, host: host, port: cfg.serverPort, items: [], fragment: fragment)

        case .http:
            let scheme = cfg.tls.enabled ? "https" : "http"
            let auth = cfg.password.isEmpty ? (cfg.username.isEmpty ? nil : cfg.username) : "\(cfg.username):\(cfg.password)"
            return buildURI(scheme: scheme, user: auth, host: host, port: cfg.serverPort, items: [], fragment: fragment)

        case .ssh:
            let auth = cfg.password.isEmpty ? cfg.username : "\(cfg.username):\(cfg.password)"
            return buildURI(scheme: "ssh", user: auth, host: host, port: cfg.serverPort, items: [], fragment: fragment)

        case .naive:
            let scheme = cfg.naiveQuic ? "naive+quic" : "naive+https"
            let auth = cfg.password.isEmpty ? cfg.username : "\(cfg.username):\(cfg.password)"
            var items: [URLQueryItem] = []
            if !cfg.tls.serverName.isEmpty { items.append(.init(name: "sni", value: cfg.tls.serverName)) }
            return buildURI(scheme: scheme, user: auth, host: host, port: cfg.serverPort, items: items, fragment: fragment)

        default:
            return profile.outboundJSON
        }
    }

    // MARK: - Helpers

    private static func appendTransportItems(_ items: inout [URLQueryItem], cfg: OutboundConfig) {
        let net = cfg.transport.type.isEmpty ? "tcp" : cfg.transport.type
        items.append(.init(name: "type", value: net))
        if !cfg.transport.host.isEmpty { items.append(.init(name: "host", value: cfg.transport.host)) }
        if !cfg.transport.path.isEmpty { items.append(.init(name: "path", value: cfg.transport.path)) }
        if !cfg.transport.serviceName.isEmpty { items.append(.init(name: "serviceName", value: cfg.transport.serviceName)) }
        if !cfg.transport.xhttpMode.isEmpty { items.append(.init(name: "mode", value: cfg.transport.xhttpMode)) }
        if !cfg.transport.xhttpExtraJSON.isEmpty { items.append(.init(name: "extra", value: cfg.transport.xhttpExtraJSON)) }
    }

    private static func appendTLSItems(_ items: inout [URLQueryItem], cfg: OutboundConfig) {
        if cfg.tls.realityEnabled {
            items.append(.init(name: "security", value: "reality"))
            if !cfg.tls.realityPublicKey.isEmpty { items.append(.init(name: "pbk", value: cfg.tls.realityPublicKey)) }
            if !cfg.tls.realityShortId.isEmpty { items.append(.init(name: "sid", value: cfg.tls.realityShortId)) }
        } else if cfg.tls.enabled {
            items.append(.init(name: "security", value: "tls"))
        } else {
            items.append(.init(name: "security", value: "none"))
        }
        if !cfg.tls.serverName.isEmpty { items.append(.init(name: "sni", value: cfg.tls.serverName)) }
        if !cfg.tls.utlsFingerprint.isEmpty { items.append(.init(name: "fp", value: cfg.tls.utlsFingerprint)) }
        if !cfg.tls.alpn.isEmpty { items.append(.init(name: "alpn", value: cfg.tls.alpn.joined(separator: ","))) }
        if cfg.tls.insecure { items.append(.init(name: "allowInsecure", value: "1")) }
        if cfg.tls.echEnabled && !cfg.tls.echConfig.isEmpty { items.append(.init(name: "ech", value: cfg.tls.echConfig)) }
    }

    private static func buildURI(
        scheme: String,
        user: String?,
        host: String,
        port: Int,
        items: [URLQueryItem],
        fragment: String
    ) -> String {
        var result = "\(scheme)://"
        if let user, !user.isEmpty {
            let encodedUser = user.addingPercentEncoding(withAllowedCharacters: .urlUserAllowed) ?? user
            result += "\(encodedUser)@"
        }
        result += "\(host):\(port)"
        if !items.isEmpty {
            var comps = URLComponents()
            comps.queryItems = items
            if let q = comps.percentEncodedQuery, !q.isEmpty {
                result += "?\(q)"
            }
        }
        if !fragment.isEmpty {
            result += "#\(fragment)"
        }
        return result
    }

    private static func encodeFragment(_ name: String) -> String {
        name.addingPercentEncoding(withAllowedCharacters: .urlFragmentAllowed) ?? name
    }

    private static func formatHost(_ host: String) -> String {
        if host.contains(":") && !host.hasPrefix("[") {
            return "[\(host)]"
        }
        return host
    }
}
