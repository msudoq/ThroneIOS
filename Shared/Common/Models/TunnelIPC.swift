import Foundation

public enum TunnelConnectionState: String, Codable, Sendable {
    case disconnected
    case connecting
    case connected
    case reasserting
    case disconnecting
    case error
}

public struct TunnelStatusSnapshot: Codable, Sendable {
    public var state: TunnelConnectionState
    public var activeProfileId: Int64
    public var activeProfileName: String
    public var activeProfileType: String
    public var activeRouteName: String
    public var connectedAt: TimeInterval
    public var uplinkBytesPerSec: Int64
    public var downlinkBytesPerSec: Int64
    public var uplinkTotalBytes: Int64
    public var downlinkTotalBytes: Int64
    public var connectionsCount: Int32
    public var memoryBytes: Int64
    public var clashMode: String
    public var clashModes: [String]
    public var clashAPIPort: Int
    public var clashAPISecret: String
    public var lastError: String

    public init(
        state: TunnelConnectionState = .disconnected,
        activeProfileId: Int64 = -1,
        activeProfileName: String = "",
        activeProfileType: String = "",
        activeRouteName: String = "Default",
        connectedAt: TimeInterval = 0,
        uplinkBytesPerSec: Int64 = 0,
        downlinkBytesPerSec: Int64 = 0,
        uplinkTotalBytes: Int64 = 0,
        downlinkTotalBytes: Int64 = 0,
        connectionsCount: Int32 = 0,
        memoryBytes: Int64 = 0,
        clashMode: String = "rule",
        clashModes: [String] = ["rule", "global", "direct"],
        clashAPIPort: Int = 0,
        clashAPISecret: String = "",
        lastError: String = ""
    ) {
        self.state = state
        self.activeProfileId = activeProfileId
        self.activeProfileName = activeProfileName
        self.activeProfileType = activeProfileType
        self.activeRouteName = activeRouteName
        self.connectedAt = connectedAt
        self.uplinkBytesPerSec = uplinkBytesPerSec
        self.downlinkBytesPerSec = downlinkBytesPerSec
        self.uplinkTotalBytes = uplinkTotalBytes
        self.downlinkTotalBytes = downlinkTotalBytes
        self.connectionsCount = connectionsCount
        self.memoryBytes = memoryBytes
        self.clashMode = clashMode
        self.clashModes = clashModes
        self.clashAPIPort = clashAPIPort
        self.clashAPISecret = clashAPISecret
        self.lastError = lastError
    }
}

public struct OutboundGroupItemInfo: Codable, Identifiable, Sendable {
    public var id: String { tag }
    public var tag: String
    public var type: String
    public var urlTestDelay: Int32
    public var urlTestTime: Int64

    public init(tag: String, type: String, urlTestDelay: Int32, urlTestTime: Int64) {
        self.tag = tag
        self.type = type
        self.urlTestDelay = urlTestDelay
        self.urlTestTime = urlTestTime
    }
}

public struct OutboundGroupInfo: Codable, Identifiable, Sendable {
    public var id: String { tag }
    public var tag: String
    public var type: String
    public var selected: String
    public var selectable: Bool
    public var items: [OutboundGroupItemInfo]

    public init(tag: String, type: String, selected: String, selectable: Bool, items: [OutboundGroupItemInfo]) {
        self.tag = tag
        self.type = type
        self.selected = selected
        self.selectable = selectable
        self.items = items
    }
}

public struct AutoSelectorMemberInfo: Codable, Identifiable, Sendable {
    public var id: String { tag }
    public var tag: String
    public var state: String
    public var delayMs: Int32
    public var consecutiveFailures: Int32
    public var pinned: Bool

    public init(tag: String, state: String, delayMs: Int32, consecutiveFailures: Int32, pinned: Bool) {
        self.tag = tag
        self.state = state
        self.delayMs = delayMs
        self.consecutiveFailures = consecutiveFailures
        self.pinned = pinned
    }
}

public struct AutoSelectorStatusInfo: Codable, Identifiable, Sendable {
    public var id: String { tag }
    public var tag: String
    public var currentMember: String
    public var pinnedMember: String
    public var suspended: Bool
    public var members: [AutoSelectorMemberInfo]

    public init(
        tag: String,
        currentMember: String,
        pinnedMember: String,
        suspended: Bool,
        members: [AutoSelectorMemberInfo]
    ) {
        self.tag = tag
        self.currentMember = currentMember
        self.pinnedMember = pinnedMember
        self.suspended = suspended
        self.members = members
    }
}

public struct RouteTestResultInfo: Codable, Sendable {
    public var matchedRuleIndex: Int32
    public var outboundTag: String
    public var action: String
    public var summary: String

    public init(matchedRuleIndex: Int32, outboundTag: String, action: String, summary: String) {
        self.matchedRuleIndex = matchedRuleIndex
        self.outboundTag = outboundTag
        self.action = action
        self.summary = summary
    }
}

public enum TunnelIPCMessage: Codable, Sendable {
    case status
    case logs(maxLines: Int)
    case clearLogs
    case groups
    case selectOutbound(groupTag: String, outboundTag: String)
    case urlTestGroup(groupTag: String)
    case setClashMode(mode: String)
    case autoSelectors
    case autoSelectorAction(tag: String, action: String, member: String)
    case testRoute(domain: String, ip: String, port: Int32, network: String)
    case vpnAuthStatus
    case submitVPNChallenge(tag: String, id: String, answerJSON: String)
    case cancelVPNChallenge(tag: String, id: String)
    case resetNetwork
    case freeMemory
}

public struct TunnelIPCResponse: Codable, Sendable {
    public var ok: Bool
    public var error: String?
    public var status: TunnelStatusSnapshot?
    public var logs: [String]?
    public var groups: [OutboundGroupInfo]?
    public var autoSelectors: [AutoSelectorStatusInfo]?
    public var routeTest: RouteTestResultInfo?
    public var rawJSON: String?

    public init(
        ok: Bool = true,
        error: String? = nil,
        status: TunnelStatusSnapshot? = nil,
        logs: [String]? = nil,
        groups: [OutboundGroupInfo]? = nil,
        autoSelectors: [AutoSelectorStatusInfo]? = nil,
        routeTest: RouteTestResultInfo? = nil,
        rawJSON: String? = nil
    ) {
        self.ok = ok
        self.error = error
        self.status = status
        self.logs = logs
        self.groups = groups
        self.autoSelectors = autoSelectors
        self.routeTest = routeTest
        self.rawJSON = rawJSON
    }
}

public enum SharedTunnelStateStore {
    private static let snapshotKey = "throne.shared.tunnelSnapshot"
    private static let activeProfileIdKey = "throne.shared.activeProfileId"
    private static let activeRouteIdKey = "throne.shared.activeRouteId"
    private static let pendingStartKey = "throne.shared.pendingStart"

    public static func saveSnapshot(_ snapshot: TunnelStatusSnapshot) {
        guard let data = try? JSONEncoder().encode(snapshot) else { return }
        AppEnvironment.sharedDefaults.set(data, forKey: snapshotKey)
    }

    public static func loadSnapshot() -> TunnelStatusSnapshot {
        guard let data = AppEnvironment.sharedDefaults.data(forKey: snapshotKey),
              let snap = try? JSONDecoder().decode(TunnelStatusSnapshot.self, from: data) else {
            return TunnelStatusSnapshot()
        }
        return snap
    }

    public static var activeProfileId: Int64 {
        get { Int64(AppEnvironment.sharedDefaults.integer(forKey: activeProfileIdKey)) }
        set { AppEnvironment.sharedDefaults.set(Int(newValue), forKey: activeProfileIdKey) }
    }

    public static var activeRouteId: Int64 {
        get {
            let v = AppEnvironment.sharedDefaults.integer(forKey: activeRouteIdKey)
            return v > 0 ? Int64(v) : 1
        }
        set { AppEnvironment.sharedDefaults.set(Int(newValue), forKey: activeRouteIdKey) }
    }

    public static var pendingConfigJSON: String? {
        get { AppEnvironment.sharedDefaults.string(forKey: pendingStartKey) }
        set { AppEnvironment.sharedDefaults.set(newValue, forKey: pendingStartKey) }
    }
}
