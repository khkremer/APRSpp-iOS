import APRSCore
import Foundation

/// A station followed by its base callsign (all SSIDs) or one exact callsign (APRS++'s Friend).
struct Friend: Codable, Identifiable, Equatable {
    var call: String
    var name = ""
    var exact = false
    /// Alert when they come back on the air.
    var bell = true
    var added = Date()
    var lastHeard: Date?
    /// The exact callsign last heard (e.g. N4XYZ-9), and how ("RF" or "IS").
    var heardAs = ""
    var via = ""
    var id: String { call }

    func matches(_ heard: String) -> Bool { Friends.matches(call, exact: exact, heard: heard) }
    var label: String { name.isEmpty ? call : "\(name) · \(call)" }

    private static var url: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("friends.json")
    }

    static func load() -> [Friend] {
        guard let d = try? Data(contentsOf: url) else { return [] }
        return (try? JSONDecoder().decode([Friend].self, from: d)) ?? []
    }

    static func save(_ list: [Friend]) {
        if let d = try? JSONEncoder().encode(list) { try? d.write(to: url, options: .atomic) }
    }
}
