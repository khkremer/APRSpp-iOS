import Foundation

/// One weather report (APRS spec chapter 12). Missing fields (dots or spaces in the packet) are nil.
public struct WeatherReport: Equatable, Sendable {
    public var windDir: Int? = nil
    public var windMph: Int? = nil
    public var gustMph: Int? = nil
    public var tempF: Int? = nil
    /// Rain in hundredths of an inch: last hour, last 24 hours, since midnight.
    public var rain1h: Int? = nil
    public var rain24h: Int? = nil
    public var rainToday: Int? = nil
    public var humidity: Int? = nil
    /// Barometric pressure in tenths of a millibar.
    public var pressure: Int? = nil
    /// Sunlight in W/m² ("L" up to 999, "l" for 1000 and up), from the few stations with a solar sensor.
    public var luminosity: Int? = nil
    /// Snowfall in the last 24 hours, in inches (only in reports that start with the wind, where "s" isn't the wind speed).
    public var snow: Int? = nil

    public var isEmpty: Bool {
        [windDir, windMph, gustMph, tempF, rain1h, rain24h, rainToday, humidity, pressure].allSatisfy { $0 == nil }
    }
    public var pressureMbar: Double? { pressure.map { Double($0) / 10.0 } }
}

public enum Weather {
    private static let windRx = Rx(#"^([0-9. ]{3})/([0-9. ]{3})"#)
    private static let dataRx = Rx(#"^(?:[a-zA-Z#]-?[0-9. ]{2,5})+"#)

    /// Parses weather data from the comment of a weather-station position (symbol '_'), which starts with
    /// "DDD/SSS" wind, or from a positionless report ("_MMDDHHMM" then "cDDDsSSS…").
    public static func parse(_ text: String) -> WeatherReport? {
        var s = text
        var dir: Int? = nil, spd: Int? = nil
        if let m = windRx.find(s) { dir = num(m[1]); spd = num(m[2]); s = s.sub(7) }
        func field(_ letter: Character, _ width: Int) -> Int? {
            let rx = Rx(NSRegularExpression.escapedPattern(for: String(letter)) + "(-?[0-9. ]{\(width - 1),\(width)})")
            guard let m = rx.find(s) else { return nil }
            return num(m[1].take(width))
        }
        // The data itself (letter + digits, one after another) before the comment: sunlight and snow are only read from
        // here, since a comment like "Raddy L700" would otherwise look like 700 W/m².
        let data = dataRx.find(s)?.value ?? ""
        func dataField(_ letter: Character, _ width: Int) -> Int? {
            let rx = Rx(NSRegularExpression.escapedPattern(for: String(letter)) + "([0-9]{\(width)})")
            return rx.find(data).flatMap { num($0[1]) }
        }
        let r = WeatherReport(
            windDir: dir ?? field("c", 3),
            windMph: spd ?? field("s", 3),
            gustMph: field("g", 3),
            tempF: field("t", 3),
            rain1h: field("r", 3),
            rain24h: field("p", 3),
            rainToday: field("P", 3),
            humidity: field("h", 2).map { $0 == 0 ? 100 : $0 },
            pressure: field("b", 5),
            luminosity: dataField("L", 3) ?? dataField("l", 3).map { $0 + 1000 },
            snow: spd != nil ? dataField("s", 3) : nil
        )
        return r.isEmpty ? nil : r
    }

    private static func num(_ s: String) -> Int? {
        let t = s.ktTrim()
        guard !t.isEmpty, !t.contains(".") else { return nil }
        return Int(t)
    }
}

/// Telemetry: "T#seq,a1,a2,a3,a4,a5,bbbbbbbb", plus PARM/UNIT/EQNS messages a station sends to itself.
public enum Telemetry {
    public struct Report: Equatable, Sendable {
        public let seq: String
        public let values: [Double]
        public let bits: String
    }

    private static let reportRx = Rx(#"^T#([^,]{1,5}),(.*)$"#)

    public static func parse(_ info: String) -> Report? {
        guard let m = reportRx.find(info.ktTrim()) else { return nil }
        let parts = m[2].splitAll(",")
        var values: [Double] = []
        for p in parts.prefix(5) {
            guard let v = Double(p.ktTrim()) else { return nil }
            values.append(v)
        }
        let bits = parts.count > 5 ? String(parts[5].ktTrim().filter { $0 == "0" || $0 == "1" }.prefix(8)) : ""
        return Report(seq: m[1].ktTrim(), values: values, bits: bits)
    }

    /// "PARM.Volts,Temp,…", "UNIT.V,deg.F,…", "EQNS.a,b,c,…" (value = a·x² + b·x + c per channel).
    public struct Meta: Equatable, Sendable {
        public var names: [String] = []
        public var units: [String] = []
        public var eqns: [Double] = []

        public init(names: [String] = [], units: [String] = [], eqns: [Double] = []) {
            self.names = names; self.units = units; self.eqns = eqns
        }

        public func scale(_ i: Int, _ raw: Double) -> Double {
            if eqns.count < (i + 1) * 3 { return raw }
            let a = eqns[i * 3], b = eqns[i * 3 + 1], c = eqns[i * 3 + 2]
            return a * raw * raw + b * raw + c
        }
    }

    /// Applies a PARM/UNIT/EQNS message text to [meta]; returns nil if the text isn't one.
    public static func applyMeta(_ meta: Meta, _ text: String) -> Meta? {
        var m = meta
        if text.hasPrefix("PARM.") { m.names = text.sub(5).splitAll(",").map { $0.ktTrim() }; return m }
        if text.hasPrefix("UNIT.") { m.units = text.sub(5).splitAll(",").map { $0.ktTrim() }; return m }
        if text.hasPrefix("EQNS.") { m.eqns = text.sub(5).splitAll(",").compactMap { Double($0.ktTrim()) }; return m }
        return nil
    }
}
