import Foundation

public enum OutboundIds {
    public static let proxy: Int64 = -1
    public static let direct: Int64 = -2
    public static let block: Int64 = -3
    public static let warpBypass: Int64 = -4

    public static func toName(_ id: Int64) -> String {
        switch id {
        case proxy: return "proxy"
        case direct: return "direct"
        case block: return "block"
        case warpBypass: return "warp-bypass"
        default: return "profile-\(id)"
        }
    }

    public static func fromName(_ name: String) -> Int64? {
        switch name.lowercased() {
        case "proxy": return proxy
        case "direct": return direct
        case "block", "reject": return block
        case "warp-bypass": return warpBypass
        default: return nil
        }
    }
}

public struct SubMetadata: Codable, Equatable, Sendable {
    public var upload: Int64 = 0
    public var download: Int64 = 0
    public var total: Int64 = 0
    public var expire: Int64 = 0
    public var webPageURL: String = ""
    public var updateIntervalHours: Int = 0
    public var announce: String = ""

    public init() {}

    public var usedBytes: Int64 {
        let (sum, overflow) = upload.addingReportingOverflow(download)
        return overflow ? Int64.max : sum
    }
    public var remainingBytes: Int64 { max(0, total - usedBytes) }
    public var usageFraction: Double {
        guard total > 0 else { return 0 }
        return min(1.0, Double(usedBytes) / Double(total))
    }

    public static func parseHeader(_ header: String) -> SubMetadata {
        var meta = SubMetadata()
        for pair in header.split(separator: ";") {
            let parts = pair.split(separator: "=", maxSplits: 1)
            guard parts.count == 2 else { continue }
            let key = parts[0].trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let val = parts[1].trimmingCharacters(in: .whitespacesAndNewlines)
            // Providers sometimes send decimals or an unlimited quota outside Int64.
            guard let value = Int64(val) ?? Double(val).flatMap({ Int64(exactly: $0.rounded(.towardZero)) }),
                  value >= 0 else { continue }
            switch key {
            case "upload": meta.upload = value
            case "download": meta.download = value
            case "total": meta.total = value
            case "expire": meta.expire = value
            default: break
            }
        }
        return meta
    }
}

public struct ProxyGroup: Identifiable, Codable, Equatable, Sendable {
    public var id: Int64
    public var name: String
    public var archive: Bool
    public var skipAutoUpdate: Bool
    public var url: String
    public var info: String
    public var subLastUpdate: Int64
    public var frontProxyId: Int64
    public var landingProxyId: Int64
    public var routeId: Int64
    public var autoClearUnavailable: Bool
    public var sortMethod: Int
    public var sortDescending: Bool
    public var pinnedIds: [Int64]
    public var customOrderIds: [Int64]
    public var subMetadata: SubMetadata
    public var displayOrder: Int
    public var createdAt: Int64
    public var updatedAt: Int64

    public var isSubscription: Bool { !url.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    public init(
        id: Int64 = -1,
        name: String = "Default",
        archive: Bool = false,
        skipAutoUpdate: Bool = false,
        url: String = "",
        info: String = "",
        subLastUpdate: Int64 = 0,
        frontProxyId: Int64 = -1,
        landingProxyId: Int64 = -1,
        routeId: Int64 = -1,
        autoClearUnavailable: Bool = false,
        sortMethod: Int = 0,
        sortDescending: Bool = false,
        pinnedIds: [Int64] = [],
        customOrderIds: [Int64] = [],
        subMetadata: SubMetadata = SubMetadata(),
        displayOrder: Int = 0,
        createdAt: Int64 = Int64(Date().timeIntervalSince1970),
        updatedAt: Int64 = Int64(Date().timeIntervalSince1970)
    ) {
        self.id = id
        self.name = name
        self.archive = archive
        self.skipAutoUpdate = skipAutoUpdate
        self.url = url
        self.info = info
        self.subLastUpdate = subLastUpdate
        self.frontProxyId = frontProxyId
        self.landingProxyId = landingProxyId
        self.routeId = routeId
        self.autoClearUnavailable = autoClearUnavailable
        self.sortMethod = sortMethod
        self.sortDescending = sortDescending
        self.pinnedIds = pinnedIds
        self.customOrderIds = customOrderIds
        self.subMetadata = subMetadata
        self.displayOrder = displayOrder
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }
}

public struct ProxyProfile: Identifiable, Codable, Equatable, Sendable {
    public var id: Int64
    public var type: OutboundType
    public var name: String
    public var groupId: Int64
    public var latency: Int
    public var latencyAt: Int64
    public var downloadSpeed: String
    public var uploadSpeed: String
    public var testCountry: String
    public var ipOut: String
    public var outboundJSON: String
    public var trafficDown: Int64
    public var trafficUp: Int64
    public var endpointJSON: String
    public var serviceChecks: String
    public var createdAt: Int64
    public var updatedAt: Int64

    public init(
        id: Int64 = 0,
        type: OutboundType,
        name: String,
        groupId: Int64 = 0,
        latency: Int = 0,
        latencyAt: Int64 = 0,
        downloadSpeed: String = "",
        uploadSpeed: String = "",
        testCountry: String = "",
        ipOut: String = "",
        outboundJSON: String = "{}",
        trafficDown: Int64 = 0,
        trafficUp: Int64 = 0,
        endpointJSON: String = "{}",
        serviceChecks: String = "",
        createdAt: Int64 = Int64(Date().timeIntervalSince1970),
        updatedAt: Int64 = Int64(Date().timeIntervalSince1970)
    ) {
        self.id = id
        self.type = type
        self.name = name
        self.groupId = groupId
        self.latency = latency
        self.latencyAt = latencyAt
        self.downloadSpeed = downloadSpeed
        self.uploadSpeed = uploadSpeed
        self.testCountry = testCountry
        self.ipOut = ipOut
        self.outboundJSON = outboundJSON
        self.trafficDown = trafficDown
        self.trafficUp = trafficUp
        self.endpointJSON = endpointJSON
        self.serviceChecks = serviceChecks
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    public var config: OutboundConfig {
        get { OutboundConfig.decode(type: type, json: outboundJSON, fallbackName: name) }
        set {
            type = newValue.type
            if !newValue.name.isEmpty { name = newValue.name }
            outboundJSON = newValue.encodeJSON()
        }
    }

    public var displayAddress: String {
        let cfg = config
        if !cfg.server.isEmpty {
            return cfg.serverPort > 0 ? "\(cfg.server):\(cfg.serverPort)" : cfg.server
        }
        return type.displayName
    }
}

public struct RouteRule: Identifiable, Codable, Equatable, Sendable {
    public var id: UUID = UUID()
    public var ruleOrder: Int = 0
    public var name: String = ""
    public var type: Int = 0
    public var ipVersion: String = ""
    public var network: String = ""
    public var protocolNames: String = ""
    public var inbound: [String] = []
    public var domain: [String] = []
    public var domainSuffix: [String] = []
    public var domainKeyword: [String] = []
    public var domainRegex: [String] = []
    public var sourceIPCIDR: [String] = []
    public var sourceIPIsPrivate: Bool = false
    public var ipCIDR: [String] = []
    public var ipIsPrivate: Bool = false
    public var sourcePort: [String] = []
    public var sourcePortRange: [String] = []
    public var port: [String] = []
    public var portRange: [String] = []
    public var ruleSet: [String] = []
    public var invert: Bool = false
    public var outboundId: Int64 = OutboundIds.proxy
    public var action: String = "route"
    public var rejectMethod: String = ""
    public var noDrop: Bool = false
    public var overrideAddress: String = ""
    public var overridePort: String = ""
    public var sniffers: [String] = []
    public var sniffOverrideDest: Bool = false
    public var strategy: String = ""
    public var wifiSSID: [String] = []
    public var wifiBSSID: [String] = []
    public var tlsFragment: Bool = false
    public var tlsFragmentFallbackDelay: String = ""
    public var tlsRecordFragment: Bool = false
    public var disabled: Bool = false
    public var networkType: [String] = []
    public var networkIsExpensive: Bool = false

    public init() {}

    public var isEmptyMatchers: Bool {
        ipVersion.isEmpty && network.isEmpty && protocolNames.isEmpty &&
        inbound.isEmpty && domain.isEmpty && domainSuffix.isEmpty &&
        domainKeyword.isEmpty && domainRegex.isEmpty && sourceIPCIDR.isEmpty &&
        !sourceIPIsPrivate && ipCIDR.isEmpty && !ipIsPrivate &&
        sourcePort.isEmpty && sourcePortRange.isEmpty && port.isEmpty &&
        portRange.isEmpty && ruleSet.isEmpty && wifiSSID.isEmpty &&
        wifiBSSID.isEmpty && networkType.isEmpty && !networkIsExpensive
    }
}

public struct RouteDNS: Codable, Equatable, Sendable {
    public var remoteDNS: String = "https://8.8.8.8/dns-query"
    public var directDNS: String = "https://223.5.5.5/dns-query"
    public var finalOut: String = "remote"
    public var enableFakeDNS: Bool = false
    public var disableIPv6: Bool = false

    public init() {}
}

public struct RouteProfile: Identifiable, Codable, Equatable, Sendable {
    public var id: Int64 = 0
    public var name: String = "Default"
    public var defaultOutboundId: Int64 = OutboundIds.proxy
    public var isRaw: Bool = false
    public var rawRoute: String = ""
    public var preventModifications: Bool = false
    public var isRemote: Bool = false
    public var remoteURL: String = ""
    public var autoUpdate: Bool = false
    public var remoteLastUpdate: Int64 = 0
    public var customDNS: Bool = false
    public var dnsJSON: String = ""
    public var sourceGroupId: Int64 = -1
    public var displayOrder: Int = 0
    public var rules: [RouteRule] = []
    public var createdAt: Int64 = Int64(Date().timeIntervalSince1970)
    public var updatedAt: Int64 = Int64(Date().timeIntervalSince1970)

    public init() {}
}

public struct OTPProfile: Identifiable, Codable, Equatable, Sendable {
    public var id: Int64 = 0
    public var name: String = ""
    public var issuer: String = ""
    public var secret: String = ""
    public var algorithm: Int = 0
    public var type: Int = 0
    public var digits: Int = 6
    public var period: Int = 30
    public var counter: Int64 = 0
    public var sortOrder: Int = 0

    public init() {}
}

public struct IPListItem: Identifiable, Codable, Equatable, Sendable {
    public var id: Int64 = 0
    public var name: String = ""
    public var role: Int = 0
    public var sourceKind: Int = 0
    public var source: String = ""
    public var autoUpdate: Bool = false
    public var updateInterval: Int = 1440
    public var lastUpdate: Int64 = 0
    public var lastError: String = ""
    public var sortOrder: Int = 0
    public var entriesCount: Int = 0

    public init() {}
}

public struct IPListEntryItem: Identifiable, Codable, Equatable, Sendable {
    public var id: String { "\(cidr):\(port)" }
    public var cidr: String
    public var port: Int
    public var latencyMs: Int
    public var lossPct: Double?

    public init(cidr: String, port: Int = 0, latencyMs: Int = 0, lossPct: Double? = nil) {
        self.cidr = cidr
        self.port = port
        self.latencyMs = latencyMs
        self.lossPct = lossPct
    }
}

/// Typed Throne settings backed by the `settings` table in `throne.db` (compatible with Throne Desktop & Android).
public struct ThroneSettings: Codable, Equatable, Sendable {
    // General & UI
    public var currentGroupId: Int64 = 0
    public var currentRouteId: Int64 = 1
    public var rememberEnable: Bool = false
    public var appLanguage: String = "system" // "system", "ru", "en"
    public var appTheme: String = "system"    // "system", "light", "dark"
    public var showAddressInList: Bool = true
    public var compactProfileRows: Bool = false
    public var skipDeleteConfirmation: Bool = false

    // VPN / TUN (iOS NetworkExtension tuned)
    public var vpnMTU: Int = 9000
    public var vpnIPv6: Bool = false
    public var tunIPv4CIDR: String = "172.19.0.1/24"
    public var tunIPv6CIDR: String = "fdfe:dcba:9876::1/96"
    public var strictRoute: Bool = false
    public var autoRoute: Bool = true
    public var disablePrivateRangeBypass: Bool = false
    public var privateRanges: [String] = [
        "10.0.0.0/8", "172.16.0.0/12", "192.168.0.0/16", "169.254.0.0/16", "224.0.0.0/4",
        "fc00::/7", "fe80::/10", "ff00::/8"
    ]
    public var includeAllNetworks: Bool = false
    public var excludeLocalNetworks: Bool = true
    public var appendHTTPProxy: Bool = false
    public var onDemandEnabled: Bool = false
    public var onDemandWiFi: Bool = true
    public var onDemandCellular: Bool = true
    public var resetOnNetworkChange: Bool = true
    public var iosMemoryLimitMB: Int = 38

    // Inbound
    public var disableMixedInbound: Bool = false
    public var inboundAddress: String = "127.0.0.1"
    public var inboundPort: Int = 2080
    public var inboundAuth: Bool = false
    public var inboundUser: String = ""
    public var inboundPass: String = ""

    // Routing & DNS
    public var domainStrategy: String = ""
    public var outboundDomainStrategy: String = ""
    public var rulesetMirror: Int = 1 // 0 GitHub, 1 jsDelivr, 2 Gcore, 3 Quantil, 4 Fastly, 5 CDN
    public var adblockEnable: Bool = false
    public var remoteDNS: String = "https://8.8.8.8/dns-query"
    public var directDNS: String = "https://1.1.1.1/dns-query"
    public var underlyingDNS: String = ""
    public var dnsFinalOut: String = "remote"
    public var enableDNSRouting: Bool = true
    public var fakeDNS: Bool = false
    public var fakeIPDisableIPv6: Bool = false
    public var dnsCacheCapacity: Int = 4096
    public var dnsDisableCache: Bool = false
    public var dnsReverseMapping: Bool = false
    public var dnsPredefinedEnable: Bool = true
    public var dnsPredefinedRules: [String] = ["127.0.0.1 localhost"]
    public var useCustomDNSObject: Bool = false
    public var customDNSObjectJSON: String = ""

    // Core, Clash API & Xray
    public var logLevel: String = "warn"
    public var xrayLogLevel: String = "warning"
    public var enableStats: Bool = true
    public var clashAPIPort: Int = 9091
    public var clashAPIListenAddr: String = "127.0.0.1"
    public var clashAPISecret: String = ""
    public var xrayVlessPreference: Int = 1 // 0 XHTTP only, 1 XHTTP+Reality, 2 All VLESS
    public var xrayLazyStart: Bool = true
    public var xrayIdleSeconds: Int = 120
    public var xrayUseSystemCA: Bool = false
    public var skipCertVerify: Bool = false
    public var useMozillaCerts: Bool = false
    public var enableNTP: Bool = false
    public var ntpServer: String = "time.apple.com"
    public var ntpPort: Int = 123

    // Presets (Mux, uTLS, Fragment)
    public var muxDefaultOn: Bool = false
    public var muxProtocol: String = "smux"
    public var muxMaxConnections: Int = 4
    public var muxMinStreams: Int = 4
    public var muxPadding: Bool = false
    public var utlsFingerprint: String = "chrome"
    public var fragmentDefaultOn: Bool = false
    public var fragmentSize: String = "10-100"
    public var fragmentSleep: String = "2-5"

    // Exit Through / WARP
    public var exitThrough: String = "server" // "server" or "warp"
    public var warpMode: String = "wireguard" // "wireguard", "masque", "amnezia"
    public var warpEndpoint: String = "engage.cloudflareclient.com:2408"
    public var warpPrivateKey: String = ""
    public var warpPublicKey: String = "bmXOC+F1FxEMF9dyiK2H5/1SUtzH0JuVo51h2wPfgyo="
    public var warpInterfaceAddrs: [String] = []
    public var warpReserved: [String] = []
    public var warpAmneziaPackets: [String] = []
    public var warpMasqueEndpoint: String = ""
    public var warpMasquePrivateKey: String = ""
    public var warpMasquePeerPublicKey: String = ""
    public var warpMasqueInterfaceAddrs: [String] = []
    public var warpMasqueSNI: String = "consumer-masque.cloudflareclient.com"

    // Testing & Subscriptions
    public var testURL: String = "http://cp.cloudflare.com/"
    public var urlTestTimeoutMs: Int = 5000
    public var testConcurrent: Int = 8
    public var speedTestMode: Int = 0
    public var speedTestTimeoutMs: Int = 8000
    public var simpleDownloadURL: String = "http://cachefly.cachefly.net/5mb.test"
    public var exitCountryLookup: Bool = true
    public var userAgent: String = "Throne/1.0 (iOS)"
    public var subAutoUpdateMinutes: Int = -30
    public var subClearBeforeUpdate: Bool = false
    public var subSendHWID: Bool = false
    public var subCustomHWIDParams: String = ""
    public var subInsecure: Bool = false
    public var logExportRedact: Bool = true
    public var autoBackupIntervalDays: Int = 0
    public var lastAutoBackupAt: Int64 = 0

    public init() {}
}
