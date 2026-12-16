import Foundation

/// Multi-format parser for Throne iOS: share links, Base64 subscriptions, sing-box JSON,
/// Xray JSON, Clash/Mihomo YAML, WireGuard/AmneziaWG `.conf`, and OpenVPN `.ovpn`.
public enum ProxyLinkParser {
    public static func parse(text: String, xrayVlessPreference: Int = 1) -> [ProxyProfile] {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "\u{FEFF}")))
        guard !trimmed.isEmpty else { return [] }

        // 1. OpenVPN raw config
        if isOpenVPNConfig(trimmed) {
            return [parseOpenVPNConfig(trimmed)]
        }

        // 2. WireGuard / AmneziaWG INI `.conf`
        if trimmed.contains("[Interface]") && trimmed.contains("[Peer]") {
            if let wg = parseWireGuardINI(trimmed) {
                return [wg]
            }
        }

        // 3. JSON (sing-box or Xray full config / outbounds array / single outbound)
        if trimmed.hasPrefix("{") || trimmed.hasPrefix("[") {
            let parsed = parseJSON(trimmed, xrayPreference: xrayVlessPreference)
            if !parsed.isEmpty { return parsed }
        }

        // 4. Clash / Mihomo YAML
        if trimmed.contains("proxies:") {
            let clash = parseClashYAML(trimmed, xrayPreference: xrayVlessPreference)
            if !clash.isEmpty { return clash }
        }

        // 5. URI lines (or Base64-encoded URI list)
        let uriList = parseURILines(trimmed, xrayPreference: xrayVlessPreference)
        if !uriList.isEmpty { return uriList }

        let encoded = trimmed.prefix(7).lowercased() == "base64:" ? String(trimmed.dropFirst(7)) : trimmed
        if let decoded = decodeBase64Flexible(encoded) {
            let inner = decoded.trimmingCharacters(in: .whitespacesAndNewlines)
            if inner != trimmed {
                return parse(text: inner, xrayVlessPreference: xrayVlessPreference)
            }
        }

        return []
    }

    // MARK: - URI Line List

    private static func parseURILines(_ text: String, xrayPreference: Int) -> [ProxyProfile] {
        var results: [ProxyProfile] = []
        let lines = text.components(separatedBy: .newlines)
        for raw in lines {
            let line = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !line.isEmpty, !line.hasPrefix("#"), line.contains("://") else { continue }
            if let profile = ProxyURIParser.parseURI(line, xrayPreference: xrayPreference) {
                results.append(profile)
            }
        }
        return results
    }

    // MARK: - OpenVPN (.ovpn)

    private static func isOpenVPNConfig(_ text: String) -> Bool {
        let lower = text.lowercased()
        let hasRemote = lower.contains("\nremote ") || lower.hasPrefix("remote ")
        let hasMarker = lower.contains("dev tun") || lower.contains("<ca>") || lower.contains("client\n") || lower.contains("proto udp") || lower.contains("proto tcp")
        return hasRemote && hasMarker
    }

    private static func parseOpenVPNConfig(_ text: String) -> ProxyProfile {
        var cfg = OutboundConfig(type: .openvpn, name: "OpenVPN")
        cfg.ovpnConfig = text
        for line in text.components(separatedBy: .newlines) {
            let parts = line.trimmingCharacters(in: .whitespacesAndNewlines)
                .split(whereSeparator: { $0 == " " || $0 == "\t" })
                .map(String.init)
            guard !parts.isEmpty else { continue }
            let key = parts[0].lowercased()
            if key == "remote", parts.count >= 2 {
                cfg.server = parts[1]
                if parts.count >= 3, let p = Int(parts[2]) { cfg.serverPort = p }
                cfg.name = "OpenVPN (\(cfg.server))"
            } else if key == "cipher" || key == "data-ciphers", parts.count >= 2 {
                cfg.ovpnCipher = parts[1]
            } else if key == "auth", parts.count >= 2 {
                cfg.ovpnAuth = parts[1]
            }
        }
        return ProxyProfile(type: .openvpn, name: cfg.name, outboundJSON: cfg.encodeJSON())
    }

    // MARK: - WireGuard / AmneziaWG INI (.conf)

    public static func parseWireGuardINI(_ text: String) -> ProxyProfile? {
        var cfg = OutboundConfig(type: .wireguard, name: "WireGuard")
        var section = ""
        for raw in text.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.isEmpty || line.hasPrefix("#") || line.hasPrefix(";") { continue }
            if line.hasPrefix("[") && line.hasSuffix("]") {
                section = line.lowercased()
                continue
            }
            let parts = line.split(separator: "=", maxSplits: 1).map {
                $0.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            guard parts.count == 2 else { continue }
            let key = parts[0].lowercased()
            let val = parts[1]
            if section == "[interface]" {
                switch key {
                case "privatekey": cfg.privateKey = val
                case "address":
                    cfg.localAddress = val.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
                case "mtu": if let m = Int(val) { cfg.mtu = m }
                case "jc": cfg.amnezia.enabled = true; cfg.amnezia.jc = Int(val) ?? 0
                case "jmin": cfg.amnezia.enabled = true; cfg.amnezia.jmin = Int(val) ?? 0
                case "jmax": cfg.amnezia.enabled = true; cfg.amnezia.jmax = Int(val) ?? 0
                case "s1": cfg.amnezia.enabled = true; cfg.amnezia.s1 = Int(val) ?? 0
                case "s2": cfg.amnezia.enabled = true; cfg.amnezia.s2 = Int(val) ?? 0
                case "s3": cfg.amnezia.enabled = true; cfg.amnezia.s3 = Int(val) ?? 0
                case "s4": cfg.amnezia.enabled = true; cfg.amnezia.s4 = Int(val) ?? 0
                case "h1": cfg.amnezia.enabled = true; cfg.amnezia.h1 = val
                case "h2": cfg.amnezia.enabled = true; cfg.amnezia.h2 = val
                case "h3": cfg.amnezia.enabled = true; cfg.amnezia.h3 = val
                case "h4": cfg.amnezia.enabled = true; cfg.amnezia.h4 = val
                case "i1": cfg.amnezia.enabled = true; cfg.amnezia.i1 = val
                case "i2": cfg.amnezia.enabled = true; cfg.amnezia.i2 = val
                case "i3": cfg.amnezia.enabled = true; cfg.amnezia.i3 = val
                case "i4": cfg.amnezia.enabled = true; cfg.amnezia.i4 = val
                case "i5": cfg.amnezia.enabled = true; cfg.amnezia.i5 = val
                default: break
                }
            } else if section == "[peer]" {
                switch key {
                case "publickey": cfg.peerPublicKey = val
                case "presharedkey": cfg.preSharedKey = val
                case "endpoint":
                    let (host, port) = splitHostPort(val, defaultPort: 51820)
                    cfg.server = host
                    cfg.serverPort = port
                default: break
                }
            }
        }
        guard !cfg.server.isEmpty && !cfg.privateKey.isEmpty else { return nil }
        cfg.name = cfg.amnezia.enabled ? "AWG \(cfg.server)" : "WG \(cfg.server)"
        return ProxyProfile(type: .wireguard, name: cfg.name, outboundJSON: cfg.encodeJSON())
    }

    // MARK: - Sing-box & Xray JSON

    private static func parseJSON(_ text: String, xrayPreference: Int) -> [ProxyProfile] {
        guard let data = text.data(using: .utf8),
              let raw = try? JSONSerialization.jsonObject(with: data) else { return [] }

        // Providers can return a list of complete Xray configs, one per named server.
        let objects = (raw as? [Any]) ?? [raw]
        var profiles: [ProxyProfile] = []
        for case let obj as [String: Any] in objects {
            guard let outbounds = obj["outbounds"] as? [[String: Any]] else {
                if let p = parseOutboundDict(obj, xrayPreference: xrayPreference) { profiles.append(p) }
                continue
            }
            var parsed = outbounds.compactMap { parseOutboundDict($0, xrayPreference: xrayPreference) }
            if parsed.count == 1, let name = obj["remarks"] as? String, !name.isEmpty {
                parsed[0].config.name = name
            }
            profiles.append(contentsOf: parsed)
        }
        if !profiles.isEmpty { return profiles }
        guard let obj = raw as? [String: Any] else { return [] }

        // Full sing-box or Xray config with `outbounds`
        if let outbounds = obj["outbounds"] as? [[String: Any]], !outbounds.isEmpty, obj["inbounds"] != nil {
            // Preserve as full custom config if no standard outbounds extracted
            let isXray = obj["routing"] != nil && obj["route"] == nil
            var custom = OutboundConfig(type: .custom, name: isXray ? "Custom Xray Config" : "Custom Config")
            custom.customKind = isXray ? "xray_full" : "full"
            custom.customConfigJSON = text
            return [ProxyProfile(type: .custom, name: custom.name, outboundJSON: custom.encodeJSON())]
        }

        return []
    }

    private static func parseOutboundDict(_ dict: [String: Any], xrayPreference: Int) -> ProxyProfile? {
        // Xray outbound format (`protocol`: "vless", etc.)
        if let proto = (dict["protocol"] as? String)?.lowercased() {
            if ["freedom", "blackhole", "dns"].contains(proto) { return nil }
            if proto == "vless" {
                guard let settings = dict["settings"] as? [String: Any] else { return nil }
                var cfg = OutboundConfig(type: .xrayvless, name: (dict["tag"] as? String) ?? "Xray VLESS")
                let server = (settings["vnext"] as? [[String: Any]])?.first ?? settings
                let user = (server["users"] as? [[String: Any]])?.first ?? server
                cfg.server = (server["address"] as? String) ?? ""
                cfg.serverPort = (server["port"] as? Int) ?? 443
                cfg.uuid = (user["id"] as? String) ?? ""
                cfg.flow = (user["flow"] as? String) ?? ""
                cfg.encryption = (user["encryption"] as? String) ?? "none"
                guard !cfg.server.isEmpty, !cfg.uuid.isEmpty else { return nil }
                if let stream = dict["streamSettings"] as? [String: Any] {
                    cfg.transport.type = (stream["network"] as? String) ?? ""
                    if let transport = stream[cfg.transport.type + "Settings"] as? [String: Any] {
                        cfg.transport.path = (transport["path"] as? String) ?? ""
                        let headers = transport["headers"] as? [String: String]
                        cfg.transport.host = (transport["host"] as? String) ?? headers?["Host"] ?? ""
                        cfg.transport.serviceName = (transport["serviceName"] as? String) ?? ""
                        cfg.transport.xhttpMode = (transport["mode"] as? String) ?? ""
                        if let extra = transport["extra"] as? [String: Any],
                           let data = try? JSONSerialization.data(withJSONObject: extra, options: .sortedKeys) {
                            cfg.transport.xhttpExtraJSON = String(decoding: data, as: UTF8.self)
                        }
                    }
                    let sec = (stream["security"] as? String)?.lowercased() ?? ""
                    cfg.tls.enabled = (sec == "tls" || sec == "reality")
                    cfg.tls.realityEnabled = (sec == "reality")
                    if let r = stream["realitySettings"] as? [String: Any] {
                        cfg.tls.serverName = (r["serverName"] as? String) ?? ""
                        cfg.tls.realityPublicKey = (r["publicKey"] as? String) ?? (r["password"] as? String) ?? ""
                        cfg.tls.realityShortId = (r["shortId"] as? String) ?? ""
                        cfg.tls.utlsFingerprint = (r["fingerprint"] as? String) ?? ""
                    } else if let t = stream["tlsSettings"] as? [String: Any] {
                        cfg.tls.serverName = (t["serverName"] as? String) ?? ""
                        cfg.tls.insecure = (t["allowInsecure"] as? Bool) ?? false
                        cfg.tls.utlsFingerprint = (t["fingerprint"] as? String) ?? ""
                    }
                }
                return ProxyProfile(type: .xrayvless, name: cfg.name, outboundJSON: cfg.encodeJSON())
            }
            var custom = OutboundConfig(type: .custom, name: (dict["tag"] as? String) ?? "Xray \(proto)")
            custom.customKind = "xray_outbound"
            if let d = try? JSONSerialization.data(withJSONObject: dict, options: [.prettyPrinted, .sortedKeys]) {
                custom.customConfigJSON = String(data: d, encoding: .utf8) ?? "{}"
            }
            return ProxyProfile(type: .custom, name: custom.name, outboundJSON: custom.encodeJSON())
        }

        // Sing-box outbound format (`type`: ...)
        guard let rawType = (dict["type"] as? String)?.lowercased() else { return nil }
        if ["direct", "block", "dns", "selector", "urltest", "auto-selector"].contains(rawType) {
            return nil
        }
        var mappedType = OutboundType.canonical(rawType)
        guard mappedType != .custom || rawType == "custom" else { return nil }
        let tag = (dict["tag"] as? String) ?? (dict["name"] as? String) ?? mappedType.displayName
        var cfg = OutboundConfig.fromThroneDesktopJSON(type: mappedType, dict: dict, fallbackName: tag)
        if mappedType == .vless && shouldUseXray(cfg, preference: xrayPreference) {
            mappedType = .xrayvless
            cfg.type = .xrayvless
        }
        return ProxyProfile(type: mappedType, name: cfg.name, outboundJSON: cfg.encodeJSON())
    }

    // MARK: - Clash / Mihomo YAML (inline & block proxy parser)

    private static func parseClashYAML(_ text: String, xrayPreference: Int) -> [ProxyProfile] {
        var results: [ProxyProfile] = []
        let lines = text.components(separatedBy: .newlines)
        var inProxies = false
        var currentBlock: [String: String] = [:]

        func flushBlock() {
            guard !currentBlock.isEmpty else { return }
            if let p = profileFromClashDict(currentBlock, xrayPreference: xrayPreference) {
                results.append(p)
            }
            currentBlock = [:]
        }

        for raw in lines {
            let trimmed = raw.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty || trimmed.hasPrefix("#") { continue }
            if trimmed == "proxies:" {
                inProxies = true
                continue
            }
            if inProxies && !raw.hasPrefix(" ") && !raw.hasPrefix("\t") && !raw.hasPrefix("-") {
                flushBlock()
                inProxies = false
                continue
            }
            guard inProxies else { continue }
            if trimmed.hasPrefix("- {") && trimmed.hasSuffix("}") {
                flushBlock()
                let inner = String(trimmed.dropFirst(3).dropLast(1))
                let dict = parseInlineYAMLMap(inner)
                if let p = profileFromClashDict(dict, xrayPreference: xrayPreference) {
                    results.append(p)
                }
            } else if trimmed.hasPrefix("- ") {
                flushBlock()
                let kv = String(trimmed.dropFirst(2))
                if let (k, v) = splitYAMLKeyValue(kv) { currentBlock[k] = v }
            } else if let (k, v) = splitYAMLKeyValue(trimmed) {
                currentBlock[k] = v
            }
        }
        flushBlock()
        return results
    }

    private static func parseInlineYAMLMap(_ inner: String) -> [String: String] {
        var dict: [String: String] = [:]
        for part in inner.split(separator: ",") {
            if let (k, v) = splitYAMLKeyValue(String(part)) { dict[k] = v }
        }
        return dict
    }

    private static func splitYAMLKeyValue(_ text: String) -> (String, String)? {
        let parts = text.split(separator: ":", maxSplits: 1)
        guard parts.count == 2 else { return nil }
        let k = parts[0].trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        var v = parts[1].trimmingCharacters(in: .whitespacesAndNewlines)
        if (v.hasPrefix("\"") && v.hasSuffix("\"")) || (v.hasPrefix("'") && v.hasSuffix("'")) {
            v = String(v.dropFirst().dropLast())
        }
        return (k, v)
    }

    private static func profileFromClashDict(_ d: [String: String], xrayPreference: Int) -> ProxyProfile? {
        guard let rawType = d["type"], let server = d["server"], !server.isEmpty else { return nil }
        var type = OutboundType.canonical(rawType)
        guard type != .custom else { return nil }
        var cfg = OutboundConfig(type: type, name: d["name"] ?? "\(type.displayName) \(server)")
        cfg.server = server
        cfg.serverPort = Int(d["port"] ?? "") ?? cfg.serverPort
        cfg.uuid = d["uuid"] ?? ""
        cfg.password = d["password"] ?? ""
        cfg.username = d["username"] ?? ""
        cfg.method = d["cipher"] ?? cfg.method
        cfg.flow = d["flow"] ?? ""
        cfg.transport.type = d["network"] ?? ""
        cfg.tls.enabled = (d["tls"] == "true") || type == .trojan || type == .hysteria || type == .tuic || type == .anytls
        cfg.tls.serverName = d["servername"] ?? d["sni"] ?? ""
        cfg.tls.insecure = (d["skip-cert-verify"] == "true")
        cfg.tls.utlsFingerprint = d["client-fingerprint"] ?? ""
        cfg.tls.realityPublicKey = d["public-key"] ?? ""
        cfg.tls.realityShortId = d["short-id"] ?? ""
        if !cfg.tls.realityPublicKey.isEmpty { cfg.tls.realityEnabled = true; cfg.tls.enabled = true }
        if type == .vless && shouldUseXray(cfg, preference: xrayPreference) {
            type = .xrayvless
            cfg.type = .xrayvless
        }
        return ProxyProfile(type: type, name: cfg.name, outboundJSON: cfg.encodeJSON())
    }

    // MARK: - Helpers

    public static func shouldUseXray(_ cfg: OutboundConfig, preference: Int) -> Bool {
        let net = cfg.transport.type.lowercased()
        if net == "xhttp" || net == "splithttp" || net == "xdrive" || !cfg.xrayFinalMaskJSON.isEmpty || (cfg.encryption != "none" && !cfg.encryption.isEmpty) {
            return true
        }
        if preference >= 2 { return true }
        if preference == 1 && cfg.tls.realityEnabled { return true }
        return false
    }

    public static func decodeBase64Flexible(_ raw: String) -> String? {
        var cleaned = raw
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
            .components(separatedBy: .whitespacesAndNewlines)
            .joined()
        let rem = cleaned.count % 4
        if rem > 0 { cleaned += String(repeating: "=", count: 4 - rem) }
        guard let data = Data(base64Encoded: cleaned) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    public static func splitHostPort(_ value: String, defaultPort: Int) -> (String, Int) {
        if value.hasPrefix("["), let end = value.firstIndex(of: "]") {
            let host = String(value[value.index(after: value.startIndex)..<end])
            let rest = value[value.index(after: end)...]
            if rest.hasPrefix(":"), let p = Int(rest.dropFirst()) { return (host, p) }
            return (host, defaultPort)
        }
        if let colon = value.lastIndex(of: ":"), !value[..<colon].contains(":") {
            let host = String(value[..<colon])
            let port = Int(value[value.index(after: colon)...]) ?? defaultPort
            return (host, port)
        }
        return (value, defaultPort)
    }
}
