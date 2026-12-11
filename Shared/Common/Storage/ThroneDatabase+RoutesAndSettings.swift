import Foundation

extension ThroneDatabase {
    // MARK: - Route Profiles & Rules

    public func fetchRouteProfiles() throws -> [RouteProfile] {
        let rows = try connection.query("SELECT * FROM route_profiles ORDER BY display_order ASC, id ASC;")
        return try rows.map { row in
            var rp = decodeRouteProfile(row)
            rp.rules = try fetchRouteRules(routeProfileId: rp.id)
            return rp
        }
    }

    public func fetchRouteProfile(id: Int64) throws -> RouteProfile? {
        let rows = try connection.query("SELECT * FROM route_profiles WHERE id = ? LIMIT 1;", bindings: [.int(id)])
        guard let row = rows.first else { return nil }
        var rp = decodeRouteProfile(row)
        rp.rules = try fetchRouteRules(routeProfileId: rp.id)
        return rp
    }

    public func fetchRouteRules(routeProfileId: Int64) throws -> [RouteRule] {
        let rows = try connection.query(
            "SELECT * FROM route_rules WHERE route_profile_id = ? ORDER BY rule_order ASC;",
            bindings: [.int(routeProfileId)]
        )
        return rows.map(decodeRouteRule)
    }

    @discardableResult
    public func saveRouteProfile(_ route: RouteProfile) throws -> RouteProfile {
        let now = Int64(Date().timeIntervalSince1970)
        return try connection.transaction {
            var copy = route
            let existing = try connection.queryUnlocked("SELECT id FROM route_profiles WHERE id = ? LIMIT 1;", bindings: [.int(route.id)])
            if existing.isEmpty && route.id <= 0 {
                copy.id = try nextId(column: "route_profile_last_id")
                copy.createdAt = now
            }
            copy.updatedAt = now

            try connection.executeUnlocked("""
                INSERT INTO route_profiles (
                    id, name, default_outbound_id, is_raw, raw_route, prevent_modifications,
                    is_remote, remote_url, auto_update, remote_last_update, dns_json, custom_dns,
                    source_gid, display_order, created_at, updated_at
                ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                ON CONFLICT(id) DO UPDATE SET
                    name = excluded.name,
                    default_outbound_id = excluded.default_outbound_id,
                    is_raw = excluded.is_raw,
                    raw_route = excluded.raw_route,
                    prevent_modifications = excluded.prevent_modifications,
                    is_remote = excluded.is_remote,
                    remote_url = excluded.remote_url,
                    auto_update = excluded.auto_update,
                    remote_last_update = excluded.remote_last_update,
                    dns_json = excluded.dns_json,
                    custom_dns = excluded.custom_dns,
                    source_gid = excluded.source_gid,
                    display_order = excluded.display_order,
                    updated_at = excluded.updated_at;
                """, bindings: [
                    .int(copy.id), .text(copy.name), .int(copy.defaultOutboundId),
                    .int(copy.isRaw ? 1 : 0), .text(copy.rawRoute), .int(copy.preventModifications ? 1 : 0),
                    .int(copy.isRemote ? 1 : 0), .text(copy.remoteURL), .int(copy.autoUpdate ? 1 : 0),
                    .int(copy.remoteLastUpdate), .text(copy.dnsJSON), .int(copy.customDNS ? 1 : 0),
                    .int(copy.sourceGroupId), .int(Int64(copy.displayOrder)),
                    .int(copy.createdAt), .int(copy.updatedAt)
                ])

            try connection.executeUnlocked("DELETE FROM route_rules WHERE route_profile_id = ?;", bindings: [.int(copy.id)])
            for (idx, var rule) in copy.rules.enumerated() {
                rule.ruleOrder = idx
                try insertRouteRuleUnlocked(routeProfileId: copy.id, rule: rule)
            }
            return copy
        }
    }

    public func deleteRouteProfile(id: Int64) throws {
        guard id != 1 else { return }
        try connection.transaction {
            try connection.executeUnlocked("DELETE FROM route_rules WHERE route_profile_id = ?;", bindings: [.int(id)])
            try connection.executeUnlocked("DELETE FROM route_profiles WHERE id = ?;", bindings: [.int(id)])
        }
    }

    private func insertRouteRuleUnlocked(routeProfileId: Int64, rule: RouteRule) throws {
        try connection.executeUnlocked("""
            INSERT INTO route_rules (
                route_profile_id, rule_order, name, type, ip_version, network, protocol,
                inbound_json, domain_json, domain_suffix_json, domain_keyword_json, domain_regex_json,
                source_ip_cidr_json, source_ip_is_private, ip_cidr_json, ip_is_private,
                source_port_json, source_port_range_json, port_json, port_range_json,
                rule_set_json, invert, outbound_id, action, reject_method, no_drop,
                override_address, override_port, sniffers_json, sniff_override_dest, strategy,
                wifi_ssid_json, wifi_bssid_json, tls_fragment, tls_fragment_fallback_delay,
                tls_record_fragment, disabled, network_type_json, network_is_expensive
            ) VALUES (
                ?, ?, ?, ?, ?, ?, ?,
                ?, ?, ?, ?, ?,
                ?, ?, ?, ?,
                ?, ?, ?, ?,
                ?, ?, ?, ?, ?, ?,
                ?, ?, ?, ?, ?,
                ?, ?, ?, ?,
                ?, ?, ?, ?
            );
            """, bindings: [
                .int(routeProfileId), .int(Int64(rule.ruleOrder)), .text(rule.name), .int(Int64(rule.type)),
                .text(rule.ipVersion), .text(rule.network), .text(rule.protocolNames),
                .text(encodeJSON(rule.inbound) ?? "[]"), .text(encodeJSON(rule.domain) ?? "[]"),
                .text(encodeJSON(rule.domainSuffix) ?? "[]"), .text(encodeJSON(rule.domainKeyword) ?? "[]"),
                .text(encodeJSON(rule.domainRegex) ?? "[]"), .text(encodeJSON(rule.sourceIPCIDR) ?? "[]"),
                .int(rule.sourceIPIsPrivate ? 1 : 0), .text(encodeJSON(rule.ipCIDR) ?? "[]"),
                .int(rule.ipIsPrivate ? 1 : 0), .text(encodeJSON(rule.sourcePort) ?? "[]"),
                .text(encodeJSON(rule.sourcePortRange) ?? "[]"), .text(encodeJSON(rule.port) ?? "[]"),
                .text(encodeJSON(rule.portRange) ?? "[]"), .text(encodeJSON(rule.ruleSet) ?? "[]"),
                .int(rule.invert ? 1 : 0), .int(rule.outboundId), .text(rule.action),
                .text(rule.rejectMethod), .int(rule.noDrop ? 1 : 0), .text(rule.overrideAddress),
                .text(rule.overridePort), .text(encodeJSON(rule.sniffers) ?? "[]"),
                .int(rule.sniffOverrideDest ? 1 : 0), .text(rule.strategy),
                .text(encodeJSON(rule.wifiSSID) ?? "[]"), .text(encodeJSON(rule.wifiBSSID) ?? "[]"),
                .int(rule.tlsFragment ? 1 : 0), .text(rule.tlsFragmentFallbackDelay),
                .int(rule.tlsRecordFragment ? 1 : 0), .int(rule.disabled ? 1 : 0),
                .text(encodeJSON(rule.networkType) ?? "[]"), .int(rule.networkIsExpensive ? 1 : 0)
            ])
    }

    // MARK: - OTP Profiles

    public func fetchOTPProfiles() throws -> [OTPProfile] {
        let rows = try connection.query("SELECT * FROM otp_profiles ORDER BY sort_order ASC, id ASC;")
        return rows.map { r in
            var otp = OTPProfile()
            otp.id = r.int("id")
            otp.name = r.string("name")
            otp.issuer = r.string("issuer")
            otp.secret = r.string("secret")
            otp.algorithm = Int(r.int("algorithm"))
            otp.type = Int(r.int("type"))
            otp.digits = Int(r.int("digits", default: 6))
            otp.period = Int(r.int("period", default: 30))
            otp.counter = r.int("counter")
            otp.sortOrder = Int(r.int("sort_order"))
            return otp
        }
    }

    @discardableResult
    public func saveOTPProfile(_ otp: OTPProfile) throws -> OTPProfile {
        let now = Int64(Date().timeIntervalSince1970)
        return try connection.transaction {
            var copy = otp
            if copy.id <= 0 {
                copy.id = try nextId(column: "otp_profile_last_id")
            }
            try connection.executeUnlocked("""
                INSERT INTO otp_profiles (id, name, issuer, secret, algorithm, type, digits, period, counter, sort_order, created_at, updated_at)
                VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                ON CONFLICT(id) DO UPDATE SET
                    name = excluded.name, issuer = excluded.issuer, secret = excluded.secret,
                    algorithm = excluded.algorithm, type = excluded.type, digits = excluded.digits,
                    period = excluded.period, counter = excluded.counter, sort_order = excluded.sort_order,
                    updated_at = excluded.updated_at;
                """, bindings: [
                    .int(copy.id), .text(copy.name), .text(copy.issuer), .text(copy.secret),
                    .int(Int64(copy.algorithm)), .int(Int64(copy.type)), .int(Int64(copy.digits)),
                    .int(Int64(copy.period)), .int(copy.counter), .int(Int64(copy.sortOrder)),
                    .int(now), .int(now)
                ])
            return copy
        }
    }

    public func deleteOTPProfile(id: Int64) throws {
        try connection.execute("DELETE FROM otp_profiles WHERE id = ?;", bindings: [.int(id)])
    }

    // MARK: - Settings

    public func loadSettings() -> ThroneSettings {
        if let rows = try? connection.query("SELECT value FROM settings WHERE key = 'ios_settings_v1' LIMIT 1;"),
           let raw = rows.first?.string("value"),
           let decoded = decodeJSON(ThroneSettings.self, from: raw) {
            return decoded
        }
        // Fallback: hydrate compatible desktop keys if restored from a Desktop/Android `.thrbackup`.
        var s = ThroneSettings()
        if let rows = try? connection.query("SELECT key, value FROM settings;") {
            let map = Dictionary(uniqueKeysWithValues: rows.map { ($0.string("key"), $0.string("value")) })
            if let v = map["current_group"], let id = Int64(v) { s.currentGroupId = id }
            if let v = map["current_route_id"], let id = Int64(v) { s.currentRouteId = id }
            if let v = map["remote_dns"], !v.isEmpty { s.remoteDNS = v }
            if let v = map["direct_dns"], !v.isEmpty { s.directDNS = v }
            if let v = map["test_url"], !v.isEmpty { s.testURL = v }
            if let v = map["user_agent"], !v.isEmpty { s.userAgent = v }
            if let v = map["log_level"], !v.isEmpty { s.logLevel = v }
            if let v = map["fakedns"] { s.fakeDNS = (v == "true" || v == "1") }
            if let v = map["adblock_enable"] { s.adblockEnable = (v == "true" || v == "1") }
        }
        return s
    }

    public func saveSettings(_ settings: ThroneSettings) throws {
        guard let encoded = encodeJSON(settings) else { return }
        try connection.transaction {
            try connection.executeUnlocked(
                "INSERT OR REPLACE INTO settings (key, value) VALUES ('ios_settings_v1', ?);",
                bindings: [.text(encoded)]
            )
            // Also mirror key desktop-compatible entries for cross-platform `.thrbackup` portability.
            let mirrored: [(String, String)] = [
                ("current_group", String(settings.currentGroupId)),
                ("current_route_id", String(settings.currentRouteId)),
                ("remote_dns", settings.remoteDNS),
                ("direct_dns", settings.directDNS),
                ("test_url", settings.testURL),
                ("user_agent", settings.userAgent),
                ("log_level", settings.logLevel),
                ("fakedns", settings.fakeDNS ? "true" : "false"),
                ("adblock_enable", settings.adblockEnable ? "true" : "false"),
                ("vpn_mtu", String(settings.vpnMTU)),
                ("vpn_ipv6", settings.vpnIPv6 ? "true" : "false")
            ]
            for (k, v) in mirrored {
                try connection.executeUnlocked(
                    "INSERT OR REPLACE INTO settings (key, value) VALUES (?, ?);",
                    bindings: [.text(k), .text(v)]
                )
            }
        }
    }

    // MARK: - Private Decoders

    private func decodeRouteProfile(_ r: SQLiteRow) -> RouteProfile {
        var rp = RouteProfile()
        rp.id = r.int("id")
        rp.name = r.string("name", default: "Default")
        rp.defaultOutboundId = r.int("default_outbound_id", default: OutboundIds.proxy)
        rp.isRaw = r.bool("is_raw")
        rp.rawRoute = r.string("raw_route")
        rp.preventModifications = r.bool("prevent_modifications")
        rp.isRemote = r.bool("is_remote")
        rp.remoteURL = r.string("remote_url")
        rp.autoUpdate = r.bool("auto_update")
        rp.remoteLastUpdate = r.int("remote_last_update")
        rp.dnsJSON = r.string("dns_json")
        rp.customDNS = r.bool("custom_dns")
        rp.sourceGroupId = r.int("source_gid", default: -1)
        rp.displayOrder = Int(r.int("display_order"))
        rp.createdAt = r.int("created_at")
        rp.updatedAt = r.int("updated_at")
        return rp
    }

    private func decodeRouteRule(_ r: SQLiteRow) -> RouteRule {
        var rule = RouteRule()
        rule.ruleOrder = Int(r.int("rule_order"))
        rule.name = r.string("name")
        rule.type = Int(r.int("type"))
        rule.ipVersion = r.string("ip_version")
        rule.network = r.string("network")
        rule.protocolNames = r.string("protocol")
        rule.inbound = decodeJSON([String].self, from: r.string("inbound_json")) ?? []
        rule.domain = decodeJSON([String].self, from: r.string("domain_json")) ?? []
        rule.domainSuffix = decodeJSON([String].self, from: r.string("domain_suffix_json")) ?? []
        rule.domainKeyword = decodeJSON([String].self, from: r.string("domain_keyword_json")) ?? []
        rule.domainRegex = decodeJSON([String].self, from: r.string("domain_regex_json")) ?? []
        rule.sourceIPCIDR = decodeJSON([String].self, from: r.string("source_ip_cidr_json")) ?? []
        rule.sourceIPIsPrivate = r.bool("source_ip_is_private")
        rule.ipCIDR = decodeJSON([String].self, from: r.string("ip_cidr_json")) ?? []
        rule.ipIsPrivate = r.bool("ip_is_private")
        rule.sourcePort = decodeJSON([String].self, from: r.string("source_port_json")) ?? []
        rule.sourcePortRange = decodeJSON([String].self, from: r.string("source_port_range_json")) ?? []
        rule.port = decodeJSON([String].self, from: r.string("port_json")) ?? []
        rule.portRange = decodeJSON([String].self, from: r.string("port_range_json")) ?? []
        rule.ruleSet = decodeJSON([String].self, from: r.string("rule_set_json")) ?? []
        rule.invert = r.bool("invert")
        rule.outboundId = r.int("outbound_id", default: OutboundIds.proxy)
        rule.action = r.string("action", default: "route")
        rule.rejectMethod = r.string("reject_method")
        rule.noDrop = r.bool("no_drop")
        rule.overrideAddress = r.string("override_address")
        rule.overridePort = r.string("override_port")
        rule.sniffers = decodeJSON([String].self, from: r.string("sniffers_json")) ?? []
        rule.sniffOverrideDest = r.bool("sniff_override_dest")
        rule.strategy = r.string("strategy")
        rule.wifiSSID = decodeJSON([String].self, from: r.string("wifi_ssid_json")) ?? []
        rule.wifiBSSID = decodeJSON([String].self, from: r.string("wifi_bssid_json")) ?? []
        rule.tlsFragment = r.bool("tls_fragment")
        rule.tlsFragmentFallbackDelay = r.string("tls_fragment_fallback_delay")
        rule.tlsRecordFragment = r.bool("tls_record_fragment")
        rule.disabled = r.bool("disabled")
        rule.networkType = decodeJSON([String].self, from: r.string("network_type_json")) ?? []
        rule.networkIsExpensive = r.bool("network_is_expensive")
        return rule
    }
}
