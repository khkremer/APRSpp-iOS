import APRSCore
import Foundation

/// The user's settings, kept in UserDefaults as JSON. (APRS++'s Config, the parts the app uses so far.)
/// Every field has a default and missing keys are filled in, so settings saved by an older version still load.
struct Config: Codable, Equatable {
    var callsign = ""
    var aprsIs = true
    var server = AprsIs.defaultServer
    var rangeKm = 100

    /// Sending is allowed (messages, acks, beacons). Off until the user turns it on.
    var transmit = false
    /// Table and symbol, e.g. "/>" for a car.
    var symbol = "/["
    var comment = ""
    var beaconFormat = Beacon.Format.micE
    var micEStatus = "En route"
    /// "off", "fixed" or "smart".
    var beaconMode = "off"
    var beaconMinutes = 10
    /// Smart beaconing preset: "car", "bike" or "walk".
    var smartPreset = "car"
    /// Answer "?APRSP" position queries with a beacon.
    var answerQueries = true

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = Config()
        func v<T: Decodable>(_ k: CodingKeys, _ def: T) -> T { (try? c.decodeIfPresent(T.self, forKey: k)) ?? def }
        callsign = v(.callsign, d.callsign)
        aprsIs = v(.aprsIs, d.aprsIs)
        server = v(.server, d.server)
        rangeKm = v(.rangeKm, d.rangeKm)
        transmit = v(.transmit, d.transmit)
        symbol = v(.symbol, d.symbol)
        comment = v(.comment, d.comment)
        beaconFormat = v(.beaconFormat, d.beaconFormat)
        micEStatus = v(.micEStatus, d.micEStatus)
        beaconMode = v(.beaconMode, d.beaconMode)
        beaconMinutes = v(.beaconMinutes, d.beaconMinutes)
        smartPreset = v(.smartPreset, d.smartPreset)
        answerQueries = v(.answerQueries, d.answerQueries)
    }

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
