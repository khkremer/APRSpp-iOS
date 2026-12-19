import APRSCore
import CoreLocation
import Foundation

struct TrackPoint: Codable, Equatable {
    var lat: Double
    var lon: Double
    var time: Date
}

struct WeatherRow: Codable, Equatable, Identifiable {
    var time: Date
    var tempF: Int?
    var windMph: Int?
    var gustMph: Int?
    var windDir: Int?
    var humidity: Int?
    /// Tenths of millibars, as APRS sends it.
    var pressure: Int?
    var rain1h: Int?
    var rainToday: Int?
    /// Rain in the last 24 hours (hundredths of an inch), sunlight (W/m²) and snowfall (inches, 24 h): APRS++ 1.0.12.
    /// Optional, so history saved by older versions still loads.
    var rain24h: Int?
    var luminosity: Int?
    var snow: Int?
    var id: Date { time }

    init(time: Date, _ w: WeatherReport) {
        self.time = time
        tempF = w.tempF; windMph = w.windMph; gustMph = w.gustMph; windDir = w.windDir
        humidity = w.humidity; pressure = w.pressure; rain1h = w.rain1h; rainToday = w.rainToday
        rain24h = w.rain24h; luminosity = w.luminosity; snow = w.snow
    }

    func same(as o: WeatherRow) -> Bool {
        tempF == o.tempF && windMph == o.windMph && humidity == o.humidity && pressure == o.pressure && gustMph == o.gustMph
            && rain1h == o.rain1h
    }

    /// "72°F · wind SW 8 mph, gusts 15 · 45% · 1013.2 mb · rain 0.05 in last hour · 0.12 in in 24 h · sun 640 W/m²",
    /// in the user's units.
    var line: String {
        var p: [String] = []
        if let t = tempF { p.append(Units.temp(f: t)) }
        if let w = windMph { p.append("wind " + (windDir.map { compass($0) + " " } ?? "") + Units.speed(mph: Double(w)) + (gustMph.map { ", gusts " + Units.windNumber(mph: $0) } ?? "")) }
        if let h = humidity { p.append("\(h)%") }
        if let pr = pressure { p.append(String(format: "%.1f mb", Double(pr) / 10)) }
        if let r = rain1h, r > 0 { p.append("rain " + Units.rain(hundredths: r) + " last hour") }
        if let r = rain24h ?? rainToday { p.append(Units.rain(hundredths: r) + (rain24h != nil ? " in 24 h" : " today")) }
        if let s = snow, s > 0 { p.append("snow \(s) in") }
        if let l = luminosity { p.append("sun \(l) W/m²") }
        return p.joined(separator: " · ")
    }
}

func compass(_ deg: Int) -> String { ["N", "NE", "E", "SE", "S", "SW", "W", "NW"][((deg % 360 + 360 + 22) % 360) / 45] }

struct TelemetryRow: Codable, Equatable, Identifiable {
    var time: Date
    var seq: String
    var values: [Double]
    var bits: String
    var id: Date { time }
}

struct TelemetryMeta: Codable, Equatable {
    var names: [String] = []
    var units: [String] = []
    var eqns: [Double] = []
    var core: Telemetry.Meta { Telemetry.Meta(names: names, units: units, eqns: eqns) }
}

/// A packet in the saved log: re-parsed when loaded.
struct SavedPacket: Codable {
    var time: Date
    var via: String
    var line: String
}

/// What's been heard, kept between launches (APRS++ keeps it in its database) and trimmed to "Keep history for".
struct History: Codable {
    var stations: [String: Station] = [:]
    var statuses: [String: String] = [:]
    var tracks: [String: [TrackPoint]] = [:]
    var weather: [String: [WeatherRow]] = [:]
    var telemetry: [String: [TelemetryRow]] = [:]
    var meta: [String: TelemetryMeta] = [:]
    var packets: [SavedPacket] = []

    private static var url: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("history.json")
    }

    static func load() -> History {
        guard let d = try? Data(contentsOf: url) else { return History() }
        return (try? JSONDecoder().decode(History.self, from: d)) ?? History()
    }

    /// Writes in the background.
    func save() {
        let copy = self
        Task.detached(priority: .utility) {
            if let d = try? JSONEncoder().encode(copy) { try? d.write(to: History.url, options: .atomic) }
        }
    }

    /// Drops what's older than [keepDays] (tracks: a day at most).
    mutating func trim(keepDays: Int, now: Date) {
        let keep = now.addingTimeInterval(-Double(max(1, min(keepDays, 30))) * 86400)
        let trackKeep = max(keep, now.addingTimeInterval(-86400))
        stations = stations.filter { $0.value.lastHeard >= keep }
        statuses = statuses.filter { stations[$0.key] != nil }
        tracks = tracks.compactMapValues { t in let k = t.filter { $0.time >= trackKeep }.suffix(HistoryStore.maxTrackPoints); return k.isEmpty ? nil : Array(k) }
        weather = weather.compactMapValues { w in let k = w.filter { $0.time >= keep }; return k.isEmpty ? nil : k }
        telemetry = telemetry.compactMapValues { r in let k = r.filter { $0.time >= keep }; return k.isEmpty ? nil : k }
        packets = packets.filter { $0.time >= keep }
    }
}

/// What's been heard, in memory: stations, statuses, tracks, weather, telemetry and the packet list. APRS++ keeps
/// these in its Room database (Db.kt) and the screens watch the tables; here the engine writes them through this store
/// and the screens observe it. Saved as one JSON file ([History]) every minute when something changed.
@MainActor @Observable
final class HistoryStore {
    private(set) var stations: [String: Station] = [:]
    /// Status texts (">…") by station.
    private(set) var statuses: [String: String] = [:]
    /// Positions over the last day, weather and telemetry reports, telemetry descriptions.
    private(set) var tracks: [String: [TrackPoint]] = [:]
    private(set) var weather: [String: [WeatherRow]] = [:]
    private(set) var telemetry: [String: [TelemetryRow]] = [:]
    private(set) var telemetryMeta: [String: TelemetryMeta] = [:]
    /// Newest first.
    private(set) var packets: [PacketEntry] = []
    @ObservationIgnored private var dirty = false

    static let maxPackets = 3000
    nonisolated static let maxTrackPoints = 2000
    static let trackMinGap: TimeInterval = 15

    func load(keepDays: Int) {
        var h = History.load()
        h.trim(keepDays: keepDays, now: Date())
        stations = h.stations; statuses = h.statuses; tracks = h.tracks; weather = h.weather
        telemetry = h.telemetry; telemetryMeta = h.meta
        packets = h.packets.reversed().compactMap { p in
            guard let f = Ax25Frame.fromTnc2(p.line) else { return nil }
            return PacketEntry(time: p.time, via: p.via, packet: Aprs.parse(f), line: p.line)
        }.reversed()
    }

    /// Trims to [keepDays] and saves, when something changed (or [force]). Only what the trim actually changed is
    /// written back, so a save doesn't redraw the map and station pages.
    func save(keepDays: Int, force: Bool = false) {
        guard dirty || force else { return }
        dirty = false
        var h = History(stations: stations, statuses: statuses, tracks: tracks, weather: weather, telemetry: telemetry, meta: telemetryMeta,
                        packets: packets.reversed().map { SavedPacket(time: $0.time, via: $0.via, line: $0.line) })
        h.trim(keepDays: keepDays, now: Date())
        if h.stations != stations { stations = h.stations }
        if h.statuses != statuses { statuses = h.statuses }
        if h.tracks != tracks { tracks = h.tracks }
        if h.weather != weather { weather = h.weather }
        if h.telemetry != telemetry { telemetry = h.telemetry }
        h.save()
    }

    func clear() {
        stations = [:]; statuses = [:]; tracks = [:]; weather = [:]; telemetry = [:]; telemetryMeta = [:]; packets = []
        dirty = true
    }

    // Writes, as the engine makes them (upstream: inserts into its database).

    func addPacket(_ e: PacketEntry) {
        dirty = true
        packets.insert(e, at: 0)
        if packets.count > Self.maxPackets { packets.removeLast(packets.count - Self.maxPackets) }
    }

    func setStation(_ s: Station) { stations[s.id] = s; dirty = true }

    func removeStation(_ name: String) {
        guard stations[name] != nil else { return }
        stations[name] = nil; dirty = true
    }

    /// Changes a station already on the map, if there is one.
    func updateStation(_ name: String, _ change: (inout Station) -> Void) {
        guard var s = stations[name] else { return }
        change(&s)
        stations[name] = s; dirty = true
    }

    func setStatus(_ call: String, _ text: String) { statuses[call] = text; dirty = true }

    /// A track point when the station has moved (about 20 m) or every 10 minutes. iOS port: at most one every 15 s
    /// and the newest 2,000 per station. A tracker beaconing every second (KC4QLP-9, 2026-12-15) otherwise leaves
    /// thousands of points, and the map redraws them all on every packet.
    func addTrackPoint(_ name: String, lat: Double, lon: Double, now: Date) {
        guard !(lat == 0 && lon == 0) else { return }   // a tracker without a GPS fix, not a place it has been
        let last = tracks[name]?.last
        guard last.map({ now.timeIntervalSince($0.time) >= Self.trackMinGap
                         && (CLLocation(latitude: $0.lat, longitude: $0.lon).distance(from: CLLocation(latitude: lat, longitude: lon)) > 20
                             || now.timeIntervalSince($0.time) > 600) }) ?? true else { return }
        tracks[name, default: []].append(TrackPoint(lat: lat, lon: lon, time: now))
        if let c = tracks[name]?.count, c > Self.maxTrackPoints { tracks[name]?.removeFirst(c - Self.maxTrackPoints) }
        dirty = true
    }

    func addWeather(_ call: String, _ row: WeatherRow) { weather[call, default: []].append(row); dirty = true }
    func addTelemetry(_ call: String, _ row: TelemetryRow) { telemetry[call, default: []].append(row); dirty = true }
    func setTelemetryMeta(_ call: String, _ meta: TelemetryMeta) { telemetryMeta[call] = meta; dirty = true }
}
