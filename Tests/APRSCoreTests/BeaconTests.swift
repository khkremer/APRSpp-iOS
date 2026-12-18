// Ported from APRS++ core/src/test (BeaconTest, DigipeaterTest, FriendsTest, MessagingTest, WeatherTest, BotsTest).
import Foundation
import Testing
@testable import APRSCore

struct BeaconTests {
    private func parsePos(_ dest: String, _ info: String) -> AprsData.Position? {
        Aprs.parse(Ax25Frame(source: "N0CALL-9", dest: dest, path: ["WIDE1-1"], info: info.latin1)).data.position
    }

    @Test func micERoundTripAllQuadrants() throws {
        for (lat, lon) in [(30.5705, -88.1302), (-33.8688, 151.2093), (51.5072, -0.1276), (5.3, 105.95), (64.13, -21.9)] {
            let (dest, info) = MicE.encode(lat: lat, lon: lon, table: "/", symbol: ">", comment: "hi", status: "En route", courseDeg: 123, speedKnots: 47, altitudeM: 30)
            let p = try #require(parsePos(dest, info))
            #expect(near(p.lat, lat, 0.0002), "lat \(lat)")
            #expect(near(p.lon, lon, 0.0002), "lon \(lon)")
            #expect(p.courseDeg == 123)
            #expect(p.speedKnots == 47)
            #expect(p.symbol == ">"); #expect(p.symbolTable == "/")
            #expect(p.micEStatus == "En route")
            #expect(p.comment == "hi /A=000098")
            // Mic-E longitude bytes legitimately use 28–127; nothing below that.
            #expect(info.unicodeScalars.allSatisfy { (28...127).contains($0.value) }, "\(lat),\(lon)")
        }
    }

    @Test func micEEmergency() {
        let (dest, info) = MicE.encode(lat: 30.5, lon: -88.1, table: "/", symbol: ">", comment: "", status: MicE.EMERGENCY)
        #expect(parsePos(dest, info)?.emergency == true)
        for s in MicE.STATUSES {
            let e = MicE.encode(lat: 1.0, lon: 1.0, table: "/", symbol: ">", comment: "", status: s)
            #expect(parsePos(e.dest, e.info)?.micEStatus == s)
        }
    }

    @Test func compressedRoundTrip() throws {
        let info = Aprs.compressedInfo(lat: 30.5705, lon: -88.1302, table: "/", symbol: ">", comment: "x", courseDeg: 90, speedKnots: 40)
        let p = try #require(parsePos("APZMHA", info))
        #expect(near(p.lat, 30.5705, 0.0001))
        #expect(near(p.lon, -88.1302, 0.0001))
        #expect(p.courseDeg == 88)   // stored in 4° steps
        #expect(near(Double(p.speedKnots ?? -100), 40, 3))
    }

    @Test func plainWithCourseAndAltitude() {
        let info = Aprs.positionInfo(lat: 30.5705, lon: -88.1302, table: "/", symbol: ">", comment: "x", courseDeg: 0, speedKnots: 5, altitudeFt: 120)
        #expect(info == "=3034.23N/08807.81W>360/005/A=000120x")
    }

    @Test func smartBeaconRates() {
        let sb = SmartBeacon.CAR
        #expect(sb.rate(0.0) == 1800)
        #expect(sb.rate(70.0) == 90)
        #expect(sb.rate(30.0) == 180)
        #expect(!sb.due(secondsSinceLast: 60, speedMph: 30, course: 90, lastCourse: 90))
        #expect(sb.due(secondsSinceLast: 200, speedMph: 30, course: 90, lastCourse: 90))
        // A 90° turn at 30 mph beats 28 + 240/30 = 36°, once 30 s have passed.
        #expect(sb.due(secondsSinceLast: 31, speedMph: 30, course: 180, lastCourse: 90))
        #expect(!sb.due(secondsSinceLast: 20, speedMph: 30, course: 180, lastCourse: 90))
        // Wrap-around: 350° to 10° is a 20° turn, not 340°.
        #expect(!sb.due(secondsSinceLast: 60, speedMph: 30, course: 10, lastCourse: 350))
        // Moving off after a beacon sent while stopped.
        #expect(sb.due(secondsSinceLast: 31, speedMph: 30, course: 90, lastCourse: nil))
        #expect(!sb.due(secondsSinceLast: 10, speedMph: 30, course: 90, lastCourse: nil))
        // Parked: turns don't count.
        #expect(!sb.due(secondsSinceLast: 60, speedMph: 2, course: 180, lastCourse: 0))
    }
}

struct DigipeaterTests {
    private func relay(_ line: String, _ mode: Digipeater.Mode = .wide) -> String? {
        Digipeater.relay(tnc2(line), myCall: "N0DIG-1", mode: mode)?.toTnc2()
    }

    @Test func fillInTakesWide1() {
        #expect(relay("K1ABC>APRS,WIDE1-1,WIDE2-1:>hi", .fillIn) == "K1ABC>APRS,N0DIG-1*,WIDE1*,WIDE2-1:>hi")
        #expect(relay("K1ABC>APRS,WIDE2-2:>hi", .fillIn) == nil)
        // WIDE1-1 already used by someone else: the next hop is WIDE2-1, not for a fill-in.
        #expect(relay("K1ABC>APRS,K4XYZ*,WIDE1*,WIDE2-1:>hi", .fillIn) == nil)
    }

    @Test func wideTakesWide2() {
        #expect(relay("K1ABC>APRS,K4XYZ*,WIDE1*,WIDE2-1:>hi") == "K1ABC>APRS,K4XYZ*,WIDE1*,N0DIG-1*,WIDE2*:>hi")
        #expect(relay("K1ABC>APRS,WIDE2-2:>hi") == "K1ABC>APRS,N0DIG-1*,WIDE2-1:>hi")
        #expect(relay("K1ABC>APRS,WIDE3-3:>hi") == nil)
        #expect(relay("K1ABC>APRS,WIDE1-3:>hi") == nil)
    }

    @Test func neverLoopsOrRelaysOwn() {
        #expect(relay("N0DIG-1>APRS,WIDE1-1:>me") == nil)
        #expect(relay("K1ABC>APRS,N0DIG-1*,WIDE2-1:>again") == nil)
        #expect(relay("K1ABC>APRS:>direct, no path") == nil)
        #expect(relay("K1ABC>APRS,WIDE2*:>used up") == nil)
        #expect(relay("K1ABC>APRS,WIDE1-1:>hi", .off) == nil)
        #expect(relay("K1ABC>APRS,RFONLY,WIDE1-1:>hi") == nil)
    }

    @Test func byNameAndFullPath() {
        #expect(relay("K1ABC>APRS,N0DIG-1,WIDE2-1:>hi", .fillIn) == "K1ABC>APRS,N0DIG-1*,WIDE2-1:>hi")
        // Eight entries already: no room for our call, the hop is still counted down.
        #expect(relay("K1ABC>APRS,A*,B*,C*,D*,E*,F*,G*,WIDE2-1:>x") == "K1ABC>APRS,A*,B*,C*,D*,E*,F*,G*,WIDE2*:>x")
    }

    @Test func survivesEncoding() throws {
        let out = try #require(Digipeater.relay(tnc2("K1ABC>APRS,WIDE1-1,WIDE2-1:>hi"), myCall: "N0DIG-1", mode: .wide))
        #expect(Ax25Frame.decode(try out.encode())?.toTnc2() == out.toTnc2())
    }
}

struct FriendsTests {
    @Test func matchesAllSsidsUnlessExact() {
        #expect(Friends.matches("N4XYZ", exact: false, heard: "n4xyz-9"))
        #expect(Friends.matches("N4XYZ", exact: false, heard: "N4XYZ"))
        #expect(!Friends.matches("N4XYZ", exact: false, heard: "N4XYZA-1"))
        #expect(!Friends.matches("N4XYZ", exact: true, heard: "N4XYZ-9"))
        // A friend added with an SSID means that one device.
        #expect(Friends.matches("N4XYZ-7", exact: false, heard: "N4XYZ-7"))
        #expect(!Friends.matches("N4XYZ-7", exact: false, heard: "N4XYZ-9"))
    }

    @Test func filter() {
        #expect(Friends.filterTerms("n4xyz", exact: false) == ["N4XYZ", "N4XYZ-*"])
        #expect(Friends.filterTerms("N4XYZ-7", exact: false) == ["N4XYZ-7"])
    }

    @Test func cameOnline() {
        let h: Int64 = 3_600_000
        #expect(Friends.cameOnline(previous: nil, now: 10 * h, gapMs: 2 * h))
        #expect(Friends.cameOnline(previous: 5 * h, now: 8 * h, gapMs: 2 * h))
        #expect(!Friends.cameOnline(previous: 9 * h, now: 10 * h, gapMs: 2 * h))
    }
}

struct MessagingTests {
    @Test func shortStaysWhole() { #expect(Messaging.split(" hello ") == ["hello"]) }

    @Test func splitsWithCountersAtWords() {
        let text = (1...40).map { "word\($0)" }.joined(separator: " ")
        let parts = Messaging.split(text)
        #expect(parts.allSatisfy { $0.count <= 67 })
        #expect(parts.first!.hasSuffix("(1/\(parts.count))"))
        // Nothing lost, nothing cut mid-word.
        #expect(parts.map { String($0[..<$0.range(of: " (", options: .backwards)!.lowerBound]) }.joined(separator: " ") == text)
    }

    @Test func longLimit() {
        let text = String(repeating: "x", count: 150)
        #expect(Messaging.split(text, max: Messaging.LONG).count == 1)
        #expect(Messaging.split(text).count == 3)
    }

    @Test func bulletins() {
        #expect(Messaging.bulletin("BLN0") == .init(id: "0", group: nil, announcement: false))
        #expect(Messaging.bulletin("BLNA") == .init(id: "A", group: nil, announcement: true))
        #expect(Messaging.bulletin("BLN3WX")?.group == "WX")
        #expect(Messaging.bulletin("KC3ABC") == nil)
        #expect(Messaging.bulletinAddressee("wx") == "BLN0WX")
    }

    @Test func groupPosts() {
        #expect(Messaging.groupPost("N:HOTG Happy Thursday") == .init(group: "HOTG", text: "Happy Thursday"))
        #expect(Messaging.groupPost("Hello") == nil)
        #expect(Messaging.postToGroup("hotg", "hi") == "CQ HOTG hi")
    }

    @Test func wrapMakesPlainLinesForEmail() {
        let line = "The net will meet tonight at 7 pm on the 147.300 repeater, and everyone is welcome to check in with traffic or just to say hello"
        let out = Messaging.wrap(line)
        #expect(out.count > 1)
        #expect(out.allSatisfy { $0.count <= Messaging.STANDARD && $0.range(of: #"\(\d+/\d+\)"#, options: .regularExpression) == nil })
        #expect(out.joined(separator: " ") == line)
        #expect(Messaging.wrap("  short ") == ["short"])
        #expect(Messaging.wrap("   ") == [])
    }
}

struct WeatherTests {
    @Test func positionComment() throws {
        // From a real packet heard earlier: KC5CPO-13.
        let w = try #require(Weather.parse("140/002g007t057r000P000h45b10213.WeeWX / Raddy L7"))
        #expect(w.windDir == 140); #expect(w.windMph == 2); #expect(w.gustMph == 7)
        #expect(w.tempF == 57); #expect(w.rain1h == 0); #expect(w.rainToday == 0)
        #expect(w.humidity == 45); #expect(near(w.pressureMbar!, 1021.3, 0.01))
    }

    @Test func missingFieldsAndNegativeTemp() throws {
        let w = try #require(Weather.parse(".../...g...t-05r...p...P...h..b....."))
        #expect(w.windDir == nil); #expect(w.gustMph == nil); #expect(w.tempF == -5); #expect(w.humidity == nil)
    }

    @Test func humidity00Is100() { #expect(Weather.parse("000/000t050h00")?.humidity == 100) }

    @Test func notWeather() { #expect(Weather.parse("APRS Digi Mobile, AL") == nil) }

    // APRS++ 1.0.12.
    @Test func sunlightAndSnow() throws {
        let w = try #require(Weather.parse("220/004g005t045r000p065P000h53b10176L512s002"))
        #expect(w.luminosity == 512); #expect(w.snow == 2); #expect(w.rain24h == 65)
        #expect(Weather.parse("220/004g005t075l012")?.luminosity == 1012)
    }

    @Test func commentIsNotSunlight() throws {
        let w = try #require(Weather.parse("140/002g007t057r000P000h45b10213.WeeWX / Raddy L700"))
        #expect(w.luminosity == nil); #expect(w.snow == nil)
    }

    @Test func telemetry() throws {
        let t = try #require(Telemetry.parse("T#061,2.93,0,1,0,0,11000000"))
        #expect(t.seq == "061"); #expect(near(t.values[0], 2.93, 1e-9)); #expect(t.bits == "11000000")
        #expect(Telemetry.parse("T#xyz,a,b") == nil)
        var meta = Telemetry.Meta()
        meta = try #require(Telemetry.applyMeta(meta, "PARM.UPS_Voltage,Percent,AC_Status"))
        meta = try #require(Telemetry.applyMeta(meta, "EQNS.0,0.1,0,0,1,0"))
        #expect(meta.names[1] == "Percent")
        #expect(near(meta.scale(0, 293.0), 29.3, 1e-9))
        #expect(near(meta.scale(4, 5.0), 5.0, 1e-9))   // no equation for channel 5: raw value
    }
}

/// A seeded generator, so test runs repeat (SplitMix64).
struct SeededRandom: RandomNumberGenerator {
    var state: UInt64
    init(_ seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E3779B97F4A7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }
    /// Standard normal (Box–Muller).
    mutating func gaussian() -> Double {
        let u1 = Double.random(in: Double.ulpOfOne..<1, using: &self), u2 = Double.random(in: 0..<1, using: &self)
        return (-2 * log(u1)).squareRoot() * cos(2 * .pi * u2)
    }
}

struct BotsTests {
    @Test func winlinkWaitingChallenge() {
        // 2026-12-09 on the air: a challenge left unanswered, then "L" was taken as a wrong answer.
        let inv = "Invalid login challenge response -- 2 attempts remaining"
        #expect(Bots.winlinkPendingChallenge([inv, "Login [472]:", "Log off successful"]) == [4, 7, 2])
        #expect(Bots.winlinkAttemptsLeft(inv) == 2)
        #expect(Bots.winlinkPendingChallenge(["Hello N4MAH-7. Login valid for ~2 hours", "Login [472]:"]) == nil)
        #expect(Bots.winlinkPendingChallenge(["Invalid login challenge response -- 0 attempts remaining", "Login [472]:"]) == nil)
        #expect(Bots.winlinkPendingChallenge(["Log off successful"]) == nil)
        #expect(Bots.winlinkPendingChallenge([]) == nil)
    }

    @Test func winlinkLogin() throws {
        #expect(Bots.winlinkChallenge("Login [425]:") == [4, 2, 5])
        #expect(Bots.winlinkChallenge("425") == [4, 2, 5])
        #expect(Bots.winlinkChallenge("You have 3 messages, newest 1234 bytes long") == nil)
        // The example from winlink.org: password AbC123, challenge 425 → must contain 1, b and 2.
        var rng = SeededRandom(7)
        let r = try #require(Bots.winlinkResponse("AbC123", [4, 2, 5], using: &rng))
        #expect(r.count == 6)
        #expect(r.contains("1") && r.contains("b") && r.contains("2"))
        #expect(Bots.winlinkResponse("abc", [4, 2, 5]) == nil)
    }

    @Test func qrx() {
        #expect(Bots.qrxStatus("QS|3|2").map { [$0.messages, $0.senders] } == [3, 2])
        #expect(Bots.qrxStatus("QS|0").map { [$0.messages, $0.senders] } == [0, 0])
        #expect(Bots.qrxStatus("QS|ERR|NOREG") == nil)
        #expect(Bots.qrxError("QS|ERR|NOREG") == "NOREG")
    }

    @Test func ota() throws {
        let hosts = try #require(Bots.otaCq("CQ! 1/2 5 K0TFU-1 CN87xo 12 K7ABC-6 DN40bs 45 WB4BOR-5 _ 60"))
        #expect(hosts.count == 3)
        #expect(hosts[1] == Bots.OtaHost(station: "K7ABC-6", grid: "DN40bs", minutesLeft: 45))
        #expect(hosts[2].grid == nil)
        #expect(Bots.otaCq("CQ! 1/1 0")?.count == 0)
        #expect(Bots.otaCaller("DE W1XYZ-5 DN40fb greetings from mike") == "W1XYZ-5")
        #expect(Bots.otaCaller("DE K7ABC-6 QSL thx for the contact 73") == nil)
        #expect(Bots.otaWantsBeacon("Send a position report within 5 mins to go on the air"))
    }

    @Test func spots() {
        #expect(Bots.apspot(activity: "pota", ref: "k-1234", mhz: "14.074", mode: "ft8", comment: "CQ", test: false) == "! POTA K-1234 14.074 FT8 CQ")
        #expect(Bots.apspot(activity: "pota", ref: "k-1234", mhz: "14.074", mode: "ft8", comment: "CQ", test: true) == "! POTA K-1234 14.074 FT8 test CQ")
        #expect(Bots.aprs2sota(ref: "w7w/kg-001", mhz: "14.285", mode: "ssb", comment: "Calling now", test: false, qrt: false) == "W7W/KG-001 14.285 SSB Calling now")
        #expect(Bots.aprs2sota(ref: "w7w/kg-001", mhz: "14.285", mode: "ssb", comment: "", test: false, qrt: true) == "W7W/KG-001 14.285 SSB QRT")
    }

    @Test func ansrvrCqRelay() {
        #expect(Messaging.groupPost("CQ SCOUTS from WB4APR in Annapolis") == .init(group: "SCOUTS", text: "from WB4APR in Annapolis"))
    }
}
