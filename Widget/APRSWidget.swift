import SwiftUI
import WidgetKit

struct Entry: TimelineEntry {
    let date: Date
    let s: WidgetSnapshot
}

struct Provider: TimelineProvider {
    func placeholder(in context: Context) -> Entry {
        Entry(date: .now, s: WidgetSnapshot(radioUp: true, radioConfigured: true, internetUp: true, lastFrom: "N0CALL-9", lastText: "On my way",
                                            lastTime: .now, friends: [.init(name: "Mike", call: "N0CALL-7", distance: "2.1 mi", heard: .now)],
                                            wxIcon: "🌤️", wxLine: "55°F · wind W 2 · 0.6 mi", wxTime: .now))
    }
    func getSnapshot(in context: Context, completion: @escaping (Entry) -> Void) { completion(Entry(date: .now, s: WidgetSnapshot.load())) }
    func getTimeline(in context: Context, completion: @escaping (Timeline<Entry>) -> Void) {
        // Only the app asks for reloads (when something changes): iOS allows a widget only some 40-70 a day in
        // release builds, and refreshing every 15 minutes for the "ago" time used them all up. That time counts by itself.
        completion(Timeline(entries: [Entry(date: .now, s: WidgetSnapshot.load())], policy: .never))
    }
}

/// Radio and internet status, the nearest weather, the last message, and friends heard recently (nearest first, with
/// how long ago), as APRS++ 1.0.11's widget. A red line shows while the emergency beacon is on; the button for it
/// lives in the app. Medium and large widgets list more friends; each opens their conversation.
/// A widget can't scroll and cuts off what is too tall, so the fullest layout that fits is used: fewer friends when
/// there is a lot to show, the text is large or the phone is small.
struct WidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: Entry

    /// How many friends to list, and whether with a title above them.
    private struct Layout: Hashable { var rows: Int; var title: Bool }

    private var layouts: [Layout] {
        switch family {
        case .systemLarge: return (0...8).reversed().map { Layout(rows: $0, title: $0 > 0) }
        case .systemMedium: return [Layout(rows: 3, title: true), Layout(rows: 2, title: true), Layout(rows: 2, title: false),
                                    Layout(rows: 1, title: false), Layout(rows: 0, title: false)]
        default: return [Layout(rows: 0, title: false)]
        }
    }

    var body: some View {
        ViewThatFits(in: .vertical) {
            ForEach(layouts, id: \.self) { content(entry.s, $0) }
        }
        // Should even the shortest be too tall, lose the end and not the status line.
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .containerBackground(.fill.tertiary, for: .widget)
    }

    private func content(_ s: WidgetSnapshot, _ layout: Layout) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                if s.radioConfigured { Text((s.radioUp ? "●" : "○") + " Radio") }
                Text((s.internetUp ? "●" : "○") + (family == .systemSmall ? " Net" : " Internet"))
                Spacer()
                if s.unread > 0 { Text("\(s.unread)").bold().padding(.horizontal, 6).background(.blue, in: Capsule()).foregroundStyle(.white) }
            }
            .font(.caption2).lineLimit(1)
            if s.emergency {
                Text("🚨 EMERGENCY BEACON ON").font(.caption2.bold()).foregroundStyle(.red)
            }
            if let icon = s.wxIcon, let line = s.wxLine {
                HStack(spacing: 6) {
                    Text(icon).font(family == .systemLarge ? .title : family == .systemMedium ? .body : .title3)
                    if family == .systemMedium {
                        // One line, to leave room for friends.
                        Text(line).font(.caption).lineLimit(1).layoutPriority(1)
                        Spacer(minLength: 4)
                        if let t = s.wxTime { Ago(date: t).font(.caption2).lineLimit(1).minimumScaleFactor(0.7).foregroundStyle(.secondary) }
                    } else {
                        VStack(alignment: .leading, spacing: 0) {
                            Text(line).font(.caption).lineLimit(1)
                            if let t = s.wxTime, family == .systemLarge { Ago(date: t).font(.caption2).foregroundStyle(.secondary) }
                        }
                    }
                }
            }
            Link(destination: URL(string: "aprspp://messages/" + (s.lastPeer ?? "").addingPercentEncoding(withAllowedCharacters: .urlPathAllowed)!)!) {
                VStack(alignment: .leading, spacing: 1) {
                    if let from = s.lastFrom {
                        HStack(spacing: 0) {
                            Text(from).lineLimit(1)
                            Spacer(minLength: 4)
                            if let t = s.lastTime, family != .systemSmall { Ago(date: t).foregroundStyle(.secondary) }
                        }
                        .font(.caption.bold())
                        // Medium: one line, so the weather and two friends fit; large has room for more.
                        if let text = s.lastText, !text.isEmpty { Text(text).font(.subheadline).lineLimit(family == .systemMedium ? 1 : 3).multilineTextAlignment(.leading) }
                    } else {
                        Text("No messages yet").font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            if layout.rows > 0 { friends(s, layout) }
        }
    }

    @ViewBuilder private func friends(_ s: WidgetSnapshot, _ layout: Layout) -> some View {
        let more = s.friends.count - layout.rows
        Divider()
        if s.friends.isEmpty {
            Text("Friends on the air: none in the last 30 min").font(.caption2).foregroundStyle(.secondary)
        } else {
            if layout.title { Text("Friends on the air" + (more > 0 ? " (\(more) more in the app)" : "")).font(.caption2).foregroundStyle(.secondary) }
            ForEach(s.friends.prefix(layout.rows), id: \.call) { f in
                Link(destination: URL(string: "aprspp://messages/" + (f.call.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? ""))!) {
                    HStack {
                        Text("⭐ " + f.name).lineLimit(1)
                        Spacer()
                        if let d = f.distance { Text(d) }
                        Ago(date: f.heard).foregroundStyle(.secondary).frame(minWidth: 50, alignment: .trailing)
                    }
                    .font(.caption)
                }
            }
        }
    }
}

/// "5 minutes ago", counting up by itself without widget reloads: one unit from iOS 18 on ("5 min, 12 sec ago" before).
struct Ago: View {
    let date: Date
    var body: some View {
        if #available(iOS 18, *) {
            Text(.currentDate, format: .reference(to: date, allowedFields: [.minute, .hour, .day], maxFieldCount: 1))
        } else {
            Text(date, style: .relative) + Text(" ago")
        }
    }
}

@main
struct APRSWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "APRSWidget", provider: Provider()) { WidgetView(entry: $0) }
            .configurationDisplayName("APRS++")
            .description("Radio and internet status, the nearest weather, the last message and friends on the air.")
            .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}
