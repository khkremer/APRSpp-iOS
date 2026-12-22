import APRSCore
import Foundation
import WidgetKit

/// Hands the home-screen widget what to show (upstream: AprsWidget.kt, which Android redraws on request).
/// iOS allows a widget some 40-70 reloads a day while the app is in the background (none counted while it's on
/// screen), so this decides when a change is worth one.
@MainActor
final class WidgetPublisher {
    // Compared as values: the same snapshot encoded twice can differ, as JSONEncoder doesn't keep the order of the
    // fields. (Comparing the JSON made nearly every check an "important" change: 289 updates in 2 hours.)
    private var lastSnapshot: WidgetSnapshot?
    private var lastKey: WidgetSnapshot?
    private var lastReload = Date.distantPast
    /// The last write: nil when it worked, otherwise why it failed.
    private(set) var error: String?
    private(set) var reloads = 0

    /// Writes [s] and asks the widget to redraw, when it changed and the budget allows. Status, messages, who is on the
    /// air and the weather picture go out at once (at most every 30 s); a friend's distance or the weather figures
    /// changing only every 15 minutes. While the app is on screen, reloads are free.
    func publish(_ snapshot: WidgetSnapshot, appActive: Bool, now: Date = Date()) {
        var s = snapshot
        s.updated = .distantPast   // not part of the comparison
        guard s != lastSnapshot else { return }
        // What counts as "important": not friends' distances and times, nor the weather line (it changes with every report).
        var key = s
        key.friends = s.friends.map { WidgetSnapshot.Friend(name: $0.name, call: $0.call, distance: nil, heard: .distantPast) }
        key.wxLine = nil; key.wxTime = nil
        let since = now.timeIntervalSince(lastReload)
        let important = key != lastKey
        guard appActive || (important ? since >= 30 : since >= 15 * 60) else { return }
        lastSnapshot = s
        lastKey = key
        lastReload = now
        s.updated = now
        error = s.save()
        if error != nil { lastSnapshot = nil }   // try again next time
        reloads += 1
        WidgetCenter.shared.reloadAllTimelines()
    }
}

extension Engine {
    /// What the widget shows now: link status, the nearest weather, the last message, and friends heard in the last
    /// half hour (nearest first, each with how long ago), as APRS++ 1.0.11's widget.
    func widgetSnapshot(now: Date = Date()) -> WidgetSnapshot {
        let last = book.messages.last { !$0.outgoing && $0.state == .received && !$0.text.hasPrefix("📍") }
        let window = TimeInterval(30 * 60)
        let on = friends.compactMap { f -> (WidgetSnapshot.Friend, Double?)? in
            guard let heard = f.lastHeard, now.timeIntervalSince(heard) < window else { return nil }
            let call = f.heardAs.isEmpty ? f.call : f.heardAs
            let st = stations[call]
            let d = st.flatMap { s in myPosition.map { $0.distance(from: s.location) } }
            let name = f.name.isEmpty ? (config.tactical[call.uppercased()] ?? call) : f.name
            return (WidgetSnapshot.Friend(name: name, call: call, distance: st.flatMap { distanceText(myPosition, $0) }, heard: heard), d)
        }.sorted { ($0.1 ?? .infinity) < ($1.1 ?? .infinity) }.map(\.0)
        var s = WidgetSnapshot(radioUp: radioUp, radioConfigured: config.radioOn, internetUp: { if case .connected = isState { return true }; return false }(),
                               lastFrom: last.map { m in m.sender.map { "\(show($0)) in \(Room.title(m.peer))" } ?? show(m.peer) },
                               lastText: last?.text, lastTime: last?.time, lastPeer: last?.peer, friends: on, unread: book.unread(), emergency: config.emergency)
        if config.showWeather, let w = nearestWeather {
            let r = w.row
            s.wxIcon = WxIcon.of(r, lat: stations[w.call]?.lat, lon: stations[w.call]?.lon, now: now) ?? "🌦"
            s.wxLine = [r.tempF.map { Units.temp(f: $0) },
                        r.windMph.map { $0 == 0 ? "calm" : "wind " + (r.windDir.map { compass($0) + " " } ?? "") + Units.windNumber(mph: $0) },
                        r.rain1h.flatMap { $0 > 0 ? "rain " + Units.rain(hundredths: $0) + "/h" : nil },
                        w.where].compactMap { $0 }.joined(separator: " · ")
            s.wxTime = r.time
        }
        return s
    }
}
