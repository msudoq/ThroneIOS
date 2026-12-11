import SwiftUI

@main
struct ThroneApp: App {
    var body: some Scene {
        WindowGroup {
            BootstrapView()
        }
    }
}

private struct BootstrapView: View {
    private let versionInfo = CoreVersionInfo.current()

    var body: some View {
        NavigationStack {
            List {
                Section("ThroneCore") {
                    LabeledContent("sing-box", value: versionInfo.singBoxVersion)
                    LabeledContent("Xray", value: versionInfo.xrayVersion)
                    LabeledContent("Go Runtime", value: versionInfo.goVersion)
                }
                Section("Environment") {
                    LabeledContent("Bundle ID", value: AppEnvironment.mainBundleIdentifier)
                    LabeledContent("Tunnel ID", value: AppEnvironment.tunnelBundleIdentifier)
                    LabeledContent("App Group", value: AppEnvironment.appGroupIdentifier)
                }
            }
            .navigationTitle("Throne")
        }
    }
}
