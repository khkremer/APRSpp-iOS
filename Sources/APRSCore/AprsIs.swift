import Foundation

/// The APRS-IS text protocol (port 14580, filtered feed), from APRS++'s AprsIsLink and Engine.isFilter.
/// The socket itself lives in the app; this is the part that can be tested.
public enum AprsIs {
    public static let port: UInt16 = 14580
    public static let defaultServer = "rotate.aprs2.net"

    /// The login line. Servers refuse N0CALL; without a valid callsign a made-up name with pass -1 gets a
    /// receive-only feed.
    public static func login(callsign: String, software: String, version: String, filter: String,
                             rxNumber: Int = Int.random(in: 1000...9999)) -> String {
        let valid = Aprs.isValidCall(callsign)
        let user = valid ? callsign.uppercased() : "RX\(rxNumber)"
        let pass = valid ? Aprs.passcode(callsign) : -1
        return "user \(user) pass \(pass) vers \(software) \(version) filter \(filter)"
    }

    /// What the server should send: stations within [rangeKm] of us (or of our last beacon, if the phone's
    /// position is unknown), messages addressed to us from anywhere (g/), and friends anywhere (b/).
    public static func filter(callsign: String, lat: Double?, lon: Double?, rangeKm: Int,
                              friends: [(call: String, exact: Bool)] = []) -> String {
        let area: String
        if let lat, let lon { area = "r/" + String(format: "%.2f/%.2f/%d", lat, lon, rangeKm) } else { area = "m/\(rangeKm)" }
        let terms = friends.flatMap { Friends.filterTerms($0.call, exact: $0.exact) }
        let follow = terms.isEmpty ? "" : " b/" + terms.prefix(40).joined(separator: "/")
        return (Aprs.isValidCall(callsign) ? "\(area) g/\(callsign.uppercased())" : area) + follow
    }

    public enum Line: Equatable, Sendable {
        /// The server's answer to our login; [verified] when the passcode was accepted.
        case logresp(verified: Bool, text: String)
        /// Any other server comment (keepalives, banner).
        case comment(String)
        case frame(Ax25Frame)
        /// Not a packet.
        case junk(String)
    }

    /// One line from the server (without its CR LF), read as Latin-1.
    public static func classify(_ line: String) -> Line {
        if line.hasPrefix("#") {
            if line.contains("logresp") {
                return .logresp(verified: line.contains(" verified"), text: (line.hasPrefix("# ") ? line.sub(2) : line).ktTrim())
            }
            return .comment(line)
        }
        return Ax25Frame.fromTnc2(line).map { .frame($0) } ?? .junk(line)
    }

    /// A packet we originate as an APRS-IS line: the path must be TCPIP*.
    public static func line(for frame: Ax25Frame) -> String {
        var f = frame
        f.path = ["TCPIP*"]
        return f.toTnc2()
    }
}

/// A few common APRS symbols as emoji; anything else shows a dot (APRS++'s Symbols table).
/// Common APRS symbols as emoji, from the primary ("/") or alternate table; anything else shows a dot or a diamond.
/// (APRS++ keeps this in the app's Setup.kt; 1.0.10 added the alternate table.)
public enum Symbols {
    private static let primary: [Character: String] = [
        "[": "🚶", ">": "🚗", "-": "🏠", "k": "🛻", "b": "🚲", "<": "🏍️", "j": "🚙", "v": "🚐",
        "u": "🚚", "_": "🌦️", "#": "📡", "&": "📶", "r": "📡", "Y": "⛵", "s": "🚤", "^": "✈️",
        "X": "🚁", "O": "🎈", "a": "🚑", "f": "🚒", "P": "🚓", "U": "🚌", "=": "🚆", "R": "🏕️",
        ";": "⛺", "y": "🏡", "h": "🏥", "l": "💻", "$": "☎️", "I": "🖥️", "'": "✈️", "g": "🪂", "n": "📍",
        ".": "❌", ":": "🔥", "o": "🏛️", "+": "➕", "!": "🚔",
    ]
    /// The alternate table ("\\", or an overlay letter or digit in its place), which means different things for the
    /// same characters.
    private static let alternate: [Character: String] = [
        ">": "🚗", "k": "🚙", "u": "🚚", "v": "🚐", "s": "🚢", "^": "✈️", "-": "🏠", "z": "🏚️",
        "0": "🔵", "8": "📶", "n": "🔺", "c": "🔺", "i": "◾", "j": "🚧", "r": "🚻", "w": "🌊",
        "t": "🌪️", "T": "⛈️", "U": "☀️", "H": "🌫️", "e": "🌨️", "y": "🌪️", "L": "🗼", "N": "🛟",
        "O": "🚀", "P": "🅿️", "R": "🍴", "C": "⚓", "X": "💊", "W": "🏢", "'": "💥", "a": "🔶",
    ]

    public static func emoji(table: Character, symbol: Character) -> String {
        switch symbol {
        case "#": return "📡"
        case "&": return "📶"
        case "_": return "🌦️"
        default:
            if table == "/" { return primary[symbol] ?? "•" }
            if symbol == "!" { return "🆘" }
            // "La": the red ARES diamond with an L is what LoRa APRS iGates use.
            if symbol == "a" && table == "L" { return "📶" }
            return alternate[symbol] ?? "◆"
        }
    }
}
