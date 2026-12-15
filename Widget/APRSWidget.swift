import SwiftUI
import WidgetKit

struct Entry: TimelineEntry {
    let date: Date
    let s: WidgetSnapshot
}

struct Provider: TimelineProvider {
    func placeholder(in context: Context) -> Entry {
        Entry(date: .now, s: WidgetSnapshot(radioUp: true, radioConfigured: true, internetUp: true, lastFrom: "N0CALL-9", lastText: "On my way", lastTime: .now, friendsOn: ["Mike 2.1 mi"]))
    }
    func getSnapshot(in context: Context, completion: @escaping (Entry) -> Void) { completion(Entry(date: .now, s: WidgetSnapshot.load())) }
    func getTimeline(in context: Context, completion: @escaping (Timeline<Entry>) -> Void) {
        // The app asks for a reload when something changes; refresh now and then anyway for the "ago" times.
        completion(Timeline(entries: [Entry(date: .now, s: WidgetSnapshot.load())], policy: .after(.now.addingTimeInterval(15 * 60))))
    }
}

/// Radio and internet status, the last message, friends on the air and an emergency button (which only opens the
/// app's confirmation), as APRS++'s widget.
struct WidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: Entry

    var body: some View {
        let s = entry.s
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                if s.radioConfigured { Text((s.radioUp ? "●" : "○") + " Radio") }
                Text((s.internetUp ? "●" : "○") + " Internet")
                Spacer()
                if s.unread > 0 { Text("\(s.unread)").bold().padding(.horizontal, 6).background(.blue, in: Capsule()).foregroundStyle(.white) }
            }
            .font(.caption2)
            Link(destination: URL(string: "aprspp://messages/" + (s.lastPeer ?? "").addingPercentEncoding(withAllowedCharacters: .urlPathAllowed)!)!) {
                VStack(alignment: .leading, spacing: 1) {
                    if let from = s.lastFrom {
                        Text(from + (s.lastTime.map { " · " + $0.formatted(.relative(presentation: .numeric)) } ?? "")).font(.caption.bold()).lineLimit(1)
                        Text(s.lastText ?? "").font(.caption).lineLimit(family == .systemSmall ? 2 : 3)
                    } else {
                        Text("No messages yet").font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            Spacer(minLength: 0)
            if family != .systemSmall {
                Text(s.friendsOn.isEmpty ? "No friends on the air" : "⭐ " + s.friendsOn.prefix(3).joined(separator: " · ")).font(.caption2).lineLimit(1)
            }
            Link(destination: URL(string: "aprspp://emergency")!) {
                Text(s.emergency ? "🚨 EMERGENCY ON" : "Emergency…").font(.caption2.bold()).foregroundStyle(.red)
            }
        }
        .containerBackground(.fill.tertiary, for: .widget)
    }
}

@main
struct APRSWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "APRSWidget", provider: Provider()) { WidgetView(entry: $0) }
            .configurationDisplayName("APRS++")
            .description("Radio and internet status, the last message and friends on the air.")
            .supportedFamilies([.systemSmall, .systemMedium])
    }
}
