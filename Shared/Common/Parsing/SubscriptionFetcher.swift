import Foundation

public struct SubscriptionFetchResult: Sendable {
    public let profiles: [ProxyProfile]
    public let metadata: SubMetadata
    public let title: String?
    public let rawText: String

    public init(profiles: [ProxyProfile], metadata: SubMetadata, title: String?, rawText: String) {
        self.profiles = profiles
        self.metadata = metadata
        self.title = title
        self.rawText = rawText
    }
}

public enum SubscriptionFetchError: Error, LocalizedError, Equatable {
    case invalidURL
    case httpError(Int)
    case emptyResponse
    case webPage
    case noProfiles

    public var errorDescription: String? {
        switch self {
        case .invalidURL: return "Enter a valid HTTP or HTTPS subscription URL."
        case .httpError(let code): return "HTTP status \(code)"
        case .emptyResponse: return "The subscription returned an empty response."
        case .webPage: return "The link opened a web page. Use the direct subscription link."
        case .noProfiles: return "No supported servers were found in this subscription."
        }
    }
}

/// Fetches remote subscriptions, extracts `subscription-userinfo` / `profile-title` / `announce` headers,
/// and parses all contained proxy profiles.
public enum SubscriptionFetcher {
    private static let hwidDefaultsKey = "ThroneIOS.SubscriptionHWID"

    public static func fetch(url rawURL: String, settings: ThroneSettings) async throws -> SubscriptionFetchResult {
        guard let url = SubscriptionLink(rawURL)?.url else {
            throw SubscriptionFetchError.invalidURL
        }

        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 25)
        request.setValue(settings.userAgent.isEmpty ? "Throne/1.0 (iOS)" : settings.userAgent, forHTTPHeaderField: "User-Agent")

        if settings.subSendHWID {
            request.setValue(persistedDeviceID(), forHTTPHeaderField: "x-hwid")
            request.setValue("iOS", forHTTPHeaderField: "x-device-os")
            request.setValue(ProcessInfo.processInfo.operatingSystemVersionString, forHTTPHeaderField: "x-ver-os")
            request.setValue("Apple iOS", forHTTPHeaderField: "x-device-model")
            applyCustomHWIDHeaders(settings.subCustomHWIDParams, to: &request)
        }

        let session: URLSession
        if settings.subInsecure {
            session = URLSession(configuration: .ephemeral, delegate: InsecureTLSDelegate(), delegateQueue: nil)
        } else {
            session = URLSession(configuration: .ephemeral)
        }
        defer { session.finishTasksAndInvalidate() }

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw SubscriptionFetchError.emptyResponse
        }
        return try parseResponse(data, response: http, xrayPreference: settings.xrayVlessPreference)
    }

    static func parseResponse(_ data: Data, response http: HTTPURLResponse, xrayPreference: Int) throws -> SubscriptionFetchResult {
        guard (200...299).contains(http.statusCode) else {
            throw SubscriptionFetchError.httpError(http.statusCode)
        }
        guard let text = String(data: data, encoding: .utf8) else { throw SubscriptionFetchError.noProfiles }
        let body = text.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "\u{FEFF}")))
        guard !body.isEmpty else { throw SubscriptionFetchError.emptyResponse }
        if body.hasPrefix("<") {
            throw SubscriptionFetchError.webPage
        }
        let profiles = ProxyLinkParser.parse(text: body, xrayVlessPreference: xrayPreference).filter { profile in
            let config = profile.config
            switch profile.type {
            case .custom: return config.customKind == "xray_outbound" && !config.customConfigJSON.isEmpty
            case .openvpn: return !config.ovpnConfig.isEmpty
            case .direct, .chain, .autoselector: return false
            default: return !config.server.isEmpty && (1...65535).contains(config.serverPort)
            }
        }
        guard !profiles.isEmpty else { throw SubscriptionFetchError.noProfiles }

        let headers = normalizedHeaders(http)
        var meta = SubMetadata()
        if let userInfo = headers["subscription-userinfo"] {
            meta = SubMetadata.parseHeader(userInfo)
        }
        if let webPage = headers["profile-web-page-url"] {
            meta.webPageURL = webPage
        }
        if let intervalStr = headers["profile-update-interval"], let hrs = Int(intervalStr) {
            meta.updateIntervalHours = hrs
        }
        if let announceRaw = headers["announce"] {
            meta.announce = decodeHeaderValue(announceRaw)
        }
        let title = headers["profile-title"].map(decodeHeaderValue)
        return SubscriptionFetchResult(profiles: profiles, metadata: meta, title: title, rawText: body)
    }

    // MARK: - Helpers

    private static func normalizedHeaders(_ response: HTTPURLResponse) -> [String: String] {
        var result: [String: String] = [:]
        for (k, v) in response.allHeaderFields {
            if let key = k as? String, let val = v as? String {
                result[key.lowercased()] = val
            }
        }
        return result
    }

    private static func decodeHeaderValue(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.lowercased().hasPrefix("base64:") {
            let b64 = String(trimmed.dropFirst("base64:".count))
            if let decoded = ProxyLinkParser.decodeBase64Flexible(b64) {
                return decoded
            }
        }
        return trimmed.removingPercentEncoding ?? trimmed
    }

    private static func persistedDeviceID() -> String {
        let defaults = AppEnvironment.sharedDefaults
        if let existing = defaults.string(forKey: hwidDefaultsKey), !existing.isEmpty {
            return existing
        }
        let generated = UUID().uuidString
        defaults.set(generated, forKey: hwidDefaultsKey)
        return generated
    }

    private static func applyCustomHWIDHeaders(_ raw: String, to request: inout URLRequest) {
        for pair in raw.split(separator: "&") {
            let kv = pair.split(separator: "=", maxSplits: 1).map(String.init)
            guard kv.count == 2 else { continue }
            let k = kv[0].trimmingCharacters(in: .whitespacesAndNewlines)
            let v = kv[1].trimmingCharacters(in: .whitespacesAndNewlines)
            if !k.isEmpty {
                request.setValue(v, forHTTPHeaderField: k)
            }
        }
    }
}

private final class InsecureTLSDelegate: NSObject, URLSessionDelegate {
    func urlSession(
        _ session: URLSession,
        didReceive challenge: URLAuthenticationChallenge,
        completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void
    ) {
        if challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust,
           let trust = challenge.protectionSpace.serverTrust {
            completionHandler(.useCredential, URLCredential(trust: trust))
        } else {
            completionHandler(.performDefaultHandling, nil)
        }
    }
}
