import Foundation

/// Message formats for APRS services, from their own documentation (checked 2026-11-30 by the APRS++ author):
/// winlink.org/APRSLink, qrx.forkum.net, aprsota.org/handbook, apspot.radio/getting-started,
/// sotaspots.co.uk/Aprs2Sota_Info.php, aprs.org/cqsrvr.html.
public enum Bots {
    /// APRSLink. Winlink's page says WLNK-1, but on the air only plain WLNK answers (tested 2026-12-09).
    public static let WINLINK = "WLNK"
    public static let QRX = "QRX"
    /// NA7Q's store-and-forward messages and groups (aprs.wiki/mail).
    public static let MAIL = "MAIL"
    public static let OTA = "OTA"
    public static let APSPOT = "APSPOT"
    public static let APRS2SOTA = "APRS2SOTA"

    // MARK: - Winlink APRSLink

    private static let challengeRx = Rx(#"(?<![0-9])([1-9]{3})(?![0-9])"#)

    /// The login challenge: three digits, each a 1-based position in the password.
    public static func winlinkChallenge(_ text: String) -> [Int]? {
        guard let m = challengeRx.find(text) else { return nil }
        if text.range(of: "login", options: .caseInsensitive) == nil && text.ktTrim().len > 12 { return nil }
        return m[1].unicodeScalars.map { $0.code - 0x30 }
    }

    /// The six-character answer: the password characters at the challenge positions plus three others,
    /// shuffled (any order is accepted). Nil if the password is too short for the challenge.
    public static func winlinkResponse<G: RandomNumberGenerator>(_ password: String, _ positions: [Int], using rng: inout G) -> String? {
        let pw = Array(password)
        if positions.contains(where: { $0 < 1 || $0 > pw.count }) { return nil }
        let filler = Array("ABCDEFGHJKLMNPQRSTUVWXYZabcdefghjkmnpqrstuvwxyz23456789")
        var all = positions.map { pw[$0 - 1] } + (0..<3).map { _ in filler.randomElement(using: &rng)! }
        all.shuffle(using: &rng)
        return String(all)
    }

    public static func winlinkResponse(_ password: String, _ positions: [Int]) -> String? {
        var rng = SystemRandomNumberGenerator()
        return winlinkResponse(password, positions, using: &rng)
    }

    /// APRSLink turned down the answer to its challenge; it keeps waiting for a right one (until 0 attempts remain).
    public static func winlinkInvalid(_ text: String) -> Bool { text.range(of: "invalid login", options: .caseInsensitive) != nil }

    private static let attemptsRx = Rx(#"(\d+) attempts? remaining"#, [.caseInsensitive])

    public static func winlinkAttemptsLeft(_ text: String) -> Int? { attemptsRx.find(text).flatMap { Int($0[1]) } }

    public static func winlinkLoggedIn(_ text: String) -> Bool { text.range(of: "login valid", options: .caseInsensitive) != nil }

    /// The challenge APRSLink is still waiting on, from its recent messages to us (newest first), or nil if none:
    /// a challenge with only "invalid response" replies after it. Whatever we send next is taken as the answer, so
    /// a Log in must answer this rather than send a command. Anything else after it (a welcome, mail, log-off) or
    /// running out of attempts ends the wait.
    public static func winlinkPendingChallenge(_ newestFirst: [String]) -> [Int]? {
        for t in newestFirst {
            if winlinkInvalid(t) { if winlinkAttemptsLeft(t) == 0 { return nil } else { continue } }
            return winlinkChallenge(t)
        }
        return nil
    }

    public static func winlinkSend(to: String, subject: String) -> String { "SP \(to) \(subject)".ktTrim() }
    public static let WINLINK_END = "/EX"
    public static let WINLINK_LIST = "L"
    public static let WINLINK_BYE = "B"

    // MARK: - QRX mailbox (machine forms)

    /// "QS|3|2" → 3 messages from 2 senders; "QS|0" → empty; nil if not a QS reply or an error.
    public static func qrxStatus(_ text: String) -> (messages: Int, senders: Int)? {
        let p = text.ktTrim().splitAll("|")
        guard p.first == "QS", p.count > 1, p[1] != "ERR", let n = Int(p[1]) else { return nil }
        return (n, p.count > 2 ? Int(p[2]) ?? 0 : 0)
    }

    private static let qrxErrRx = Rx(#"^Q[A-Z]+\|ERR\|(\w+)"#)

    public static func qrxError(_ text: String) -> String? { qrxErrRx.find(text.ktTrim())?[1] }

    // MARK: - APRS OTA

    public struct OtaHost: Equatable, Sendable {
        public let station: String
        public let grid: String?
        public let minutesLeft: Int?
        public init(station: String, grid: String?, minutesLeft: Int?) { self.station = station; self.grid = grid; self.minutesLeft = minutesLeft }
    }

    private static func words(_ s: String) -> [String] { s.ktTrim().split(whereSeparator: { $0.isWhitespace }).map(String.init) }

    /// "CQ! 1/2 5 K0TFU-1 CN87xo 12 K7ABC-6 DN40bs 45" → hosts on the air; "_" means unknown.
    public static func otaCq(_ text: String) -> [OtaHost]? {
        let p = words(text)
        guard p.first == "CQ!", p.count >= 3 else { return nil }
        let rest = Array(p.dropFirst(3))
        return stride(from: 0, to: rest.count - 2, by: 3).map { i in
            OtaHost(station: rest[i], grid: rest[i + 1] == "_" ? nil : rest[i + 1], minutesLeft: Int(rest[i + 2]))
        }
    }

    /// "DE W1XYZ-5 DN40fb greetings" (a chaser calling our op) → the caller, or nil.
    public static func otaCaller(_ text: String) -> String? {
        let w = words(text.uppercased())
        guard w.count >= 2, w[0] == "DE", Aprs.isValidCall(w[1]) else { return nil }
        // "DE K7ABC-6 QSL …" is the confirmation the bot sends a chaser, not a caller.
        return w.count > 2 && w[2] == "QSL" ? nil : w[1]
    }

    /// The bot wants a position report: "Send a position report within 5 mins …".
    public static func otaWantsBeacon(_ text: String) -> Bool { text.range(of: "Send a position report", options: .caseInsensitive) != nil }

    // MARK: - Spotting

    /// APSPOT: "! POTA K-1234 14.074 FT8 comment". "test" in the comment makes it a dry run.
    public static func apspot(activity: String, ref: String, mhz: String, mode: String, comment: String, test: Bool) -> String {
        ["!", activity.uppercased(), ref.uppercased(), mhz, mode.uppercased(), (test ? "test " : "") + comment]
            .joined(separator: " ").ktTrim()
    }

    /// APRS2SOTA: "W7W/KG-001 14.285 SSB comment". QRT or TEST in the comment flags the spot.
    public static func aprs2sota(ref: String, mhz: String, mode: String, comment: String, test: Bool, qrt: Bool) -> String {
        let flags = [test ? "TEST" : nil, qrt ? "QRT" : nil, comment.ktTrim().isEmpty ? nil : comment].compactMap { $0 }.joined(separator: " ")
        return [ref.uppercased(), mhz, mode.uppercased(), flags].joined(separator: " ").ktTrim()
    }

    public static let POTA_MODES = ["SSB", "CW", "FM", "AM", "DATA", "FT8"]
    public static let SOTA_MODES = ["SSB", "CW", "FM", "AM", "DATA", "DV"]
}
