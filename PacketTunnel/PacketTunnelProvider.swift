import Foundation
import NetworkExtension
import ThroneCore

private final class TunnelVPNStatusListener: NSObject, MobileVPNStatusListenerProtocol {
    private let onUpdate: (String) -> Void
    init(_ onUpdate: @escaping (String) -> Void) {
        self.onUpdate = onUpdate
        super.init()
    }
    func onVPNStatus(_ statusJSON: String?) {
        if let statusJSON { onUpdate(statusJSON) }
    }
}

/// Full iOS `NEPacketTunnelProvider` hosting `ThroneCore` (`sing-box` + lazy `Xray`)
/// with Jetsam memory protection, `NWPathMonitor` network reset, stats tracking, and IPC handling.
public final class PacketTunnelProvider: NEPacketTunnelProvider {
    private let logBuffer = TunnelLogBuffer()
    private var platformInterface: TunnelPlatformInterface?
    private var coreInstance: MobileInstance?
    private var statsTimer: DispatchSourceTimer?
    private var memoryPressureSource: DispatchSourceMemoryPressure?
    private var vpnStatusListener: TunnelVPNStatusListener?
    private let stateLock = NSLock()

    private var activeProfileId: Int64 = -1
    private var activeProfileName: String = ""
    private var activeProfileType: String = ""
    private var activeRouteName: String = "Default"
    private var clashAPIPort: Int = 9091
    private var clashAPISecret: String = ""
    private var connectedAt: TimeInterval = 0
    private var lastUplinkTotal: Int64 = 0
    private var lastDownlinkTotal: Int64 = 0
    private var lastTrafficFlushAt: TimeInterval = 0
    private var latestVPNStatusJSON: String = "[]"

    public override func startTunnel(options: [String: NSObject]?, completionHandler: @escaping (Error?) -> Void) {
        let db = ThroneDatabase.shared
        let settings = db.loadSettings()

        CoreVersionInfo.configureRuntime(
            underNetworkExtension: true,
            includeAllNetworks: settings.includeAllNetworks,
            memoryLimitMB: Int32(settings.iosMemoryLimitMB)
        )
        MobileSetLogSink(logBuffer)

        let setupOptions = MobileSetupOptions()
        setupOptions.basePath = AppEnvironment.coreBaseDirectory.path
        setupOptions.workingPath = AppEnvironment.coreWorkingDirectory.path
        setupOptions.tempPath = AppEnvironment.coreTempDirectory.path
        setupOptions.logMaxLines = 1000
        setupOptions.debug = (settings.logLevel == "debug" || settings.logLevel == "trace")

        var setupError: NSError?
        MobileSetup(setupOptions, &setupError)
        if let setupError {
            persistErrorSnapshot(setupError.localizedDescription)
            completionHandler(setupError)
            return
        }

        do {
            let resolved = try resolveRuntimeConfig(options: options, db: db, settings: settings)
            let pInterface = TunnelPlatformInterface(provider: self, logBuffer: logBuffer)
            pInterface.onNetworkChanged = { [weak self] ifaceName in
                guard let self else { return }
                self.logBuffer.appendLocal("Network changed to \(ifaceName)")
                if settings.resetOnNetworkChange {
                    self.coreInstance?.resetNetwork()
                }
            }
            self.platformInterface = pInterface

            let startOptions = MobileStartOptions()
            startOptions.coreConfig = resolved.singBoxJSON
            startOptions.needXray = resolved.usesXray
            if let xrayJSON = resolved.xrayJSON {
                startOptions.xrayConfig = xrayJSON
            }
            startOptions.xrayLazyStart = settings.xrayLazyStart
            startOptions.xrayIdleSeconds = Int32(max(15, settings.xrayIdleSeconds))
            startOptions.xrayFullIdleSeconds = Int32(max(15, settings.xrayIdleSeconds))

            var newErr: NSError?
            guard let instance = MobileNewInstance(pInterface, startOptions, &newErr) else {
                throw newErr ?? NSError(domain: "ThroneTunnel", code: 10, userInfo: [NSLocalizedDescriptionKey: "Failed to create MobileInstance"])
            }
            try instance.start()
            self.coreInstance = instance
            self.connectedAt = Date().timeIntervalSince1970
            self.lastTrafficFlushAt = self.connectedAt
            self.lastUplinkTotal = 0
            self.lastDownlinkTotal = 0
            self.clashAPIPort = settings.enableStats ? settings.clashAPIPort : 0
            self.clashAPISecret = settings.clashAPISecret

            let listener = TunnelVPNStatusListener { [weak self] json in
                self?.stateLock.lock()
                self?.latestVPNStatusJSON = json
                self?.stateLock.unlock()
            }
            self.vpnStatusListener = listener
            var watching = ObjCBool(false)
            try? instance.watchVPNStatus(listener, ret0_: &watching)

            startMemoryPressureMonitor()
            startStatsTimer()
            updateSharedSnapshot(state: .connected)
            logBuffer.appendLocal("Tunnel started for \(activeProfileName)")
            completionHandler(nil)
        } catch {
            persistErrorSnapshot(error.localizedDescription)
            logBuffer.appendLocal("Start failed: \(error.localizedDescription)")
            completionHandler(error)
        }
    }

    public override func stopTunnel(with reason: NEProviderStopReason, completionHandler: @escaping () -> Void) {
        logBuffer.appendLocal("Stopping tunnel (reason=\(reason.rawValue))")
        stopMonitors()
        flushPendingTraffic(force: true)

        if let instance = coreInstance {
            try? instance.close()
            coreInstance = nil
        }
        platformInterface = nil
        vpnStatusListener = nil
        updateSharedSnapshot(state: .disconnected)
        MobileFreeOSMemory()
        completionHandler()
    }

    public override func sleep(completionHandler: @escaping () -> Void) {
        MobileSetScreenOff(true)
        coreInstance?.pause()
        completionHandler()
    }

    public override func wake() {
        MobileSetScreenOff(false)
        coreInstance?.wake()
    }

    public override func handleAppMessage(_ messageData: Data, completionHandler: ((Data?) -> Void)?) {
        guard let message = try? JSONDecoder().decode(TunnelIPCMessage.self, from: messageData) else {
            let errResp = TunnelIPCResponse(ok: false, error: "Invalid IPC request")
            completionHandler?(try? JSONEncoder().encode(errResp))
            return
        }
        let response = dispatchIPC(message)
        completionHandler?(try? JSONEncoder().encode(response))
    }

    // MARK: - Config Resolution

    private func resolveRuntimeConfig(
        options: [String: NSObject]?,
        db: ThroneDatabase,
        settings: ThroneSettings
    ) throws -> BuiltCoreConfig {
        let allProfiles = try db.fetchProfiles()
        let optProfileId = (options?["profileId"] as? NSNumber)?.int64Value
        let targetProfileId = optProfileId ?? SharedTunnelStateStore.activeProfileId
        let profile = allProfiles.first(where: { $0.id == targetProfileId }) ?? allProfiles.first

        let optRouteId = (options?["routeId"] as? NSNumber)?.int64Value
        let targetRouteId = optRouteId ?? SharedTunnelStateStore.activeRouteId
        let routeProfile = (try? db.fetchRouteProfile(id: targetRouteId))
            ?? (try? db.fetchRouteProfiles().first)
            ?? RoutePresets.bypassLanAndRU()

        if let profile {
            activeProfileId = profile.id
            activeProfileName = profile.name
            activeProfileType = profile.type.displayName
        } else {
            activeProfileName = "Throne"
            activeProfileType = "Custom"
        }
        activeRouteName = routeProfile.name

        if FileManager.default.fileExists(atPath: AppEnvironment.activeConfigURL.path),
           let singBoxJSON = try? String(contentsOf: AppEnvironment.activeConfigURL, encoding: .utf8),
           !singBoxJSON.isEmpty {
            let xrayJSON = try? String(contentsOf: AppEnvironment.activeXrayConfigURL, encoding: .utf8)
            let usesXray = (xrayJSON?.isEmpty == false)
            return BuiltCoreConfig(singBoxJSON: singBoxJSON, xrayJSON: xrayJSON, xrayBridgePort: 10818, usesXray: usesXray)
        }

        guard let profile else {
            throw NSError(domain: "ThroneTunnel", code: 11, userInfo: [NSLocalizedDescriptionKey: "No active profile configured"])
        }
        return try SingBoxConfigBuilder.build(
            profile: profile,
            routeProfile: routeProfile,
            settings: settings,
            allProfiles: allProfiles,
            tunMode: true
        )
    }

    // MARK: - Monitors & Stats

    private func startMemoryPressureMonitor() {
        let source = DispatchSource.makeMemoryPressureSource(eventMask: [.warning, .critical], queue: DispatchQueue.global(qos: .utility))
        source.setEventHandler { [weak self] in
            self?.logBuffer.appendLocal("Memory pressure warning — freeing Go heap")
            MobileFreeOSMemory()
        }
        source.resume()
        memoryPressureSource = source
    }

    private func startStatsTimer() {
        let timer = DispatchSource.makeTimerSource(queue: DispatchQueue.global(qos: .utility))
        timer.schedule(deadline: .now() + 1.5, repeating: 1.5)
        timer.setEventHandler { [weak self] in
            self?.updateSharedSnapshot(state: .connected)
            self?.flushPendingTraffic(force: false)
        }
        timer.resume()
        statsTimer = timer
    }

    private func stopMonitors() {
        statsTimer?.cancel()
        statsTimer = nil
        memoryPressureSource?.cancel()
        memoryPressureSource = nil
    }

    private func buildSnapshot(state: TunnelConnectionState, lastError: String = "") -> TunnelStatusSnapshot {
        let msg = coreInstance?.status()
        let clashMode = coreInstance?.clashMode() ?? "rule"
        var modes: [String] = []
        if let iter = coreInstance?.clashModeList() {
            while iter.hasNext() { modes.append(iter.next()) }
        }
        if modes.isEmpty { modes = ["rule", "global", "direct"] }
        let mem = msg?.memory ?? MobileMemoryInUse()

        return TunnelStatusSnapshot(
            state: state,
            activeProfileId: activeProfileId,
            activeProfileName: activeProfileName,
            activeProfileType: activeProfileType,
            activeRouteName: activeRouteName,
            connectedAt: connectedAt,
            uplinkBytesPerSec: msg?.uplink ?? 0,
            downlinkBytesPerSec: msg?.downlink ?? 0,
            uplinkTotalBytes: msg?.uplinkTotal ?? lastUplinkTotal,
            downlinkTotalBytes: msg?.downlinkTotal ?? lastDownlinkTotal,
            connectionsCount: msg?.connectionsOut ?? 0,
            memoryBytes: mem,
            clashMode: clashMode.isEmpty ? "rule" : clashMode,
            clashModes: modes,
            clashAPIPort: clashAPIPort,
            clashAPISecret: clashAPISecret,
            lastError: lastError
        )
    }

    private func updateSharedSnapshot(state: TunnelConnectionState) {
        let snap = buildSnapshot(state: state)
        SharedTunnelStateStore.saveSnapshot(snap)
    }

    private func persistErrorSnapshot(_ message: String) {
        let snap = buildSnapshot(state: .error, lastError: message)
        SharedTunnelStateStore.saveSnapshot(snap)
    }

    private func flushPendingTraffic(force: Bool) {
        guard activeProfileId > 0, let msg = coreInstance?.status() else { return }
        let now = Date().timeIntervalSince1970
        guard force || (now - lastTrafficFlushAt >= 15) else { return }

        let upTotal = msg.uplinkTotal
        let downTotal = msg.downlinkTotal
        let upDelta = max(0, upTotal - lastUplinkTotal)
        let downDelta = max(0, downTotal - lastDownlinkTotal)
        lastUplinkTotal = upTotal
        lastDownlinkTotal = downTotal
        lastTrafficFlushAt = now

        if upDelta > 0 || downDelta > 0 {
            try? ThroneDatabase.shared.addProfileTraffic(id: activeProfileId, upDelta: upDelta, downDelta: downDelta)
        }
    }

    // MARK: - IPC Dispatcher

    private func dispatchIPC(_ message: TunnelIPCMessage) -> TunnelIPCResponse {
        switch message {
        case .status:
            let state: TunnelConnectionState = coreInstance != nil ? .connected : .disconnected
            return TunnelIPCResponse(ok: true, status: buildSnapshot(state: state))

        case .logs(let maxLines):
            return TunnelIPCResponse(ok: true, logs: logBuffer.recentLines(maxLines: maxLines))

        case .clearLogs:
            logBuffer.clear()
            return TunnelIPCResponse(ok: true)

        case .groups:
            guard let instance = coreInstance else {
                return TunnelIPCResponse(ok: false, error: "Tunnel not running")
            }
            var groups: [OutboundGroupInfo] = []
            if let iter = instance.groups() {
                while iter.hasNext(), let g = iter.next() {
                    var items: [OutboundGroupItemInfo] = []
                    if let itemIter = g.getItems() {
                        while itemIter.hasNext(), let item = itemIter.next() {
                            items.append(OutboundGroupItemInfo(
                                tag: item.tag,
                                type: item.type,
                                urlTestDelay: item.urlTestDelay,
                                urlTestTime: item.urlTestTime
                            ))
                        }
                    }
                    groups.append(OutboundGroupInfo(
                        tag: g.tag,
                        type: g.type,
                        selected: g.selected,
                        selectable: g.selectable,
                        items: items
                    ))
                }
            }
            return TunnelIPCResponse(ok: true, groups: groups)

        case .selectOutbound(let groupTag, let outboundTag):
            guard let instance = coreInstance else {
                return TunnelIPCResponse(ok: false, error: "Tunnel not running")
            }
            do {
                try instance.selectOutbound(groupTag, outboundTag: outboundTag)
                return TunnelIPCResponse(ok: true)
            } catch {
                return TunnelIPCResponse(ok: false, error: error.localizedDescription)
            }

        case .urlTestGroup(let groupTag):
            guard let instance = coreInstance else {
                return TunnelIPCResponse(ok: false, error: "Tunnel not running")
            }
            do {
                try instance.urlTestGroup(groupTag)
                return TunnelIPCResponse(ok: true)
            } catch {
                return TunnelIPCResponse(ok: false, error: error.localizedDescription)
            }

        case .setClashMode(let mode):
            guard let instance = coreInstance else {
                return TunnelIPCResponse(ok: false, error: "Tunnel not running")
            }
            do {
                try instance.setClashMode(mode)
                return TunnelIPCResponse(ok: true)
            } catch {
                return TunnelIPCResponse(ok: false, error: error.localizedDescription)
            }

        case .autoSelectors:
            guard let instance = coreInstance else {
                return TunnelIPCResponse(ok: false, error: "Tunnel not running")
            }
            var list: [AutoSelectorStatusInfo] = []
            if let iter = instance.queryAutoSelectors() {
                while iter.hasNext(), let s = iter.next() {
                    var members: [AutoSelectorMemberInfo] = []
                    if let mIter = s.members() {
                        while mIter.hasNext(), let m = mIter.next() {
                            members.append(AutoSelectorMemberInfo(
                                tag: m.tag,
                                state: m.state,
                                delayMs: m.averageMs,
                                consecutiveFailures: m.failures,
                                pinned: m.tag == s.pinned
                            ))
                        }
                    }
                    list.append(AutoSelectorStatusInfo(
                        tag: s.tag,
                        currentMember: s.selected,
                        pinnedMember: s.pinned,
                        suspended: s.suspended,
                        members: members
                    ))
                }
            }
            return TunnelIPCResponse(ok: true, autoSelectors: list)

        case .autoSelectorAction(let tag, let action, let member):
            guard let instance = coreInstance else {
                return TunnelIPCResponse(ok: false, error: "Tunnel not running")
            }
            do {
                try instance.autoSelectorAction(tag, action: action, member: member)
                return TunnelIPCResponse(ok: true)
            } catch {
                return TunnelIPCResponse(ok: false, error: error.localizedDescription)
            }

        case .testRoute(let domain, let ip, let port, let network):
            guard let instance = coreInstance else {
                return TunnelIPCResponse(ok: false, error: "Tunnel not running")
            }
            let req = MobileRouteTestRequest()
            req.domain = domain
            req.ip = ip
            req.port = port > 0 ? port : 443
            req.network = network.isEmpty ? "tcp" : network
            var err: NSError?
            let raw = instance.testRoute(req, error: &err)
            if let err {
                return TunnelIPCResponse(ok: false, error: err.localizedDescription)
            }
            return TunnelIPCResponse(ok: true, routeTest: parseRouteTestResult(raw), rawJSON: raw)

        case .vpnAuthStatus:
            var vpnErr: NSError?
            if let instance = coreInstance {
                let raw = instance.vpnStatus(0, error: &vpnErr)
                if vpnErr == nil && !raw.isEmpty {
                    return TunnelIPCResponse(ok: true, rawJSON: raw)
                }
            }
            stateLock.lock()
            let cached = latestVPNStatusJSON
            stateLock.unlock()
            return TunnelIPCResponse(ok: true, rawJSON: cached)

        case .submitVPNChallenge(let tag, let id, let answerJSON):
            guard let instance = coreInstance else {
                return TunnelIPCResponse(ok: false, error: "Tunnel not running")
            }
            do {
                try instance.submitVPNChallenge(tag, id_: id, answerJSON: answerJSON)
                return TunnelIPCResponse(ok: true)
            } catch {
                return TunnelIPCResponse(ok: false, error: error.localizedDescription)
            }

        case .cancelVPNChallenge(let tag, let id):
            guard let instance = coreInstance else {
                return TunnelIPCResponse(ok: false, error: "Tunnel not running")
            }
            do {
                try instance.cancelVPNChallenge(tag, id_: id)
                return TunnelIPCResponse(ok: true)
            } catch {
                return TunnelIPCResponse(ok: false, error: error.localizedDescription)
            }

        case .resetNetwork:
            coreInstance?.resetNetwork()
            return TunnelIPCResponse(ok: true)

        case .freeMemory:
            MobileFreeOSMemory()
            return TunnelIPCResponse(ok: true)
        }
    }

    private func parseRouteTestResult(_ raw: String) -> RouteTestResultInfo {
        guard let data = raw.data(using: .utf8),
              let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return RouteTestResultInfo(matchedRuleIndex: -1, outboundTag: "", action: "", summary: raw)
        }
        let idx = (dict["matched_rule_index"] as? Int32) ?? (dict["rule_index"] as? Int32) ?? -1
        let outbound = (dict["outbound"] as? String) ?? (dict["outbound_tag"] as? String) ?? ""
        let action = (dict["action"] as? String) ?? "route"
        return RouteTestResultInfo(matchedRuleIndex: idx, outboundTag: outbound, action: action, summary: raw)
    }
}
