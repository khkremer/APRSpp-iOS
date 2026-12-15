import Foundation

/// APRS services reachable by message (APRS++'s Services list), checked against the APRS Live service registry
/// and the services' own pages, Dec 2026.
public struct Service: Equatable, Sendable {
    public let call: String
    public let name: String
    public let about: String
    public let examples: [String]

    public static let all: [Service] = [
        Service(call: "REPEAT", name: "Repeater finder", about: "Repeaters nearest your last beacon (beacon first). n, then how many (up to 10), a band (2m if left out) and filters like +echolink, +ares, +dstar, +dmr (e.g. n 3 +echolink). Replies: call, frequency, offset, tone, distance and direction.", examples: ["n 3", "n 2 70cm", "help nearest"]),
        Service(call: "WXBOT", name: "Weather forecast", about: "US forecast for you, or a place (City,ST first, a ZIP, grid or callsign), and a day: today, tonight, tomorrow, Monday… Add full for more, current for now, metar for an airport.", examples: ["tomorrow", "Mobile,AL tonight", "current"]),
        Service(call: "WXNOW", name: "Weather now", about: "Current conditions from the weather station nearest your last beacon.", examples: ["nearest"]),
        Service(call: "MPAD", name: "Multi-purpose bot", about: "Weather by default (wx, or a city, ZIP, grid), and much more: whereami, riseset, satpass iss, repeater 70cm top3, metar. Help lists it all.", examples: ["wx", "whereami", "help"]),
        Service(call: "EMAIL-2", name: "Email", about: "One line of email: the address, then your text (67 characters in all). get collects replies.", examples: ["someone@example.com Hello from APRS", "get"]),
        Service(call: "SMS", name: "Text message", about: "Texts a phone: @ and the 10-digit number, then your text. The phone's owner must opt in at aprs.wiki first, or the gateway refuses.", examples: ["@5551234567 Hello from APRS"]),
        Service(call: "WHO-IS", name: "Callsign lookup", about: "Name and location for a callsign from QRZ; f before it for the full record.", examples: ["KC3ABC", "f KC3ABC"]),
        Service(call: "FIND", name: "Last heard", about: "When and where a callsign was last heard: time, iGate, speed, distance and grid square.", examples: ["KC3ABC"]),
        Service(call: "APRSPH", name: "Net logger", about: "Daily net and #APRSThursday logging. CQ checks in and messages everyone on the net.", examples: ["CQ Checking in", "LIST", "HELP"]),
        Service(call: "MAIL", name: "Store and forward", about: "Leave a message for a station that isn't on the air (@CALL text, kept 7 days); APRSM collects yours. Groups too: join name, #name text. Open it for the guided buttons and automatic delivery.", examples: ["APRSM", "@N0CALL Hello", "del"]),
        Service(call: "QRX", name: "Message mailbox", about: "Holds messages for you while you're off the air: REG once, then INBOX and READ. Open it for the guided buttons.", examples: ["INBOX", "READ", "HELP"]),
        Service(call: "APSPOT", name: "POTA/WWFF spots", about: "Recent spots, and spotting yourself (use Spot yourself).", examples: ["spots pota", "usage"]),
        Service(call: "APRS2SOTA", name: "SOTA spots", about: "Recent SOTA spots; spotting needs one-time approval by G0LGS.", examples: ["/spots", "/help"]),
        Service(call: "WLNK", name: "Winlink email", about: "Read and send your Winlink email: open it for Log in, Check mail, Read and New email.", examples: ["L"]),
        Service(call: "OTA", name: "APRS OTA", about: "Host or chase short activations with QSLs over APRS: open it for the guided controls.", examples: ["CQ", "PING"]),
    ]

    public static func named(_ call: String) -> Service? { all.first { $0.call == call.uppercased() } }
}

/// Check-in addresses and templates as published on aprsnets.com (checked 2026-11-30).
public struct Net: Equatable, Sendable {
    public let name: String
    public let about: String
    public let to: String
    public let template: String

    public static let all: [Net] = [
        Net(name: "#APRSThursday", about: "Every Thursday, all day UTC. Relayed to everyone in HOTG.", to: "ANSRVR", template: "CQ HOTG hello from [your town]"),
        Net(name: "#APRSThursday (log only)", about: "Logs your check-in without relaying it.", to: "APRSPH", template: "HOTG hello from [your town]"),
        Net(name: "APRSPH daily net", about: "Daily, resets at 0000 UTC.", to: "APRSPH", template: "CQ hello from [your town]"),
        Net(name: "M7COV net", about: "", to: "M7COV", template: "M7COV-CHECKIN hello from [your town]"),
        Net(name: "Hamfinity", about: "", to: "9M4GKS", template: "CQ HAMFINITY hello from [your town]"),
        Net(name: "APRS Malaysia", about: "", to: "APRSMY", template: "CHECK hello from [your town]"),
        Net(name: "MYANET", about: "", to: "MYANET", template: "CQ MASUK hello from [your town]"),
        Net(name: "Packet net", about: "", to: "PKTNET", template: "CHECK"),
    ]

    /// Where to open the check-in: ANSRVR group check-ins go to the group's room (which adds "CQ GROUP" itself).
    public func checkIn(where place: String) -> (peer: String, text: String) {
        let text = template.replacingOccurrences(of: "[your town]", with: place)
        if to == "ANSRVR", let m = Rx(#"^CQ (\S+) (.*)$"#).find(text) { return (Room.GROUP + m[1], m[2]) }
        return (to, text)
    }
}

public enum Maidenhead {
    /// The grid locator for a position, 6 characters (e.g. "EM73tw").
    public static func locator(lat: Double, lon: Double) -> String {
        let lo = min(max(lon + 180, 0), 359.9999), la = min(max(lat + 90, 0), 179.9999)
        let A = Int(lo / 20), B = Int(la / 10)
        let c = Int(lo.truncatingRemainder(dividingBy: 20) / 2), d = Int(la.truncatingRemainder(dividingBy: 10))
        let e = Int(lo.truncatingRemainder(dividingBy: 2) * 12), f = Int(la.truncatingRemainder(dividingBy: 1) * 24)
        func up(_ i: Int) -> String { String(UnicodeScalar(65 + i)!) }
        func low(_ i: Int) -> String { String(UnicodeScalar(97 + i)!) }
        return up(A) + up(B) + String(c) + String(d) + low(e) + low(f)
    }
}
