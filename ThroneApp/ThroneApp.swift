import SwiftUI

@main
struct ThroneApp: App {
    @StateObject private var appState = AppState()

    var body: some Scene {
        WindowGroup {
            MainTabView()
                .environmentObject(appState)
                .preferredColorScheme(appState.colorScheme)
                .onAppear {
                    appState.reloadAll()
                    appState.startPolling()
                }
                .onOpenURL { url in
                    if url.scheme?.lowercased() == "throne" && url.host?.lowercased() == "toggle" {
                        Task { await appState.toggleVPN() }
                    } else {
                        appState.handleOpenURL(url)
                    }
                }
                .alert(
                    appState.isRussian ? "Ошибка" : "Error",
                    isPresented: Binding(
                        get: { appState.errorMessage != nil },
                        set: { if !$0 { appState.errorMessage = nil } }
                    )
                ) {
                    Button("OK", role: .cancel) { appState.errorMessage = nil }
                } message: {
                    Text(appState.errorMessage ?? "")
                }
                .overlay(alignment: .bottom) {
                    if let toast = appState.toastMessage {
                        Text(toast)
                            .font(.subheadline.weight(.medium))
                            .padding(.horizontal, 16)
                            .padding(.vertical, 10)
                            .background(.ultraThickMaterial)
                            .clipShape(Capsule())
                            .shadow(radius: 6)
                            .padding(.bottom, 64)
                            .task(id: toast) {
                                try? await Task.sleep(nanoseconds: 2_200_000_000)
                                if appState.toastMessage == toast {
                                    appState.toastMessage = nil
                                }
                            }
                    }
                }
        }
    }
}

private struct MainTabView: View {
    @EnvironmentObject private var appState: AppState

    var body: some View {
        TabView {
            ProfilesTabView()
                .tabItem {
                    Label(appState.t("tab.profiles"), systemImage: "shield.lefthalf.filled")
                }

            RoutingTabView()
                .tabItem {
                    Label(appState.t("tab.routing"), systemImage: "arrow.triangle.branch")
                }

            ToolsTabView()
                .tabItem {
                    Label(appState.t("tab.tools"), systemImage: "wrench.and.screwdriver")
                }

            SettingsTabView()
                .tabItem {
                    Label(appState.t("tab.settings"), systemImage: "gearshape")
                }
        }
    }
}
