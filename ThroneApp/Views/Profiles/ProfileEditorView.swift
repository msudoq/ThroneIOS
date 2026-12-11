import SwiftUI

/// Full editor supporting all 26 `OutboundType` protocols, TLS/Reality/ECH, Transport, Multiplex,
/// WireGuard/AmneziaWG keygen, Chain, AutoSelector, and Custom Config validation.
public struct ProfileEditorView: View {
    @EnvironmentObject private var appState: AppState
    @Environment(\.dismiss) private var dismiss

    @State private var profile: ProxyProfile
    @State private var cfg: OutboundConfig
    @State private var validationMessage: String?
    private let isNew: Bool

    public init(profile: ProxyProfile, isNew: Bool) {
        _profile = State(initialValue: profile)
        _cfg = State(initialValue: profile.config)
        self.isNew = isNew
    }

    public var body: some View {
        NavigationStack {
            Form {
                basicSection
                protocolSpecificSection
                if supportsTLS { tlsSection }
                if supportsTransport { transportSection }
                if supportsMultiplex { multiplexSection }
                dialSection
            }
            .navigationTitle(isNew ? appState.t("profiles.new_profile") : profile.name)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(appState.t("action.cancel")) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(appState.t("action.save")) { saveAndDismiss() }
                }
            }
        }
    }

    // MARK: - Basic

    private var basicSection: some View {
        Section(appState.isRussian ? "Основные" : "General") {
            Picker(appState.isRussian ? "Протокол" : "Protocol", selection: $cfg.type) {
                ForEach(OutboundType.allCases) { type in
                    Text(type.displayName).tag(type)
                }
            }
            TextField(appState.isRussian ? "Название" : "Name", text: $cfg.name)
            if needsServerAddress {
                TextField(appState.isRussian ? "Адрес сервера" : "Server Address", text: $cfg.server)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                HStack {
                    Text(appState.isRussian ? "Порт" : "Port")
                    Spacer()
                    TextField("443", value: $cfg.serverPort, format: .number)
                        .keyboardType(.numberPad)
                        .multilineTextAlignment(.trailing)
                        .frame(width: 90)
                }
            }
        }
    }

    // MARK: - Protocol Specific

    @ViewBuilder
    private var protocolSpecificSection: some View {
        switch cfg.type {
        case .vless, .xrayvless:
            Section("VLESS") {
                TextField("UUID", text: $cfg.uuid).autocorrectionDisabled().textInputAutocapitalization(.never)
                TextField("Flow (e.g. xtls-rprx-vision)", text: $cfg.flow).autocorrectionDisabled().textInputAutocapitalization(.never)
                TextField("Encryption", text: $cfg.encryption).autocorrectionDisabled().textInputAutocapitalization(.never)
                TextField("Packet Encoding (xudp/packetaddr)", text: $cfg.packetEncoding).autocorrectionDisabled().textInputAutocapitalization(.never)
            }
        case .vmess:
            Section("VMess") {
                TextField("UUID", text: $cfg.uuid).autocorrectionDisabled().textInputAutocapitalization(.never)
                TextField("Security (auto)", text: $cfg.method).autocorrectionDisabled().textInputAutocapitalization(.never)
                Stepper("Alter ID: \(cfg.alterId)", value: $cfg.alterId, in: 0...64)
            }
        case .shadowsocks:
            Section("Shadowsocks") {
                TextField("Cipher (aes-256-gcm)", text: $cfg.method).autocorrectionDisabled().textInputAutocapitalization(.never)
                SecureField("Password", text: $cfg.password)
                TextField("Plugin", text: $cfg.plugin).autocorrectionDisabled().textInputAutocapitalization(.never)
                TextField("Plugin Opts", text: $cfg.pluginOpts).autocorrectionDisabled().textInputAutocapitalization(.never)
                Toggle("UDP over TCP", isOn: $cfg.uot)
            }
        case .trojan:
            Section("Trojan") {
                SecureField("Password", text: $cfg.password)
            }
        case .hysteria:
            Section("Hysteria") {
                Picker("Version", selection: $cfg.hysteriaVersion) {
                    Text("Hysteria 2").tag(2)
                    Text("Hysteria 1").tag(1)
                }
                SecureField("Password / Auth", text: $cfg.password)
                TextField("Obfs Type (salamander)", text: $cfg.obfsType).autocorrectionDisabled().textInputAutocapitalization(.never)
                SecureField("Obfs Password", text: $cfg.obfsPassword)
                HStack {
                    Text("Up / Down Mbps")
                    Spacer()
                    TextField("0", value: $cfg.upMbps, format: .number).frame(width: 60).multilineTextAlignment(.trailing)
                    Text("/")
                    TextField("0", value: $cfg.downMbps, format: .number).frame(width: 60).multilineTextAlignment(.trailing)
                }
                TextField("Port Hopping (e.g. 20000:30000)", text: Binding(
                    get: { cfg.serverPorts.joined(separator: ",") },
                    set: { cfg.serverPorts = $0.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) } }
                ))
            }
        case .tuic:
            Section("TUIC") {
                TextField("UUID", text: $cfg.uuid).autocorrectionDisabled().textInputAutocapitalization(.never)
                SecureField("Password", text: $cfg.password)
                Picker("Congestion Control", selection: $cfg.congestionControl) {
                    Text("bbr").tag("bbr")
                    Text("cubic").tag("cubic")
                    Text("new_reno").tag("new_reno")
                }
                Picker("UDP Relay Mode", selection: $cfg.udpRelayMode) {
                    Text("native").tag("native")
                    Text("quic").tag("quic")
                }
                Toggle("0-RTT Handshake", isOn: $cfg.zeroRTTHandshake)
            }
        case .anytls:
            Section("AnyTLS") {
                SecureField("Password", text: $cfg.password)
                TextField("Idle Check Interval", text: $cfg.idleSessionCheckInterval)
                TextField("Idle Timeout", text: $cfg.idleSessionTimeout)
            }
        case .wireguard, .masque:
            wireGuardSection
        case .shadowtls:
            Section("ShadowTLS") {
                Picker("Version", selection: $cfg.shadowTLSVersion) {
                    Text("v1").tag(1); Text("v2").tag(2); Text("v3").tag(3)
                }
                SecureField("Password", text: $cfg.password)
            }
        case .snell:
            Section("Snell") {
                Picker("Version", selection: $cfg.snellVersion) {
                    Text("v3").tag(3); Text("v4").tag(4)
                }
                SecureField("PSK", text: $cfg.password)
            }
        case .naive:
            Section("NaïveProxy") {
                TextField("Username", text: $cfg.username).autocorrectionDisabled().textInputAutocapitalization(.never)
                SecureField("Password", text: $cfg.password)
                Toggle("Use QUIC", isOn: $cfg.naiveQuic)
            }
        case .mieru:
            Section("Mieru") {
                TextField("Username", text: $cfg.username)
                SecureField("Password", text: $cfg.password)
                Picker("Transport", selection: $cfg.mieruTransport) {
                    Text("TCP").tag("TCP"); Text("UDP").tag("UDP")
                }
                TextField("Port Range", text: $cfg.mieruPortRange)
            }
        case .trusttunnel:
            Section("TrustTunnel") {
                TextField("Username", text: $cfg.username)
                SecureField("Password", text: $cfg.password)
                Picker("Protocol", selection: $cfg.trustTunnelProtocol) {
                    Text("HTTP/2").tag("http2"); Text("HTTP/3").tag("http3")
                }
            }
        case .ssh:
            Section("SSH") {
                TextField("Username", text: $cfg.username)
                SecureField("Password", text: $cfg.password)
                TextEditor(text: $cfg.privateKey).frame(minHeight: 70).font(.caption.monospaced())
            }
        case .socks:
            Section("SOCKS") {
                Picker("Version", selection: $cfg.socksVersion) {
                    Text("SOCKS5").tag("5"); Text("SOCKS4a").tag("4a"); Text("SOCKS4").tag("4")
                }
                TextField("Username", text: $cfg.username)
                SecureField("Password", text: $cfg.password)
                Toggle("UDP over TCP", isOn: $cfg.uot)
            }
        case .http:
            Section("HTTP(S)") {
                TextField("Username", text: $cfg.username)
                SecureField("Password", text: $cfg.password)
            }
        case .dnstt, .masterdns:
            Section(cfg.type.displayName) {
                TextField("Domain", text: $cfg.dnsTunnelDomain)
                TextField("Public Key", text: $cfg.dnsTunnelPubKey)
                TextField("Resolvers (comma-separated)", text: Binding(
                    get: { cfg.dnsTunnelResolvers.joined(separator: ",") },
                    set: { cfg.dnsTunnelResolvers = $0.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) } }
                ))
            }
        case .openvpn:
            Section("OpenVPN (.ovpn)") {
                TextField("Username", text: $cfg.username)
                SecureField("Password", text: $cfg.password)
                TextEditor(text: $cfg.ovpnConfig).frame(minHeight: 120).font(.caption.monospaced())
            }
        case .openconnect:
            Section("OpenConnect") {
                TextField("Username", text: $cfg.username)
                SecureField("Password", text: $cfg.password)
                TextField("Group", text: $cfg.openConnectGroup)
                TextField("Server Cert Pin", text: $cfg.openConnectServerCertPin)
            }
        case .chain:
            chainSection
        case .autoselector:
            autoSelectorSection
        case .custom:
            customSection
        case .direct:
            EmptyView()
        }
    }

    private var wireGuardSection: some View {
        Section(cfg.type == .masque ? "MASQUE" : "WireGuard / AmneziaWG") {
            TextField("Private Key", text: $cfg.privateKey).autocorrectionDisabled().textInputAutocapitalization(.never)
            TextField("Peer Public Key", text: $cfg.peerPublicKey).autocorrectionDisabled().textInputAutocapitalization(.never)
            TextField("Pre-Shared Key", text: $cfg.preSharedKey).autocorrectionDisabled().textInputAutocapitalization(.never)
            TextField("Local Addresses (10.0.0.2/32)", text: Binding(
                get: { cfg.localAddress.joined(separator: ",") },
                set: { cfg.localAddress = $0.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) } }
            ))
            HStack {
                Text("MTU")
                Spacer()
                TextField("1408", value: $cfg.mtu, format: .number).frame(width: 80).multilineTextAlignment(.trailing)
            }
            if cfg.type == .wireguard {
                Button(appState.isRussian ? "Сгенерировать пару ключей" : "Generate KeyPair") {
                    if let pair = try? CoreToolsBridge.generateWireGuardKeyPair() {
                        cfg.privateKey = pair.privateKey
                    }
                }
                Toggle("AmneziaWG", isOn: $cfg.amnezia.enabled)
                if cfg.amnezia.enabled {
                    HStack { Text("Jc/Jmin/Jmax"); Spacer()
                        TextField("0", value: $cfg.amnezia.jc, format: .number).frame(width: 45)
                        TextField("0", value: $cfg.amnezia.jmin, format: .number).frame(width: 45)
                        TextField("0", value: $cfg.amnezia.jmax, format: .number).frame(width: 45)
                    }
                    HStack { Text("S1/S2"); Spacer()
                        TextField("0", value: $cfg.amnezia.s1, format: .number).frame(width: 55)
                        TextField("0", value: $cfg.amnezia.s2, format: .number).frame(width: 55)
                    }
                    TextField("H1", text: $cfg.amnezia.h1); TextField("H2", text: $cfg.amnezia.h2)
                    TextField("H3", text: $cfg.amnezia.h3); TextField("H4", text: $cfg.amnezia.h4)
                    TextField("I1", text: $cfg.amnezia.i1)
                }
            }
        }
    }

    private var chainSection: some View {
        Section(appState.isRussian ? "Цепочка узлов (Chain)" : "Proxy Chain Hops") {
            ForEach(Array(cfg.chainProfileIds.enumerated()), id: \.offset) { idx, hopId in
                let hopName = appState.allProfiles.first(where: { $0.id == hopId })?.name ?? "#\(hopId)"
                HStack {
                    Text("\(idx + 1). \(hopName)")
                    Spacer()
                    Button(role: .destructive) { cfg.chainProfileIds.remove(at: idx) } label: { Image(systemName: "minus.circle") }
                }
            }
            Menu(appState.isRussian ? "Добавить узел" : "Add Hop") {
                ForEach(appState.allProfiles.filter { $0.id != profile.id && $0.type != .chain }) { candidate in
                    Button(candidate.name) { cfg.chainProfileIds.append(candidate.id) }
                }
            }
        }
    }

    private var autoSelectorSection: some View {
        Section("AutoSelector") {
            TextField("Probe URL", text: $cfg.autoSelectorURL)
            Stepper("Interval: \(cfg.autoSelectorIntervalSec)s", value: $cfg.autoSelectorIntervalSec, in: 30...3600, step: 30)
            Stepper("Tolerance: \(cfg.autoSelectorToleranceMs)ms", value: $cfg.autoSelectorToleranceMs, in: 10...1000, step: 10)
            Menu(appState.isRussian ? "Добавить группу" : "Include Group") {
                ForEach(appState.groups) { g in
                    Button(g.name) {
                        if !cfg.autoSelectorGroupIds.contains(g.id) { cfg.autoSelectorGroupIds.append(g.id) }
                    }
                }
            }
            if !cfg.autoSelectorGroupIds.isEmpty {
                Text("Groups: \(cfg.autoSelectorGroupIds.map(String.init).joined(separator: ", "))")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private var customSection: some View {
        Section(appState.isRussian ? "Пользовательский JSON" : "Custom Config") {
            Picker("Kind", selection: $cfg.customKind) {
                Text("sing-box Outbound").tag("outbound")
                Text("sing-box Full Config").tag("full")
                Text("Xray Outbound").tag("xray_outbound")
                Text("Xray Full Config").tag("xray_full")
            }
            TextEditor(text: $cfg.customConfigJSON)
                .frame(minHeight: 160)
                .font(.caption.monospaced())
            Button(appState.t("action.validate")) {
                do {
                    if cfg.customKind.hasPrefix("xray") {
                        try CoreToolsBridge.checkXrayConfig(cfg.customConfigJSON)
                    } else {
                        try CoreToolsBridge.checkConfig(cfg.customConfigJSON)
                    }
                    validationMessage = "OK"
                } catch {
                    validationMessage = error.localizedDescription
                }
            }
            if let validationMessage {
                Text(validationMessage).font(.caption).foregroundStyle(validationMessage == "OK" ? .green : .red)
            }
        }
    }

    // MARK: - Shared Sections

    private var tlsSection: some View {
        Section("TLS / Reality") {
            Toggle("TLS", isOn: $cfg.tls.enabled)
            if cfg.tls.enabled {
                TextField("SNI", text: $cfg.tls.serverName).autocorrectionDisabled().textInputAutocapitalization(.never)
                TextField("uTLS Fingerprint (chrome)", text: $cfg.tls.utlsFingerprint).autocorrectionDisabled().textInputAutocapitalization(.never)
                TextField("ALPN (h2,http/1.1)", text: Binding(
                    get: { cfg.tls.alpn.joined(separator: ",") },
                    set: { cfg.tls.alpn = $0.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) } }
                ))
                Toggle("Allow Insecure", isOn: $cfg.tls.insecure)
                Toggle("Reality", isOn: $cfg.tls.realityEnabled)
                if cfg.tls.realityEnabled {
                    TextField("Reality Public Key", text: $cfg.tls.realityPublicKey).autocorrectionDisabled().textInputAutocapitalization(.never)
                    TextField("Reality Short ID", text: $cfg.tls.realityShortId).autocorrectionDisabled().textInputAutocapitalization(.never)
                }
                Toggle("TLS Fragment", isOn: $cfg.tls.fragment)
            }
        }
    }

    private var transportSection: some View {
        Section("Transport") {
            Picker("Network", selection: $cfg.transport.type) {
                Text("TCP / Raw").tag("")
                Text("WebSocket").tag("ws")
                Text("gRPC").tag("grpc")
                Text("HTTP/2").tag("http")
                Text("HTTPUpgrade").tag("httpupgrade")
                Text("XHTTP").tag("xhttp")
                Text("XDrive").tag("xdrive")
            }
            if !cfg.transport.type.isEmpty {
                TextField("Host", text: $cfg.transport.host).autocorrectionDisabled().textInputAutocapitalization(.never)
                TextField("Path / ServiceName", text: $cfg.transport.path).autocorrectionDisabled().textInputAutocapitalization(.never)
                if cfg.transport.type == "grpc" {
                    TextField("gRPC Service Name", text: $cfg.transport.serviceName).autocorrectionDisabled().textInputAutocapitalization(.never)
                }
                if cfg.transport.type == "xhttp" {
                    TextField("XHTTP Mode", text: $cfg.transport.xhttpMode).autocorrectionDisabled().textInputAutocapitalization(.never)
                }
            }
        }
    }

    private var multiplexSection: some View {
        Section("Multiplex") {
            Picker("Mode", selection: $cfg.multiplex.mode) {
                Text("Default").tag(0)
                Text("Enable").tag(1)
                Text("Disable").tag(2)
            }
            if cfg.multiplex.mode == 1 {
                TextField("Protocol (smux/yamux/h2mux)", text: $cfg.multiplex.protocolName)
                Toggle("Padding", isOn: $cfg.multiplex.padding)
            }
        }
    }

    private var dialSection: some View {
        Section("Dial") {
            TextField("Detour Tag", text: $cfg.detour).autocorrectionDisabled().textInputAutocapitalization(.never)
            Toggle("TCP Fast Open", isOn: $cfg.tcpFastOpen)
            Toggle("TCP MultiPath", isOn: $cfg.tcpMultiPath)
        }
    }

    private var needsServerAddress: Bool {
        ![.direct, .chain, .autoselector, .custom, .dnstt, .masterdns].contains(cfg.type)
    }

    private var supportsTLS: Bool {
        [.vless, .xrayvless, .vmess, .trojan, .hysteria, .tuic, .anytls, .shadowtls, .naive, .trusttunnel, .http, .masque, .openconnect].contains(cfg.type)
    }

    private var supportsTransport: Bool {
        [.vless, .xrayvless, .vmess, .trojan].contains(cfg.type)
    }

    private var supportsMultiplex: Bool {
        [.vless, .vmess, .trojan, .shadowsocks].contains(cfg.type)
    }

    private func saveAndDismiss() {
        if cfg.name.trimmingCharacters(in: .whitespaces).isEmpty {
            cfg.name = cfg.server.isEmpty ? cfg.type.displayName : "\(cfg.type.displayName) \(cfg.server)"
        }
        profile.config = cfg
        appState.saveProfile(profile)
        dismiss()
    }
}
