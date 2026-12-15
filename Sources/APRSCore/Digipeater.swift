/// Deciding whether to relay a packet heard on the radio, and how its path changes, the way APRS digipeaters do
/// (the "New-N paradigm"). Never relays our own packets or one we've already relayed.
public enum Digipeater {
    public enum Mode: Sendable {
        case off
        /// Fill-in: only WIDE1-1, the first hop a mobile or handheld asks for. Fine for a home or field station.
        case fillIn
        /// Also WIDE2-N, for a station covering a gap; paths asking for more than two hops are not relayed.
        case wide
    }

    private static let wide = Rx(#"^WIDE([1-7])-([1-7])$"#)
    private static let MAX_PATH = 8

    /// The frame to transmit to relay [f], or nil if it shouldn't be relayed.
    public static func relay(_ f: Ax25Frame, myCall: String, mode: Mode) -> Ax25Frame? {
        if mode == .off || myCall.ktTrim().isEmpty { return nil }
        let me = myCall.uppercased()
        if f.source.uppercased() == me { return nil }
        let used = f.path.lastIndex { $0.hasSuffix("*") } ?? -1
        // Already relayed by us (our call among the used hops).
        if f.path.prefix(used + 1).contains(where: { $0.trimEnd(["*"]).uppercased() == me }) { return nil }
        let i = used + 1
        if i >= f.path.count { return nil }
        let next = f.path[i].uppercased()
        var path = f.path
        var out = f

        // Addressed to us by name: just mark it used.
        if next == me {
            path[i] = me + "*"
            out.path = path
            return out
        }
        guard let m = wide.matchEntire(next) else { return nil }
        let n = Int(m[1])!, hops = Int(m[2])!
        if hops > n { return nil }                        // malformed (e.g. WIDE1-3)
        switch mode {
        case .fillIn: if n != 1 { return nil }
        case .wide: if n > 2 { return nil }               // WIDE3-3 and up: too far for a station like this
        case .off: return nil
        }
        let left = hops - 1
        path[i] = left > 0 ? "WIDE\(n)-\(left)" : "WIDE\(n)*"
        // Our call goes in front of the hop (a trace of who relayed it) if the path has room.
        if path.count < MAX_PATH { path.insert(me + "*", at: i) }
        out.path = path
        return out
    }

    public static func mode(_ s: String) -> Mode {
        switch s { case "fillin": return .fillIn; case "wide": return .wide; default: return .off }
    }
}
