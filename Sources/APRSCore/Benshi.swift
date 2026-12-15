/// The radio's own control protocol (BTECH UV-PRO, Vero VR-N76 and relatives), as reverse-engineered by
/// benlink and HTCommander. Over Bluetooth Classic each message is wrapped in a GAIA frame:
/// `FF 01 <flags> <body length> <group:2> <reply bit + command:2> <body>`. Over BLE (what iOS uses) the
/// messages travel bare, one per write or notification.
public enum Benshi {
    public static let GROUP_BASIC = 2
    public static let GET_DEV_INFO = 4
    public static let READ_STATUS = 5
    public static let REGISTER_NOTIFICATION = 6
    public static let EVENT_NOTIFICATION = 9
    public static let READ_SETTINGS = 10
    public static let WRITE_SETTINGS = 11
    public static let READ_RF_CH = 13
    public static let GET_HT_STATUS = 20
    public static let HT_SEND_DATA = 31
    public static let READ_BSS_SETTINGS = 33
    public static let GET_POSITION = 76
    /// Undocumented blocks (benlink names them but defines no layout); read-only use, for finding settings.
    public static let READ_ADVANCED_SETTINGS = 29
    public static let READ_ADVANCED_SETTINGS2 = 63

    public static let EVENT_HT_STATUS_CHANGED = 1
    public static let EVENT_DATA_RXD = 2
    public static let EVENT_HT_CH_CHANGED = 5
    public static let EVENT_HT_SETTINGS_CHANGED = 6

    /// GET_DEV_INFO and READ_BSS_SETTINGS take a fixed one-byte body (benlink: 3 and 2).
    public static let DEV_INFO_BODY: [UInt8] = [3]
    public static let BSS_BODY: [UInt8] = [2]
    /// READ_STATUS asking for battery level in percent (PowerStatusType 4, 16 bits).
    public static let BATTERY_PERCENT_BODY: [UInt8] = [0, 4]

    /// Largest packet piece per HT_SEND_DATA (benlink sends up to 50 bytes in one fragment).
    public static let FRAGMENT_SIZE = 50

    public struct Msg: Equatable, Sendable {
        public let group: Int
        public let command: Int
        public let isReply: Bool
        public let body: [UInt8]
    }

    public static func frame(_ command: Int, _ body: [UInt8] = [], group: Int = GROUP_BASIC) -> [UInt8] {
        [0xFF, 0x01, 0x00, UInt8(truncatingIfNeeded: body.count),
         UInt8(truncatingIfNeeded: group >> 8), UInt8(truncatingIfNeeded: group),
         UInt8(truncatingIfNeeded: (command >> 8) & 0x7F), UInt8(truncatingIfNeeded: command)] + body
    }

    /// Wraps a bare message (as BLE carries it) in a GAIA frame, as the serial port carries it.
    public static func wrap(_ msg: [UInt8]) -> [UInt8] {
        [0xFF, 0x01, 0x00, UInt8(truncatingIfNeeded: max(msg.count - 4, 0))] + msg
    }

    /// Splits an AX.25 frame into HT_SEND_DATA bodies: a header byte (0x80 last piece, 0x40 channel given, piece
    /// number), up to [FRAGMENT_SIZE] bytes, then the channel to send on. Newer firmware (the UV-PRO's 150) refuses
    /// pieces without a channel (status 6); HTCommander always sends one.
    public static func dataFragments(_ ax25: [UInt8], channel: Int?) -> [[UInt8]] {
        let chunks = stride(from: 0, to: ax25.count, by: FRAGMENT_SIZE).map { Array(ax25[$0..<min($0 + FRAGMENT_SIZE, ax25.count)]) }
        return chunks.enumerated().map { i, c in
            let head = (i == chunks.count - 1 ? 0x80 : 0) | (channel != nil ? 0x40 : 0) | (i & 0x3F)
            return [UInt8(head)] + c + (channel.map { [UInt8(truncatingIfNeeded: $0)] } ?? [])
        }
    }

    /// benlink's reply status names.
    public static func statusName(_ s: Int) -> String {
        let names = ["SUCCESS", "NOT_SUPPORTED", "NOT_AUTHENTICATED", "INSUFFICIENT_RESOURCES",
                     "AUTHENTICATING", "INVALID_PARAMETER", "INCORRECT_STATE", "IN_PROGRESS"]
        return names.indices.contains(s) ? names[s] : "status \(s)"
    }

    /// Reads one bare message (group, command, body), as BLE notifications carry them.
    public static func parseBare(_ m: [UInt8]) -> Msg? {
        guard m.count >= 4 else { return nil }
        let cmdWord = (Int(m[2]) << 8) | Int(m[3])
        return Msg(group: (Int(m[0]) << 8) | Int(m[1]), command: cmdWord & 0x7FFF, isReply: cmdWord & 0x8000 != 0, body: Array(m[4...]))
    }

    /// Pulls GAIA messages out of a byte stream; bytes that aren't GAIA are skipped.
    public final class Decoder {
        private var buf: [UInt8] = []

        public init() {}

        public func feed<C: Collection>(_ data: C) -> [Msg] where C.Element == UInt8 {
            buf += data
            var out: [Msg] = []
            while true {
                guard let start = buf.indices.dropLast().first(where: { buf[$0] == 0xFF && buf[$0 + 1] == 0x01 }) else {
                    buf = buf.last == 0xFF ? [0xFF] : []
                    break
                }
                if start > 0 { buf.removeFirst(start) }
                if buf.count < 4 { break }
                let checksum = Int(buf[2] & 1)
                let total = 4 + 4 + Int(buf[3]) + checksum
                if buf.count < total { break }
                let m = Array(buf[4..<(total - checksum)])
                buf.removeFirst(total)
                if let msg = Benshi.parseBare(m) { out.append(msg) }
            }
            return out
        }
    }

    /// Joins DATA_RXD fragments back into whole AX.25 frames.
    public final class Reassembler {
        private var parts: [UInt8] = []

        public init() {}

        /// [body] is the EVENT_NOTIFICATION body: event type, fragment header, data, optional channel.
        public func feed(_ body: [UInt8]) -> [UInt8]? {
            guard body.count >= 2, Int(body[0]) == EVENT_DATA_RXD else { return nil }
            let head = Int(body[1])
            let final = head & 0x80 != 0
            let withChannel = head & 0x40 != 0
            let fragId = head & 0x3F
            let end = withChannel ? body.count - 1 : body.count
            if fragId == 0 { parts.removeAll() }
            if end > 2 { parts += body[2..<end] }
            guard final else { return nil }
            defer { parts.removeAll() }
            return parts
        }
    }
}
