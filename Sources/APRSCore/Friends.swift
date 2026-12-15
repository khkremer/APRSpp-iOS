/// Friends: callsigns followed by base call (all SSIDs) or one exact SSID.
public enum Friends {
    /// "n4xyz-7" → "N4XYZ".
    public static func base(_ call: String) -> String { call.ktTrim().uppercased().before("-") }

    /// Whether a station heard as [heard] is the friend [friend] (all its SSIDs unless [exact]).
    public static func matches(_ friend: String, exact: Bool, heard: String) -> Bool {
        let f = friend.ktTrim().uppercased(), h = heard.ktTrim().uppercased()
        return exact || f.contains("-") ? f == h : base(h) == f
    }

    /// The friend's name for an APRS-IS budlist filter (b/…): the call itself, plus "CALL-*" for every SSID.
    /// A bare "CALL*" would also follow other callsigns starting with it.
    public static func filterTerms(_ friend: String, exact: Bool) -> [String] {
        let f = friend.ktTrim().uppercased()
        return exact || f.contains("-") ? [f] : [f, f + "-*"]
    }

    /// Back on the air: never heard before, or silent for at least [gapMs].
    public static func cameOnline(previous: Int64?, now: Int64, gapMs: Int64) -> Bool {
        guard let previous else { return true }
        return now - previous >= gapMs
    }
}
