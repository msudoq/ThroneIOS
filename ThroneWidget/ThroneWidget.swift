import SwiftUI
import WidgetKit

struct ThroneWidgetEntry: TimelineEntry {
    let date: Date
    let status: String
}

struct ThroneWidgetProvider: TimelineProvider {
    func placeholder(in context: Context) -> ThroneWidgetEntry {
        ThroneWidgetEntry(date: .now, status: "Disconnected")
    }

    func getSnapshot(in context: Context, completion: @escaping (ThroneWidgetEntry) -> Void) {
        completion(ThroneWidgetEntry(date: .now, status: "Disconnected"))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<ThroneWidgetEntry>) -> Void) {
        let entry = ThroneWidgetEntry(date: .now, status: "Disconnected")
        completion(Timeline(entries: [entry], policy: .after(.now.addingTimeInterval(900))))
    }
}

struct ThroneWidgetEntryView: View {
    var entry: ThroneWidgetEntry

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("Throne", systemImage: "crown.fill")
                .font(.headline)
                .foregroundStyle(.green)
            Text(entry.status)
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .padding()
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
