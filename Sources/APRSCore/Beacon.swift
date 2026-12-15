import Foundation

/// Our position report, in the format the user picked (APRS++'s Engine.beacon, without the sending).
public enum Beacon {
    /// Our destination ("tocall"): APZ is the experimental range. APRS++ uses APZMHA; this port uses its own.
    public static let TOCALL = "APZKHK"

    public enum Format: String, Codable, CaseIterable, Sendable {
        case micE = "mice", compressed, plain
    }

    /// Returns (destination, info). [courseDeg]/[speedKnots] are nil when not moving.
    public static func build(
        lat: Double, lon: Double, courseDeg: Int?, speedKnots: Int?, altitudeM: Int?,
        symbol: String, comment: String, format: Format, micEStatus: String = "En route", emergency: Bool = false
    ) -> (dest: String, info: String) {
        let sym = Array(symbol.padEnd(2, "["))
        let comment = emergency ? "EMERGENCY \(comment)".ktTrim() : comment
        let altFt = altitudeM.map { Int(Double($0) * 3.28084) }
        let moving = courseDeg != nil && speedKnots != nil
        if emergency || format == .micE {
            let e = MicE.encode(lat: lat, lon: lon, table: sym[0], symbol: sym[1], comment: comment,
                                status: emergency ? MicE.EMERGENCY : micEStatus,
                                courseDeg: courseDeg ?? 0, speedKnots: speedKnots ?? 0, altitudeM: altitudeM)
            return (e.dest, e.info)
        }
        if format == .compressed {
            return (TOCALL, Aprs.compressedInfo(lat: lat, lon: lon, table: sym[0], symbol: sym[1], comment: comment,
                                                courseDeg: moving ? courseDeg : nil, speedKnots: moving ? speedKnots : nil, altitudeFt: altFt))
        }
        return (TOCALL, Aprs.positionInfo(lat: lat, lon: lon, table: sym[0], symbol: sym[1], comment: comment,
                                          courseDeg: moving ? courseDeg : nil, speedKnots: moving ? speedKnots : nil, altitudeFt: altFt))
    }

    /// The common symbols offered in settings (APRS++'s list): walker, car, house, pickup, bike, motorcycle, jeep, van.
    public static let COMMON_SYMBOLS = ["/[", "/>", "/-", "/k", "/b", "/<", "/j", "/v"]
}
