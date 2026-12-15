import Foundation

/// What an APRS packet says, parsed from the info field.
public enum AprsData: Equatable, Sendable {
    case position(Position)
    case message(Message)
    case ack(addressee: String, id: String)
    case rej(addressee: String, id: String)
    case status(String)
    case other(String)

    public struct Position: Equatable, Sendable {
        public var lat: Double
        public var lon: Double
        public var symbolTable: Character
        public var symbol: Character
        public var comment: String
        public var courseDeg: Int? = nil
        public var speedKnots: Int? = nil
        /// Set for objects and items: the thing's own name rather than the sender's.
        public var objectName: String? = nil
        public var killed: Bool = false
        /// Mic-E status ("En route", "Emergency"…), when the packet carries one.
        public var micEStatus: String? = nil

        public var emergency: Bool { micEStatus == MicE.EMERGENCY }
    }

    public struct Message: Equatable, Sendable {
        public var addressee: String
        public var text: String
        public var id: String?
        public var replyAck: String? = nil
    }
}

public struct AprsPacket: Equatable, Sendable {
    public let frame: Ax25Frame
    public let data: AprsData
    public var source: String { frame.source }
}

public enum Aprs {
    /// Parses a frame; third-party packets (`}` from an iGate) are unwrapped to the original.
    public static func parse(_ frame: Ax25Frame) -> AprsPacket {
        let info = frame.infoText
        if info.hasPrefix("}"), let inner = Ax25Frame.fromTnc2(info.sub(1)) { return parse(inner) }
        let data = parseInfo(frame.dest, info) ?? .other(info)
        return AprsPacket(frame: frame, data: readable(data))
    }

    /// The info field is kept byte for byte (one char per byte) so packets go back out unchanged. People's words,
    /// though, are often UTF-8 (emoji, accents from phones and newer radios): show those as such.
    private static func readable(_ d: AprsData) -> AprsData {
        switch d {
        case .message(var m): m.text = utf8(m.text); return .message(m)
        case .status(let t): return .status(utf8(t))
        case .position(var p): p.comment = utf8(p.comment); return .position(p)
        default: return d
        }
    }

    /// [s] read as UTF-8 if its bytes are valid UTF-8 with something beyond plain ASCII; otherwise as it is.
    public static func utf8(_ s: String) -> String {
        if s.unicodeScalars.allSatisfy({ $0.value < 0x80 }) || s.unicodeScalars.contains(where: { $0.value > 0xFF }) { return s }
        var it = s.latin1.makeIterator()
        var dec = UTF8()
        var out = String.UnicodeScalarView()
        while true {
            switch dec.decode(&it) {
            case .scalarValue(let v): out.append(v)
            case .emptyInput: return String(out)
            case .error: return s
            }
        }
    }

    private static func parseInfo(_ dest: String, _ info: String) -> AprsData? {
        guard !info.isEmpty else { return nil }
        switch info.at(0) {
        case "!", "=": return parsePosition(info.sub(1)).map { .position($0) }
        case "/", "@": return info.len < 8 ? nil : parsePosition(info.sub(8)).map { .position($0) }
        case ":": return parseMessage(info)
        case ">": return .status(info.sub(1).ktTrim())
        case ";": return parseObject(info).map { .position($0) }
        case ")": return parseItem(info).map { .position($0) }
        case "`", "'", "\u{1c}", "\u{1d}": return parseMicE(dest, info).map { .position($0) }
        default: return nil
        }
    }

    // MARK: - Positions

    private static func parsePosition(_ s: String, name: String? = nil, killed: Bool = false) -> AprsData.Position? {
        guard !s.isEmpty else { return nil }
        let first = s.at(0)
        return first.isAsciiDigit || first == " " ? parseUncompressed(s, name, killed) : parseCompressed(s, name, killed)
    }

    private static let courseSpeed = Rx(#"^(\d{3})/(\d{3})"#)

    private static func parseUncompressed(_ s: String, _ name: String?, _ killed: Bool) -> AprsData.Position? {
        guard s.len >= 19 else { return nil }
        let u = s.scalars
        guard let lat = dm(s.sub(0, 7).replacingOccurrences(of: " ", with: "0"), 2),
              let lon = dm(s.sub(9, 17).replacingOccurrences(of: " ", with: "0"), 3) else { return nil }
        let ns = u[7], table = u[8], ew = u[17], sym = u[18]
        let la = ns == "S" || ns == "s" ? -lat : lat
        let lo = ew == "W" || ew == "w" ? -lon : lon
        if abs(la) > 90 || abs(lo) > 180 { return nil }
        var comment = s.sub(19)
        var cse: Int? = nil, spd: Int? = nil
        if let m = courseSpeed.find(comment) {
            cse = Int(m[1]); spd = Int(m[2]); comment = comment.sub(7)
        }
        return AprsData.Position(lat: la, lon: lo, symbolTable: Character(table), symbol: Character(sym), comment: comment.ktTrim(),
                                 courseDeg: cse, speedKnots: spd, objectName: name, killed: killed)
    }

    private static func dm(_ s: String, _ degDigits: Int) -> Double? {
        guard let d = Int(s.sub(0, degDigits)), let m = Double(s.sub(degDigits)) else { return nil }
        return Double(d) + m / 60.0
    }

    private static func parseCompressed(_ s: String, _ name: String?, _ killed: Bool) -> AprsData.Position? {
        guard s.len >= 13 else { return nil }
        let u = s.scalars
        let lat = 90.0 - b91(s.sub(1, 5)) / 380926.0
        let lon = -180.0 + b91(s.sub(5, 9)) / 190463.0
        var cse: Int? = nil, spd: Int? = nil
        let c = u[10].code - 33
        if u[10] != " " && (0...89).contains(c) {
            cse = c * 4
            spd = Int(pow(1.08, Double(u[11].code - 33)) - 1)
        }
        return AprsData.Position(lat: lat, lon: lon, symbolTable: Character(u[0]), symbol: Character(u[9]), comment: s.sub(13).ktTrim(),
                                 courseDeg: cse, speedKnots: spd, objectName: name, killed: killed)
    }

    static func b91(_ s: String) -> Double { Double(s.unicodeScalars.reduce(0) { $0 * 91 + ($1.code - 33) }) }

    private static func parseObject(_ info: String) -> AprsData.Position? {
        guard info.len >= 18 else { return nil }
        return parsePosition(info.sub(18), name: info.sub(1, 10).ktTrim(), killed: info.at(10) == "_")
    }

    private static func parseItem(_ info: String) -> AprsData.Position? {
        let u = info.scalars
        guard let end = u.indices.dropFirst().first(where: { u[$0] == "!" || u[$0] == "_" }), end >= 4 else { return nil }
        return parsePosition(info.sub(end + 1), name: info.sub(1, end).ktTrim(), killed: u[end] == "_")
    }

    private static func parseMicE(_ destCall: String, _ info: String) -> AprsData.Position? {
        let dest = destCall.before("-").scalars
        let i = info.scalars
        guard dest.count >= 6, i.count >= 9 else { return nil }
        func digit(_ c: Unicode.Scalar) -> Int {
            if c.inRange("0", "9") { return c.code - 0x30 }
            if c.inRange("A", "J") { return c.code - 0x41 }
            if c.inRange("P", "Y") { return c.code - 0x50 }
            return 0 // K, L, Z: ambiguity
        }
        let d = dest.map(digit)
        var lat = Double(d[0] * 10 + d[1]) + (Double(d[2] * 10 + d[3]) + Double(d[4] * 10 + d[5]) / 100.0) / 60.0
        if !dest[3].inRange("P", "Z") { lat = -lat }
        let lonOffset = dest[4].inRange("P", "Z")
        let west = dest[5].inRange("P", "Z")

        var lonDeg = i[1].code - 28
        if lonOffset { lonDeg += 100 }
        if (180...189).contains(lonDeg) { lonDeg -= 80 } else if (190...199).contains(lonDeg) { lonDeg -= 190 }
        var lonMin = i[2].code - 28
        if lonMin >= 60 { lonMin -= 60 }
        let lonHund = i[3].code - 28
        var lon = Double(lonDeg) + (Double(lonMin) + Double(lonHund) / 100.0) / 60.0
        if west { lon = -lon }

        let sp = i[4].code - 28, dc = i[5].code - 28, se = i[6].code - 28
        var speed = sp * 10 + dc / 10
        var course = (dc % 10) * 100 + se
        if speed >= 800 { speed -= 800 }
        if course >= 400 { course -= 400 }
        if abs(lat) > 90 || abs(lon) > 180 { return nil }
        return AprsData.Position(lat: lat, lon: lon, symbolTable: Character(i[8]), symbol: Character(i[7]),
                                 comment: micEComment(info.sub(9)), courseDeg: course, speedKnots: speed,
                                 micEStatus: MicE.status(String(String.UnicodeScalarView(dest))))
    }

    private static let altitudeRx = Rx(#"/A=(-?\d{6})"#)
    private static let wxTemp = Rx(#"t(-?\d{2,3})"#)
    private static let wxWind = Rx(#"^(\d{3}|\.{3})/(\d{3})"#)
    private static let wxHum = Rx(#"h(\d{2})"#)

    /// Makes a comment readable: altitude as feet, weather fields as a short summary.
    public static func tidyComment(_ comment: String, symbol: Character) -> String {
        var c = comment
        var alt = ""
        if let m = altitudeRx.find(c) { alt = "\(Int(m[1])!) ft"; c = c.replacingOccurrences(of: m.value, with: " ") }
        if symbol == "_" {
            let t = wxTemp.find(c).flatMap { Int($0[1]) }
            let w = wxWind.find(c).flatMap { Int($0[2]) }
            let h = wxHum.find(c).flatMap { Int($0[1]) }
            let parts = [t.map { "\($0)°F" }, w.map { "wind \($0) mph" }, h.map { "humidity \($0 == 0 ? 100 : $0)%" }].compactMap { $0 }
            if !parts.isEmpty { return (["Weather: " + parts.joined(separator: ", ")] + [alt].filter { !$0.isEmpty }).joined(separator: " · ") }
        }
        return [c.ktTrim(), alt].filter { !$0.isEmpty }.joined(separator: " · ")
    }

    private static let micEAlt = Rx(#"^(.{3})\}"#)
    private static let micETelemetry = Rx(#"\|[!-{]{2,14}\|"#)
    private static let micEDao = Rx("!w..!")
    private static let micESuffix = Rx(#"(_[ -/0-9]|\|[34]|\^v|\]=|[`'])$"#)

    /// Mic-E comments carry encoded extras: a radio-type byte, altitude as `xxx}`, base-91 telemetry `|…|`,
    /// extra precision `!wXX!` and a device suffix. Turn them into plain text (altitude in the APRS /A= form).
    static func micEComment(_ raw: String) -> String {
        var c = String(String.UnicodeScalarView(raw.unicodeScalars.filter { (32...126).contains($0.value) }))
        let kenwood = c.hasPrefix("]")
        if !c.isEmpty && "> ]`'".unicodeScalars.contains(c.at(0)) { c = c.sub(1) }
        if kenwood && c.hasSuffix("=") { c = c.sub(0, c.len - 1) }
        var alt: Int? = nil
        if let m = micEAlt.find(c) {
            alt = Int((b91(m[1]) - 10000) * 3.28084); c = c.sub(4)
        }
        c = micEDao.replaceAll(micETelemetry.replaceAll(c, with: ""), with: "")
        c = micESuffix.replaceAll(c, with: "").ktTrim()
        return [c.nilIfEmpty, alt.map { "/A=" + zeroPad($0, 6) }].compactMap { $0 }.joined(separator: " ")
    }

    // MARK: - Messages

    private static let ackRx = Rx(#"^ack([A-Za-z0-9}]{1,5})\s*$"#)
    private static let rejRx = Rx(#"^rej([A-Za-z0-9}]{1,5})\s*$"#)

    private static func parseMessage(_ info: String) -> AprsData? {
        guard info.len >= 11, info.at(10) == ":" else { return nil }
        let to = info.sub(1, 10).ktTrim()
        let body = info.sub(11)
        if let m = ackRx.find(body) { return .ack(addressee: to, id: m[1].before("}")) }
        if let m = rejRx.find(body) { return .rej(addressee: to, id: m[1].before("}")) }
        if let brace = body.scalars.lastIndex(of: "{"), (2...12).contains(body.len - brace) {
            let tail = body.sub(brace + 1).ktTrim()
            let id = tail.before("}")
            let replyAck = tail.after("}", missing: "").nilIfEmpty
            return .message(.init(addressee: to, text: body.sub(0, brace), id: id.nilIfEmpty, replyAck: replyAck))
        }
        return .message(.init(addressee: to, text: body, id: nil))
    }

    // MARK: - Building packets

    public static func messageInfo(to: String, text: String, id: String?) -> String {
        ":" + to.uppercased().padEnd(9).take(9) + ":" + text + (id.map { "{" + $0 } ?? "")
    }

    public static func ackInfo(to: String, id: String) -> String { ":" + to.uppercased().padEnd(9).take(9) + ":ack" + id }

    public static func positionInfo(
        lat: Double, lon: Double, table: Character, symbol: Character, comment: String, messaging: Bool = true,
        courseDeg: Int? = nil, speedKnots: Int? = nil, altitudeFt: Int? = nil
    ) -> String {
        func fmt(_ v: Double, _ degDigits: Int) -> String {
            let a = abs(v)
            var deg = Int(a)
            var min = Double(jround((a - Double(deg)) * 60 * 100)) / 100.0
            if min >= 60.0 { deg += 1; min = 0.0 }
            return String(deg).padStart(degDigits, "0") + String(format: "%05.2f", min)
        }
        let ns = lat >= 0 ? "N" : "S"
        let ew = lon >= 0 ? "E" : "W"
        var cs = ""
        if let courseDeg, let speedKnots { cs = zeroPad(courseCode(courseDeg), 3) + "/" + zeroPad(Swift.min(Swift.max(speedKnots, 0), 999), 3) }
        return (messaging ? "=" : "!") + fmt(lat, 2) + ns + String(table) + fmt(lon, 3) + ew + String(symbol) + cs + withAltitude(comment, altitudeFt)
    }

    /// An object report: ";NAME_____*DDHHMMz" then the position, symbol and comment ('*' live, '_' killed, which
    /// removes it from other stations' maps). Name up to 9 characters, padded with spaces.
    public static func objectInfo(name: String, live: Bool, time: Date, lat: Double, lon: Double, table: Character, symbol: Character, comment: String) -> String {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        let c = cal.dateComponents([.day, .hour, .minute], from: time)
        let ts = zeroPad(c.day!, 2) + zeroPad(c.hour!, 2) + zeroPad(c.minute!, 2) + "z"
        return ";" + name.take(9).padEnd(9) + (live ? "*" : "_") + ts
            + positionInfo(lat: lat, lon: lon, table: table, symbol: symbol, comment: comment.take(43)).sub(1)
    }

    /// APRS courses are 1–360; 0 means unknown.
    private static func courseCode(_ c: Int) -> Int { let v = ((c % 360) + 360) % 360; return v == 0 ? 360 : v }

    static func withAltitude(_ comment: String, _ altitudeFt: Int?) -> String {
        guard let altitudeFt else { return comment }
        return "/A=" + zeroPad(Swift.min(Swift.max(altitudeFt, -99999), 999999), 6) + comment
    }

    /// Compressed position (13 characters): base-91 lat/lon plus course and speed.
    public static func compressedInfo(
        lat: Double, lon: Double, table: Character, symbol: Character, comment: String,
        courseDeg: Int? = nil, speedKnots: Int? = nil, altitudeFt: Int? = nil
    ) -> String {
        func b91(_ v: Int) -> String {
            var n = v
            var d = [String](repeating: "", count: 4)
            for i in stride(from: 3, through: 0, by: -1) { d[i] = chr(n % 91 + 33); n /= 91 }
            return d.joined()
        }
        let maxV = 91 * 91 * 91 * 91 - 1
        let y = b91(Swift.min(Swift.max(jround(380926.0 * (90 - lat)), 0), maxV))
        let x = b91(Swift.min(Swift.max(jround(190463.0 * (180 + lon)), 0), maxV))
        var csT = "  ["
        if let courseDeg, let speedKnots {
            let c = (((courseDeg % 360) + 360) % 360) / 4
            let sp = Swift.min(Swift.max(jround(log(Double(speedKnots) + 1.0) / log(1.08)), 0), 89)
            // T: current fix, RMC source, software origin.
            csT = chr(c + 33) + chr(sp + 33) + "["
        }
        return "=" + String(table) + y + x + String(symbol) + csT + withAltitude(comment, altitudeFt)
    }

    /// APRS-IS login passcode for a callsign (the well-known public hash).
    public static func passcode(_ callsign: String) -> Int {
        let call = callsign.uppercased().before("-").scalars.map { Int($0.value) }
        var hash = 0x73e2
        var i = 0
        while i < call.count {
            hash ^= call[i] << 8
            if i + 1 < call.count { hash ^= call[i + 1] }
            i += 2
        }
        return hash & 0x7fff
    }

    private static let callRx = Rx(#"^[A-Z0-9]{3,6}(-([0-9]|1[0-5]))?$"#)

    /// Valid amateur-style callsign with optional SSID 0–15.
    public static func isValidCall(_ call: String) -> Bool { callRx.matches(call.uppercased()) }
}
