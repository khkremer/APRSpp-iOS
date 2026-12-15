/// Message helpers: splitting into parts, bulletins and ANSRVR groups.
public enum Messaging {
    public static let STANDARD = 67
    public static let LONG = 200
    public static let ANSRVR = "ANSRVR"

    /// Splits [text] into messages of at most [max] characters. When it takes more than one, each part ends with
    /// a counter like " (1/3)", which other apps use to put the parts back together.
    public static func split(_ text: String, max: Int = STANDARD) -> [String] {
        let t = text.ktTrim()
        if t.len <= max { return [t] }
        // Leave room for the counter; recount if the number of parts grows a digit.
        var parts = 2
        while true {
            let room = max - " (\(parts)/\(parts))".len
            let chunks = chunkAtWords(t, room)
            if chunks.count <= parts { return chunks.enumerated().map { "\($0.element) (\($0.offset + 1)/\(chunks.count))" } }
            parts = chunks.count
        }
    }

    /// Breaks [text] into lines of at most [max] characters at spaces, with no "(1/3)" counters (e.g. lines of an email).
    public static func wrap(_ text: String, max: Int = STANDARD) -> [String] {
        let t = text.ktTrim()
        return t.isEmpty ? [] : chunkAtWords(t, max)
    }

    /// Splits at spaces where possible so words aren't cut in half.
    private static func chunkAtWords(_ t: String, _ room: Int) -> [String] {
        var out: [String] = []
        var rest = t
        while rest.len > room {
            let u = rest.scalars
            // Kotlin's lastIndexOf(' ', room): searching back from index [room].
            var cut = (0...Swift.min(room, u.count - 1)).reversed().first { u[$0] == " " } ?? -1
            if cut < room / 2 { cut = room }
            out.append(rest.sub(0, cut).ktTrim())
            rest = rest.sub(cut).ktTrim()
        }
        if !rest.isEmpty { out.append(rest) }
        return out
    }

    /// A bulletin addressee: BLN0–9 (bulletins), BLNA–Z (announcements), BLNn<GROUP> (group bulletins).
    public struct Bulletin: Equatable, Sendable {
        public let id: Character
        public let group: String?
        public let announcement: Bool
    }

    private static let bulletinRx = Rx(#"^BLN([0-9A-Z])([A-Z0-9-]{1,5})?$"#)

    public static func bulletin(_ addressee: String) -> Bulletin? {
        guard let m = bulletinRx.find(addressee.uppercased().ktTrim()) else { return nil }
        let id = m[1].first!
        let group = m[2].nilIfEmpty
        return Bulletin(id: id, group: group, announcement: id.isLetter && group == nil)
    }

    public static func bulletinAddressee(_ group: String?, id: Character = "0") -> String { "BLN\(id)" + (group?.uppercased().take(5) ?? "") }

    /// A group relay. aprs.org: "The CQ GROUPNAME is passed through to the end users", so relayed posts start
    /// "CQ GROUP …"; some relays (seen by aprsnets.com) use "N:GROUP …" instead.
    public struct GroupPost: Equatable, Sendable {
        public let group: String
        public let text: String
        public init(group: String, text: String) { self.group = group; self.text = text }
    }

    private static let groupRx = Rx(#"^(?:N:|CQ\s+)([A-Za-z0-9-]{1,9})\s+(.*)$"#, [.dotMatchesLineSeparators])

    public static func groupPost(_ text: String) -> GroupPost? {
        guard let m = groupRx.find(text.ktTrim()) else { return nil }
        return GroupPost(group: m[1].uppercased(), text: m[2].ktTrim())
    }

    public static func joinGroup(_ g: String) -> String { "J \(g.uppercased())" }
    public static func keepGroup(_ g: String) -> String { "K \(g.uppercased())" }
    public static func leaveGroup(_ g: String) -> String { "U \(g.uppercased())" }
    public static func postToGroup(_ g: String, _ text: String) -> String { "CQ \(g.uppercased()) \(text)" }
    public static let ROLL_CALL = "L"
}
