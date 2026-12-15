/// What a packet's path says about how it travelled.
public struct Route: Equatable, Sendable {
    /// Digipeaters that repeated it, in order (callsigns only, no generic WIDEn-N aliases).
    public let hops: [String]
    /// The iGate that put it on the internet, if it came from RF that way.
    public let igate: String?
    /// True when no digipeater repeated it.
    public let direct: Bool
}

public enum Path {
    private static let generic = Rx(#"^(WIDE\d?|TRACE\d?|RELAY|ECHO|GATE|TCPIP|TCPXX|NOGATE|RFONLY|[A-Z]{2}\d?)(-\d+)?$"#)

    public static func route(_ path: String) -> Route {
        let parts = path.splitAll(",").map { $0.ktTrim() }.filter { !$0.isEmpty }
        let q = parts.firstIndex { $0.hasPrefix("qA") }
        let rf = q.map { Array(parts[..<$0]) } ?? parts
        var igate: String? = nil
        if let q, q + 1 < parts.count, ["qAR", "qAO", "qAo", "qAr"].contains(parts[q]) { igate = parts[q + 1] }
        // Everything up to the last starred entry has been repeated.
        let lastStar = rf.lastIndex { $0.hasSuffix("*") }
        let repeated = lastStar.map { Array(rf[...$0]) } ?? []
        let hops = repeated.map { $0.trimEnd(["*"]) }.filter { !generic.matches($0) }
        return Route(hops: hops, igate: igate, direct: repeated.isEmpty)
    }
}
