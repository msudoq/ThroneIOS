import SwiftUI

public struct ToolsTabView: View {
    @EnvironmentObject private var appState: AppState
    private let versionInfo = CoreVersionInfo.current()

    public init() {}

    public var body: some View {
        NavigationStack {
            List {
                Section(appState.isRussian ? "Диагностика" : "Diagnostics") {
                    NavigationLink {
                        LogsView()
                    } label: {
                        Label(appState.t("tools.logs"), systemImage: "doc.text.magnifyingglass")
                    }
                    NavigationLink {
                        NetworkTestsView()
                    } label: {
                        Label(appState.t("tools.network_tests"), systemImage: "speedometer")
                    }
                    NavigationLink {
                        EndpointScannerView()
                    } label: {
                        Label(appState.t("tools.scanner"), systemImage: "antenna.radiowaves.left.and.right")
                    }
                }

                Section(appState.isRussian ? "Утилиты и резервные копии" : "Utilities & Backups") {
                    NavigationLink {
                        WarpAndKeygenView()
                    } label: {
                        Label(appState.t("tools.warp"), systemImage: "key.fill")
                    }
                    NavigationLink {
                        VPNAuthChallengeView()
                    } label: {
                        Label(appState.t("tools.vpn_auth"), systemImage: "lock.shield")
                    }
                    NavigationLink {
                        BackupRestoreView()
                    } label: {
                        Label(appState.t("tools.backup"), systemImage: "externaldrive.badge.timemachine")
                    }
                }

                Section(appState.isRussian ? "Состояние туннеля и ядра" : "Tunnel & Core Runtime") {
                    LabeledContent("sing-box", value: versionInfo.singBoxVersion)
                    LabeledContent("Xray", value: versionInfo.xrayVersion)
                    LabeledContent("Go", value: versionInfo.goVersion)
                    if appState.vpnStatus == .connected {
                        LabeledContent("RAM", value: ThroneFormat.bytes(appState.snapshot.memoryBytes))
                        LabeledContent("Uptime", value: ThroneFormat.duration(since: appState.snapshot.connectedAt))
                        LabeledContent("↑ / ↓ Total", value: "\(ThroneFormat.bytes(appState.snapshot.uplinkTotalBytes)) / \(ThroneFormat.bytes(appState.snapshot.downlinkTotalBytes))")

                        Button {
                            Task {
                                try? await VPNTunnelController.shared.resetNetwork()
                                appState.toastMessage = appState.isRussian ? "Сеть сброшена" : "Network reset"
                            }
                        } label: {
                            Label(appState.t("tools.reset_network"), systemImage: "arrow.triangle.2.circlepath")
                        }

                        Button {
                            Task {
                                try? await VPNTunnelController.shared.freeMemory()
                                appState.toastMessage = appState.isRussian ? "Память освобождена" : "Go heap freed"
                            }
                        } label: {
                            Label(appState.t("tools.free_memory"), systemImage: "memorychip")
                        }
                    }
                }
            }
            .navigationTitle(appState.t("tools.title"))
        }
    }
}
