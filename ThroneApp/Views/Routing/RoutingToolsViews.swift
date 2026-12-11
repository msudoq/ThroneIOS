import SwiftUI
import WebKit

public struct RouteTesterView: View {
    @EnvironmentObject private var appState: AppState
    @State private var domain = "google.com"
    @State private var ip = ""
    @State private var port = "443"
    @State private var network = "tcp"
    @State private var output = ""
    @State private var isTesting = false

    public var body: some View {
        Form {
            Section(appState.isRussian ? "Параметры запроса" : "Probe Target") {
                TextField("Domain", text: $domain).autocorrectionDisabled().textInputAutocapitalization(.never)
                TextField("IP (optional)", text: $ip).autocorrectionDisabled().textInputAutocapitalization(.never)
                TextField("Port", text: $port).keyboardType(.numberPad)
                Picker("Network", selection: $network) {
                    Text("TCP").tag("tcp")
                    Text("UDP").tag("udp")
                }
                Button {
                    Task { await runTest() }
                } label: {
                    if isTesting { ProgressView() }
                    else { Label(appState.t("action.test"), systemImage: "play.fill") }
                }
                .disabled(isTesting)
            }
            if !output.isEmpty {
                Section(appState.isRussian ? "Результат" : "Result") {
                    Text(output)
                        .font(.caption.monospaced())
                        .textSelection(.enabled)
                }
            }
        }
        .navigationTitle(appState.t("routing.tester"))
    }

    private func runTest() async {
        isTesting = true
        defer { isTesting = false }
        let p = Int32(port) ?? 443
        if appState.vpnStatus == .connected {
            do {
                if let res = try await VPNTunnelController.shared.testRoute(domain: domain, ip: ip, port: p, network: network) {
                    output = "Outbound: \(res.outboundTag)\nAction: \(res.action)\nRule Index: \(res.matchedRuleIndex)\n\n\(res.summary)"
                }
            } catch {
                output = error.localizedDescription
            }
        } else if let profile = appState.allProfiles.first(where: { $0.id == appState.activeProfileId }) ?? appState.allProfiles.first {
            do {
                output = try CoreToolsBridge.testRouteOffline(
                    profile: profile,
                    routeProfile: appState.activeRoute,
                    settings: appState.settings,
                    allProfiles: appState.allProfiles,
                    domain: domain,
                    ip: ip,
                    port: p,
                    network: network
                )
            } catch {
                output = error.localizedDescription
            }
        } else {
            output = appState.isRussian ? "Нет профилей для теста" : "No profile available"
        }
    }
}

public struct OutboundGroupsView: View {
    @EnvironmentObject private var appState: AppState
    @State private var groups: [OutboundGroupInfo] = []
    @State private var autoSelectors: [AutoSelectorStatusInfo] = []
    @State private var errorText = ""

    public var body: some View {
        List {
            if appState.vpnStatus != .connected {
                Text(appState.isRussian ? "Подключите VPN для управления группами." : "Connect VPN to manage live outbound groups.")
                    .foregroundStyle(.secondary)
            } else {
                Section("Clash Mode") {
                    Picker("Mode", selection: Binding(
                        get: { appState.snapshot.clashMode },
                        set: { mode in Task { await appState.setClashMode(mode) } }
                    )) {
                        ForEach(appState.snapshot.clashModes, id: \.self) { m in
                            Text(m.capitalized).tag(m)
                        }
                    }
                    .pickerStyle(.segmented)
                }

                ForEach(autoSelectors) { sel in
                    Section("AutoSelector: \(sel.tag)") {
                        LabeledContent("Current", value: sel.currentMember)
                        if !sel.pinnedMember.isEmpty { LabeledContent("Pinned", value: sel.pinnedMember) }
                        Button("Probe Now") {
                            Task {
                                try? await VPNTunnelController.shared.autoSelectorAction(tag: sel.tag, action: "probe")
                                await reload()
                            }
                        }
                        ForEach(sel.members) { m in
                            HStack {
                                Text(m.tag)
                                Spacer()
                                Text(m.delayMs > 0 ? "\(m.delayMs) ms" : m.state).font(.caption).foregroundStyle(.secondary)
                                Button(m.pinned ? "Unpin" : "Pin") {
                                    Task {
                                        try? await VPNTunnelController.shared.autoSelectorAction(
                                            tag: sel.tag,
                                            action: m.pinned ? "unpin" : "pin",
                                            member: m.tag
                                        )
                                        await reload()
                                    }
                                }
                                .buttonStyle(.bordered)
                            }
                        }
                    }
                }

                ForEach(groups) { group in
                    Section {
                        ForEach(group.items) { item in
                            Button {
                                guard group.selectable else { return }
                                Task {
                                    try? await VPNTunnelController.shared.selectOutbound(groupTag: group.tag, outboundTag: item.tag)
                                    await reload()
                                }
                            } label: {
                                HStack {
                                    Image(systemName: item.tag == group.selected ? "checkmark.circle.fill" : "circle")
                                        .foregroundStyle(item.tag == group.selected ? .green : .secondary)
                                    Text(item.tag).foregroundStyle(.primary)
                                    Spacer()
                                    if item.urlTestDelay > 0 {
                                        Text("\(item.urlTestDelay) ms")
                                            .font(.caption.monospacedDigit())
                                            .foregroundColor(ThroneFormat.latencyColor(Int(item.urlTestDelay)))
                                    }
                                }
                            }
                        }
                    } header: {
                        HStack {
                            Text("\(group.tag) (\(group.type))")
                            Spacer()
                            Button("Test") {
                                Task {
                                    try? await VPNTunnelController.shared.urlTestGroup(group.tag)
                                    await reload()
                                }
                            }
                        }
                    }
                }
            }
            if !errorText.isEmpty {
                Text(errorText).foregroundStyle(.red).font(.caption)
            }
        }
        .navigationTitle(appState.t("routing.groups"))
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button(appState.t("action.refresh")) { Task { await reload() } }
            }
        }
        .task { await reload() }
    }

    private func reload() async {
        guard appState.vpnStatus == .connected else { return }
        do {
            groups = try await VPNTunnelController.shared.fetchOutboundGroups()
            autoSelectors = try await VPNTunnelController.shared.fetchAutoSelectors()
            errorText = ""
        } catch {
            errorText = error.localizedDescription
        }
    }
}

public struct ClashDashboardWebView: View {
    @EnvironmentObject private var appState: AppState

    public var body: some View {
        Group {
            if appState.vpnStatus == .connected && appState.snapshot.clashAPIPort > 0 {
                DashboardWebContainer(
                    port: appState.snapshot.clashAPIPort,
                    secret: appState.snapshot.clashAPISecret
                )
            } else {
                VStack(spacing: 12) {
                    Image(systemName: "network.slash")
                        .font(.largeTitle)
                        .foregroundStyle(.secondary)
                    Text(appState.isRussian
                         ? "Включите VPN и опцию Stats / Clash API для открытия панели."
                         : "Connect VPN with Stats / Clash API enabled to open the dashboard.")
                        .multilineTextAlignment(.center)
                        .foregroundStyle(.secondary)
                        .padding()
                }
            }
        }
        .navigationTitle(appState.t("routing.dashboard"))
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct DashboardWebContainer: UIViewRepresentable {
    let port: Int
    let secret: String

    func makeUIView(context: Context) -> WKWebView {
        let web = WKWebView()
        let candidates = [
            Bundle.main.url(forResource: "index", withExtension: "html", subdirectory: "Assets/sb-dashboard"),
            Bundle.main.url(forResource: "index", withExtension: "html", subdirectory: "Assets/dashboard")
        ]
        if let localHTML = candidates.compactMap({ $0 }).first {
            let query = "hostname=127.0.0.1&port=\(port)&secret=\(secret.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? "")"
            var comps = URLComponents(url: localHTML, resolvingAgainstBaseURL: false)
            comps?.query = query
            if let target = comps?.url {
                web.loadFileURL(target, allowingReadAccessTo: localHTML.deletingLastPathComponent())
                return web
            }
        }
        if let remote = URL(string: "http://127.0.0.1:\(port)/ui/") {
            web.load(URLRequest(url: remote))
        }
        return web
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {}
}

public struct RuleSetBrowserView: View {
    @EnvironmentObject private var appState: AppState
    @State private var query = ""

    public var body: some View {
        let items = RuleSetCatalog.shared.search(query, limit: 150)
        List(items, id: \.0) { name, rawURL in
            let mirrored = RuleSetCatalog.mirrorLink(rawURL, mirror: appState.settings.rulesetMirror)
            VStack(alignment: .leading, spacing: 4) {
                Text(name).font(.subheadline.bold())
                Text(mirrored).font(.caption2).foregroundStyle(.secondary).lineLimit(2)
            }
            .contextMenu {
                Button(appState.t("action.copy")) {
                    UIPasteboard.general.string = name
                }
            }
        }
        .searchable(text: $query)
        .navigationTitle(appState.t("routing.rulesets"))
    }
}
