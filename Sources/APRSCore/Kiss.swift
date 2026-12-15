/// KISS framing: `C0 <port/cmd> <data with C0/DB escaped> C0`.
public enum Kiss {
    static let FEND: UInt8 = 0xC0
    static let FESC: UInt8 = 0xDB
    static let TFEND: UInt8 = 0xDC
    static let TFESC: UInt8 = 0xDD

    public static func encode(_ data: [UInt8], port: Int = 0) -> [UInt8] {
        var out: [UInt8] = [FEND, UInt8(truncatingIfNeeded: (port << 4) & 0xF0)]
        out.reserveCapacity(data.count + 8)
        for v in data {
            switch v {
            case FEND: out += [FESC, TFEND]
            case FESC: out += [FESC, TFESC]
            default: out.append(v)
            }
        }
        out.append(FEND)
        return out
    }

    /// Feeds bytes from a stream and returns whole frames (command byte included) as they complete.
    public final class Decoder {
        private var buf: [UInt8] = []
        private var inFrame = false
        private var esc = false

        public init() {}

        public func feed<C: Collection>(_ data: C) -> [[UInt8]] where C.Element == UInt8 {
            var frames: [[UInt8]] = []
            for v in data {
                if v == FEND {
                    if inFrame && !buf.isEmpty { frames.append(buf) }
                    buf.removeAll(keepingCapacity: true); inFrame = true; esc = false
                } else if !inFrame {
                } else if esc {
                    buf.append(v == TFEND ? FEND : v == TFESC ? FESC : v); esc = false
                } else if v == FESC {
                    esc = true
                } else {
                    buf.append(v)
                }
                if buf.count > 2048 { buf.removeAll(keepingCapacity: true); inFrame = false }
            }
            return frames
        }
    }
}
