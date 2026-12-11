import Foundation

/// Resolves Bundle IDs, App Group container paths, and shared storage locations dynamically
/// so re-signing under any custom Bundle ID (paid cert, Feather, ESign, TestFlight) works automatically.
public enum AppEnvironment {
    public static var currentBundleIdentifier: String {
        Bundle.main.bundleIdentifier ?? "com.msudoq.throne"
    }

    public static var mainBundleIdentifier: String {
        if let configured = Bundle.main.object(forInfoDictionaryKey: "ThroneMainBundleIdentifier") as? String,
           !configured.isEmpty, !configured.contains("$(") {
            return configured
        }
        let id = currentBundleIdentifier
        if id.hasSuffix(".tunnel") {
            return String(id.dropLast(".tunnel".count))
        }
        if id.hasSuffix(".widget") {
            return String(id.dropLast(".widget".count))
        }
        return id
    }

    public static var tunnelBundleIdentifier: String {
        if let configured = Bundle.main.object(forInfoDictionaryKey: "ThroneTunnelBundleIdentifier") as? String,
           !configured.isEmpty, !configured.contains("$(") {
            // If re-signed with a different main bundle ID, prefer dynamic derivation.
            let expected = "\(mainBundleIdentifier).tunnel"
            return configured == expected ? configured : expected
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
        return dynamicGroup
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
