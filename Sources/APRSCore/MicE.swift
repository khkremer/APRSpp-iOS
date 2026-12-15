/// Mic-E: position squeezed into the destination callsign and 8 info bytes, plus a 3-bit status.
public enum MicE {
    public static let EMERGENCY = "Emergency"
    /// Standard statuses by message bits A,B,C (index = A*4 + B*2 + C).
    public static let STATUSES = [EMERGENCY, "Priority", "Special", "Committed", "Returning", "In service", "En route", "Off duty"]

    /// The status a Mic-E destination field carries ("Custom" for a custom one).
    public static func status(_ dest: String) -> String? {
        let d = Array(dest.scalars.prefix(3))
        guard d.count == 3 else { return nil }
        if d.contains(where: { $0.inRange("A", "K") }) { return "Custom" }
        let bits = d.map { $0.inRange("P", "Z") ? 1 : 0 }
        return STATUSES[bits[0] * 4 + bits[1] * 2 + bits[2]]
    }

    /// Returns (destination callsign, info field).
    public static func encode(
        lat: Double, lon: Double, table: Character, symbol: Character, comment: String,
        status: String = "En route", courseDeg: Int? = nil, speedKnots: Int? = nil, altitudeM: Int? = nil
    ) -> (dest: String, info: String) {
        let idx = STATUSES.firstIndex(of: status) ?? 6
        let msgBits = [(idx >> 2) & 1, (idx >> 1) & 1, idx & 1]

        // Latitude as six digits DDMMmm.
        let la = abs(lat)
        var latDeg = Int(la)
        var latHun = jround((la - Double(latDeg)) * 6000)
        if latHun >= 6000 { latDeg += 1; latHun = 0 }
        let digits = (zeroPad(latDeg, 2) + zeroPad(latHun, 4)).unicodeScalars.map { $0.code - 0x30 }

        let lo = abs(lon)
        var lonDeg = Int(lo)
        var lonHun = jround((lo - Double(lonDeg)) * 6000)
        if lonHun >= 6000 { lonDeg += 1; lonHun = 0 }
        let lonMin = lonHun / 100
        let lonHundredths = lonHun % 100
        let offset = lonDeg < 10 || lonDeg >= 100

        var dest = ""
        for i in 0..<6 {
            let high: Bool
            switch i {
            case 0, 1, 2: high = msgBits[i] == 1
            case 3: high = lat >= 0
            case 4: high = offset
            default: high = lon < 0
            }
            dest += chr((high ? 0x50 : 0x30) + digits[i])
        }

        let d: Int
        if lonDeg < 10 { d = lonDeg + 118 } else if lonDeg < 100 { d = lonDeg + 28 } else if lonDeg < 110 { d = lonDeg + 8 } else { d = lonDeg - 72 }
        let m = lonMin < 10 ? lonMin + 88 : lonMin + 28
        let h = lonHundredths + 28

        let sp = Swift.min(Swift.max(speedKnots ?? 0, 0), 799)
        let cse = ((courseDeg ?? 0) % 360 + 360) % 360
        // The +80/+4 offsets keep every byte printable; decoders subtract them.
        let spC = sp / 10 + 108
        let dcC = (sp % 10) * 10 + cse / 100 + 32
        let seC = cse % 100 + 28

        var alt = ""
        if let a = altitudeM {
            var v = Swift.min(Swift.max(a + 10000, 0), 91 * 91 * 91 - 1)
            var c = [String](repeating: "", count: 3)
            for i in stride(from: 2, through: 0, by: -1) { c[i] = chr(v % 91 + 33); v /= 91 }
            alt = c.joined() + "}"
        }

        let head: String = [d, m, h, spC, dcC, seC].map(chr).joined()
        let info = "`" + head + String(symbol) + String(table) + alt + comment
        return (dest, info)
    }
}
