import SwiftUI

public struct SettingsTabView: View {
    @EnvironmentObject private var appState: AppState
    private let versionInfo = CoreVersionInfo.current()

    public init() {}

    public var body: some View {
        NavigationStack {
            Form {
                generalSection
                vpnSection
                dnsSection
                coreSection
                presetsSection
                warpSection
                subsSection
                aboutSection
            }
            .navigationTitle(appState.t("settings.title"))
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(appState.t("action.save")) {
                        appState.saveSettings()
                    }
                }
            }
        }
    }

    private var generalSection: some View {
        Section(appState.t("settings.general")) {
            Picker(appState.isRussian ? "Язык" : "Language", selection: $appState.settings.appLanguage) {
                Text(appState.isRussian ? "Системный" : "System").tag("system")
                Text("Русский").tag("ru")
                Text("English").tag("en")
            }
            Picker(appState.isRussian ? "Тема" : "Theme", selection: $appState.settings.appTheme) {
                Text(appState.isRussian ? "Системная" : "System").tag("system")
                Text(appState.isRussian ? "Светлая" : "Light").tag("light")
                Text(appState.isRussian ? "Тёмная" : "Dark").tag("dark")
            }
            Toggle(appState.isRussian ? "Показывать адрес в списке" : "Show Address in List", isOn: $appState.settings.showAddressInList)
            Toggle(appState.isRussian ? "Компактный список" : "Compact Profile Rows", isOn: $appState.settings.compactProfileRows)
            Toggle(appState.isRussian ? "Скрывать UUID в логах" : "Redact Secrets in Exported Logs", isOn: $appState.settings.logExportRedact)
        }
    }

    private var vpnSection: some View {
        Section(appState.t("settings.vpn")) {
            HStack {
                Text("MTU")
                Spacer()
                TextField("9000", value: $appState.settings.vpnMTU, format: .number)
                    .keyboardType(.numberPad)
                    .multilineTextAlignment(.trailing)
                    .frame(width: 90)
            }
            Toggle("IPv6", isOn: $appState.settings.vpnIPv6)
            Toggle("Auto Route", isOn: $appState.settings.autoRoute)
            Toggle("Strict Route", isOn: $appState.settings.strictRoute)
            Toggle("Include All Networks", isOn: $appState.settings.includeAllNetworks)
            Toggle("Exclude Local Networks", isOn: $appState.settings.excludeLocalNetworks)
            Toggle("Reset on Network Change", isOn: $appState.settings.resetOnNetworkChange)
            Toggle("On-Demand VPN", isOn: $appState.settings.onDemandEnabled)
            if appState.settings.onDemandEnabled {
                Toggle("On-Demand Wi-Fi", isOn: $appState.settings.onDemandWiFi)
                Toggle("On-Demand Cellular", isOn: $appState.settings.onDemandCellular)
            }
            Stepper("Go Heap Limit: \(appState.settings.iosMemoryLimitMB) MB", value: $appState.settings.iosMemoryLimitMB, in: 0...48, step: 2)
        }
    }

    private var dnsSection: some View {
        Section(appState.t("settings.dns")) {
            TextField("Remote DNS", text: $appState.settings.remoteDNS).autocorrectionDisabled().textInputAutocapitalization(.never)
            TextField("Direct DNS", text: $appState.settings.directDNS).autocorrectionDisabled().textInputAutocapitalization(.never)
            Picker("DNS Final Out", selection: $appState.settings.dnsFinalOut) {
                Text("Remote").tag("remote")
                Text("Direct").tag("direct")
            }
            Toggle("Enable DNS Routing", isOn: $appState.settings.enableDNSRouting)
            Toggle("FakeDNS", isOn: $appState.settings.fakeDNS)
            Toggle("AdBlock", isOn: $appState.settings.adblockEnable)
            Picker("Rule-Set Mirror", selection: $appState.settings.rulesetMirror) {
                Text("GitHub Raw").tag(0)
                Text("jsDelivr CDN").tag(1)
                Text("Gcore jsDelivr").tag(2)
                Text("Quantil jsDelivr").tag(3)
                Text("Fastly jsDelivr").tag(4)
                Text("TestingCF").tag(5)
            }
        }
    }

    private var coreSection: some View {
        Section(appState.t("settings.core")) {
            Picker("Log Level", selection: $appState.settings.logLevel) {
                Text("Trace").tag("trace")
                Text("Debug").tag("debug")
                Text("Info").tag("info")
                Text("Warn").tag("warn")
                Text("Error").tag("error")
                Text("None").tag("none")
            }
            Toggle("Disable Mixed Inbound", isOn: $appState.settings.disableMixedInbound)
            if !appState.settings.disableMixedInbound {
                HStack {
                    Text("Mixed Port")
                    Spacer()
                    TextField("2080", value: $appState.settings.inboundPort, format: .number)
                        .keyboardType(.numberPad)
                        .multilineTextAlignment(.trailing)
                        .frame(width: 90)
                }
            }
            Toggle("Stats & Clash API", isOn: $appState.settings.enableStats)
            if appState.settings.enableStats {
                HStack {
                    Text("Clash API Port")
                    Spacer()
                    TextField("9091", value: $appState.settings.clashAPIPort, format: .number)
                        .keyboardType(.numberPad)
                        .multilineTextAlignment(.trailing)
                        .frame(width: 90)
                }
                TextField("Clash Secret", text: $appState.settings.clashAPISecret)
            }
            Picker("Xray VLESS Preference", selection: $appState.settings.xrayVlessPreference) {
                Text("XHTTP Only").tag(0)
                Text("XHTTP + Reality").tag(1)
                Text("All VLESS").tag(2)
            }
            Toggle("Xray Lazy Start", isOn: $appState.settings.xrayLazyStart)
            Stepper("Xray Idle Unload: \(appState.settings.xrayIdleSeconds)s", value: $appState.settings.xrayIdleSeconds, in: 30...600, step: 30)
            Toggle("Skip Cert Verify (Global)", isOn: $appState.settings.skipCertVerify)
        }
    }

    private var presetsSection: some View {
        Section(appState.t("settings.presets")) {
            TextField("Default uTLS Fingerprint", text: $appState.settings.utlsFingerprint)
                .autocorrectionDisabled().textInputAutocapitalization(.never)
            Toggle("Multiplex Default On", isOn: $appState.settings.muxDefaultOn)
            Toggle("TLS Fragment Default On", isOn: $appState.settings.fragmentDefaultOn)
        }
    }

    private var warpSection: some View {
        Section(appState.t("settings.warp")) {
            Picker("Exit Through", selection: $appState.settings.exitThrough) {
                Text("Direct Server").tag("server")
                Text("Cloudflare WARP").tag("warp")
            }
            if appState.settings.exitThrough == "warp" {
                Picker("WARP Mode", selection: $appState.settings.warpMode) {
                    Text("WireGuard").tag("wireguard")
                    Text("MASQUE").tag("masque")
                }
                TextField("WARP Endpoint", text: $appState.settings.warpEndpoint)
            }
        }
    }

    private var subsSection: some View {
        Section(appState.t("settings.subs")) {
            TextField("User-Agent", text: $appState.settings.userAgent).autocorrectionDisabled().textInputAutocapitalization(.never)
            Toggle("Clear Group Before Update", isOn: $appState.settings.subClearBeforeUpdate)
            Toggle("Send HWID Headers", isOn: $appState.settings.subSendHWID)
            Toggle("Allow Insecure Subscription TLS", isOn: $appState.settings.subInsecure)
            TextField("URL Test Endpoint", text: $appState.settings.testURL).autocorrectionDisabled().textInputAutocapitalization(.never)
        }
    }

    private var aboutSection: some View {
        Section(appState.t("settings.about")) {
            LabeledContent("sing-box", value: versionInfo.singBoxVersion)
            LabeledContent("Xray", value: versionInfo.xrayVersion)
            LabeledContent("Go Runtime", value: versionInfo.goVersion)
            LabeledContent("Bundle ID", value: AppEnvironment.mainBundleIdentifier)
            LabeledContent("Tunnel ID", value: AppEnvironment.tunnelBundleIdentifier)
            LabeledContent("App Group", value: AppEnvironment.appGroupIdentifier)
        }
    }
}
