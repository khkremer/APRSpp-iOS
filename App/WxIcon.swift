import Foundation

/// A picture of the weather at a station right now, from its last report (APRS++ 1.0.12's WxIcon). APRS weather has
/// no clouds, so "sunny" is only claimed when the station measures sunlight. Checked top to bottom, first match wins:
/// snow, storm, rain, windy, fog, freezing, very hot, night, then sunlight (bright / part / dull) or "fair".
/// Reports over 2 hours old get no picture: the plain weather symbol is shown instead.
enum WxIcon {
    private static let stale: TimeInterval = 2 * 3600

    static func of(_ w: WeatherRow?, lat: Double?, lon: Double?, now: Date = Date()) -> String? {
        guard let w, now.timeIntervalSince(w.time) <= stale else { return nil }
        let t = w.tempF
        let wet = (w.rain1h ?? 0) > 0
        if (w.snow ?? 0) > 0 || (wet && t != nil && t! <= 34) { return "🌨️" }
        if wet && (w.gustMph ?? 0) >= 30 { return "⛈️" }
        if wet { return "🌧️" }
        if (w.windMph ?? 0) >= 25 || (w.gustMph ?? 0) >= 35 { return "💨" }
        if (w.humidity ?? 0) >= 97 && (w.windMph ?? 0) <= 3 { return "🌫️" }
        if let t, t <= 32 { return "❄️" }
        if let t, t >= 95 { return "🥵" }
        if let lat, let lon, sunElevation(lat: lat, lon: lon, time: w.time) < -0.833 { return "🌙" }
        if let l = w.luminosity { return l >= 500 ? "☀️" : l >= 150 ? "⛅" : "☁️" }
        return "🌤️"
    }

    /// The sun's height above the horizon in degrees at [lat], [lon] and [time] (the usual NOAA approximation).
    static func sunElevation(lat: Double, lon: Double, time: Date) -> Double {
        func rad(_ d: Double) -> Double { d * .pi / 180 }
        let d = time.timeIntervalSince1970 / 86400 + 2440587.5 - 2451545.0     // days since J2000
        let g = rad((357.529 + 0.98560028 * d).truncatingRemainder(dividingBy: 360))   // mean anomaly
        let q = (280.459 + 0.98564736 * d).truncatingRemainder(dividingBy: 360)        // mean longitude
        let l = rad(q + 1.915 * sin(g) + 0.020 * sin(2 * g))                          // ecliptic longitude
        let e = rad(23.439 - 0.00000036 * d)                                          // obliquity
        let dec = asin(sin(e) * sin(l))
        let ra = atan2(cos(e) * sin(l), cos(l))
        let gmst = rad((280.46061837 + 360.98564736629 * d).truncatingRemainder(dividingBy: 360))
        let ha = gmst + rad(lon) - ra
        let la = rad(lat)
        return asin(sin(la) * sin(dec) + cos(la) * cos(dec) * cos(ha)) * 180 / .pi
    }
}

extension Engine {
    /// A station's picture: what the weather is doing there for a weather station with a recent report, else its symbol.
    func emoji(for s: Station, now: Date = Date()) -> String {
        guard s.isWeather else { return s.emoji }
        return WxIcon.of(weather[s.id]?.last, lat: s.lat, lon: s.lon, now: now) ?? s.emoji
    }
}
