import Combine
import Foundation
import NetworkExtension

public enum TunnelControllerError: Error, LocalizedError {
    case tunnelNotConfigured
    case missingActiveProfile
    case invalidIPCResponse

    public var errorDescription: String? {
        switch self {
        case .tunnelNotConfigured: return "VPN configuration is not installed"
        case .missingActiveProfile: return "No active proxy profile selected"
        case .invalidIPCResponse: return "Invalid response from PacketTunnel extension"
        }
    }
}

/// Manages `NETunnelProviderManager`, VPN lifecycle, On-Demand rules, and `sendProviderMessage` IPC
/// between `ThroneApp` / `ThroneWidget` and `PacketTunnel`.
public final class VPNTunnelController: ObservableObject, @unchecked Sendable {
    public static let shared = VPNTunnelController()

    @Published public var status: NEVPNStatus = .disconnected
    @Published public var snapshot: TunnelStatusSnapshot = SharedTunnelStateStore.loadSnapshot()
    @Published public var lastError: String = ""

    private var statusObserver: NSObjectProtocol?

    private init() {
        statusObserver = NotificationCenter.default.addObserver(
            forName: .NEVPNStatusDidChange,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            guard let self,
                  let conn = notification.object as? NEVPNConnection else { return }
            self.status = conn.status
            self.snapshot = SharedTunnelStateStore.loadSnapshot()
        }
    }

    deinit {
        if let statusObserver {
            NotificationCenter.default.removeObserver(statusObserver)
        }
    }

    // MARK: - Manager Setup

    public func findManager() async throws -> NETunnelProviderManager? {
        let managers = try await NETunnelProviderManager.loadAllFromPreferences()
        return managers.first { mgr in
            (mgr.protocolConfiguration as? NETunnelProviderProtocol)?.providerBundleIdentifier == AppEnvironment.tunnelBundleIdentifier
        } ?? managers.first
    }

    public func loadOrCreateManager(settings: ThroneSettings) async throws -> NETunnelProviderManager {
        let manager = try await findManager() ?? NETunnelProviderManager()
        let proto = (manager.protocolConfiguration as? NETunnelProviderProtocol) ?? NETunnelProviderProtocol()
        proto.providerBundleIdentifier = AppEnvironment.tunnelBundleIdentifier
        proto.serverAddress = "Throne"
        proto.includeAllNetworks = settings.includeAllNetworks
        proto.excludeLocalNetworks = settings.excludeLocalNetworks

        manager.protocolConfiguration = proto
        manager.localizedDescription = "Throne"
        manager.isEnabled = true
        manager.isOnDemandEnabled = settings.onDemandEnabled
        if settings.onDemandEnabled {
            var rules: [NEOnDemandRule] = []
            if settings.onDemandWiFi {
                let wifi = NEOnDemandRuleConnect()
                wifi.interfaceTypeMatch = .wiFi
                rules.append(wifi)
            }
            if settings.onDemandCellular {
                let cell = NEOnDemandRuleConnect()
                cell.interfaceTypeMatch = .cellular
                rules.append(cell)
            }
            if rules.isEmpty {
                rules.append(NEOnDemandRuleConnect())
            }
            manager.onDemandRules = rules
        } else {
            manager.onDemandRules = []
        }

        try await manager.saveToPreferences()
        try await manager.loadFromPreferences()
        await MainActor.run {
            self.status = manager.connection.status
        }
        return manager
    }

    public func syncStateFromSystem() async {
        do {
            if let manager = try await findManager() {
                let currentStatus = manager.connection.status
                await MainActor.run {
                    self.status = currentStatus
                    self.snapshot = SharedTunnelStateStore.loadSnapshot()
                }
            }
        } catch {
            await MainActor.run {
                self.snapshot = SharedTunnelStateStore.loadSnapshot()
            }
        }
    }

    // MARK: - Start / Stop / Toggle

    public func startTunnel(
        profile: ProxyProfile,
        routeProfile: RouteProfile,
        settings: ThroneSettings,
        allProfiles: [ProxyProfile]
    ) async throws {
        let built = try SingBoxConfigBuilder.build(
            profile: profile,
            routeProfile: routeProfile,
            settings: settings,
            allProfiles: allProfiles,
            tunMode: true
        )

        try built.singBoxJSON.write(to: AppEnvironment.activeConfigURL, atomically: true, encoding: .utf8)
        if let xrayJSON = built.xrayJSON {
            try xrayJSON.write(to: AppEnvironment.activeXrayConfigURL, atomically: true, encoding: .utf8)
        } else {
            try? FileManager.default.removeItem(at: AppEnvironment.activeXrayConfigURL)
        }

        SharedTunnelStateStore.activeProfileId = profile.id
        SharedTunnelStateStore.activeRouteId = routeProfile.id
        let connectingSnap = TunnelStatusSnapshot(
            state: .connecting,
            activeProfileId: profile.id,
            activeProfileName: profile.name,
            activeProfileType: profile.type.displayName,
            activeRouteName: routeProfile.name,
            clashAPIPort: settings.clashAPIPort,
            clashAPISecret: settings.clashAPISecret
        )
        SharedTunnelStateStore.saveSnapshot(connectingSnap)

        let manager = try await loadOrCreateManager(settings: settings)
        let options: [String: NSObject] = [
            "profileId": NSNumber(value: profile.id),
            "routeId": NSNumber(value: routeProfile.id)
        ]

        try manager.connection.startVPNTunnel(options: options)
        await MainActor.run {
            self.status = manager.connection.status
            self.snapshot = connectingSnap
            self.lastError = ""
        }
    }

    public func stopTunnel() async {
        guard let manager = try? await findManager() else { return }
        manager.connection.stopVPNTunnel()
        await MainActor.run {
            self.status = manager.connection.status
        }
    }

    public func toggleTunnel() async throws {
        if let manager = try await findManager() {
            let st = manager.connection.status
            if st == .connected || st == .connecting || st == .reasserting {
                manager.connection.stopVPNTunnel()
                return
            }
        }
        let db = ThroneDatabase.shared
        let settings = db.loadSettings()
        let allProfiles = try db.fetchProfiles()
        let activeId = SharedTunnelStateStore.activeProfileId
        guard let profile = allProfiles.first(where: { $0.id == activeId }) ?? allProfiles.first else {
            throw TunnelControllerError.missingActiveProfile
        }
        let routeId = SharedTunnelStateStore.activeRouteId
        let routeProfile: RouteProfile
        if let fetched = try db.fetchRouteProfile(id: routeId) {
            routeProfile = fetched
        } else if let first = try db.fetchRouteProfiles().first {
            routeProfile = first
        } else {
            routeProfile = RoutePresets.bypassLanAndRU()
        }
        try await startTunnel(profile: profile, routeProfile: routeProfile, settings: settings, allProfiles: allProfiles)
    }

    // MARK: - Provider IPC

    public func sendIPC(_ message: TunnelIPCMessage) async throws -> TunnelIPCResponse {
        guard let manager = try await findManager(),
              let session = manager.connection as? NETunnelProviderSession else {
            throw TunnelControllerError.tunnelNotConfigured
        }
        let payload = try JSONEncoder().encode(message)
        let responseData: Data? = try await withCheckedThrowingContinuation { continuation in
            do {
                try session.sendProviderMessage(payload) { data in
                    continuation.resume(returning: data)
                }
            } catch {
                continuation.resume(throwing: error)
            }
        }
        guard let responseData,
              let decoded = try? JSONDecoder().decode(TunnelIPCResponse.self, from: responseData) else {
            throw TunnelControllerError.invalidIPCResponse
        }
        if let err = decoded.error, !err.isEmpty {
            await MainActor.run { self.lastError = err }
        }
        return decoded
    }

    public func refreshStatus() async -> TunnelStatusSnapshot? {
        guard let resp = try? await sendIPC(.status), let snap = resp.status else { return nil }
        await MainActor.run { self.snapshot = snap }
        return snap
    }

    public func fetchLogs(maxLines: Int = 500) async throws -> [String] {
        try await sendIPC(.logs(maxLines: maxLines)).logs ?? []
    }

    public func clearLogs() async throws {
        _ = try await sendIPC(.clearLogs)
    }

    public func fetchOutboundGroups() async throws -> [OutboundGroupInfo] {
        try await sendIPC(.groups).groups ?? []
    }

    public func selectOutbound(groupTag: String, outboundTag: String) async throws {
        _ = try await sendIPC(.selectOutbound(groupTag: groupTag, outboundTag: outboundTag))
    }

    public func urlTestGroup(_ groupTag: String) async throws {
        _ = try await sendIPC(.urlTestGroup(groupTag: groupTag))
    }

    public func setClashMode(_ mode: String) async throws {
        _ = try await sendIPC(.setClashMode(mode: mode))
    }

    public func fetchAutoSelectors() async throws -> [AutoSelectorStatusInfo] {
        try await sendIPC(.autoSelectors).autoSelectors ?? []
    }

    public func autoSelectorAction(tag: String, action: String, member: String = "") async throws {
        _ = try await sendIPC(.autoSelectorAction(tag: tag, action: action, member: member))
    }

    public func testRoute(domain: String, ip: String, port: Int32, network: String) async throws -> RouteTestResultInfo? {
        try await sendIPC(.testRoute(domain: domain, ip: ip, port: port, network: network)).routeTest
    }

    public func fetchVPNAuthStatus() async throws -> String {
        try await sendIPC(.vpnAuthStatus).rawJSON ?? "[]"
    }

    public func submitVPNChallenge(tag: String, id: String, answerJSON: String) async throws {
        _ = try await sendIPC(.submitVPNChallenge(tag: tag, id: id, answerJSON: answerJSON))
    }

    public func cancelVPNChallenge(tag: String, id: String) async throws {
        _ = try await sendIPC(.cancelVPNChallenge(tag: tag, id: id))
    }

    public func resetNetwork() async throws {
        _ = try await sendIPC(.resetNetwork)
    }

    public func freeMemory() async throws {
        _ = try await sendIPC(.freeMemory)
    }
}
