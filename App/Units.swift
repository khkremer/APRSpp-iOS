import Foundation
import Observation

/// Imperial or metric, for everything the app shows (APRS++ 1.0.7's Units). APRS itself carries knots, °F and
/// hundredths of an inch; this only changes how they're shown. The engine keeps [metric] current from the setting
/// ("auto" follows the phone's region). Observable, so screens redraw as soon as the setting changes.
@Observable final class Units {
    static let shared = Units()
    var metric = Units.fromRegion()

    static var metric: Bool { shared.metric }

    /// The US, Liberia and Myanmar use miles and °F; everyone else metric. (The UK drives in miles but is shown metric.)
    static func fromRegion() -> Bool {
        !["US", "LR", "MM"].contains((Locale.current.region?.identifier ?? "US").uppercased())
    }

    static func resolve(_ setting: String) -> Bool {
        switch setting { case "metric": return true; case "imperial": return false; default: return fromRegion() }
    }

    /// "3.2 mi" / "5.1 km": one decimal under 10, whole numbers above.
    static func distance(meters: Double) -> String {
        let v = metric ? meters / 1000 : meters / 1609.344
        let u = metric ? "km" : "mi"
        return v < 10 ? String(format: "%.1f %@", v, u) : String(format: "%.0f %@", v, u)
    }
    static func distance(miles: Double) -> String { distance(meters: miles * 1609.344) }

    static func speed(mph: Double) -> String { metric ? String(format: "%.0f km/h", mph * 1.609344) : String(format: "%.0f mph", mph) }
    static func speed(knots: Double) -> String { speed(mph: knots * 1.15078) }
    /// Wind shown bare in the status bar ("wind S 12"): just the number.
    static func windNumber(mph: Int) -> String { metric ? String(format: "%.0f", Double(mph) * 1.609344) : "\(mph)" }
    static var speedUnit: String { metric ? "km/h" : "mph" }

    static func temp(f: Int) -> String { metric ? String(format: "%.0f°C", (Double(f) - 32) * 5 / 9) : "\(f)°F" }
    static var tempUnit: String { metric ? "°C" : "°F" }
    static func tempValue(f: Double) -> Double { metric ? (f - 32) * 5 / 9 : f }

    /// Rain as a number in the user's unit (inches or mm), for charts (APRS++ 1.0.12).
    static func rainValue(hundredths: Int) -> Double { metric ? Double(hundredths) * 0.254 : Double(hundredths) / 100 }
    static var rainUnit: String { metric ? "mm" : "in" }

    /// Rain from APRS hundredths of an inch.
    static func rain(hundredths: Int) -> String {
        metric ? String(format: "%.1f mm", Double(hundredths) * 0.254) : String(format: "%.2f in", Double(hundredths) / 100)
    }

    // Speeds typed in the smart beaconing settings: shown in the user's unit, kept in mph.
    static func mphToShown(_ mph: Double) -> Double { metric ? mph * 1.609344 : mph }
    static func shownToMph(_ v: Double) -> Double { metric ? v / 1.609344 : v }
}

extension Units {
    /// Friend alert distances offered, in metres: round kilometres or miles, plus the current one if it was set in the
    /// other units.
    static func proximitySteps(current: Int?) -> [Int] {
        let steps = metric ? [2, 5, 10, 25].map { $0 * 1000 } : [1, 5, 10, 25].map { Int((Double($0) * 1609.344).rounded()) }
        return steps + [current].compactMap { $0 }.filter { !steps.contains($0) }
    }
    /// "5 km", "2.5 mi": a proximity step's label.
    static func proximityLabel(_ meters: Int) -> String { distance(meters: Double(meters)).replacingOccurrences(of: ".0 ", with: " ") }
}
