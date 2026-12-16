import NetworkExtension
import SwiftUI
import UniformTypeIdentifiers

public struct ProfilesTabView: View {
    @EnvironmentObject private var appState: AppState

    @State private var editingProfile: ProxyProfile?
    @State private var isCreatingProfile = false
    @State private var editingGroup: ProxyGroup?
    @State private var isCreatingGroup = false
    @State private var isAddingSubscription = false
    @State private var sharingProfile: ProxyProfile?
    @State private var showQRScanner = false
    @State private var showFileImporter = false
    @State private var showManualImport = false
    @State private var manualImportText = ""

    public init() {}

    public var body: some View {
        NavigationStack {
            List {
                vpnStatusCard
                groupBarSection
                if appState.isUpdatingSubscription {
                    ProgressView(appState.t("profiles.loading_subscription"))
                        .frame(maxWidth: .infinity)
                }
                if let group = appState.selectedGroup, group.isSubscription, group.subMetadata.total > 0 {
                    subscriptionBanner(group)
                }
                profilesSection
            }
            .searchable(text: $appState.searchText, prompt: appState.t("profiles.search"))
            .navigationTitle(appState.t("profiles.title"))
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        Task { await appState.runBatchURLTest() }
                    } label: {
                        Image(systemName: "bolt.horizontal.circle")
                    }
                    .disabled(appState.isBusy || appState.profiles.isEmpty)
                }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Menu {
                        Button {
                            isAddingSubscription = true
                        } label: {
                            Label(appState.t("profiles.add_subscription"), systemImage: "link.badge.plus")
                        }
                        Button {
                            if let clip = UIPasteboard.general.string {
                                appState.importText(clip)
                            } else {
                                appState.errorMessage = appState.isRussian ? "В буфере обмена нет текста" : "No text on the clipboard"
                            }
                        } label: {
                            Label(appState.t("profiles.import_clipboard"), systemImage: "doc.on.clipboard")
                        }
                        Button {
                            showManualImport = true
                        } label: {
                            Label(appState.isRussian ? "Вставить текст / ссылку" : "Paste Link / Config", systemImage: "text.badge.plus")
                        }
                        Button {
                            showQRScanner = true
                        } label: {
                            Label(appState.t("profiles.scan_qr"), systemImage: "qrcode.viewfinder")
                        }
                        Button {
                            showFileImporter = true
                        } label: {
                            Label(appState.t("profiles.import_file"), systemImage: "folder")
                        }
                        Divider()
                        Button {
                            isCreatingProfile = true
                        } label: {
                            Label(appState.t("profiles.new_profile"), systemImage: "plus.circle")
                        }
                        Button {
                            isCreatingGroup = true
                        } label: {
                            Label(appState.t("profiles.new_group"), systemImage: "folder.badge.plus")
                        }
                        Divider()
                        Button {
                            appState.deduplicateCurrentGroup()
                        } label: {
                            Label(appState.t("profiles.deduplicate"), systemImage: "line.3.horizontal.decrease.circle")
                        }
                        Button(role: .destructive) {
                            appState.clearUnavailableInCurrentGroup()
                        } label: {
                            Label(appState.t("profiles.clear_unavailable"), systemImage: "trash")
                        }
                    } label: {
                        Image(systemName: "plus")
                    }
                    .disabled(appState.isUpdatingSubscription)
                }
            }
            .sheet(isPresented: $isCreatingProfile) {
                ProfileEditorView(profile: ProxyProfile(type: .vless, name: "", groupId: appState.selectedGroupId), isNew: true)
            }
            .sheet(item: $editingProfile) { prof in
                ProfileEditorView(profile: prof, isNew: false)
            }
            .sheet(isPresented: $isCreatingGroup) {
                GroupEditorSheet(group: ProxyGroup(name: ""), isNew: true)
            }
            .sheet(isPresented: $isAddingSubscription) {
                GroupEditorSheet(group: ProxyGroup(name: ""), isNew: true, subscriptionOnly: true)
            }
            .sheet(item: $editingGroup) { grp in
                GroupEditorSheet(group: grp, isNew: false)
            }
            .sheet(item: $sharingProfile) { prof in
                QRCodeShareSheet(profile: prof)
            }
            .sheet(isPresented: $showQRScanner) {
                QRScannerSheet { code in
                    appState.importText(code)
                }
            }
            .sheet(isPresented: $showManualImport) {
                NavigationStack {
                    Form {
                        TextEditor(text: $manualImportText)
                            .frame(minHeight: 180)
                            .font(.system(.caption, design: .monospaced))
                            .autocorrectionDisabled()
                            .textInputAutocapitalization(.never)
                    }
                    .navigationTitle(appState.isRussian ? "Импорт" : "Import")
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button(appState.t("action.cancel")) { showManualImport = false }
                        }
                        ToolbarItem(placement: .confirmationAction) {
                            Button(appState.t("action.add")) {
                                appState.importText(manualImportText)
                                manualImportText = ""
                                showManualImport = false
                            }
                            .disabled(manualImportText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        }
                    }
                }
            }
            .fileImporter(
                isPresented: $showFileImporter,
                allowedContentTypes: [.data, .json, .plainText],
                allowsMultipleSelection: false
            ) { result in
                if case .success(let urls) = result, let url = urls.first {
                    appState.importFile(url: url)
                }
            }
        }
    }

    // MARK: - Sections

    private var vpnStatusCard: some View {
        Section {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 12) {
                    Circle()
                        .fill(statusColor)
                        .frame(width: 12, height: 12)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(statusTitle)
                            .font(.headline)
                        Text(appState.snapshot.activeProfileName.isEmpty
                             ? (appState.isRussian ? "Профиль не выбран" : "No active profile")
                             : "\(appState.snapshot.activeProfileName) • \(appState.snapshot.activeProfileType)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button {
                        Task { await appState.toggleVPN() }
                    } label: {
                        Text(isActive ? appState.t("action.disconnect") : appState.t("action.connect"))
                            .fontWeight(.semibold)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8)
                            .background(isActive ? Color.red.opacity(0.15) : Color.green)
                            .foregroundColor(isActive ? .red : .white)
                            .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .disabled(appState.isBusy)
                }

                if appState.vpnStatus == .connected {
                    HStack(spacing: 16) {
                        Label(ThroneFormat.speed(appState.snapshot.uplinkBytesPerSec), systemImage: "arrow.up")
                        Label(ThroneFormat.speed(appState.snapshot.downlinkBytesPerSec), systemImage: "arrow.down")
                        Spacer()
                        Text("\(ThroneFormat.bytes(appState.snapshot.memoryBytes)) RAM")
                            .foregroundStyle(.secondary)
                    }
                    .font(.caption.monospacedDigit())

                    HStack {
                        Text(appState.snapshot.activeRouteName)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Picker("Mode", selection: Binding(
                            get: { appState.snapshot.clashMode },
                            set: { newMode in Task { await appState.setClashMode(newMode) } }
                        )) {
                            ForEach(appState.snapshot.clashModes, id: \.self) { m in
                                Text(m.capitalized).tag(m)
                            }
                        }
                        .pickerStyle(.segmented)
                        .frame(maxWidth: 220)
                    }
                }
            }
            .padding(.vertical, 4)
        }
    }

    private var groupBarSection: some View {
        Section {
            ScrollViewReader { reader in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(appState.groups) { grp in
                            groupButton(grp).id(grp.id)
                        }
                    }
                    .padding(.vertical, 2)
                }
                .onAppear { reader.scrollTo(appState.selectedGroupId, anchor: .center) }
                .onChange(of: appState.selectedGroupId) { id in
                    reader.scrollTo(id, anchor: .center)
                }
            }
            if let grp = appState.selectedGroup {
                HStack {
                    Button {
                        editingGroup = grp
                    } label: {
                        Label(appState.t("profiles.edit_group"), systemImage: "slider.horizontal.3")
                            .font(.caption)
                    }
                    .disabled(appState.isUpdatingSubscription)
                    Spacer()
                    if grp.isSubscription {
                        Button {
                            Task { await appState.updateSubscription(group: grp) }
                        } label: {
                            Label(appState.t("profiles.update_sub"), systemImage: "arrow.clockwise")
                                .font(.caption)
                        }
                        .disabled(appState.isBusy || appState.isUpdatingSubscription)
                    }
                }
                .buttonStyle(.borderless)
            }
        }
    }

    private func groupButton(_ group: ProxyGroup) -> some View {
        let selected = group.id == appState.selectedGroupId
        return Button {
            appState.selectGroup(group.id)
        } label: {
            HStack(spacing: 4) {
                if group.isSubscription {
                    Image(systemName: "arrow.triangle.2.circlepath").font(.caption2)
                }
                Text(group.name).font(.subheadline)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(selected ? Color.accentColor : Color.secondary.opacity(0.15))
            .foregroundColor(selected ? .white : .primary)
            .clipShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    private func subscriptionBanner(_ group: ProxyGroup) -> some View {
        let meta = group.subMetadata
        return Section {
            VStack(alignment: .leading, spacing: 6) {
                ProgressView(value: meta.usageFraction)
                    .tint(.green)
                HStack {
                    Text("\(ThroneFormat.bytes(meta.usedBytes)) / \(ThroneFormat.bytes(meta.total))")
                    Spacer()
                    if meta.expire > 0 {
                        let date = Date(timeIntervalSince1970: TimeInterval(meta.expire))
                        Text(date, style: .date)
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
        }
    }

    private var profilesSection: some View {
        let visible = appState.filteredProfiles
        return Section {
            if visible.isEmpty && !appState.isUpdatingSubscription {
                Text(appState.t(appState.profiles.isEmpty ? "profiles.empty" : "profiles.no_matches"))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 12)
            } else {
                let pinned = Set(appState.selectedGroup?.pinnedIds ?? [])
                ForEach(visible) { profile in
                    profileRow(profile, isPinned: pinned.contains(profile.id))
                }
            }
        } header: {
            if !appState.profiles.isEmpty {
                Text("\(appState.t("profiles.servers")) · \(visible.count)")
            }
        }
    }

    private func profileRow(_ profile: ProxyProfile, isPinned: Bool) -> some View {
        let isSelected = (profile.id == appState.activeProfileId)
        return Button {
            Task { await appState.connect(profile: profile) }
        } label: {
            HStack(spacing: 10) {
                RoundedRectangle(cornerRadius: 3)
                    .fill(isSelected && appState.vpnStatus == .connected ? Color.green : Color(hex: profile.type.badgeColorHex))
                    .frame(width: 4, height: appState.settings.compactProfileRows ? 26 : 36)

                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        if isPinned {
                            Image(systemName: "pin.fill")
                                .font(.caption2)
                                .foregroundStyle(.orange)
                        }
                        Text(profile.name)
                            .font(.body)
                            .fontWeight(isSelected ? .semibold : .regular)
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                    }
                    HStack(spacing: 6) {
                        Text(profile.type.displayName)
                            .font(.caption2.bold())
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color(hex: profile.type.badgeColorHex).opacity(0.16))
                            .foregroundColor(Color(hex: profile.type.badgeColorHex))
                            .clipShape(Capsule())
                        if appState.settings.showAddressInList && !appState.settings.compactProfileRows {
                            Text(profile.displayAddress)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                }
                Spacer()
                if profile.latency != 0 {
                    Text(profile.latency > 0 ? "\(profile.latency) ms" : "ERR")
                        .font(.caption.monospacedDigit())
                        .foregroundColor(ThroneFormat.latencyColor(profile.latency))
                }
                if isSelected {
                    Image(systemName: appState.vpnStatus == .connected ? "checkmark.circle.fill" : "circle.inset.filled")
                        .foregroundStyle(.green)
                }
            }
        }
        .swipeActions(edge: .trailing) {
            Button(role: .destructive) {
                appState.deleteProfiles(ids: [profile.id])
            } label: {
                Label(appState.t("action.delete"), systemImage: "trash")
            }
            Button {
                editingProfile = profile
            } label: {
                Label(appState.t("action.edit"), systemImage: "pencil")
            }
            .tint(.blue)
        }
        .contextMenu {
            Button { Task { await appState.connect(profile: profile) } } label: {
                Label(appState.t("action.connect"), systemImage: "play.fill")
            }
            Button { editingProfile = profile } label: {
                Label(appState.t("action.edit"), systemImage: "pencil")
            }
            Button { sharingProfile = profile } label: {
                Label(appState.t("action.share"), systemImage: "qrcode")
            }
            Button { appState.togglePin(profileId: profile.id) } label: {
                Label(isPinned ? appState.t("profiles.unpin") : appState.t("profiles.pin"), systemImage: isPinned ? "pin.slash" : "pin")
            }
            Button {
                Task { await appState.runBatchURLTest(targetProfiles: [profile]) }
            } label: {
                Label(appState.t("action.test"), systemImage: "bolt")
            }
            Divider()
            Button(role: .destructive) {
                appState.deleteProfiles(ids: [profile.id])
            } label: {
                Label(appState.t("action.delete"), systemImage: "trash")
            }
        }
    }

    private var isActive: Bool {
        appState.vpnStatus == .connected || appState.vpnStatus == .connecting || appState.vpnStatus == .reasserting
    }

    private var statusColor: Color {
        switch appState.vpnStatus {
        case .connected: return .green
        case .connecting, .reasserting: return .orange
        case .disconnecting: return .yellow
        default: return .gray
        }
    }

    private var statusTitle: String {
        switch appState.vpnStatus {
        case .connected: return appState.t("status.connected")
        case .connecting: return appState.t("status.connecting")
        case .reasserting: return appState.t("status.reasserting")
        case .disconnecting: return appState.t("status.disconnecting")
        default: return appState.t("status.disconnected")
        }
    }
}
