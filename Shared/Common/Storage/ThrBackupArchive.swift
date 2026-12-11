import Foundation

/// Cross-platform `.thrbackup` v2 binary container (compatible with Throne Desktop & ThroneForAndroid).
/// Layout (Qt 6 QDataStream, Little-Endian):
///   - 4 bytes magic: "THRN" (0x54 0x48 0x52 0x4E)
///   - uint32 format version (1 or 2; writer always emits 2)
///   - QString metadata JSON (uint32 byte length + UTF-16LE code units)
///   - uint32 entry count
///   - Sorted entries: QString key + QByteArray value (uint32 byte length + raw bytes)
public enum ThrBackupArchive {
    public static let magic: [UInt8] = [0x54, 0x48, 0x52, 0x4E]
    public static let formatVersion: UInt32 = 2
    public static let contentVersion = 2
    public static let databaseEntryKey = "database"
    private static let nullLength: UInt32 = 0xFFFF_FFFF
    private static let maxTextBytes: UInt32 = 16 * 1024 * 1024

    public enum BackupError: Error, LocalizedError {
        case notABackup
        case unsupportedVersion(UInt32)
        case corrupt(String)
        case missingDatabase

        public var errorDescription: String? {
            switch self {
            case .notABackup: return "Not a valid Throne backup (.thrbackup) file."
            case .unsupportedVersion(let v): return "Unsupported backup format version: \(v)"
            case .corrupt(let msg): return "Damaged backup file: \(msg)"
            case .missingDatabase: return "Backup archive does not contain a database entry."
            }
        }
    }

    public struct Parts: Codable, Equatable, Sendable {
        public var profiles: Bool
        public var routes: Bool
        public var settings: Bool
        public var otp: Bool
        public var ipLists: Bool

        public init(
            profiles: Bool = true,
            routes: Bool = true,
            settings: Bool = true,
            otp: Bool = true,
            ipLists: Bool = true
        ) {
            self.profiles = profiles
            self.routes = routes
            self.settings = settings
            self.otp = otp
            self.ipLists = ipLists
        }

        public var anySelected: Bool { profiles || routes || settings || otp || ipLists }
    }

    public struct Inspection: Sendable {
        public let formatVersion: UInt32
        public let platform: String
        public let appVersion: String
        public let deviceName: String
        public let createdAt: String
        public let parts: Parts
        public let entryKeys: [String]
    }

    public static func hasMagic(_ data: Data) -> Bool {
        data.count >= 4 && Array(data.prefix(4)) == magic
    }

    public static func inspect(data: Data) throws -> Inspection {
        let (inspection, _) = try parseContainer(data: data, extractDatabase: false)
        return inspection
    }

    /// Exports selected `parts` from `database` into a desktop/Android-compatible `.thrbackup` v2 archive.
    public static func export(
        from database: ThroneDatabase,
        parts: Parts = Parts(),
        appVersion: String = "1.0.0",
        deviceName: String = "iPhone"
    ) throws -> Data {
        let tmpDir = FileManager.default.temporaryDirectory
        let snapshotURL = tmpDir.appendingPathComponent("thrbackup_export_\(UUID().uuidString).db")
        defer { try? FileManager.default.removeItem(at: snapshotURL) }

        try database.connection.backupTo(url: snapshotURL)
        // Strip unselected tables from snapshot for clean partial exports.
        if !(parts.profiles && parts.routes && parts.settings && parts.otp && parts.ipLists) {
            let snapConn = try SQLiteConnection(path: snapshotURL.path)
            defer { snapConn.close() }
            try snapConn.transaction {
                if !parts.profiles {
                    try snapConn.executeUnlocked("DELETE FROM profiles;")
                    try snapConn.executeUnlocked("DELETE FROM groups WHERE id != 0;")
                }
                if !parts.routes {
                    try snapConn.executeUnlocked("DELETE FROM route_rules;")
                    try snapConn.executeUnlocked("DELETE FROM route_profiles WHERE id != 1;")
                }
                if !parts.settings {
                    try snapConn.executeUnlocked("DELETE FROM settings;")
                }
                if !parts.otp {
                    try snapConn.executeUnlocked("DELETE FROM otp_profiles;")
                }
                if !parts.ipLists {
                    try snapConn.executeUnlocked("DELETE FROM ip_list_entries;")
                    try snapConn.executeUnlocked("DELETE FROM ip_lists;")
                    try snapConn.executeUnlocked("DELETE FROM ip_scans;")
                }
            }
            try? snapConn.execute("VACUUM;")
        }

        let dbBytes = try Data(contentsOf: snapshotURL)
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "EEE MMM d HH:mm:ss yyyy"

        let metaDict: [String: Any] = [
            "app_version": appVersion,
            "backup_version": contentVersion,
            "created_at": formatter.string(from: Date()),
            "device": ["id": AppEnvironment.mainBundleIdentifier, "name": deviceName],
            "ios": ["app_version": appVersion],
            "parts": [
                "icons": false,
                "ipLists": parts.ipLists,
                "otp": parts.otp,
                "profiles": parts.profiles,
                "routes": parts.routes,
                "settings": parts.settings
            ],
            "platform": "ios"
        ]
        let metaData = try JSONSerialization.data(withJSONObject: metaDict, options: [.sortedKeys])
        let metaJSON = String(data: metaData, encoding: .utf8) ?? "{}"

        var output = Data()
        output.append(contentsOf: magic)
        appendUInt32(&output, formatVersion)
        appendQString(&output, metaJSON)
        appendUInt32(&output, 1) // 1 entry: "database"
        appendQString(&output, databaseEntryKey)
        appendUInt32(&output, UInt32(dbBytes.count))
        output.append(dbBytes)
        return output
    }

    /// Restores selected `parts` from a `.thrbackup` v1/v2 archive into `targetDatabase`.
    public static func restore(data: Data, into targetDatabase: ThroneDatabase, parts: Parts? = nil) throws -> Inspection {
        let (inspection, dbData) = try parseContainer(data: data, extractDatabase: true)
        guard let dbData, !dbData.isEmpty else { throw BackupError.missingDatabase }

        let effective = Parts(
            profiles: (parts?.profiles ?? true) && inspection.parts.profiles,
            routes: (parts?.routes ?? true) && inspection.parts.routes,
            settings: (parts?.settings ?? true) && inspection.parts.settings,
            otp: (parts?.otp ?? true) && inspection.parts.otp,
            ipLists: (parts?.ipLists ?? true) && inspection.parts.ipLists
        )

        let tmpURL = FileManager.default.temporaryDirectory.appendingPathComponent("thrbackup_import_\(UUID().uuidString).db")
        defer { try? FileManager.default.removeItem(at: tmpURL) }
        try dbData.write(to: tmpURL, options: .atomic)

        let sourceDB = try ThroneDatabase(path: tmpURL.path)
        defer { sourceDB.connection.close() }

        if effective.profiles {
            let groups = try sourceDB.fetchGroups(includeArchived: true)
            let profiles = try sourceDB.fetchProfiles()
            try targetDatabase.connection.transaction {
                try targetDatabase.connection.executeUnlocked("DELETE FROM profiles;")
                try targetDatabase.connection.executeUnlocked("DELETE FROM groups_order;")
                try targetDatabase.connection.executeUnlocked("DELETE FROM groups;")
            }
            for g in groups { _ = try targetDatabase.saveGroup(g) }
            for p in profiles { _ = try targetDatabase.saveProfile(p) }
            try targetDatabase.connection.execute(
                "UPDATE entity_ids SET group_last_id = COALESCE((SELECT MAX(id) FROM groups), 0), profile_last_id = COALESCE((SELECT MAX(id) FROM profiles), 0);"
            )
        }

        if effective.routes {
            let routes = try sourceDB.fetchRouteProfiles()
            try targetDatabase.connection.transaction {
                try targetDatabase.connection.executeUnlocked("DELETE FROM route_rules;")
                try targetDatabase.connection.executeUnlocked("DELETE FROM route_profiles;")
            }
            for r in routes { _ = try targetDatabase.saveRouteProfile(r) }
            try targetDatabase.connection.execute(
                "UPDATE entity_ids SET route_profile_last_id = COALESCE((SELECT MAX(id) FROM route_profiles), 1);"
            )
        }

        if effective.otp {
            let otps = try sourceDB.fetchOTPProfiles()
            try targetDatabase.connection.execute("DELETE FROM otp_profiles;")
            for o in otps { _ = try targetDatabase.saveOTPProfile(o) }
            try targetDatabase.connection.execute(
                "UPDATE entity_ids SET otp_profile_last_id = COALESCE((SELECT MAX(id) FROM otp_profiles), 0);"
            )
        }

        if effective.settings {
            let importedSettings = sourceDB.loadSettings()
            try targetDatabase.saveSettings(importedSettings)
        }

        return inspection
    }

    // MARK: - Binary QDataStream Codec

    private static func parseContainer(data: Data, extractDatabase: Bool) throws -> (Inspection, Data?) {
        guard hasMagic(data) else { throw BackupError.notABackup }
        var offset = 4
        let version = try readUInt32(data, &offset)
        guard version >= 1 && version <= formatVersion else {
            throw BackupError.unsupportedVersion(version)
        }
        let metaText = try readQString(data, &offset) ?? "{}"
        let metaObj = (try? JSONSerialization.jsonObject(with: Data(metaText.utf8)) as? [String: Any]) ?? [:]
        let count = try readUInt32(data, &offset)
        guard count != nullLength else { throw BackupError.corrupt("invalid entry count") }

        var keys: [String] = []
        var extractedDB: Data?
        for _ in 0..<count {
            guard let key = try readQString(data, &offset) else {
                throw BackupError.corrupt("null entry key")
            }
            let size = try readUInt32(data, &offset)
            let byteLen = size == nullLength ? 0 : Int(size)
            guard offset + byteLen <= data.count else {
                throw BackupError.corrupt("truncated entry \(key)")
            }
            keys.append(key)
            if extractDatabase && key == databaseEntryKey {
                extractedDB = data.subdata(in: offset..<(offset + byteLen))
            }
            offset += byteLen
        }

        let hasDB = keys.contains(databaseEntryKey)
        let parts: Parts
        if version >= 2, let po = metaObj["parts"] as? [String: Any] {
            parts = Parts(
                profiles: (po["profiles"] as? Bool ?? false) && hasDB,
                routes: (po["routes"] as? Bool ?? false) && hasDB,
                settings: (po["settings"] as? Bool ?? false) && hasDB,
                otp: (po["otp"] as? Bool ?? false) && hasDB,
                ipLists: (po["ipLists"] as? Bool ?? false) && hasDB
            )
        } else {
            parts = Parts(profiles: hasDB, routes: hasDB, settings: hasDB, otp: false, ipLists: false)
        }

        let deviceObj = metaObj["device"] as? [String: Any]
        let inspection = Inspection(
            formatVersion: version,
            platform: (metaObj["platform"] as? String) ?? "",
            appVersion: (metaObj["app_version"] as? String) ?? "",
            deviceName: (deviceObj?["name"] as? String) ?? "",
            createdAt: (metaObj["created_at"] as? String) ?? "",
            parts: parts,
            entryKeys: keys
        )
        return (inspection, extractedDB)
    }

    private static func appendUInt32(_ data: inout Data, _ value: UInt32) {
        var le = value.littleEndian
        withUnsafeBytes(of: &le) { data.append(contentsOf: $0) }
    }

    private static func appendQString(_ data: inout Data, _ string: String) {
        let units = Array(string.utf16)
        appendUInt32(&data, UInt32(units.count * 2))
        for u in units {
            data.append(UInt8(u & 0xFF))
            data.append(UInt8((u >> 8) & 0xFF))
        }
    }

    private static func readUInt32(_ data: Data, _ offset: inout Int) throws -> UInt32 {
        guard offset + 4 <= data.count else { throw BackupError.corrupt("unexpected EOF") }
        let v = UInt32(data[offset])
            | (UInt32(data[offset + 1]) << 8)
            | (UInt32(data[offset + 2]) << 16)
            | (UInt32(data[offset + 3]) << 24)
        offset += 4
        return v
    }

    private static func readQString(_ data: Data, _ offset: inout Int) throws -> String? {
        let len = try readUInt32(data, &offset)
        if len == nullLength { return nil }
        guard len % 2 == 0, len <= maxTextBytes, offset + Int(len) <= data.count else {
            throw BackupError.corrupt("invalid QString length \(len)")
        }
        let count = Int(len) / 2
        var units = [UInt16](repeating: 0, count: count)
        for i in 0..<count {
            let lo = UInt16(data[offset + 2 * i])
            let hi = UInt16(data[offset + 2 * i + 1])
            units[i] = lo | (hi << 8)
        }
        offset += Int(len)
        return String(utf16CodeUnits: units, count: count)
    }
}
