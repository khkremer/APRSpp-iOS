import APRSCore
import Foundation
import WidgetKit

/// Hands the home-screen widget what to show (upstream: AprsWidget.kt, which Android redraws on request).
/// iOS allows a widget some 40-70 reloads a day while the app is in the background (none counted while it's on
/// screen), so this decides when a change is worth one.
@MainActor
final class WidgetPublisher {
    private var lastSnapshot: Data?
    private var lastKey: Data?
    private var lastReload = Date.distantPast
    /// The last write: nil when it worked, otherwise why it failed.
    private(set) var error: String?
    private(set) var reloads = 0

    /// Writes [s] and asks the widget to redraw, when it changed and the budget allows. Status, messages and who is
    /// on the air go out at once (at most every 30 s); a friend's distance changing as someone drives only every
    /// 15 minutes. While the app is on screen, reloads are free.
    func publish(_ snapshot: WidgetSnapshot, appActive: Bool, now: Date = Date()) {
        var s = snapshot
        s.updated = .distantPast   // not part of the comparison
        guard let d = try? JSONEncoder().encode(s), d != lastSnapshot else { return }
        var key = s
        key.friendsOn = s.friendsOn.map { $0.split(separator: " ").first.map(String.init) ?? $0 }
        let keyData = try? JSONEncoder().encode(key)
        let since = now.timeIntervalSince(lastReload)
        let important = keyData != lastKey
        guard appActive || (important ? since >= 30 : since >= 15 * 60) else { return }
        lastSnapshot = d
        lastKey = keyData
        lastReload = now
        s.updated = now
        error = s.save()
        if error != nil { lastSnapshot = nil }   // try again next time
        reloads += 1
        WidgetCenter.shared.reloadAllTimelines()
    }
}

extension Engine {
    /// What the widget shows now: link status, the last message, friends heard in the last half hour (nearest first).
    func widgetSnapshot(now: Date = Date()) -> WidgetSnapshot {
        let last = book.messages.last { !$0.outgoing && $0.state == .received && !$0.text.hasPrefix("📍") }
        let window = TimeInterval(30 * 60)
        let on = friends.filter { $0.lastHeard.map { now.timeIntervalSince($0) < window } ?? false }.map { f -> (String, Double?) in
            let call = f.heardAs.isEmpty ? f.call : f.heardAs
            let d = stations[call].flatMap { s in myPosition.map { $0.distance(from: s.location) } }
            return ((f.name.isEmpty ? call : f.name) + (stations[call].flatMap { distanceText(myPosition, $0) }.map { " " + $0 } ?? ""), d)
        }.sorted { ($0.1 ?? .infinity) < ($1.1 ?? .infinity) }.map(\.0)
        return WidgetSnapshot(radioUp: radioUp, radioConfigured: config.radioOn, internetUp: { if case .connected = isState { return true }; return false }(),
                              lastFrom: last.map { m in m.sender.map { "\($0) in \(Room.title(m.peer))" } ?? show(m.peer) },
                              lastText: last?.text, lastTime: last?.time, lastPeer: last?.peer, friendsOn: on, unread: book.unread(), emergency: config.emergency)
    }
}
