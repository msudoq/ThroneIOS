import Foundation

/// All 26 outbound protocol types supported by Throne (Desktop + Android + iOS).
public enum OutboundType: String, CaseIterable, Codable, Identifiable, Sendable {
    case vless
    case vmess
    case shadowsocks
    case trojan
    case hysteria
    case tuic
    case anytls
    case wireguard
    case masque
    case shadowtls
    case snell
    case naive
    case mieru
    case trusttunnel
    case ssh
    case socks
    case http
    case dnstt
    case masterdns
    case openvpn
    case openconnect
    case xrayvless
    case direct
    case chain
    case autoselector
    case custom

    public var id: String { rawValue }

    public static func canonical(_ raw: String) -> OutboundType {
        let lower = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        switch lower {
        case "hysteria2", "hy2": return .hysteria
        case "openvpn-client": return .openvpn
        case "ss": return .shadowsocks
        case "socks5", "socks4", "socks4a": return .socks
        case "https": return .http
        case "wg", "awg", "amneziawg": return .wireguard
        case "tt": return .trusttunnel
        case "xray-vless": return .xrayvless
        default: return OutboundType(rawValue: lower) ?? .custom
        }
    }

    public var displayName: String {
        switch self {
        case .vless: return "VLESS"
        case .vmess: return "VMess"
        case .shadowsocks: return "Shadowsocks"
        case .trojan: return "Trojan"
        case .hysteria: return "Hysteria / Hy2"
        case .tuic: return "TUIC"
        case .anytls: return "AnyTLS"
        case .wireguard: return "WireGuard / AWG"
        case .masque: return "MASQUE"
        case .shadowtls: return "ShadowTLS"
        case .snell: return "Snell"
        case .naive: return "NaïveProxy"
        case .mieru: return "Mieru"
        case .trusttunnel: return "TrustTunnel"
        case .ssh: return "SSH"
        case .socks: return "SOCKS"
        case .http: return "HTTP(S)"
        case .dnstt: return "DNSTT / VayDNS"
        case .masterdns: return "MasterDNS"
        case .openvpn: return "OpenVPN"
        case .openconnect: return "OpenConnect"
        case .xrayvless: return "Xray VLESS"
        case .direct: return "Direct"
        case .chain: return "Chain"
        case .autoselector: return "AutoSelector"
        case .custom: return "Custom"
        }
    }

    public var badgeColorHex: String {
        switch self {
        case .vless, .xrayvless: return "#22C55E"
        case .vmess: return "#3B82F6"
        case .trojan: return "#EC4899"
        case .shadowsocks: return "#0EA5E9"
        case .hysteria, .tuic: return "#A855F7"
        case .wireguard, .masque: return "#EF4444"
        case .anytls, .shadowtls, .trusttunnel: return "#14B8A6"
        case .naive, .mieru, .snell: return "#F59E0B"
        case .openvpn, .openconnect, .ssh: return "#6366F1"
        case .dnstt, .masterdns: return "#84CC16"
        case .socks, .http, .direct: return "#64748B"
        case .chain, .autoselector, .custom: return "#F97316"
        }
    }

    public var usesXrayCore: Bool {
        self == .xrayvless
    }
}

public struct TLSConfig: Codable, Equatable, Sendable {
    public var enabled: Bool = false
    public var serverName: String = ""
    public var insecure: Bool = false
    public var alpn: [String] = []
    public var minVersion: String = ""
    public var maxVersion: String = ""
    public var utlsFingerprint: String = ""
    public var realityEnabled: Bool = false
    public var realityPublicKey: String = ""
    public var realityShortId: String = ""
    public var echEnabled: Bool = false
    public var echConfig: String = ""
    public var certificate: String = ""
    public var fragment: Bool = false
    public var fragmentFallbackDelay: String = ""
    public var recordFragment: Bool = false

    public init() {}
}

public struct TransportConfig: Codable, Equatable, Sendable {
    public var type: String = "" // "", "ws", "grpc", "http", "httpupgrade", "quic", "xhttp", "xdrive", "kcp", "raw"
    public var host: String = ""
    public var path: String = ""
    public var serviceName: String = ""
    public var method: String = ""
    public var headers: [String: String] = [:]
    public var maxEarlyData: Int = 0
    public var earlyDataHeaderName: String = ""
    public var xhttpMode: String = "" // "auto", "packet-up", "stream-up", "stream-one"
    public var xhttpExtraJSON: String = ""
    public var kcpHeaderType: String = ""
    public var kcpSeed: String = ""

    public init() {}
}

public struct MultiplexConfig: Codable, Equatable, Sendable {
    public var enabled: Bool = false
    public var mode: Int = 0 // 0 global default, 1 force on, 2 force off
    public var protocolName: String = "smux"
    public var maxConnections: Int = 4
    public var minStreams: Int = 4
    public var maxStreams: Int = 0
    public var padding: Bool = false
    public var brutalEnabled: Bool = false
    public var brutalUpMbps: Int = 0
    public var brutalDownMbps: Int = 0

    public init() {}
}

public struct AmneziaWGConfig: Codable, Equatable, Sendable {
    public var enabled: Bool = false
    public var jc: Int = 0
    public var jmin: Int = 0
    public var jmax: Int = 0
    public var s1: Int = 0
    public var s2: Int = 0
    public var s3: Int = 0
    public var s4: Int = 0
    public var h1: String = ""
    public var h2: String = ""
    public var h3: String = ""
    public var h4: String = ""
    public var i1: String = ""
    public var i2: String = ""
    public var i3: String = ""
    public var i4: String = ""
    public var i5: String = ""

    public init() {}
}

/// Unified typed model for all 26 Throne outbound protocols.
/// Encodes cleanly to JSON stored in `profiles.outbound_json` and preserves unknown fields for round-trip compatibility.
public struct OutboundConfig: Codable, Equatable, Sendable {
    public var type: OutboundType
    public var name: String = ""
    public var server: String = ""
    public var serverPort: Int = 443

    // Common auth / credentials
    public var uuid: String = ""
    public var username: String = ""
    public var password: String = ""
    public var method: String = "" // SS cipher, VMess security, etc.
    public var flow: String = ""   // VLESS flow (e.g. xtls-rprx-vision)
    public var encryption: String = "none" // VLESS / Xray VLESS encryption
    public var alterId: Int = 0    // VMess
    public var packetEncoding: String = "" // "packetaddr", "xudp", ""
    public var network: String = "" // "", "tcp", "udp"

    // Shared nested settings
    public var tls: TLSConfig = TLSConfig()
    public var transport: TransportConfig = TransportConfig()
    public var multiplex: MultiplexConfig = MultiplexConfig()

    // Shadowsocks plugin
    public var plugin: String = ""
    public var pluginOpts: String = ""
    public var uot: Bool = false

    // Hysteria v1 / v2 & TUIC
    public var hysteriaVersion: Int = 2 // 1 or 2
    public var upMbps: Int = 0
    public var downMbps: Int = 0
    public var obfsType: String = "" // "salamander"
    public var obfsPassword: String = ""
    public var serverPorts: [String] = [] // port hopping e.g. ["20000:30000"]
    public var hopInterval: String = ""
    public var congestionControl: String = "bbr" // TUIC: cubic, new_reno, bbr
    public var udpRelayMode: String = "native"   // TUIC: native, quic
    public var zeroRTTHandshake: Bool = false
    public var heartbeat: String = ""

    // AnyTLS
    public var idleSessionCheckInterval: String = ""
    public var idleSessionTimeout: String = ""
    public var minIdleSession: Int = 0

    // WireGuard / AmneziaWG / MASQUE
    public var localAddress: [String] = []
    public var privateKey: String = ""
    public var peerPublicKey: String = ""
    public var preSharedKey: String = ""
    public var reserved: [Int] = []
    public var mtu: Int = 1408
    public var workers: Int = 0
    public var amnezia: AmneziaWGConfig = AmneziaWGConfig()
    public var masqueHTTPMode: Int = 0

    // ShadowTLS / Snell / Naive / Mieru / TrustTunnel
    public var shadowTLSVersion: Int = 3
    public var snellVersion: Int = 4
    public var naiveQuic: Bool = false
    public var naiveInsecureConcurrency: Int = 0
    public var mieruTransport: String = "TCP"
    public var mieruMultiplexing: String = "MULTIPLEXING_LOW"
    public var mieruPortRange: String = ""
    public var trustTunnelProtocol: String = "http2"

    // SSH
    public var privateKeyPassphrase: String = ""
    public var hostKey: [String] = []
    public var hostKeyAlgorithms: [String] = []
    public var clientVersion: String = ""

    // SOCKS
    public var socksVersion: String = "5" // "4", "4a", "5"

    // DNSTT / MasterDNS
    public var dnsTunnelDomain: String = ""
    public var dnsTunnelPubKey: String = ""
    public var dnsTunnelResolvers: [String] = []
    public var dnsTunnelTransport: String = "udp" // udp, dot, doh
    public var dnsTunnelMTU: Int = 1232

    // OpenVPN / OpenConnect
    public var ovpnConfig: String = ""
    public var ovpnCipher: String = ""
    public var ovpnAuth: String = ""
    public var openConnectGroup: String = ""
    public var openConnectProtocol: String = "anyconnect"
    public var openConnectServerCertPin: String = ""
    public var openConnectUserAgent: String = ""

    // Xray-specific
    public var xrayFinalMaskJSON: String = ""
    public var xrayVerifyPeerCertByName: String = ""
    public var xrayPqv: String = "" // ML-DSA-65 Reality verify

    // Chain
    public var chainProfileIds: [Int64] = []

    // AutoSelector
    public var autoSelectorGroupIds: [Int64] = []
    public var autoSelectorProfileIds: [Int64] = []
    public var autoSelectorURL: String = "http://cp.cloudflare.com/"
    public var autoSelectorIntervalSec: Int = 300
    public var autoSelectorToleranceMs: Int = 100

    // Custom (sing-box outbound / sing-box full config / Xray outbound / Xray full config)
    public var customKind: String = "outbound" // "outbound", "full", "xray_outbound", "xray_full"
    public var customConfigJSON: String = ""

    // Dial fields
    public var detour: String = ""
    public var tcpFastOpen: Bool = false
    public var tcpMultiPath: Bool = false
    public var domainStrategy: String = ""

    public init(type: OutboundType, name: String = "") {
        self.type = type
        self.name = name
        switch type {
        case .vless, .xrayvless, .trojan, .hysteria, .tuic, .anytls, .naive, .trusttunnel, .masque, .openconnect:
            self.tls.enabled = true
        case .shadowsocks:
            self.method = "aes-256-gcm"
            self.serverPort = 8388
        case .vmess:
            self.method = "auto"
        case .socks:
            self.serverPort = 1080
        case .http:
            self.serverPort = 8080
        case .ssh:
            self.serverPort = 22
        case .wireguard:
            self.serverPort = 51820
        case .openvpn:
            self.serverPort = 1194
        default:
            break
        }
    }

    public func encodeJSON() -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(self),
              let str = String(data: data, encoding: .utf8) else {
            return "{}"
        }
        return str
    }

    public static func decode(type: OutboundType, json: String, fallbackName: String = "") -> OutboundConfig {
        if let data = json.data(using: .utf8),
           var decoded = try? JSONDecoder().decode(OutboundConfig.self, from: data) {
            if decoded.name.isEmpty { decoded.name = fallbackName }
            return decoded
        }
        // Fallback: adopt Throne Desktop / Android raw `outbound_json` dictionary keys gracefully.
        if let data = json.data(using: .utf8),
           let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            return fromThroneDesktopJSON(type: type, dict: dict, fallbackName: fallbackName)
        }
        return OutboundConfig(type: type, name: fallbackName)
    }

    /// Maps Throne Desktop / Android's `outbound_json` structure into `OutboundConfig`
    /// so `.thrbackup` restores from Windows/macOS/Linux/Android work seamlessly.
    public static func fromThroneDesktopJSON(type: OutboundType, dict: [String: Any], fallbackName: String) -> OutboundConfig {
        var cfg = OutboundConfig(type: type, name: (dict["name"] as? String) ?? fallbackName)
        cfg.server = (dict["server"] as? String) ?? (dict["address"] as? String) ?? ""
        if let p = dict["server_port"] as? Int { cfg.serverPort = p }
        else if let p = dict["port"] as? Int { cfg.serverPort = p }
        cfg.uuid = (dict["uuid"] as? String) ?? (dict["id"] as? String) ?? ""
        cfg.username = (dict["username"] as? String) ?? (dict["user"] as? String) ?? ""
        cfg.password = (dict["password"] as? String) ?? (dict["pass"] as? String) ?? (dict["psk"] as? String) ?? ""
        cfg.method = (dict["method"] as? String) ?? (dict["security"] as? String) ?? cfg.method
        cfg.flow = (dict["flow"] as? String) ?? ""
        cfg.encryption = (dict["encryption"] as? String) ?? "none"
        cfg.alterId = (dict["alter_id"] as? Int) ?? 0
        cfg.packetEncoding = (dict["packet_encoding"] as? String) ?? ""
        cfg.plugin = (dict["plugin"] as? String) ?? ""
        cfg.pluginOpts = (dict["plugin_opts"] as? String) ?? ""
        cfg.upMbps = (dict["up_mbps"] as? Int) ?? 0
        cfg.downMbps = (dict["down_mbps"] as? Int) ?? 0
        if let ver = dict["protocol_version"] as? String, ver == "1" { cfg.hysteriaVersion = 1 }
        if let obfs = dict["obfs"] as? [String: Any] {
            cfg.obfsType = (obfs["type"] as? String) ?? ""
            cfg.obfsPassword = (obfs["password"] as? String) ?? ""
        } else if let obfsStr = dict["obfsPassword"] as? String, !obfsStr.isEmpty {
            cfg.obfsType = "salamander"
            cfg.obfsPassword = obfsStr
        }
        if let cc = dict["congestion_control"] as? String { cfg.congestionControl = cc }
        if let ur = dict["udp_relay_mode"] as? String { cfg.udpRelayMode = ur }
        if let la = dict["local_address"] as? [String] { cfg.localAddress = la }
        if let pk = dict["private_key"] as? String { cfg.privateKey = pk }
        if let pub = dict["peer_public_key"] as? String { cfg.peerPublicKey = pub }
        if let psk = dict["pre_shared_key"] as? String { cfg.preSharedKey = psk }
        if let res = dict["reserved"] as? [Int] { cfg.reserved = res }
        if let mtu = dict["mtu"] as? Int, mtu > 0 { cfg.mtu = mtu }
        if let ids = dict["list"] as? [Int64] { cfg.chainProfileIds = ids }
        else if let ids = dict["list"] as? [Int] { cfg.chainProfileIds = ids.map { Int64($0) } }
        if let cs = dict["config"] as? String, !cs.isEmpty {
            cfg.customConfigJSON = cs
            if let csType = dict["cs_type"] as? String {
                cfg.customKind = csType == "full" ? "full" : (csType == "xray_full" ? "xray_full" : "outbound")
            }
        }
        if let tlsDict = dict["tls"] as? [String: Any] {
            cfg.tls.enabled = (tlsDict["enabled"] as? Bool) ?? cfg.tls.enabled
            cfg.tls.serverName = (tlsDict["server_name"] as? String) ?? (tlsDict["sni"] as? String) ?? ""
            cfg.tls.insecure = (tlsDict["insecure"] as? Bool) ?? false
            if let alpn = tlsDict["alpn"] as? [String] { cfg.tls.alpn = alpn }
            if let utls = tlsDict["utls"] as? [String: Any] {
                cfg.tls.utlsFingerprint = (utls["fingerprint"] as? String) ?? ""
            } else if let fp = tlsDict["utls_fingerprint"] as? String {
                cfg.tls.utlsFingerprint = fp
            }
            if let reality = tlsDict["reality"] as? [String: Any] {
                cfg.tls.realityEnabled = (reality["enabled"] as? Bool) ?? false
                cfg.tls.realityPublicKey = (reality["public_key"] as? String) ?? ""
                cfg.tls.realityShortId = (reality["short_id"] as? String) ?? ""
            }
        }
        if let tr = dict["transport"] as? [String: Any] {
            cfg.transport.type = (tr["type"] as? String) ?? ""
            cfg.transport.path = (tr["path"] as? String) ?? ""
            cfg.transport.serviceName = (tr["service_name"] as? String) ?? ""
            if let host = tr["host"] as? String { cfg.transport.host = host }
            else if let hosts = tr["host"] as? [String], let first = hosts.first { cfg.transport.host = first }
            if let headers = tr["headers"] as? [String: String] { cfg.transport.headers = headers }
        }
        return cfg
    }
}
