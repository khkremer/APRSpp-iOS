import Foundation

/// One AX.25 UI frame, as APRS uses it: source, destination, digipeater path and the info field.
public struct Ax25Frame: Hashable, Sendable {
    public var source: String
    public var dest: String
    /// Digipeaters, e.g. "WIDE1-1" or "N0DIG*" once that digipeater has repeated the packet.
    public var path: [String]
    public var info: [UInt8]

    public init(source: String, dest: String, path: [String], info: [UInt8]) {
        self.source = source; self.dest = dest; self.path = path; self.info = info
    }

    public var infoText: String { String(latin1: info) }

    /// The usual text form: `SRC>DEST,PATH:info`, which is also the APRS-IS line format.
    public func toTnc2() -> String {
        var s = source + ">" + dest
        for p in path { s += "," + p }
        return s + ":" + infoText
    }

    public static func == (a: Ax25Frame, b: Ax25Frame) -> Bool { a.toTnc2() == b.toTnc2() }
    public func hash(into h: inout Hasher) { h.combine(toTnc2()) }

    public static func decode(_ b: [UInt8]) -> Ax25Frame? {
        var addrs: [String] = []
        var i = 0
        while true {
            if i + 7 > b.count { return nil }
            let (call, hbit, last) = decodeAddr(b, i)
            addrs.append(hbit && addrs.count >= 2 ? call + "*" : call)
            i += 7
            if last { break }
            if addrs.count > 10 { return nil }
        }
        if addrs.count < 2 || i + 2 > b.count { return nil }
        // Only UI frames (control 0x03, PID 0xF0) carry APRS.
        if (b[i] & 0xEF) != 0x03 { return nil }
        return Ax25Frame(source: addrs[1], dest: addrs[0], path: Array(addrs.dropFirst(2)), info: Array(b[(i + 2)...]))
    }

    private static func decodeAddr(_ b: [UInt8], _ at: Int) -> (String, Bool, Bool) {
        let call = String(latin1: (0..<6).map { b[at + $0] >> 1 }).ktTrim()
        let s = b[at + 6]
        let ssid = Int((s >> 1) & 0x0F)
        return (ssid != 0 ? "\(call)-\(ssid)" : call, s & 0x80 != 0, s & 0x01 != 0)
    }

    /// Parses `SRC>DEST,PATH:info`; returns nil if it isn't one.
    public static func fromTnc2(_ line: String) -> Ax25Frame? {
        let u = line.scalars
        let colon = u.firstIndex(of: ":") ?? -1
        let gt = u.firstIndex(of: ">") ?? -1
        if gt <= 0 || colon < gt { return nil }
        let head = line.sub(gt + 1, colon).splitAll(",")
        return Ax25Frame(source: line.sub(0, gt), dest: head[0], path: Array(head.dropFirst()), info: line.sub(colon + 1).latin1)
    }

    public struct BadCallsign: Error, CustomStringConvertible {
        public let call: String
        public var description: String { "Bad callsign: \(call)" }
    }

    public func encode() throws -> [UInt8] {
        var out: [UInt8] = []
        let all = [dest, source] + path
        for (idx, a) in all.enumerated() { out += try Self.encodeAddr(a, idx, idx == all.count - 1) }
        out.append(0x03)
        out.append(0xF0)
        out += info
        return out
    }

    private static func encodeAddr(_ a: String, _ idx: Int, _ last: Bool) throws -> [UInt8] {
        let repeated = a.hasSuffix("*")
        let clean = a.trimEnd(["*"]).uppercased()
        let call = clean.before("-")
        let ssid = Int(clean.after("-", missing: "0")) ?? 0
        guard (1...6).contains(call.len), (0...15).contains(ssid) else { throw BadCallsign(call: a) }
        let cs = call.scalars
        var r = [UInt8](repeating: 0, count: 7)
        for k in 0..<6 { r[k] = UInt8(truncatingIfNeeded: (k < cs.count ? cs[k].value : 0x20) << 1) }
        var s = 0x60 | (ssid << 1)
        // Destination gets the command bit; a repeated digipeater gets the has-been-repeated bit.
        if idx == 0 || (idx >= 2 && repeated) { s |= 0x80 }
        if last { s |= 0x01 }
        r[6] = UInt8(truncatingIfNeeded: s)
        return r
    }
}
