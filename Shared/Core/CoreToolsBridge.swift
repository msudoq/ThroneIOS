import Foundation
import ThroneCore

public struct URLTestResult: Sendable {
    public let profileId: Int64
    public let latencyMs: Int32
    public let error: String?
    public let inconclusive: Bool
}

public struct IPTestResult: Sendable {
    public let ip: String
    public let countryCode: String
    public let error: String?
}

public struct SpeedTestOutcome: Sendable {
    public let dlSpeed: String
    public let ulSpeed: String
    public let latencyMs: Int32
    public let serverName: String
    public let serverCountry: String
    public let error: String?
    public let cancelled: Bool
}

public struct ServiceTestOutcome: Sendable {
    public let resultJSON: String
    public let error: String?
}

public struct WarpRegistrationResult: Sendable {
    public let deviceID: String
    public let token: String
    public let license: String
    public let ipv4: String
    public let ipv6: String
    public let privateKey: String
    public let peerPublicKey: String
    public let endpoint: String
    public let reserved: [String]
}

/// Async Swift wrappers around `ThroneCore` (`Mobile.*`) diagnostic, probe, keygen, and WARP APIs.
/// Compiled into `ThroneApp` (and `PacketTunnel` via `Shared/Core`).
public enum CoreToolsBridge {
    private static let setupLock = NSLock()
    private static var didSetup = false

    public static func ensureSetup() throws {
        setupLock.lock()
        defer { setupLock.unlock() }
        guard !didSetup else { return }

        CoreVersionInfo.configureRuntime(underNetworkExtension: false, includeAllNetworks: false, memoryLimitMB: 0)
        let opts = MobileSetupOptions()
        opts.basePath = AppEnvironment.coreBaseDirectory.path
        opts.workingPath = AppEnvironment.coreWorkingDirectory.path
        opts.tempPath = AppEnvironment.coreTempDirectory.path
        opts.logMaxLines = 500
        opts.debug = false

        var err: NSError?
        MobileSetup(opts, &err)
        if let err { throw err }
        didSetup = true
    }

    public static func checkConfig(_ json: String) throws {
        try ensureSetup()
        var err: NSError?
        if !MobileCheckConfig(json, &err), let err {
            throw err
        }
    }

    public static func checkXrayConfig(_ json: String) throws {
        try ensureSetup()
        var err: NSError?
        if !MobileCheckXrayConfig(json, &err), let err {
            throw err
        }
    }

    public static func generateWireGuardKeyPair() throws -> (privateKey: String, publicKey: String) {
        try ensureSetup()
        var err: NSError?
        guard let pair = MobileGenerateWireGuardKeyPair(&err) else {
            throw err ?? NSError(domain: "ThroneCore", code: 1, userInfo: [NSLocalizedDescriptionKey: "Key generation failed"])
        }
        return (pair.privateKey, pair.publicKey)
    }

    public static func generateQuicSignature(domain: String) throws -> [String] {
        try ensureSetup()
        var err: NSError?
        guard let iter = MobileGenQuicSignature(domain, &err) else {
            throw err ?? NSError(domain: "ThroneCore", code: 2, userInfo: [NSLocalizedDescriptionKey: "QUIC signature generation failed"])
        }
        var out: [String] = []
        while iter.hasNext() { out.append(iter.next()) }
        return out
    }

    public static func registerWarp(
        tunnelType: String = "wireguard",
        proxy: String? = nil,
        tlsFragment: Bool = false
    ) async throws -> WarpRegistrationResult {
        try ensureSetup()
        return try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let req = MobileWarpRegisterRequest()
                req.tunnelType = tunnelType
                if let proxy, !proxy.isEmpty { req.proxy = proxy }
                req.tlsFragment = tlsFragment
                var err: NSError?
                guard let id = MobileWarpRegister(req, &err) else {
                    continuation.resume(throwing: err ?? NSError(domain: "ThroneCore", code: 3, userInfo: [NSLocalizedDescriptionKey: "WARP registration failed"]))
                    return
                }
                let reserved = id.reserved.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
                continuation.resume(returning: WarpRegistrationResult(
                    deviceID: id.deviceID,
                    token: id.token,
                    license: id.license,
                    ipv4: id.iPv4,
                    ipv6: id.iPv6,
                    privateKey: id.privateKey,
                    peerPublicKey: id.peerPublicKey,
                    endpoint: id.endpoint,
                    reserved: reserved
                ))
            }
        }
    }

    public static func stopTests() {
        MobileStopTests()
    }

    public static func scanProbe(requestJSON: String) async -> String {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                let _ = try? ensureSetup()
                continuation.resume(returning: MobileScanProbe(requestJSON))
            }
        }
    }

    public static func testRouteOffline(
        profile: ProxyProfile,
        routeProfile: RouteProfile,
        settings: ThroneSettings,
        allProfiles: [ProxyProfile],
        domain: String,
        ip: String,
        port: Int32,
        network: String
    ) throws -> String {
        try ensureSetup()
        let built = try SingBoxConfigBuilder.build(
            profile: profile,
            routeProfile: routeProfile,
            settings: settings,
            allProfiles: allProfiles,
            tunMode: false
        )
        let req = MobileRouteTestRequest()
        req.config = built.singBoxJSON
        req.domain = domain
        req.ip = ip
        req.port = port > 0 ? port : 443
        req.network = network.isEmpty ? "tcp" : network
        var err: NSError?
        let out = MobileTestRoute(nil, req, &err)
        if let err { throw err }
        return out
    }

    // MARK: - URL / IP / Speed / Service Tests

    public static func runURLTest(
        profiles: [ProxyProfile],
        settings: ThroneSettings,
        allProfiles: [ProxyProfile]
    ) async -> [Int64: URLTestResult] {
        guard !profiles.isEmpty else { return [:] }
        _ = try? ensureSetup()

        var results: [Int64: URLTestResult] = [:]
        let singBoxProfiles = profiles.filter { !$0.type.usesXrayCore }
        let xrayProfiles = profiles.filter { $0.type.usesXrayCore }

        if !singBoxProfiles.isEmpty {
            let batch = await runSingleURLTestBatch(profiles: singBoxProfiles, settings: settings, allProfiles: allProfiles)
            for (k, v) in batch { results[k] = v }
        }
        for xp in xrayProfiles {
            let single = await runSingleURLTestBatch(profiles: [xp], settings: settings, allProfiles: allProfiles)
            for (k, v) in single { results[k] = v }
        }
        return results
    }

    private static func runSingleURLTestBatch(
        profiles: [ProxyProfile],
        settings: ThroneSettings,
        allProfiles: [ProxyProfile]
    ) async -> [Int64: URLTestResult] {
        guard let probe = try? buildProbeConfig(profiles: profiles, settings: settings, allProfiles: allProfiles) else {
            return [:]
        }
        return await withCheckedContinuation { continuation in
            let handler = URLTestCallbackHandler { map in
                continuation.resume(returning: map)
            }
            let req = MobileTestRequest()
            req.coreConfig = probe.coreConfig
            req.needXray = probe.needXray
            if let xray = probe.xrayConfig { req.xrayConfig = xray }
            req.url = settings.testURL.isEmpty ? "http://cp.cloudflare.com/" : settings.testURL
            req.timeoutMs = Int32(max(1000, settings.urlTestTimeoutMs))
            req.maxConcurrency = Int32(max(1, settings.testConcurrent))
            for p in profiles {
                req.addOutboundTag("p-\(p.id)")
            }
            var err: NSError?
            if !MobileStartURLTest(nil, nil, req, handler, &err) {
                handler.failAll(profiles: profiles, error: err?.localizedDescription ?? "Failed to start URL test")
            }
        }
    }

    public static func runIPTest(
        profile: ProxyProfile,
        settings: ThroneSettings,
        allProfiles: [ProxyProfile]
    ) async -> IPTestResult {
        _ = try? ensureSetup()
        guard let probe = try? buildProbeConfig(profiles: [profile], settings: settings, allProfiles: allProfiles) else {
            return IPTestResult(ip: "", countryCode: "", error: "Config build failed")
        }
        return await withCheckedContinuation { continuation in
            let handler = IPTestCallbackHandler { res in
                continuation.resume(returning: res)
            }
            let req = MobileTestRequest()
            req.coreConfig = probe.coreConfig
            req.needXray = probe.needXray
            if let xray = probe.xrayConfig { req.xrayConfig = xray }
            req.timeoutMs = Int32(max(2000, settings.urlTestTimeoutMs))
            req.addOutboundTag("p-\(profile.id)")
            var err: NSError?
            if !MobileStartIPTest(nil, req, handler, &err) {
                continuation.resume(returning: IPTestResult(ip: "", countryCode: "", error: err?.localizedDescription ?? "Failed to start IP test"))
            }
        }
    }

    public static func runSpeedTest(
        profile: ProxyProfile,
        settings: ThroneSettings,
        allProfiles: [ProxyProfile],
        download: Bool = true,
        upload: Bool = true,
        simple: Bool = false
    ) async -> SpeedTestOutcome {
        _ = try? ensureSetup()
        guard let probe = try? buildProbeConfig(profiles: [profile], settings: settings, allProfiles: allProfiles) else {
            return SpeedTestOutcome(dlSpeed: "", ulSpeed: "", latencyMs: 0, serverName: "", serverCountry: "", error: "Config build failed", cancelled: false)
        }
        return await withCheckedContinuation { continuation in
            let handler = SpeedTestCallbackHandler { outcome in
                continuation.resume(returning: outcome)
            }
            let req = MobileTestRequest()
            req.coreConfig = probe.coreConfig
            req.needXray = probe.needXray
            if let xray = probe.xrayConfig { req.xrayConfig = xray }
            req.testDownload = download
            req.testUpload = upload
            req.simpleDownload = simple
            req.simpleDownloadAddr = settings.simpleDownloadURL
            req.timeoutMs = Int32(max(3000, settings.speedTestTimeoutMs))
            req.addOutboundTag("p-\(profile.id)")
            var err: NSError?
            if !MobileStartSpeedTest(nil, nil, req, handler, &err) {
                continuation.resume(returning: SpeedTestOutcome(dlSpeed: "", ulSpeed: "", latencyMs: 0, serverName: "", serverCountry: "", error: err?.localizedDescription ?? "Failed to start speed test", cancelled: false))
            }
        }
    }

    public static func runServiceTest(
        profile: ProxyProfile,
        settings: ThroneSettings,
        allProfiles: [ProxyProfile]
    ) async -> ServiceTestOutcome {
        _ = try? ensureSetup()
        guard let probe = try? buildProbeConfig(profiles: [profile], settings: settings, allProfiles: allProfiles) else {
            return ServiceTestOutcome(resultJSON: "{}", error: "Config build failed")
        }
        return await withCheckedContinuation { continuation in
            let handler = ServiceTestCallbackHandler { outcome in
                continuation.resume(returning: outcome)
            }
            let req = MobileTestRequest()
            req.coreConfig = probe.coreConfig
            req.needXray = probe.needXray
            if let xray = probe.xrayConfig { req.xrayConfig = xray }
            req.timeoutMs = Int32(max(3000, settings.urlTestTimeoutMs))
            req.addOutboundTag("p-\(profile.id)")
            var err: NSError?
            if !MobileStartServiceTest(nil, req, handler, &err) {
                continuation.resume(returning: ServiceTestOutcome(resultJSON: "{}", error: err?.localizedDescription ?? "Failed to start service test"))
            }
        }
    }

    // MARK: - Probe Config Builder

    private static func buildProbeConfig(
        profiles: [ProxyProfile],
        settings: ThroneSettings,
        allProfiles: [ProxyProfile]
    ) throws -> (coreConfig: String, needXray: Bool, xrayConfig: String?) {
        var outbounds: [[String: Any]] = []
        var addedTags = Set<String>()
        var needXray = false
        var xrayConfig: String?
        let bridgePort = 10828

        for p in profiles {
            let tag = "p-\(p.id)"
            let built = SingBoxOutboundBuilder.buildOutbound(
                profile: p,
                tag: tag,
                settings: settings,
                allProfiles: allProfiles,
                xrayBridgePort: bridgePort
            )
            if built.usesXray {
                needXray = true
                xrayConfig = try XrayConfigBuilder.build(profile: p, settings: settings, listenPort: bridgePort)
            }
            if !addedTags.contains(tag) {
                outbounds.append(built.primaryOutbound)
                addedTags.insert(tag)
            }
            for extra in built.extraOutbounds {
                if let t = extra["tag"] as? String, !addedTags.contains(t) {
                    outbounds.append(extra)
                    addedTags.insert(t)
                }
            }
        }
        outbounds.append(["type": "direct", "tag": "direct"])

        let root: [String: Any] = [
            "log": ["level": "error"],
            "dns": [
                "servers": [["type": "local", "tag": "direct"]],
                "final": "direct"
            ],
            "outbounds": outbounds,
            "route": [
                "final": "direct",
                "default_domain_resolver": "direct"
            ]
        ]
        let data = try JSONSerialization.data(withJSONObject: root, options: [])
        guard let json = String(data: data, encoding: .utf8) else {
            throw ConfigBuilderError.serializationFailed
        }
        return (json, needXray, xrayConfig)
    }
}

// MARK: - Callback Handlers

private final class URLTestCallbackHandler: NSObject, MobileURLTestHandlerProtocol {
    private let lock = NSLock()
    private var results: [Int64: URLTestResult] = [:]
    private var completion: (([Int64: URLTestResult]) -> Void)?

    init(_ completion: @escaping ([Int64: URLTestResult]) -> Void) {
        self.completion = completion
        super.init()
    }

    func onResult(_ tag: String?, latencyMs: Int32, err: String?, inconclusive: Bool) {
        guard let tag, tag.hasPrefix("p-"), let id = Int64(tag.dropFirst(2)) else { return }
        lock.lock()
        results[id] = URLTestResult(profileId: id, latencyMs: latencyMs, error: err?.isEmpty == false ? err : nil, inconclusive: inconclusive)
        lock.unlock()
    }

    func onVPNStatus(_ tag: String?, connected: Bool, state: String?, err: String?) {}

    func onDone() {
        lock.lock()
        let cb = completion
        completion = nil
        let snapshot = results
        lock.unlock()
        cb?(snapshot)
    }

    func failAll(profiles: [ProxyProfile], error: String) {
        lock.lock()
        for p in profiles {
            results[p.id] = URLTestResult(profileId: p.id, latencyMs: -1, error: error, inconclusive: false)
        }
        lock.unlock()
        onDone()
    }
}

private final class IPTestCallbackHandler: NSObject, MobileIPTestHandlerProtocol {
    private let lock = NSLock()
    private var result = IPTestResult(ip: "", countryCode: "", error: nil)
    private var completion: ((IPTestResult) -> Void)?

    init(_ completion: @escaping (IPTestResult) -> Void) {
        self.completion = completion
        super.init()
    }

    func onResult(_ tag: String?, ip: String?, countryCode: String?, err: String?) {
        lock.lock()
        result = IPTestResult(ip: ip ?? "", countryCode: countryCode ?? "", error: err?.isEmpty == false ? err : nil)
        lock.unlock()
    }

    func onDone() {
        lock.lock()
        let cb = completion
        completion = nil
        let snap = result
        lock.unlock()
        cb?(snap)
    }
}

private final class SpeedTestCallbackHandler: NSObject, MobileSpeedTestHandlerProtocol {
    private let lock = NSLock()
    private var outcome = SpeedTestOutcome(dlSpeed: "", ulSpeed: "", latencyMs: 0, serverName: "", serverCountry: "", error: nil, cancelled: false)
    private var completion: ((SpeedTestOutcome) -> Void)?

    init(_ completion: @escaping (SpeedTestOutcome) -> Void) {
        self.completion = completion
        super.init()
    }

    func onResult(_ result: MobileSpeedTestResult?) {
        guard let result else { return }
        lock.lock()
        outcome = SpeedTestOutcome(
            dlSpeed: result.dlSpeed,
            ulSpeed: result.ulSpeed,
            latencyMs: result.latency,
            serverName: result.serverName,
            serverCountry: result.serverCountry,
            error: result.error.isEmpty ? nil : result.error,
            cancelled: result.cancelled
        )
        lock.unlock()
    }

    func onDone() {
        lock.lock()
        let cb = completion
        completion = nil
        let snap = outcome
        lock.unlock()
        cb?(snap)
    }
}

private final class ServiceTestCallbackHandler: NSObject, MobileServiceTestHandlerProtocol {
    private let lock = NSLock()
    private var outcome = ServiceTestOutcome(resultJSON: "{}", error: nil)
    private var completion: ((ServiceTestOutcome) -> Void)?

    init(_ completion: @escaping (ServiceTestOutcome) -> Void) {
        self.completion = completion
        super.init()
    }

    func onResult(_ tag: String?, resultJSON: String?, err: String?) {
        lock.lock()
        outcome = ServiceTestOutcome(resultJSON: resultJSON ?? "{}", error: err?.isEmpty == false ? err : nil)
        lock.unlock()
    }

    func onDone() {
        lock.lock()
        let cb = completion
        completion = nil
        let snap = outcome
        lock.unlock()
        cb?(snap)
    }
}
