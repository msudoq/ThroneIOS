import Foundation

/// Resolves Bundle IDs, App Group container paths, and shared storage locations dynamically
/// so re-signing under any custom Bundle ID (paid cert, Feather, ESign, TestFlight) works automatically.
public enum AppEnvironment {
    private static var mainAppBundleURL: URL? {
        let url = Bundle.main.bundleURL
        if url.pathExtension == "appex" {
            let candidate = url.deletingLastPathComponent().deletingLastPathComponent()
            return candidate.pathExtension == "app" ? candidate : nil
        }
        if url.pathExtension == "app" {
            return url
        }
        return nil
    }

    public static var currentBundleIdentifier: String {
        Bundle.main.bundleIdentifier ?? "com.msudoq.throne"
    }

    public static var mainBundleIdentifier: String {
        let url = Bundle.main.bundleURL
        if url.pathExtension == "appex",
           let appURL = mainAppBundleURL,
           let parentId = Bundle(url: appURL)?.bundleIdentifier,
           !parentId.isEmpty {
            return parentId
        }
        if let id = Bundle.main.bundleIdentifier, !id.isEmpty {
            if id.hasSuffix(".tunnel") {
                return String(id.dropLast(".tunnel".count))
            }
            if id.hasSuffix(".widget") {
                return String(id.dropLast(".widget".count))
            }
            if url.pathExtension == "appex", let dot = id.lastIndex(of: ".") {
                return String(id[..<dot])
            }
            return id
        }
        if let configured = Bundle.main.object(forInfoDictionaryKey: "ThroneMainBundleIdentifier") as? String,
           !configured.isEmpty, !configured.contains("$(") {
            return configured
        }
        return currentBundleIdentifier
    }

    public static var tunnelBundleIdentifier: String {
        if let appURL = mainAppBundleURL {
            let directTunnelURL = appURL.appendingPathComponent("PlugIns/PacketTunnel.appex", isDirectory: true)
            if let tunnelId = Bundle(url: directTunnelURL)?.bundleIdentifier, !tunnelId.isEmpty {
                return tunnelId
            }
            let pluginsURL = appURL.appendingPathComponent("PlugIns", isDirectory: true)
            if let entries = try? FileManager.default.contentsOfDirectory(at: pluginsURL, includingPropertiesForKeys: nil) {
                for entry in entries where entry.pathExtension == "appex" {
                    guard let bundle = Bundle(url: entry),
                          let ext = bundle.object(forInfoDictionaryKey: "NSExtension") as? [String: Any],
                          (ext["NSExtensionPointIdentifier"] as? String) == "com.apple.networkextension.packet-tunnel",
                          let bundleId = bundle.bundleIdentifier,
                          !bundleId.isEmpty else {
                        continue
                    }
                    return bundleId
                }
            }
        }
        return "\(mainBundleIdentifier).tunnel"
    }

    public static var appGroupIdentifier: String {
        let dynamicGroup = "group.\(mainBundleIdentifier)"
        if FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: dynamicGroup) != nil {
            return dynamicGroup
        }
        if let configured = Bundle.main.object(forInfoDictionaryKey: "ThroneAppGroupIdentifier") as? String,
           !configured.isEmpty, !configured.contains("$("),
           FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: configured) != nil {
            return configured
        }
        for candidate in provisionedAppGroups() {
            if FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: candidate) != nil {
                return candidate
            }
        }
        return dynamicGroup
    }

    private static func provisionedAppGroups() -> [String] {
        var urls: [URL] = []
        if let mainEmbedded = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision") {
            urls.append(mainEmbedded)
        }
        if let appEmbedded = mainAppBundleURL?.appendingPathComponent("embedded.mobileprovision"),
           !urls.contains(appEmbedded) {
            urls.append(appEmbedded)
        }
        var results: [String] = []
        var seen = Set<String>()
        let mainId = mainBundleIdentifier
        for url in urls {
            guard let data = try? Data(contentsOf: url) else { continue }
            for group in extractProvisionedAppGroups(from: data, mainBundleId: mainId) where seen.insert(group).inserted {
                results.append(group)
            }
        }
        return results
    }

    internal static func extractProvisionedAppGroups(from data: Data, mainBundleId: String) -> [String] {
        guard let startRange = data.range(of: Data("<plist".utf8)),
              let endRange = data.range(of: Data("</plist>".utf8), in: startRange.lowerBound..<data.endIndex) else {
            return []
        }
        let plistData = data[startRange.lowerBound..<endRange.upperBound]
        guard let plist = try? PropertyListSerialization.propertyList(from: plistData, options: [], format: nil) as? [String: Any],
              let entitlements = plist["Entitlements"] as? [String: Any],
              let groups = entitlements["com.apple.security.application-groups"] as? [String] else {
            return []
        }

        var candidates: [String] = []
        var seen = Set<String>()
        func appendUnique(_ value: String) {
            if !value.isEmpty && seen.insert(value).inserted {
                candidates.append(value)
            }
        }

        for entry in groups {
            if entry == "group.*" {
                appendUnique("group.\(mainBundleId)")
            } else if entry.hasSuffix(".*") {
                let prefix = String(entry.dropLast())
                appendUnique("\(prefix)\(mainBundleId)")
                if let lastDot = mainBundleId.lastIndex(of: ".") {
                    let lastComponent = String(mainBundleId[mainBundleId.index(after: lastDot)...])
                    if !lastComponent.isEmpty {
                        appendUnique("\(prefix)\(lastComponent)")
                    }
                }
            } else if !entry.contains("*") {
                appendUnique(entry)
            }
        }
        return candidates
    }

    public static var sharedContainerURL: URL {
        if let groupURL = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroupIdentifier) {
            return groupURL
        }
        let fallback = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        try? FileManager.default.createDirectory(at: fallback, withIntermediateDirectories: true)
        return fallback
    }

    public static var databaseURL: URL {
        sharedContainerURL.appendingPathComponent("throne.db")
    }

    public static var coreBaseDirectory: URL {
        let dir = sharedContainerURL.appendingPathComponent("core_base", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    public static var coreWorkingDirectory: URL {
        let dir = sharedContainerURL.appendingPathComponent("core_work", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    public static var coreTempDirectory: URL {
        let dir = sharedContainerURL.appendingPathComponent("core_tmp", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    public static var logsDirectory: URL {
        let dir = sharedContainerURL.appendingPathComponent("logs", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    public static var backupsDirectory: URL {
        let dir = sharedContainerURL.appendingPathComponent("backups", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    public static var activeConfigURL: URL {
        coreWorkingDirectory.appendingPathComponent("active_config.json")
    }

    public static var activeXrayConfigURL: URL {
        coreWorkingDirectory.appendingPathComponent("active_xray.json")
    }

    public static var sharedDefaults: UserDefaults {
        UserDefaults(suiteName: appGroupIdentifier) ?? .standard
    }
}
