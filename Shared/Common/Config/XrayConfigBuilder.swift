import Foundation

/// Builds embedded Xray-core JSON configurations for `xrayvless` (XHTTP / XDrive / Reality)
/// and custom Xray outbounds, exposing a local SOCKS5 bridge consumed by sing-box.
public enum XrayConfigBuilder {
    public static func build(
        profile: ProxyProfile,
        settings: ThroneSettings,
        listenPort: Int = 10818
    ) throws -> String {
        let cfg = profile.config

        if cfg.type == .custom && cfg.customKind == "xray_full" && !cfg.customConfigJSON.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return cfg.customConfigJSON
        }

        var primaryOutbound: [String: Any]
        if cfg.type == .custom && cfg.customKind == "xray_outbound",
           let data = cfg.customConfigJSON.data(using: .utf8),
           var parsed = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            parsed["tag"] = "proxy"
            primaryOutbound = parsed
        } else {
            primaryOutbound = buildVLESSOutbound(cfg: cfg, settings: settings)
        }

        let root: [String: Any] = [
            "log": [
                "loglevel": settings.xrayLogLevel.isEmpty ? "warning" : settings.xrayLogLevel
            ],
            "inbounds": [
                [
                    "tag": "socks-in",
                    "listen": "127.0.0.1",
                    "port": listenPort,
                    "protocol": "socks",
                    "settings": ["auth": "noauth", "udp": true]
                ]
            ],
            "outbounds": [
                primaryOutbound,
                ["tag": "direct", "protocol": "freedom"]
            ]
        ]

        let data = try JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys])
        guard let json = String(data: data, encoding: .utf8) else {
            throw ConfigBuilderError.serializationFailed
        }
        return json
    }

    private static func buildVLESSOutbound(cfg: OutboundConfig, settings: ThroneSettings) -> [String: Any] {
        var user: [String: Any] = [
            "id": cfg.uuid,
            "encryption": cfg.encryption.isEmpty ? "none" : cfg.encryption
        ]
        if !cfg.flow.isEmpty { user["flow"] = cfg.flow }

        let net = cfg.transport.type.isEmpty ? "raw" : cfg.transport.type.lowercased()
        var stream: [String: Any] = [
            "network": net
        ]

        if cfg.tls.realityEnabled {
            stream["security"] = "reality"
            var reality: [String: Any] = [
                "serverName": cfg.tls.serverName,
                "publicKey": cfg.tls.realityPublicKey,
                "shortId": cfg.tls.realityShortId,
                "fingerprint": cfg.tls.utlsFingerprint.isEmpty ? settings.utlsFingerprint : cfg.tls.utlsFingerprint
            ]
            if !cfg.xrayPqv.isEmpty { reality["mldsa65Verify"] = cfg.xrayPqv }
            stream["realitySettings"] = reality
        } else if cfg.tls.enabled {
            stream["security"] = "tls"
            var tls: [String: Any] = [
                "serverName": cfg.tls.serverName,
                "allowInsecure": cfg.tls.insecure || settings.skipCertVerify
            ]
            if !cfg.tls.alpn.isEmpty { tls["alpn"] = cfg.tls.alpn }
            let fp = cfg.tls.utlsFingerprint.isEmpty ? settings.utlsFingerprint : cfg.tls.utlsFingerprint
            if !fp.isEmpty && fp != "none" { tls["fingerprint"] = fp }
            if !cfg.xrayVerifyPeerCertByName.isEmpty { tls["verifyPeerCertByName"] = cfg.xrayVerifyPeerCertByName }
            stream["tlsSettings"] = tls
        } else {
            stream["security"] = "none"
        }

        switch net {
        case "xhttp", "splithttp":
            var xhttp: [String: Any] = [:]
            if !cfg.transport.host.isEmpty { xhttp["host"] = cfg.transport.host }
            if !cfg.transport.path.isEmpty { xhttp["path"] = cfg.transport.path }
            if !cfg.transport.xhttpMode.isEmpty { xhttp["mode"] = cfg.transport.xhttpMode }
            if !cfg.transport.xhttpExtraJSON.isEmpty,
               let data = cfg.transport.xhttpExtraJSON.data(using: .utf8),
               let extraObj = try? JSONSerialization.jsonObject(with: data) {
                xhttp["extra"] = extraObj
            }
            stream["xhttpSettings"] = xhttp
        case "ws":
            var ws: [String: Any] = [:]
            if !cfg.transport.path.isEmpty { ws["path"] = cfg.transport.path }
            if !cfg.transport.host.isEmpty { ws["host"] = cfg.transport.host }
            stream["wsSettings"] = ws
        case "grpc":
            stream["grpcSettings"] = [
                "serviceName": cfg.transport.serviceName.isEmpty ? cfg.transport.path : cfg.transport.serviceName
            ]
        case "httpupgrade":
            var hu: [String: Any] = [:]
            if !cfg.transport.path.isEmpty { hu["path"] = cfg.transport.path }
            if !cfg.transport.host.isEmpty { hu["host"] = cfg.transport.host }
            stream["httpupgradeSettings"] = hu
        default:
            break
        }

        if !cfg.xrayFinalMaskJSON.isEmpty,
           let data = cfg.xrayFinalMaskJSON.data(using: .utf8),
           let fm = try? JSONSerialization.jsonObject(with: data) {
            stream["finalmask"] = fm
        }

        return [
            "tag": "proxy",
            "protocol": "vless",
            "settings": [
                "vnext": [
                    [
                        "address": cfg.server,
                        "port": cfg.serverPort,
                        "users": [user]
                    ]
                ]
            ],
            "streamSettings": stream
        ]
    }
}
