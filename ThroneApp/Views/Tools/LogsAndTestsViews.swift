import SwiftUI

public struct LogsView: View {
    @EnvironmentObject private var appState: AppState
    @State private var lines: [String] = []
    @State private var filter = ""
    @State private var levelFilter = "ALL"

    private var visibleLines: [String] {
        lines.filter { line in
            let levelMatch = (levelFilter == "ALL") || line.contains("[\(levelFilter)]")
            let textMatch = filter.isEmpty || line.localizedCaseInsensitiveContains(filter)
            return levelMatch && textMatch
        }
    }

    public var body: some View {
        VStack(spacing: 0) {
            Picker("Level", selection: $levelFilter) {
                Text("ALL").tag("ALL")
                Text("INFO").tag("INFO")
                Text("WARN").tag("WARN")
                Text("ERROR").tag("ERROR")
            }
            .pickerStyle(.segmented)
            .padding(.horizontal)
            .padding(.vertical, 8)

            List(Array(visibleLines.enumerated()), id: \.offset) { _, line in
                Text(line)
                    .font(.system(.caption2, design: .monospaced))
                    .textSelection(.enabled)
            }
            .listStyle(.plain)
        }
        .searchable(text: $filter)
        .navigationTitle(appState.t("tools.logs"))
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button {
                    let joined = visibleLines.joined(separator: "\n")
                    UIPasteboard.general.string = appState.settings.logExportRedact ? redact(joined) : joined
                    appState.toastMessage = appState.isRussian ? "Логи скопированы" : "Logs copied"
                } label: {
                    Image(systemName: "doc.on.doc")
                }
                Button {
                    Task {
                        try? await VPNTunnelController.shared.clearLogs()
                        lines = []
                    }
                } label: {
                    Image(systemName: "trash")
                }
                Button {
                    Task { await reload() }
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
            }
        }
        .task { await reload() }
    }

    private func reload() async {
        if let fetched = try? await VPNTunnelController.shared.fetchLogs(maxLines: 600), !fetched.isEmpty {
            lines = fetched
            return
        }
        let logFile = AppEnvironment.logsDirectory.appendingPathComponent("tunnel.log")
        if let text = try? String(contentsOf: logFile, encoding: .utf8) {
            lines = text.components(separatedBy: .newlines).filter { !$0.isEmpty }
        }
    }

    private func redact(_ text: String) -> String {
        text.replacingOccurrences(
            of: #"[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}"#,
            with: "<UUID>",
            options: .regularExpression
        )
    }
}

public struct NetworkTestsView: View {
    @EnvironmentObject private var appState: AppState
    @State private var selectedProfileId: Int64 = -1
    @State private var output = ""
    @State private var isRunning = false

    private var targetProfile: ProxyProfile? {
        appState.allProfiles.first(where: { $0.id == selectedProfileId })
            ?? appState.allProfiles.first(where: { $0.id == appState.activeProfileId })
            ?? appState.allProfiles.first
    }

    public var body: some View {
        Form {
            Section(appState.isRussian ? "Профиль" : "Target Profile") {
                Picker("Profile", selection: $selectedProfileId) {
                    ForEach(appState.allProfiles) { p in
                        Text("\(p.name) (\(p.type.displayName))").tag(p.id)
                    }
                }
            }

            Section(appState.isRussian ? "Запуск тестов" : "Run Checks") {
                Button("IP / GeoIP Test") { Task { await runIP() } }
                    .disabled(isRunning || targetProfile == nil)
                Button("SpeedTest (Download + Upload)") { Task { await runSpeed(simple: false) } }
                    .disabled(isRunning || targetProfile == nil)
                Button("Simple Download Test") { Task { await runSpeed(simple: true) } }
                    .disabled(isRunning || targetProfile == nil)
                Button("Service Availability Check") { Task { await runService() } }
                    .disabled(isRunning || targetProfile == nil)
                if isRunning {
                    Button(appState.t("action.stop"), role: .destructive) {
                        CoreToolsBridge.stopTests()
                        isRunning = false
                    }
                }
            }

            if !output.isEmpty {
                Section(appState.isRussian ? "Результат" : "Result") {
                    Text(output).font(.caption.monospaced()).textSelection(.enabled)
                }
            }
        }
        .navigationTitle(appState.t("tools.network_tests"))
        .onAppear {
            if selectedProfileId < 0 {
                selectedProfileId = targetProfile?.id ?? -1
            }
        }
    }

    private func runIP() async {
        guard let p = targetProfile else { return }
        isRunning = true; defer { isRunning = false }
        let res = await CoreToolsBridge.runIPTest(profile: p, settings: appState.settings, allProfiles: appState.allProfiles)
        output = res.error ?? "IP: \(res.ip)\nCountry: \(res.countryCode)"
    }

    private func runSpeed(simple: Bool) async {
        guard let p = targetProfile else { return }
        isRunning = true; defer { isRunning = false }
        let res = await CoreToolsBridge.runSpeedTest(
            profile: p,
            settings: appState.settings,
            allProfiles: appState.allProfiles,
            download: true,
            upload: !simple,
            simple: simple
        )
        output = res.error ?? "Download: \(res.dlSpeed)\nUpload: \(res.ulSpeed)\nLatency: \(res.latencyMs) ms\nServer: \(res.serverName) (\(res.serverCountry))"
    }

    private func runService() async {
        guard let p = targetProfile else { return }
        isRunning = true; defer { isRunning = false }
        let res = await CoreToolsBridge.runServiceTest(profile: p, settings: appState.settings, allProfiles: appState.allProfiles)
        output = res.error ?? res.resultJSON
    }
}

public struct EndpointScannerView: View {
    @EnvironmentObject private var appState: AppState
    @State private var targets = "162.159.192.0/24\n188.114.96.0/24"
    @State private var port = "2408"
    @State private var concurrency = "16"
    @State private var resultJSON = ""
    @State private var isScanning = false

    public var body: some View {
        Form {
            Section(appState.isRussian ? "Цели (CIDR или IP)" : "Targets (CIDR or IP)") {
                TextEditor(text: $targets).frame(minHeight: 90).font(.caption.monospaced())
                TextField("Port", text: $port).keyboardType(.numberPad)
                TextField("Concurrency", text: $concurrency).keyboardType(.numberPad)
                Button {
                    Task { await runScan() }
                } label: {
                    if isScanning { ProgressView() }
                    else { Label(appState.isRussian ? "Сканировать" : "Start Scan", systemImage: "play.fill") }
                }
                .disabled(isScanning)
            }
            if !resultJSON.isEmpty {
                Section(appState.isRussian ? "Ответ ядра" : "Scan Response") {
                    Text(resultJSON).font(.caption2.monospaced()).textSelection(.enabled)
                }
            }
        }
        .navigationTitle(appState.t("tools.scanner"))
    }

    private func runScan() async {
        isScanning = true; defer { isScanning = false }
        let list = targets.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        let payload: [String: Any] = [
            "targets": list,
            "port": Int(port) ?? 2408,
            "concurrency": Int(concurrency) ?? 16,
            "timeout_ms": 2000
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: payload),
              let json = String(data: data, encoding: .utf8) else { return }
        resultJSON = await CoreToolsBridge.scanProbe(requestJSON: json)
    }
}
