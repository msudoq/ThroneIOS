import Combine
import Foundation
import NetworkExtension
import SwiftUI
import WidgetKit

@MainActor
public final class AppState: ObservableObject {
    @Published public var groups: [ProxyGroup] = []
    @Published public var selectedGroupId: Int64 = 0
    @Published public var profiles: [ProxyProfile] = []
    @Published public var allProfiles: [ProxyProfile] = []
    @Published public var routes: [RouteProfile] = []
    @Published public var settings: ThroneSettings = ThroneSettings()

    @Published public var vpnStatus: NEVPNStatus = .disconnected
    @Published public var snapshot: TunnelStatusSnapshot = SharedTunnelStateStore.loadSnapshot()
    @Published public var activeProfileId: Int64 = SharedTunnelStateStore.activeProfileId

    @Published public var searchText: String = ""
    @Published public var isBusy: Bool = false
    @Published public var toastMessage: String?
    @Published public var errorMessage: String?

    private let db = ThroneDatabase.shared
    private let vpn = VPNTunnelController.shared
    private var cancellables = Set<AnyCancellable>()
    private var pollTask: Task<Void, Never>?

    public init() {
        vpn.$status
            .receive(on: DispatchQueue.main)
            .sink { [weak self] newStatus in
                self?.vpnStatus = newStatus
                WidgetCenter.shared.reloadAllTimelines()
            }
            .store(in: &cancellables)

        vpn.$snapshot
            .receive(on: DispatchQueue.main)
            .sink { [weak self] newSnap in
                self?.snapshot = newSnap
            }
            .store(in: &cancellables)
    }

    public func t(_ key: String) -> String {
        L10n.t(key, lang: settings.appLanguage)
    }

    public var isRussian: Bool {
        L10n.resolveLanguage(settings.appLanguage) == "ru"
    }

    public var colorScheme: ColorScheme? {
        switch settings.appTheme {
        case "light": return .light
        case "dark": return .dark
        default: return nil
        }
    }

    public var selectedGroup: ProxyGroup? {
        groups.first(where: { $0.id == selectedGroupId }) ?? groups.first
    }

    public var activeRoute: RouteProfile {
        routes.first(where: { $0.id == settings.currentRouteId })
            ?? routes.first
            ?? RoutePresets.bypassLanAndRU()
    }

    public var filteredProfiles: [ProxyProfile] {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let groupPinned = Set(selectedGroup?.pinnedIds ?? [])
        let base = q.isEmpty ? profiles : profiles.filter {
            $0.name.lowercased().contains(q)
            || $0.type.displayName.lowercased().contains(q)
            || $0.displayAddress.lowercased().contains(q)
        }
        return base.sorted { a, b in
            let ap = groupPinned.contains(a.id)
            let bp = groupPinned.contains(b.id)
            if ap != bp { return ap }
            let method = selectedGroup?.sortMethod ?? 0
            let desc = selectedGroup?.sortDescending ?? false
            switch method {
            case 1: // latency
                let al = a.latency > 0 ? a.latency : Int.max
                let bl = b.latency > 0 ? b.latency : Int.max
                if al != bl { return desc ? al > bl : al < bl }
            case 2: // name
                let cmp = a.name.localizedCaseInsensitiveCompare(b.name)
                if cmp != .orderedSame { return desc ? cmp == .orderedDescending : cmp == .orderedAscending }
            default:
                break
            }
            return desc ? a.id > b.id : a.id < b.id
        }
    }

    // MARK: - Loading & Polling

    public func reloadAll() {
        do {
            settings = db.loadSettings()
            groups = try db.fetchGroups(includeArchived: false)
            if !groups.contains(where: { $0.id == selectedGroupId }) {
                selectedGroupId = groups.contains(where: { $0.id == settings.currentGroupId })
                    ? settings.currentGroupId
                    : (groups.first?.id ?? 0)
            }
            profiles = try db.fetchProfiles(groupId: selectedGroupId)
            allProfiles = try db.fetchProfiles()
            routes = try db.fetchRouteProfiles()
            activeProfileId = SharedTunnelStateStore.activeProfileId
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    public func selectGroup(_ id: Int64) {
        selectedGroupId = id
        settings.currentGroupId = id
        saveSettingsQuietly()
        reloadAll()
    }

    public func startPolling() {
        pollTask?.cancel()
        pollTask = Task { [weak self] in
            await VPNTunnelController.shared.syncStateFromSystem()
            while !Task.isCancelled {
                guard let self else { return }
                if self.vpnStatus == .connected {
                    if let snap = await self.vpn.refreshStatus() {
                        self.snapshot = snap
                        WidgetCenter.shared.reloadAllTimelines()
                    }
                }
                try? await Task.sleep(nanoseconds: 2_000_000_000)
            }
        }
    }

    // MARK: - VPN Control

    public func connect(profile: ProxyProfile) async {
        isBusy = true
        defer { isBusy = false }
        do {
            activeProfileId = profile.id
            try await vpn.startTunnel(
                profile: profile,
                routeProfile: activeRoute,
                settings: settings,
                allProfiles: allProfiles
            )
            WidgetCenter.shared.reloadAllTimelines()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    public func stopVPN() async {
        await vpn.stopTunnel()
        WidgetCenter.shared.reloadAllTimelines()
    }

    public func toggleVPN() async {
        if vpnStatus == .connected || vpnStatus == .connecting || vpnStatus == .reasserting {
            await stopVPN()
        } else if let target = allProfiles.first(where: { $0.id == activeProfileId }) ?? profiles.first ?? allProfiles.first {
            await connect(profile: target)
        } else {
            errorMessage = isRussian ? "Сначала добавьте профиль" : "Add a profile first"
        }
    }

    public func setClashMode(_ mode: String) async {
        do {
            try await vpn.setClashMode(mode)
            _ = await vpn.refreshStatus()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    // MARK: - Profiles & Groups CRUD

    public func saveProfile(_ profile: ProxyProfile) {
        do {
            var copy = profile
            if copy.groupId < 0 { copy.groupId = selectedGroupId }
            _ = try db.saveProfile(copy)
            reloadAll()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    public func deleteProfiles(ids: [Int64]) {
        do {
            try db.deleteProfiles(ids: ids)
            reloadAll()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    public func togglePin(profileId: Int64) {
        guard var group = selectedGroup else { return }
        if let idx = group.pinnedIds.firstIndex(of: profileId) {
            group.pinnedIds.remove(at: idx)
        } else {
            group.pinnedIds.append(profileId)
        }
        saveGroup(group)
    }

    public func saveGroup(_ group: ProxyGroup) {
        do {
            let saved = try db.saveGroup(group)
            selectedGroupId = saved.id
            reloadAll()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    public func deleteGroup(id: Int64) {
        do {
            try db.deleteGroup(id: id)
            selectedGroupId = 0
            reloadAll()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    public func deduplicateCurrentGroup() {
        do {
            let count = try db.deduplicateGroup(groupId: selectedGroupId)
            reloadAll()
            toastMessage = isRussian ? "Удалено дубликатов: \(count)" : "Removed duplicates: \(count)"
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    public func clearUnavailableInCurrentGroup() {
        let badIds = profiles.filter { $0.latency < 0 }.map(\.id)
        deleteProfiles(ids: badIds)
        toastMessage = isRussian ? "Удалено недоступных: \(badIds.count)" : "Removed unavailable: \(badIds.count)"
    }

    // MARK: - Import & Subscriptions

    public func importText(_ text: String) {
        let parsed = ProxyLinkParser.parse(text: text, xrayVlessPreference: settings.xrayVlessPreference)
        guard !parsed.isEmpty else {
            errorMessage = isRussian ? "Не удалось распознать профили" : "No valid proxy profiles found"
            return
        }
        do {
            _ = try db.saveProfiles(parsed, groupId: selectedGroupId)
            reloadAll()
            toastMessage = isRussian ? "Импортировано профилей: \(parsed.count)" : "Imported \(parsed.count) profile(s)"
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    public func importFile(url: URL) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        do {
            let data = try Data(contentsOf: url)
            if ThrBackupArchive.hasMagic(data) {
                _ = try ThrBackupArchive.restore(data: data, into: db)
                reloadAll()
                toastMessage = isRussian ? "Резервная копия восстановлена" : "Backup restored"
                return
            }
            if let text = String(data: data, encoding: .utf8) {
                importText(text)
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    public func handleOpenURL(_ url: URL) {
        if url.isFileURL {
            importFile(url: url)
        } else {
            importText(url.absoluteString)
        }
    }

    public func updateSubscription(group: ProxyGroup) async {
        guard group.isSubscription else { return }
        isBusy = true
        defer { isBusy = false }
        do {
            let result = try await SubscriptionFetcher.fetch(url: group.url, settings: settings)
            _ = try db.saveProfiles(result.profiles, groupId: group.id, clearExisting: settings.subClearBeforeUpdate)
            var updated = group
            updated.subMetadata = result.metadata
            updated.subLastUpdate = Int64(Date().timeIntervalSince1970)
            if let title = result.title, !title.isEmpty, updated.name == "Subscription" {
                updated.name = title
            }
            _ = try db.saveGroup(updated)
            reloadAll()
            toastMessage = isRussian ? "Подписка обновлена (\(result.profiles.count))" : "Subscription updated (\(result.profiles.count))"
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    // MARK: - Testing & Routes & Settings

    public func runBatchURLTest(targetProfiles: [ProxyProfile]? = nil) async {
        let list = targetProfiles ?? profiles
        guard !list.isEmpty else { return }
        isBusy = true
        defer { isBusy = false }
        let results = await CoreToolsBridge.runURLTest(profiles: list, settings: settings, allProfiles: allProfiles)
        for (id, res) in results {
            let latency = res.error == nil ? Int(res.latencyMs) : -1
            try? db.updateProfileTestResult(id: id, latency: latency)
        }
        reloadAll()
    }

    public func saveRouteProfile(_ route: RouteProfile) {
        do {
            _ = try db.saveRouteProfile(route)
            reloadAll()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    public func deleteRouteProfile(id: Int64) {
        do {
            try db.deleteRouteProfile(id: id)
            if settings.currentRouteId == id {
                settings.currentRouteId = 1
                saveSettingsQuietly()
            }
            reloadAll()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    public func saveSettings() {
        do {
            try db.saveSettings(settings)
            toastMessage = isRussian ? "Настройки сохранены" : "Settings saved"
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    public func saveSettingsQuietly() {
        try? db.saveSettings(settings)
    }
}
