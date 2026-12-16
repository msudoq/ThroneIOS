import Foundation

/// High-level SQLite repository over `throne.db` shared between ThroneApp, PacketTunnel, and ThroneWidget.
public final class ThroneDatabase: @unchecked Sendable {
    public static let shared: ThroneDatabase = {
        do {
            return try ThroneDatabase(path: AppEnvironment.databaseURL.path)
        } catch {
            let fallback = FileManager.default.temporaryDirectory.appendingPathComponent("throne_fallback.db").path
            return try! ThroneDatabase(path: fallback)
        }
    }()

    public let connection: SQLiteConnection

    public init(path: String) throws {
        self.connection = try SQLiteConnection(path: path)
        try ThroneSchema.initialize(connection)
    }

    // MARK: - ID Allocation

    func nextId(column: String) throws -> Int64 {
        let rows = try connection.queryUnlocked("SELECT \(column) AS v FROM entity_ids LIMIT 1;")
        let next = (rows.first?.int("v") ?? 0) + 1
        try connection.executeUnlocked("UPDATE entity_ids SET \(column) = ?;", bindings: [.int(next)])
        return next
    }

    // MARK: - Groups

    public func fetchGroups(includeArchived: Bool = true) throws -> [ProxyGroup] {
        let sql = """
        SELECT g.*, COALESCE(o.display_order, g.id) AS ord
        FROM groups g
        LEFT JOIN groups_order o ON o.group_id = g.id
        \(includeArchived ? "" : "WHERE g.archive = 0")
        ORDER BY ord ASC, g.id ASC;
        """
        return try connection.query(sql).map(decodeGroup)
    }

    public func fetchGroup(id: Int64) throws -> ProxyGroup? {
        let rows = try connection.query(
            "SELECT g.*, COALESCE(o.display_order, g.id) AS ord FROM groups g LEFT JOIN groups_order o ON o.group_id = g.id WHERE g.id = ? LIMIT 1;",
            bindings: [.int(id)]
        )
        return rows.first.map(decodeGroup)
    }

    @discardableResult
    public func saveGroup(
        _ group: ProxyGroup,
        subscription: SubscriptionFetchResult? = nil,
        clearExisting: Bool = false
    ) throws -> ProxyGroup {
        let now = Int64(Date().timeIntervalSince1970)
        return try connection.transaction {
            var copy = group
            if let subscription {
                guard !subscription.profiles.isEmpty else { throw SubscriptionFetchError.noProfiles }
                copy.subMetadata = subscription.metadata
                copy.subLastUpdate = now
            }
            if copy.id < 0 {
                copy.id = try nextId(column: "group_last_id")
                copy.createdAt = now
            }
            copy.updatedAt = now
            let metaJSON = encodeJSON(copy.subMetadata) ?? "{}"
            let pinnedJSON = encodeJSON(copy.pinnedIds) ?? "[]"
            let customOrderJSON = encodeJSON(copy.customOrderIds) ?? "[]"

            try connection.executeUnlocked("""
                INSERT INTO groups (
                    id, archive, skip_auto_update, name, url, info, sub_last_update,
                    front_proxy_id, landing_proxy_id, auto_clear_unavailable,
                    sort_method, sort_descending, route_id, pinned_json, custom_order_json,
                    sub_metadata_json, created_at, updated_at
                ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                ON CONFLICT(id) DO UPDATE SET
                    archive = excluded.archive,
                    skip_auto_update = excluded.skip_auto_update,
                    name = excluded.name,
                    url = excluded.url,
                    info = excluded.info,
                    sub_last_update = excluded.sub_last_update,
                    front_proxy_id = excluded.front_proxy_id,
                    landing_proxy_id = excluded.landing_proxy_id,
                    auto_clear_unavailable = excluded.auto_clear_unavailable,
                    sort_method = excluded.sort_method,
                    sort_descending = excluded.sort_descending,
                    route_id = excluded.route_id,
                    pinned_json = excluded.pinned_json,
                    custom_order_json = excluded.custom_order_json,
                    sub_metadata_json = excluded.sub_metadata_json,
                    updated_at = excluded.updated_at;
                """, bindings: [
                    .int(copy.id), .int(copy.archive ? 1 : 0), .int(copy.skipAutoUpdate ? 1 : 0),
                    .text(copy.name), .text(copy.url), .text(copy.info), .int(copy.subLastUpdate),
                    .int(copy.frontProxyId), .int(copy.landingProxyId), .int(copy.autoClearUnavailable ? 1 : 0),
                    .int(Int64(copy.sortMethod)), .int(copy.sortDescending ? 1 : 0), .int(copy.routeId),
                    .text(pinnedJSON), .text(customOrderJSON), .text(metaJSON),
                    .int(copy.createdAt), .int(copy.updatedAt)
                ])
            try connection.executeUnlocked(
                "INSERT OR REPLACE INTO groups_order (group_id, display_order) VALUES (?, ?);",
                bindings: [.int(copy.id), .int(Int64(copy.displayOrder))]
            )
            if let subscription {
                try mergeSubscriptionUnlocked(subscription.profiles, groupId: copy.id, clearExisting: clearExisting, now: now)
            }
            return copy
        }
    }

    // OutboundConfig.encodeJSON uses sorted keys. Match the complete configuration so that
    // distinct TLS/transport options survive and unchanged servers keep their IDs and stats.
    private func mergeSubscriptionUnlocked(_ incoming: [ProxyProfile], groupId: Int64, clearExisting: Bool, now: Int64) throws {
        let rows = try connection.queryUnlocked(
            "SELECT id, outbound_json FROM profiles WHERE gid = ? ORDER BY id;", bindings: [.int(groupId)]
        )
        var pending = Set(incoming.map(\.outboundJSON))
        for row in rows {
            if pending.remove(row.string("outbound_json")) == nil && clearExisting {
                try connection.executeUnlocked("DELETE FROM profiles WHERE id = ?;", bindings: [.int(row.int("id"))])
            }
        }
        for var profile in incoming where pending.remove(profile.outboundJSON) != nil {
            profile.id = try nextId(column: "profile_last_id")
            profile.groupId = groupId
            profile.createdAt = now
            profile.updatedAt = now
            try upsertProfileUnlocked(profile)
        }
    }

    public func deleteGroup(id: Int64) throws {
        guard id != 0 else { return }
        try connection.transaction {
            try connection.executeUnlocked("DELETE FROM profiles WHERE gid = ?;", bindings: [.int(id)])
            try connection.executeUnlocked("DELETE FROM groups_order WHERE group_id = ?;", bindings: [.int(id)])
            try connection.executeUnlocked("DELETE FROM groups WHERE id = ?;", bindings: [.int(id)])
        }
    }

    // MARK: - Profiles

    public func fetchProfiles(groupId: Int64? = nil, search: String = "") throws -> [ProxyProfile] {
        var clauses: [String] = []
        var bindings: [SQLiteValue] = []
        if let gid = groupId {
            clauses.append("gid = ?")
            bindings.append(.int(gid))
        }
        let q = search.trimmingCharacters(in: .whitespacesAndNewlines)
        if !q.isEmpty {
            clauses.append("(name LIKE ? OR type LIKE ? OR outbound_json LIKE ?)")
            let like = "%\(q)%"
            bindings.append(.text(like))
            bindings.append(.text(like))
            bindings.append(.text(like))
        }
        let whereSQL = clauses.isEmpty ? "" : "WHERE " + clauses.joined(separator: " AND ")
        let rows = try connection.query("SELECT * FROM profiles \(whereSQL) ORDER BY id ASC;", bindings: bindings)
        return rows.map(decodeProfile)
    }

    public func fetchProfile(id: Int64) throws -> ProxyProfile? {
        let rows = try connection.query("SELECT * FROM profiles WHERE id = ? LIMIT 1;", bindings: [.int(id)])
        return rows.first.map(decodeProfile)
    }

    @discardableResult
    public func saveProfile(_ profile: ProxyProfile) throws -> ProxyProfile {
        let now = Int64(Date().timeIntervalSince1970)
        return try connection.transaction {
            var copy = profile
            if copy.id <= 0 {
                copy.id = try nextId(column: "profile_last_id")
                copy.createdAt = now
            }
            copy.updatedAt = now
            try upsertProfileUnlocked(copy)
            return copy
        }
    }

    @discardableResult
    public func saveProfiles(_ profiles: [ProxyProfile], groupId: Int64, clearExisting: Bool = false) throws -> [ProxyProfile] {
        let now = Int64(Date().timeIntervalSince1970)
        return try connection.transaction {
            if clearExisting {
                try connection.executeUnlocked("DELETE FROM profiles WHERE gid = ?;", bindings: [.int(groupId)])
            }
            var saved: [ProxyProfile] = []
            for item in profiles {
                var copy = item
                copy.groupId = groupId
                if copy.id <= 0 {
                    copy.id = try nextId(column: "profile_last_id")
                    copy.createdAt = now
                }
                copy.updatedAt = now
                try upsertProfileUnlocked(copy)
                saved.append(copy)
            }
            return saved
        }
    }

    public func updateProfileTestResult(
        id: Int64,
        latency: Int? = nil,
        downloadSpeed: String? = nil,
        uploadSpeed: String? = nil,
        country: String? = nil,
        ipOut: String? = nil,
        serviceChecks: String? = nil
    ) throws {
        guard var profile = try fetchProfile(id: id) else { return }
        if let latency {
            profile.latency = latency
            profile.latencyAt = Int64(Date().timeIntervalSince1970)
        }
        if let downloadSpeed { profile.downloadSpeed = downloadSpeed }
        if let uploadSpeed { profile.uploadSpeed = uploadSpeed }
        if let country { profile.testCountry = country }
        if let ipOut { profile.ipOut = ipOut }
        if let serviceChecks { profile.serviceChecks = serviceChecks }
        try saveProfile(profile)
    }

    public func addProfileTraffic(id: Int64, upDelta: Int64, downDelta: Int64) throws {
        guard upDelta > 0 || downDelta > 0 else { return }
        try connection.execute(
            "UPDATE profiles SET traffic_up = traffic_up + ?, traffic_dl = traffic_dl + ? WHERE id = ?;",
            bindings: [.int(upDelta), .int(downDelta), .int(id)]
        )
    }

    public func deleteProfiles(ids: [Int64]) throws {
        guard !ids.isEmpty else { return }
        try connection.transaction {
            for id in ids {
                try connection.executeUnlocked("DELETE FROM profiles WHERE id = ?;", bindings: [.int(id)])
            }
        }
    }

    public func deduplicateGroup(groupId: Int64) throws -> Int {
        let profiles = try fetchProfiles(groupId: groupId)
        var seen = Set<String>()
        var duplicateIds: [Int64] = []
        for p in profiles {
            let cfg = p.config
            let key = "\(p.type.rawValue)|\(cfg.server.lowercased()):\(cfg.serverPort)|\(cfg.uuid)|\(cfg.password)|\(cfg.transport.type)|\(cfg.transport.path)"
            if !seen.insert(key).inserted {
                duplicateIds.append(p.id)
            }
        }
        try deleteProfiles(ids: duplicateIds)
        return duplicateIds.count
    }

    private func upsertProfileUnlocked(_ p: ProxyProfile) throws {
        try connection.executeUnlocked("""
            INSERT INTO profiles (
                id, type, name, gid, latency, latency_at, dl_speed, ul_speed,
                test_country, ip_out, outbound_json, traffic_dl, traffic_up,
                endpoint_json, service_checks, created_at, updated_at
            ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
            ON CONFLICT(id) DO UPDATE SET
                type = excluded.type,
                name = excluded.name,
                gid = excluded.gid,
                latency = excluded.latency,
                latency_at = excluded.latency_at,
                dl_speed = excluded.dl_speed,
                ul_speed = excluded.ul_speed,
                test_country = excluded.test_country,
                ip_out = excluded.ip_out,
                outbound_json = excluded.outbound_json,
                traffic_dl = excluded.traffic_dl,
                traffic_up = excluded.traffic_up,
                endpoint_json = excluded.endpoint_json,
                service_checks = excluded.service_checks,
                updated_at = excluded.updated_at;
            """, bindings: [
                .int(p.id), .text(p.type.rawValue), .text(p.name), .int(p.groupId),
                .int(Int64(p.latency)), .int(p.latencyAt), .text(p.downloadSpeed), .text(p.uploadSpeed),
                .text(p.testCountry), .text(p.ipOut), .text(p.outboundJSON),
                .int(p.trafficDown), .int(p.trafficUp), .text(p.endpointJSON), .text(p.serviceChecks),
                .int(p.createdAt), .int(p.updatedAt)
            ])
    }

    // MARK: - Row Decoders

    private func decodeGroup(_ row: SQLiteRow) -> ProxyGroup {
        ProxyGroup(
            id: row.int("id"),
            name: row.string("name", default: "Default"),
            archive: row.bool("archive"),
            skipAutoUpdate: row.bool("skip_auto_update"),
            url: row.string("url"),
            info: row.string("info"),
            subLastUpdate: row.int("sub_last_update"),
            frontProxyId: row.int("front_proxy_id", default: -1),
            landingProxyId: row.int("landing_proxy_id", default: -1),
            routeId: row.int("route_id", default: -1),
            autoClearUnavailable: row.bool("auto_clear_unavailable"),
            sortMethod: Int(row.int("sort_method")),
            sortDescending: row.bool("sort_descending"),
            pinnedIds: decodeJSON([Int64].self, from: row.string("pinned_json")) ?? [],
            customOrderIds: decodeJSON([Int64].self, from: row.string("custom_order_json")) ?? [],
            subMetadata: decodeJSON(SubMetadata.self, from: row.string("sub_metadata_json")) ?? SubMetadata(),
            displayOrder: Int(row.int("ord")),
            createdAt: row.int("created_at"),
            updatedAt: row.int("updated_at")
        )
    }

    private func decodeProfile(_ row: SQLiteRow) -> ProxyProfile {
        ProxyProfile(
            id: row.int("id"),
            type: OutboundType.canonical(row.string("type")),
            name: row.string("name"),
            groupId: row.int("gid"),
            latency: Int(row.int("latency")),
            latencyAt: row.int("latency_at"),
            downloadSpeed: row.string("dl_speed"),
            uploadSpeed: row.string("ul_speed"),
            testCountry: row.string("test_country"),
            ipOut: row.string("ip_out"),
            outboundJSON: row.string("outbound_json", default: "{}"),
            trafficDown: row.int("traffic_dl"),
            trafficUp: row.int("traffic_up"),
            endpointJSON: row.string("endpoint_json", default: "{}"),
            serviceChecks: row.string("service_checks"),
            createdAt: row.int("created_at"),
            updatedAt: row.int("updated_at")
        )
    }

    func encodeJSON<T: Encodable>(_ value: T) -> String? {
        guard let data = try? JSONEncoder().encode(value) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    func decodeJSON<T: Decodable>(_ type: T.Type, from text: String) -> T? {
        guard !text.isEmpty, let data = text.data(using: .utf8) else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }
}
