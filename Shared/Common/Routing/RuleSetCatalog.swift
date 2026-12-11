import Foundation

/// Resolves Throne rule-set names (`geosite-*`, `geoip-*`, `adblock`) through configurable CDN mirrors
/// and parses bundled `routeprofiles` (`srslist.h` and preset JSONs).
public final class RuleSetCatalog: @unchecked Sendable {
    public static let adblockTag = "throne-adblock"
    public static let adblockURL = "https://raw.githubusercontent.com/lyc8503/sing-box-rules/rule-set-geosite/geosite-category-ads-all.srs"

    public static let shared: RuleSetCatalog = {
        let bundled = loadBundledSrsList()
        return bundled.isEmpty ? RuleSetCatalog(entries: defaultCoreEntries) : RuleSetCatalog(entries: bundled)
    }()

    private let map: [String: String]
    public let names: [String]

    public init(entries: [(String, String)]) {
        var dict: [String: String] = [:]
        var ordered: [String] = []
        for (name, url) in entries where dict[name] == nil {
            dict[name] = url
            ordered.append(name)
        }
        self.map = dict
        self.names = ordered
    }

    public var count: Int { map.count }

    public func url(for name: String) -> String? {
        if name == Self.adblockTag { return Self.adblockURL }
        return map[name]
    }

    public func resolvedURL(for entry: String, mirror: Int) -> String? {
        let trimmed = entry.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if Self.isURL(trimmed) { return trimmed }
        guard let raw = url(for: trimmed) else { return nil }
        return Self.mirrorLink(raw, mirror: mirror)
    }

    public func search(_ query: String, limit: Int = 50) -> [(String, String)] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else {
            return names.prefix(limit).compactMap { n in map[n].map { (n, $0) } }
        }
        var exact: [(String, String)] = []
        var prefix: [(String, String)] = []
        var contains: [(String, String)] = []
        for name in names {
            guard let u = map[name] else { continue }
            let lower = name.lowercased()
            if lower == q { exact.append((name, u)) }
            else if lower.hasPrefix(q) { prefix.append((name, u)) }
            else if lower.contains(q) { contains.append((name, u)) }
        }
        return Array((exact + prefix + contains).prefix(limit))
    }

    public static func isURL(_ value: String) -> Bool {
        let lower = value.lowercased()
        return lower.hasPrefix("https://") || lower.hasPrefix("http://")
    }

    public static func tag(for entry: String) -> String {
        let trimmed = entry.trimmingCharacters(in: .whitespacesAndNewlines)
        if !isURL(trimmed) { return trimmed }
        var hash: UInt64 = 14695981039346656037
        for b in trimmed.utf8 {
            hash ^= UInt64(b)
            hash &*= 1099511628211
        }
        return "rs-\(String(hash, radix: 16))"
    }

    public static func format(for url: String) -> String {
        url.lowercased().hasSuffix(".json") ? "source" : "binary"
    }

    public static func mirrorLink(_ url: String, mirror: Int) -> String {
        guard url.hasPrefix("https://raw.githubusercontent.com/") else { return url }
        let suffix = String(url.dropFirst("https://raw.githubusercontent.com/".count))
        let parts = suffix.split(separator: "/", maxSplits: 3).map(String.init)
        guard parts.count == 4 else { return url }
        let (owner, repo, branch, path) = (parts[0], parts[1], parts[2], parts[3])
        switch mirror {
        case 1: return "https://cdn.jsdelivr.net/gh/\(owner)/\(repo)@\(branch)/\(path)"
        case 2: return "https://gcore.jsdelivr.net/gh/\(owner)/\(repo)@\(branch)/\(path)"
        case 3: return "https://quantil.jsdelivr.net/gh/\(owner)/\(repo)@\(branch)/\(path)"
        case 4: return "https://fastly.jsdelivr.net/gh/\(owner)/\(repo)@\(branch)/\(path)"
        case 5: return "https://testingcf.jsdelivr.net/gh/\(owner)/\(repo)@\(branch)/\(path)"
        default: return url
        }
    }

    public static func parseSrsList(_ text: String) -> [(String, String)] {
        guard let regex = try? NSRegularExpression(pattern: "\\{\\s*\"([^\"]+)\"\\s*,\\s*\"([^\"]+)\"\\s*\\}") else {
            return []
        }
        let ns = text as NSString
        let matches = regex.matches(in: text, range: NSRange(location: 0, length: ns.length))
        return matches.map { m in
            (ns.substring(with: m.range(at: 1)), ns.substring(with: m.range(at: 2)))
        }
    }

    private static func loadBundledSrsList() -> [(String, String)] {
        let candidates = [
            Bundle.main.url(forResource: "srslist", withExtension: "h", subdirectory: "Assets/routeprofiles"),
            Bundle.main.url(forResource: "srslist", withExtension: "h", subdirectory: "routeprofiles"),
            Bundle.main.url(forResource: "srslist", withExtension: "h")
        ]
        for url in candidates.compactMap({ $0 }) {
            if let text = try? String(contentsOf: url, encoding: .utf8) {
                let parsed = parseSrsList(text)
                if !parsed.isEmpty { return parsed }
            }
        }
        return []
    }

    private static let defaultCoreEntries: [(String, String)] = [
        ("geoip-private", "https://raw.githubusercontent.com/SagerNet/sing-geoip/rule-set/geoip-private.srs"),
        ("geoip-ru", "https://raw.githubusercontent.com/SagerNet/sing-geoip/rule-set/geoip-ru.srs"),
        ("geoip-cn", "https://raw.githubusercontent.com/SagerNet/sing-geoip/rule-set/geoip-cn.srs"),
        ("geoip-ir", "https://raw.githubusercontent.com/SagerNet/sing-geoip/rule-set/geoip-ir.srs"),
        ("geoip-telegram", "https://raw.githubusercontent.com/SagerNet/sing-geoip/rule-set/geoip-telegram.srs"),
        ("geosite-private", "https://raw.githubusercontent.com/SagerNet/sing-geosite/rule-set/geosite-private.srs"),
        ("geosite-cn", "https://raw.githubusercontent.com/SagerNet/sing-geosite/rule-set/geosite-cn.srs"),
        ("geosite-category-ru", "https://raw.githubusercontent.com/SagerNet/sing-geosite/rule-set/geosite-category-ru.srs"),
        ("geosite-category-ads-all", "https://raw.githubusercontent.com/SagerNet/sing-geosite/rule-set/geosite-category-ads-all.srs"),
        ("geosite-youtube", "https://raw.githubusercontent.com/SagerNet/sing-geosite/rule-set/geosite-youtube.srs"),
        ("geosite-openai", "https://raw.githubusercontent.com/SagerNet/sing-geosite/rule-set/geosite-openai.srs"),
        ("geosite-google", "https://raw.githubusercontent.com/SagerNet/sing-geosite/rule-set/geosite-google.srs"),
        ("geosite-telegram", "https://raw.githubusercontent.com/SagerNet/sing-geosite/rule-set/geosite-telegram.srs"),
        ("geosite-apple", "https://raw.githubusercontent.com/SagerNet/sing-geosite/rule-set/geosite-apple.srs"),
        ("geosite-geolocation-!cn", "https://raw.githubusercontent.com/SagerNet/sing-geosite/rule-set/geosite-geolocation-!cn.srs")
    ]
}

/// Built-in routing presets + RouteProfile JSON import/export.
public enum RoutePresets {
    public static func all() -> [RouteProfile] {
        [bypassLanAndRU(), bypassLanAndCN(), globalProxy(), directAll()]
    }

    public static func bypassLanAndRU() -> RouteProfile {
        var rp = RouteProfile()
        rp.name = "Bypass LAN & RU"
        rp.defaultOutboundId = OutboundIds.proxy
        var lan = RouteRule()
        lan.name = "LAN Direct"
        lan.ipIsPrivate = true
        lan.outboundId = OutboundIds.direct
        var ru = RouteRule()
        ru.name = "RU Direct"
        ru.domainSuffix = [".ru", ".rf", ".su"]
        ru.ruleSet = ["geoip-ru", "geosite-category-ru"]
        ru.outboundId = OutboundIds.direct
        rp.rules = [lan, ru]
        return rp
    }

    public static func bypassLanAndCN() -> RouteProfile {
        var rp = RouteProfile()
        rp.name = "Bypass LAN & CN"
        rp.defaultOutboundId = OutboundIds.proxy
        var lan = RouteRule()
        lan.name = "LAN Direct"
        lan.ipIsPrivate = true
        lan.outboundId = OutboundIds.direct
        var cn = RouteRule()
        cn.name = "CN Direct"
        cn.ruleSet = ["geoip-cn", "geosite-cn"]
        cn.outboundId = OutboundIds.direct
        rp.rules = [lan, cn]
        return rp
    }

    public static func globalProxy() -> RouteProfile {
        var rp = RouteProfile()
        rp.name = "Global Proxy"
        rp.defaultOutboundId = OutboundIds.proxy
        var lan = RouteRule()
        lan.name = "LAN Direct"
        lan.ipIsPrivate = true
        lan.outboundId = OutboundIds.direct
        rp.rules = [lan]
        return rp
    }

    public static func directAll() -> RouteProfile {
        var rp = RouteProfile()
        rp.name = "Direct All"
        rp.defaultOutboundId = OutboundIds.direct
        rp.rules = []
        return rp
    }

    public static func exportJSON(_ profile: RouteProfile) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(profile),
              let text = String(data: data, encoding: .utf8) else { return "{}" }
        return text
    }

    public static func importJSON(_ text: String) -> RouteProfile? {
        guard let data = text.data(using: .utf8) else { return nil }
        return try? JSONDecoder().decode(RouteProfile.self, from: data)
    }
}
