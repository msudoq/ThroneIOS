import SwiftUI
import UniformTypeIdentifiers

public struct WarpAndKeygenView: View {
    @EnvironmentObject private var appState: AppState
    @State private var tunnelType = "wireguard"
    @State private var warpResult: WarpRegistrationResult?
    @State private var wgPair: (privateKey: String, publicKey: String)?
    @State private var quicDomain = "cloudflare.com"
    @State private var quicSignatures: [String] = []
    @State private var isWorking = false
    @State private var statusMessage = ""

    public var body: some View {
        Form {
            Section("Cloudflare WARP") {
                Picker("Tunnel Type", selection: $tunnelType) {
                    Text("WireGuard").tag("wireguard")
                    Text("MASQUE").tag("masque")
                }
                Button {
                    Task { await registerWarp() }
                } label: {
                    if isWorking { ProgressView() }
                    else { Label(appState.isRussian ? "Зарегистрировать WARP" : "Register WARP Account", systemImage: "bolt.shield") }
                }
                .disabled(isWorking)

                if let res = warpResult {
                    LabeledContent("Endpoint", value: res.endpoint)
                    LabeledContent("IPv4", value: res.ipv4)
                    LabeledContent("IPv6", value: res.ipv6)
                    Button(appState.isRussian ? "Сохранить в настройки WARP" : "Save to WARP Exit Settings") {
                        applyWarpToSettings(res)
                    }
                    Button(appState.isRussian ? "Создать профиль WARP" : "Create WARP Profile") {
                        createWarpProfile(res)
                    }
                }
            }

            Section("WireGuard KeyPair") {
                Button(appState.isRussian ? "Сгенерировать ключи" : "Generate KeyPair") {
                    do {
                        wgPair = try CoreToolsBridge.generateWireGuardKeyPair()
                    } catch {
                        statusMessage = error.localizedDescription
                    }
                }
                if let wgPair {
                    LabeledContent("Private", value: wgPair.privateKey).textSelection(.enabled)
                    LabeledContent("Public", value: wgPair.publicKey).textSelection(.enabled)
                }
            }

            Section("AmneziaWG QUIC Signature (I1..I5)") {
                TextField("Domain (e.g. cloudflare.com)", text: $quicDomain)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                Button(appState.isRussian ? "Сгенерировать сигнатуру" : "Generate Signature") {
                    do {
                        quicSignatures = try CoreToolsBridge.generateQuicSignature(domain: quicDomain)
                    } catch {
                        statusMessage = error.localizedDescription
                    }
                }
                ForEach(Array(quicSignatures.enumerated()), id: \.offset) { idx, sig in
                    Text("I\(idx + 1): \(sig)").font(.caption2.monospaced()).textSelection(.enabled)
                }
            }

            if !statusMessage.isEmpty {
                Section {
                    Text(statusMessage).font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .navigationTitle(appState.t("tools.warp"))
    }

    private func registerWarp() async {
        isWorking = true; defer { isWorking = false }
        do {
            warpResult = try await CoreToolsBridge.registerWarp(tunnelType: tunnelType)
            statusMessage = ""
        } catch {
            statusMessage = error.localizedDescription
        }
    }

    private func applyWarpToSettings(_ res: WarpRegistrationResult) {
        if tunnelType == "masque" {
            appState.settings.warpMode = "masque"
            appState.settings.warpMasqueEndpoint = res.endpoint
            appState.settings.warpMasquePrivateKey = res.privateKey
            appState.settings.warpMasquePeerPublicKey = res.peerPublicKey
            appState.settings.warpMasqueInterfaceAddrs = [res.ipv4, res.ipv6].filter { !$0.isEmpty }
        } else {
            appState.settings.warpMode = "wireguard"
            appState.settings.warpEndpoint = res.endpoint
            appState.settings.warpPrivateKey = res.privateKey
            appState.settings.warpPublicKey = res.peerPublicKey
            appState.settings.warpInterfaceAddrs = [res.ipv4, res.ipv6].filter { !$0.isEmpty }
            appState.settings.warpReserved = res.reserved
        }
        appState.saveSettings()
    }

    private func createWarpProfile(_ res: WarpRegistrationResult) {
        var cfg = OutboundConfig(type: tunnelType == "masque" ? .masque : .wireguard, name: "WARP \(res.endpoint)")
        let (host, port) = ProxyLinkParser.splitHostPort(res.endpoint, defaultPort: tunnelType == "masque" ? 443 : 2408)
        cfg.server = host
        cfg.serverPort = port
        cfg.privateKey = res.privateKey
        cfg.peerPublicKey = res.peerPublicKey
        cfg.localAddress = [res.ipv4, res.ipv6].filter { !$0.isEmpty }
        cfg.reserved = res.reserved.compactMap(Int.init)
        appState.saveProfile(ProxyProfile(type: cfg.type, name: cfg.name, groupId: appState.selectedGroupId, outboundJSON: cfg.encodeJSON()))
        appState.toastMessage = appState.isRussian ? "Профиль WARP создан" : "WARP profile created"
    }
}

public struct VPNAuthChallengeView: View {
    @EnvironmentObject private var appState: AppState
    @State private var tag = "proxy"
    @State private var challengeId = ""
    @State private var username = ""
    @State private var password = ""
    @State private var secret = ""
    @State private var statusJSON = "[]"

    public var body: some View {
        Form {
            Section(appState.isRussian ? "Статус OpenVPN / OpenConnect" : "Endpoint Status") {
                Button(appState.t("action.refresh")) {
                    Task {
                        statusJSON = (try? await VPNTunnelController.shared.fetchVPNAuthStatus()) ?? "[]"
                    }
                }
                Text(statusJSON).font(.caption2.monospaced()).textSelection(.enabled)
            }
            Section(appState.isRussian ? "Отправить ответ на запрос" : "Submit Auth Challenge") {
                TextField("Endpoint Tag", text: $tag)
                TextField("Challenge ID", text: $challengeId)
                TextField("Username", text: $username).autocorrectionDisabled().textInputAutocapitalization(.never)
                SecureField("Password", text: $password)
                TextField("OTP / Secret", text: $secret)
                Button(appState.t("action.save")) {
                    Task {
                        let payload = ["username": username, "password": password, "secret": secret]
                        if let data = try? JSONSerialization.data(withJSONObject: payload),
                           let json = String(data: data, encoding: .utf8) {
                            try? await VPNTunnelController.shared.submitVPNChallenge(tag: tag, id: challengeId, answerJSON: json)
                            appState.toastMessage = appState.isRussian ? "Отправлено" : "Submitted"
                        }
                    }
                }
                Button(appState.t("action.cancel"), role: .destructive) {
                    Task { try? await VPNTunnelController.shared.cancelVPNChallenge(tag: tag, id: challengeId) }
                }
            }
        }
        .navigationTitle(appState.t("tools.vpn_auth"))
        .task {
            if appState.vpnStatus == .connected {
                statusJSON = (try? await VPNTunnelController.shared.fetchVPNAuthStatus()) ?? "[]"
            }
        }
    }
}

public struct BackupRestoreView: View {
    @EnvironmentObject private var appState: AppState
    @State private var exportParts = ThrBackupArchive.Parts()
    @State private var restoreParts = ThrBackupArchive.Parts()
    @State private var exportedURL: URL?
    @State private var pendingImportData: Data?
    @State private var pendingInspection: ThrBackupArchive.Inspection?
    @State private var showImporter = false
    @State private var message = ""

    public var body: some View {
        Form {
            Section(appState.isRussian ? "Экспорт (.thrbackup v2)" : "Export (.thrbackup v2)") {
                Toggle(appState.t("tab.profiles"), isOn: $exportParts.profiles)
                Toggle(appState.t("tab.routing"), isOn: $exportParts.routes)
                Toggle(appState.t("tab.settings"), isOn: $exportParts.settings)
                Toggle("OTP", isOn: $exportParts.otp)
                Button(appState.isRussian ? "Создать резервную копию" : "Create Backup") {
                    createBackup()
                }
                .disabled(!exportParts.anySelected)
                if let exportedURL {
                    ShareLink(item: exportedURL) {
                        Label(appState.isRussian ? "Экспортировать файл" : "Share Backup File", systemImage: "square.and.arrow.up")
                    }
                }
            }

            Section(appState.isRussian ? "Восстановление" : "Restore") {
                Button(appState.isRussian ? "Выбрать .thrbackup файл" : "Choose .thrbackup File") {
                    showImporter = true
                }
                if let info = pendingInspection {
                    LabeledContent("Platform", value: info.platform)
                    LabeledContent("Version", value: "\(info.formatVersion)")
                    LabeledContent("Created", value: info.createdAt)
                    Toggle(appState.t("tab.profiles"), isOn: $restoreParts.profiles)
                    Toggle(appState.t("tab.routing"), isOn: $restoreParts.routes)
                    Toggle(appState.t("tab.settings"), isOn: $restoreParts.settings)
                    Button(appState.isRussian ? "Восстановить выбранное" : "Restore Selected") {
                        performRestore()
                    }
                    .buttonStyle(.borderedProminent)
                }
            }

            if !message.isEmpty {
                Section { Text(message).font(.caption).foregroundStyle(.secondary) }
            }
        }
        .navigationTitle(appState.t("tools.backup"))
        .fileImporter(isPresented: $showImporter, allowedContentTypes: [.data], allowsMultipleSelection: false) { result in
            if case .success(let urls) = result, let url = urls.first {
                inspectBackup(url: url)
            }
        }
    }

    private func createBackup() {
        do {
            let data = try ThrBackupArchive.export(from: ThroneDatabase.shared, parts: exportParts)
            let df = DateFormatter()
            df.dateFormat = "yyyyMMdd_HHmmss"
            let url = AppEnvironment.backupsDirectory.appendingPathComponent("Throne_\(df.string(from: Date())).thrbackup")
            try data.write(to: url, options: .atomic)
            exportedURL = url
            message = url.lastPathComponent
        } catch {
            message = error.localizedDescription
        }
    }

    private func inspectBackup(url: URL) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        do {
            let data = try Data(contentsOf: url)
            pendingInspection = try ThrBackupArchive.inspect(data: data)
            pendingImportData = data
            message = ""
        } catch {
            message = error.localizedDescription
        }
    }

    private func performRestore() {
        guard let data = pendingImportData else { return }
        do {
            _ = try ThrBackupArchive.restore(data: data, into: ThroneDatabase.shared, parts: restoreParts)
            appState.reloadAll()
            pendingImportData = nil
            pendingInspection = nil
            message = appState.isRussian ? "Восстановление завершено" : "Restore completed"
        } catch {
            message = error.localizedDescription
        }
    }
}
