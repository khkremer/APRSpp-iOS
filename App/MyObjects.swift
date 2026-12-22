import APRSCore
import Foundation

/// An object you placed on the map (an APRS object: a named position with a note), sent every [intervalMin] until it
/// expires or you remove it; then a few "killed" reports take it off everyone's maps.
struct MyObject: Codable, Identifiable, Equatable {
    var id = UUID()
    /// Up to 9 characters, unique on the air.
    var name: String
    var lat: Double
    var lon: Double
    var symbol: String
    var comment: String
    var created = Date()
    /// When it stops (then gets deleted on the air), or nil to keep it until removed.
    var expires: Date?
    var intervalMin = 10
    var lastSent: Date?
    /// Sends still to go (counting the first), or nil to keep sending until it expires or is removed (APRS++ 1.0.12).
    var sendsLeft: Int?
    /// Kill reports still to send; above 0 means it's being removed.
    var killsLeft = 0

    var emoji: String {
        let c = Array(symbol)
        return Symbols.emoji(table: c.first ?? "/", symbol: c.count > 1 ? c[1] : ".")
    }

    func report(live: Bool) -> String {
        let c = Array(symbol)
        return Aprs.objectInfo(name: name, live: live, time: Date(), lat: lat, lon: lon, table: c.first ?? "/", symbol: c.count > 1 ? c[1] : ".", comment: comment)
    }

    static let symbols: [(String, String)] = [
        ("/.", "Marker (X)"), ("\\!", "Emergency"), ("/:", "Fire"), ("/h", "Hospital"), ("/o", "EOC"),
        ("/+", "Red Cross"), ("/;", "Camp / shelter"), ("/-", "House"), ("/a", "Ambulance"), ("/!", "Police"),
        ("/>", "Vehicle"), ("/[", "Person"), ("/r", "Repeater"),
    ]

    private static var url: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("objects.json")
    }

    static func load() -> [MyObject] {
        guard let d = try? Data(contentsOf: url) else { return [] }
        return (try? JSONDecoder().decode([MyObject].self, from: d)) ?? []
    }

    static func save(_ list: [MyObject]) {
        if let d = try? JSONEncoder().encode(list) { try? d.write(to: url, options: .atomic) }
    }
}
