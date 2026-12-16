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
    @Published private(set) var isUpdatingSubscription = false
    @Published var pendingSubscription: SubscriptionLink?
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
            selectedGroupId = groups.contains(where: { $0.id == settings.currentGroupId })
                ? settings.currentGroupId
                : (groups.first?.id ?? 0)
            profiles = try db.fetchProfiles(groupId: selectedGroupId)
            allProfiles = try db.fetchProfiles()
            routes = try db.fetchRouteProfiles()
            activeProfileId = SharedTunnelStateStore.activeProfileId
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    public func selectGroup(_ id: Int64) {
        if selectedGroupId != id { searchText = "" }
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
            selectGroup(saved.id)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    public func deleteGroup(id: Int64) {
        do {
            try db.deleteGroup(id: id)
            selectGroup(0)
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

    public func importText(_ text: String, confirmSubscription: Bool = false) {
        if let link = SubscriptionLink(text, automatic: true) {
            if confirmSubscription {
                pendingSubscription = link
            } else {
                addSubscription(link)
            }
            return
        }
        let parsed = ProxyLinkParser.parse(text: text, xrayVlessPreference: settings.xrayVlessPreference)
        guard !parsed.isEmpty else {
            errorMessage = isRussian ? "Не удалось распознать профили" : "No valid proxy profiles found"
            return
        }
        do {
            _ = try db.saveProfiles(parsed, groupId: selectedGroupId)
            searchText = ""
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
            guard let text = String(data: data, encoding: .utf8) else {
                errorMessage = isRussian ? "Не удалось прочитать файл" : "Could not read the file"
                return
            }
            importText(text, confirmSubscription: true)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    public func handleOpenURL(_ url: URL) {
        if url.isFileURL {
            importFile(url: url)
        } else {
            importText(url.absoluteString, confirmSubscription: true)
        }
    }

    func addSubscription(_ link: SubscriptionLink) {
        let group = link.group(in: groups)
        Task { await updateSubscription(group: group, selectAfterUpdate: true) }
    }

    func submitGroup(_ draft: ProxyGroup) {
        var group = draft
        group.name = group.name.trimmingCharacters(in: .whitespacesAndNewlines)
        group.url = group.url.trimmingCharacters(in: .whitespacesAndNewlines)
        if group.isSubscription {
            guard let link = SubscriptionLink(group.url) else {
                errorMessage = subscriptionMessage(SubscriptionFetchError.invalidURL)
                return
            }
            if group.id < 0 {
                let existing = link.group(in: groups)
                if existing.id >= 0 {
                    addSubscription(link)
                    return
                }
            }
            group.url = link.url.absoluteString
            if group.name.isEmpty { group.name = link.name ?? "" }
            if group.subLastUpdate == 0 || groups.first(where: { $0.id == group.id })?.url != group.url {
                Task { await updateSubscription(group: group, selectAfterUpdate: true) }
                return
            }
        } else {
            group.subMetadata = SubMetadata()
            group.subLastUpdate = 0
        }
        if group.name.isEmpty { group.name = group.isSubscription ? "Subscription" : "Group" }
        saveGroup(group)
    }

    public func updateSubscription(group: ProxyGroup, selectAfterUpdate: Bool = false) async {
        guard group.isSubscription, !isUpdatingSubscription else { return }
        isUpdatingSubscription = true
        defer { isUpdatingSubscription = false }
        let original = groups.first { $0.id == group.id }
        do {
            let result = try await SubscriptionFetcher.fetch(url: group.url, settings: settings)
            // A group can be edited or deleted while the request is in flight.
            guard group.id < 0 || (original != nil && groups.first(where: { $0.id == group.id }) == original) else {
                errorMessage = isRussian ? "Группа изменилась. Повторите обновление." : "Group changed. Please refresh again."
                return
            }
            var updated = group
            if updated.name.isEmpty || updated.name == "Subscription" {
                let title = result.title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                updated.name = title.isEmpty ? (URL(string: group.url)?.host ?? "Subscription") : title
            }
            let saved = try db.saveGroup(updated, subscription: result, clearExisting: settings.subClearBeforeUpdate)
            if selectAfterUpdate {
                searchText = ""
                selectGroup(saved.id)
            } else {
                reloadAll()
            }
            toastMessage = isRussian ? "Подписка обновлена (\(result.profiles.count))" : "Subscription updated (\(result.profiles.count))"
        } catch {
            errorMessage = subscriptionMessage(error)
        }
    }

    private func subscriptionMessage(_ error: Error) -> String {
        guard isRussian, let error = error as? SubscriptionFetchError else { return error.localizedDescription }
        switch error {
        case .invalidURL: return "Проверьте ссылку на подписку. Она должна начинаться с http:// или https://."
        case .httpError(let code): return "Сервер подписки вернул ошибку HTTP \(code)."
        case .emptyResponse: return "Сервер подписки вернул пустой ответ."
        case .webPage: return "По ссылке открывается веб-страница. Скопируйте прямую ссылку на подписку."
        case .noProfiles: return "В подписке не найдено серверов поддерживаемого формата."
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
