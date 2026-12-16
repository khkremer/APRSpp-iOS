import APRSCore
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
    var id: Date { time }

    init(time: Date, _ w: WeatherReport) {
        self.time = time
        tempF = w.tempF; windMph = w.windMph; gustMph = w.gustMph; windDir = w.windDir
        humidity = w.humidity; pressure = w.pressure; rain1h = w.rain1h; rainToday = w.rainToday
    }

    func same(as o: WeatherRow) -> Bool {
        tempF == o.tempF && windMph == o.windMph && humidity == o.humidity && pressure == o.pressure && gustMph == o.gustMph
    }

    /// "72°F · wind SW 8 mph, gusts 15 · 45% · 1013.2 mb · rain 0.12 in today", in the user's units.
    var line: String {
        var p: [String] = []
        if let t = tempF { p.append(Units.temp(f: t)) }
        if let w = windMph { p.append("wind " + (windDir.map { compass($0) + " " } ?? "") + Units.speed(mph: Double(w)) + (gustMph.map { ", gusts " + Units.windNumber(mph: $0) } ?? "")) }
        if let h = humidity { p.append("\(h)%") }
        if let pr = pressure { p.append(String(format: "%.1f mb", Double(pr) / 10)) }
        if let r = rainToday { p.append("rain " + Units.rain(hundredths: r) + " today") }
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
        tracks = tracks.compactMapValues { t in let k = t.filter { $0.time >= trackKeep }.suffix(Engine.maxTrackPoints); return k.isEmpty ? nil : Array(k) }
        weather = weather.compactMapValues { w in let k = w.filter { $0.time >= keep }; return k.isEmpty ? nil : k }
        telemetry = telemetry.compactMapValues { r in let k = r.filter { $0.time >= keep }; return k.isEmpty ? nil : k }
        packets = packets.filter { $0.time >= keep }
    }
}
