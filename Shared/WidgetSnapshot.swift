import Foundation

/// What the home-screen widget shows, written by the app into the shared App Group container.
struct WidgetSnapshot: Codable, Equatable {
    static let appGroup = "group.radio.k5khk.aprspp"

    var radioUp = false
    var radioConfigured = false
    var internetUp = false
    var lastFrom: String?
    var lastText: String?
    var lastTime: Date?
    var lastPeer: String?
    /// Friends heard recently, nearest first, each with its distance and when it was last heard (APRS++ 1.0.11).
    var friends: [Friend] = []
    var unread = 0
    var emergency = false
    /// The nearest weather heard, as in the app's status line: its picture, "55°F · wind W 2 · 0.6 mi", and when.
    var wxIcon: String?
    var wxLine: String?
    var wxTime: Date?

    struct Friend: Codable, Equatable {
        var name: String
        var call: String
        var distance: String?
        var heard: Date
    }
    var updated = Date()

    /// Looked up once: without the App Group entitlement iOS logs an error on every lookup.
    private static let url: URL? =
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroup)?.appendingPathComponent("widget.json")

    /// False when the build wasn't signed with the App Group, so the widget can't see the app's data.
    static var available: Bool { url != nil }

    static func load() -> WidgetSnapshot {
        guard let u = url, let d = try? Data(contentsOf: u), let s = try? JSONDecoder().decode(WidgetSnapshot.self, from: d) else { return WidgetSnapshot() }
        return s
    }

    /// Writes the snapshot; returns why it failed (shown in the Diagnostics report), nil when written.
    @discardableResult
    func save() -> String? {
        guard let u = Self.url else { return "no App Group container" }
        do {
            try JSONEncoder().encode(self).write(to: u, options: .atomic)
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    /// For the Diagnostics report: where the file is, and when it was last written (the time stored in it).
    static var fileInfo: String {
        guard let u = url else { return "no App Group container" }
        let where_ = u.deletingLastPathComponent().lastPathComponent + "/widget.json"
        guard let d = try? Data(contentsOf: u) else { return where_ + " MISSING" }
        guard let s = try? JSONDecoder().decode(WidgetSnapshot.self, from: d) else { return where_ + " unreadable" }
        return where_ + " written " + s.updated.formatted(date: .omitted, time: .standard)
    }
}
