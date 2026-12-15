import Foundation

/// What the home-screen widget shows, written by the app into the shared App Group container.
struct WidgetSnapshot: Codable {
    static let appGroup = "group.radio.k5khk.aprspp"

    var radioUp = false
    var radioConfigured = false
    var internetUp = false
    var lastFrom: String?
    var lastText: String?
    var lastTime: Date?
    var lastPeer: String?
    /// Friends heard recently, nearest first: name and distance text.
    var friendsOn: [String] = []
    var unread = 0
    var emergency = false
    var updated = Date()

    private static var url: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroup)?.appendingPathComponent("widget.json")
    }

    static func load() -> WidgetSnapshot {
        guard let u = url, let d = try? Data(contentsOf: u), let s = try? JSONDecoder().decode(WidgetSnapshot.self, from: d) else { return WidgetSnapshot() }
        return s
    }

    func save() {
        guard let u = Self.url, let d = try? JSONEncoder().encode(self) else { return }
        try? d.write(to: u, options: .atomic)
    }
}
