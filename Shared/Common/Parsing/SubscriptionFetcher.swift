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

public enum SubscriptionFetchError: Error, LocalizedError {
    case invalidURL(String)
    case httpError(Int)
    case emptyResponse

    public var errorDescription: String? {
        switch self {
        case .invalidURL(let u): return "Invalid subscription URL: \(u)"
        case .httpError(let code): return "HTTP status \(code)"
        case .emptyResponse: return "Empty subscription response"
        }
    }
}

/// Fetches remote subscriptions, extracts `subscription-userinfo` / `profile-title` / `announce` headers,
/// and parses all contained proxy profiles.
public enum SubscriptionFetcher {
    private static let hwidDefaultsKey = "ThroneIOS.SubscriptionHWID"

    public static func fetch(url rawURL: String, settings: ThroneSettings) async throws -> SubscriptionFetchResult {
        let trimmed = rawURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https" else {
            throw SubscriptionFetchError.invalidURL(rawURL)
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
        guard (200...299).contains(http.statusCode) else {
            throw SubscriptionFetchError.httpError(http.statusCode)
        }
        guard let body = String(data: data, encoding: .utf8),
              !body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw SubscriptionFetchError.emptyResponse
        }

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
        let profiles = ProxyLinkParser.parse(text: body, xrayVlessPreference: settings.xrayVlessPreference)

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
