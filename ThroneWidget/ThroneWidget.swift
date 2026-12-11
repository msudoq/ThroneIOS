import AppIntents
import SwiftUI
import WidgetKit

// MARK: - App Intents (Shortcuts & Siri & Interactive Widget)

public struct ToggleThroneVPNIntent: AppIntent {
    public static var title: LocalizedStringResource = "Toggle Throne VPN"
    public static var description = IntentDescription("Connects or disconnects the Throne VPN tunnel.")
    public static var openAppWhenRun: Bool = false

    public init() {}

    public func perform() async throws -> some IntentResult {
        try await VPNTunnelController.shared.toggleTunnel()
        WidgetCenter.shared.reloadAllTimelines()
        return .result()
    }
}

public struct ConnectThroneVPNIntent: AppIntent {
    public static var title: LocalizedStringResource = "Connect Throne VPN"
    public static var openAppWhenRun: Bool = false

    public init() {}

    public func perform() async throws -> some IntentResult {
        let db = ThroneDatabase.shared
        let settings = db.loadSettings()
        let allProfiles = try db.fetchProfiles()
        let activeId = SharedTunnelStateStore.activeProfileId
        if let profile = allProfiles.first(where: { $0.id == activeId }) ?? allProfiles.first {
            let route = (try? db.fetchRouteProfile(id: SharedTunnelStateStore.activeRouteId))
                ?? (try? db.fetchRouteProfiles().first)
                ?? RoutePresets.bypassLanAndRU()
            try await VPNTunnelController.shared.startTunnel(
                profile: profile,
                routeProfile: route,
                settings: settings,
                allProfiles: allProfiles
            )
        }
        WidgetCenter.shared.reloadAllTimelines()
        return .result()
    }
}

public struct DisconnectThroneVPNIntent: AppIntent {
    public static var title: LocalizedStringResource = "Disconnect Throne VPN"
    public static var openAppWhenRun: Bool = false

    public init() {}

    public func perform() async throws -> some IntentResult {
        await VPNTunnelController.shared.stopTunnel()
        WidgetCenter.shared.reloadAllTimelines()
        return .result()
    }
}

public struct ThroneAppShortcuts: AppShortcutsProvider {
    public static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: ToggleThroneVPNIntent(),
            phrases: [
                "Toggle \(.applicationName)",
                "Switch \(.applicationName) VPN"
            ]
        )
    }
}

// MARK: - Timeline

struct ThroneWidgetEntry: TimelineEntry {
    let date: Date
    let snapshot: TunnelStatusSnapshot
}

struct ThroneWidgetProvider: TimelineProvider {
    func placeholder(in context: Context) -> ThroneWidgetEntry {
        ThroneWidgetEntry(date: .now, snapshot: TunnelStatusSnapshot(
            state: .connected,
            activeProfileName: "Throne Node",
            activeProfileType: "VLESS"
        ))
    }

    func getSnapshot(in context: Context, completion: @escaping (ThroneWidgetEntry) -> Void) {
        completion(ThroneWidgetEntry(date: .now, snapshot: SharedTunnelStateStore.loadSnapshot()))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<ThroneWidgetEntry>) -> Void) {
        let entry = ThroneWidgetEntry(date: .now, snapshot: SharedTunnelStateStore.loadSnapshot())
        completion(Timeline(entries: [entry], policy: .after(.now.addingTimeInterval(300))))
    }
}

// MARK: - Views

struct ThroneWidgetEntryView: View {
    @Environment(\.widgetFamily) private var family
    var entry: ThroneWidgetEntry

    private var isConnected: Bool { entry.snapshot.state == .connected }

    var body: some View {
        Group {
            switch family {
            case .accessoryCircular:
                ZStack {
                    AccessoryWidgetBackground()
                    Image(systemName: isConnected ? "shield.checkered" : "shield.slash")
                        .font(.title3)
                }
            case .accessoryRectangular:
                VStack(alignment: .leading, spacing: 2) {
                    Label("Throne", systemImage: isConnected ? "checkmark.shield.fill" : "shield")
                        .font(.headline)
                    Text(isConnected ? entry.snapshot.activeProfileName : "Disconnected")
                        .font(.caption)
                        .lineLimit(1)
                }
            default:
                homeWidgetBody
            }
        }
        .modifier(WidgetContainerBackgroundModifier())
    }

    private var homeWidgetBody: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Circle()
                    .fill(isConnected ? Color.green : Color.gray)
                    .frame(width: 10, height: 10)
                Text("Throne")
                    .font(.headline)
                Spacer()
                toggleControl
            }

            Text(entry.snapshot.activeProfileName.isEmpty ? "No Profile" : entry.snapshot.activeProfileName)
                .font(.subheadline.weight(.semibold))
                .lineLimit(1)

            if isConnected {
                HStack(spacing: 10) {
                    Text("↑ \(formatBytes(entry.snapshot.uplinkBytesPerSec))/s")
                    Text("↓ \(formatBytes(entry.snapshot.downlinkBytesPerSec))/s")
                }
                .font(.caption2.monospacedDigit())
                .foregroundStyle(.secondary)
            } else {
                Text(entry.snapshot.state.rawValue.capitalized)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if family == .systemMedium && isConnected {
                HStack {
                    Text("Route: \(entry.snapshot.activeRouteName)")
                    Spacer()
                    Text(entry.snapshot.clashMode.uppercased())
                }
                .font(.caption2)
                .foregroundStyle(.secondary)
            }
        }
        .padding(family == .systemSmall ? 12 : 14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    @ViewBuilder
    private var toggleControl: some View {
        if #available(iOS 17.0, *) {
            Button(intent: ToggleThroneVPNIntent()) {
                Image(systemName: isConnected ? "stop.fill" : "play.fill")
                    .font(.caption.bold())
                    .padding(6)
                    .background(isConnected ? Color.red.opacity(0.2) : Color.green.opacity(0.2))
                    .foregroundColor(isConnected ? .red : .green)
                    .clipShape(Circle())
            }
            .buttonStyle(.plain)
        } else {
            Link(destination: URL(string: "throne://toggle")!) {
                Image(systemName: isConnected ? "stop.fill" : "play.fill")
                    .font(.caption.bold())
                    .padding(6)
                    .background(isConnected ? Color.red.opacity(0.2) : Color.green.opacity(0.2))
                    .foregroundColor(isConnected ? .red : .green)
                    .clipShape(Circle())
            }
        }
    }

    private func formatBytes(_ count: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: max(0, count), countStyle: .binary)
    }
}

private struct WidgetContainerBackgroundModifier: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 17.0, *) {
            content.containerBackground(.fill.tertiary, for: .widget)
        } else {
            content
        }
    }
}

@main
struct ThroneWidget: Widget {
    let kind: String = "ThroneStatusWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: ThroneWidgetProvider()) { entry in
            ThroneWidgetEntryView(entry: entry)
        }
        .configurationDisplayName("Throne VPN")
        .description("View and control your Throne VPN connection.")
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryCircular, .accessoryRectangular])
    }
}
