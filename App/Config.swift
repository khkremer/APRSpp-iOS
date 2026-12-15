import APRSCore
import Foundation

/// The user's settings, kept in UserDefaults as JSON. (APRS++'s Config, the parts the app uses so far.)
struct Config: Codable, Equatable {
    var callsign = ""
    var aprsIs = true
    var server = AprsIs.defaultServer
    var rangeKm = 100

    private static let key = "config"

    static func load() -> Config {
        guard let data = UserDefaults.standard.data(forKey: key),
              let c = try? JSONDecoder().decode(Config.self, from: data) else { return Config() }
        return c
    }

    func save() {
        if let data = try? JSONEncoder().encode(self) { UserDefaults.standard.set(data, forKey: Self.key) }
    }

    /// Settings that need a new APRS-IS connection when they change.
    func sameLink(as o: Config) -> Bool {
        callsign == o.callsign && aprsIs == o.aprsIs && server == o.server
    }
}
