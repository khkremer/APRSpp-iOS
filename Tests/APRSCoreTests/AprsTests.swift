// Ported from APRS++ core/src/test (AprsTest, ObjectTest, PathTest, Utf8Test).
import Foundation
import Testing
@testable import APRSCore

func tnc2(_ line: String) -> Ax25Frame { Ax25Frame.fromTnc2(line)! }
func parse(_ line: String) -> AprsData { Aprs.parse(tnc2(line)).data }

extension AprsData {
    var position: Position? { if case .position(let p) = self { return p }; return nil }
    var message: Message? { if case .message(let m) = self { return m }; return nil }
}

func near(_ a: Double, _ b: Double, _ tol: Double) -> Bool { abs(a - b) <= tol }

struct AprsTests {
    @Test func ax25RoundTrip() throws {
        let f = tnc2("N0CALL-9>APZ001,WIDE1-1,WIDE2-1:!4903.50N/07201.75W>hello")
        let back = try #require(Ax25Frame.decode(try f.encode()))
        #expect(f.toTnc2() == back.toTnc2())
    }

    @Test func repeatedDigiKeepsStar() throws {
        let f = tnc2("N0CALL>APRS,K0DIG*,WIDE2-1:>hi")
        #expect(Ax25Frame.decode(try f.encode())?.toTnc2() == "N0CALL>APRS,K0DIG*,WIDE2-1:>hi")
    }

    @Test func kissEscapesAndSplitsFrames() {
        let data: [UInt8] = [1, 0xC0, 2, 0xDB, 3]
        let wire = Kiss.encode(data) + Kiss.encode([9])
        let dec = Kiss.Decoder()
        let frames = dec.feed(wire[0..<4]) + dec.feed(wire[4...])
        #expect(frames.count == 2)
        #expect(frames[0] == [0] + data)
        #expect(frames[1] == [0, 9])
    }

    @Test func uncompressedPosition() throws {
        let p = try #require(parse("N0CALL>APRS:!4903.50N/07201.75W>088/036 mobile").position)
        #expect(near(p.lat, 49.0583, 1e-3))
        #expect(near(p.lon, -72.0292, 1e-3))
        #expect(p.symbol == ">")
        #expect(p.courseDeg == 88)
        #expect(p.speedKnots == 36)
        #expect(p.comment == "mobile")
    }

    @Test func timestampedPosition() {
        #expect(parse("N0CALL>APRS:@092345z4903.50N/07201.75W_weather").position?.symbol == "_")
    }

    @Test func compressedPosition() throws {
        // Example from the APRS 1.0 spec: 49°30' N, 72°45' W.
        let p = try #require(parse("N0CALL>APRS:=/5L!!<*e7>7P[").position)
        #expect(near(p.lat, 49.5, 1e-3))
        #expect(near(p.lon, -72.75, 1e-3))
        #expect(p.symbol == ">")
    }

    @Test func micE() throws {
        let p = try #require(parse("N0CALL>S32U6T:`d#f\u{1c}\u{1c}\u{1c}>/test").position)
        #expect(near(p.lat, 33.4273, 1e-3))
        #expect(near(p.lon, -72.129, 1e-3))
        #expect(p.symbol == ">")
        #expect(p.symbolTable == "/")
    }

    @Test func messageAckRej() throws {
        let m = try #require(parse("N0CALL>APRS::KC3ABC-7 :Hello there{42").message)
        #expect(m.addressee == "KC3ABC-7")
        #expect(m.text == "Hello there")
        #expect(m.id == "42")
        #expect(parse("KC3ABC-7>APRS::N0CALL   :ack42") == .ack(addressee: "N0CALL", id: "42"))
        if case .rej = parse("KC3ABC-7>APRS::N0CALL   :rej42") {} else { Issue.record("not a rej") }
        let r = try #require(parse("N0CALL>APRS::KC3ABC   :hi{AB}CD").message)
        #expect(r.id == "AB")
        #expect(r.replyAck == "CD")
        #expect(parse("N0CALL>APRS::KC3ABC   :no id").message?.id == nil)
    }

    @Test func thirdPartyUnwrapped() {
        let pkt = Aprs.parse(tnc2("IGATE>APRS:}N0CALL>APRS,TCPIP,IGATE*:>status"))
        #expect(pkt.source == "N0CALL")
        #expect(pkt.data == .status("status"))
    }

    @Test func objectParsed() {
        #expect(parse("N0CALL>APRS:;LEADER   *092345z4903.50N/07201.75W>comment").position?.objectName == "LEADER")
    }

    @Test func buildersMatchParsers() {
        #expect(Aprs.messageInfo(to: "kc3abc-7", text: "hi", id: "7") == ":KC3ABC-7 :hi{7")
        #expect(Aprs.positionInfo(lat: 49.0583, lon: -72.0292, table: "/", symbol: ">", comment: "x") == "=4903.50N/07201.75W>x")
    }

    @Test func passcode() {
        #expect(Aprs.passcode("N0CALL") == 13023)
        #expect(Aprs.passcode("n0call-9") == 13023)
    }

    @Test func tidyComments() {
        #expect(Aprs.tidyComment("/A=000433 aprsdroid", symbol: "[") == "aprsdroid · 433 ft")
        #expect(Aprs.tidyComment("140/002g007t057r000P000h45b10213", symbol: "_") == "Weather: 57°F, wind 2 mph, humidity 45%")
    }

    @Test func micECommentCleaned() {
        // "6,} is 1*91*91 + 21*91 + 11 - 10000 = 203 m; telemetry, DAO and the TinyTrak suffix are dropped.
        #expect(Aprs.micEComment("\"6,}|\"T%\\'X|!w^>!|3") == "/A=000666")
        #expect(Aprs.micEComment("`Driving home_%") == "Driving home")
        #expect(Aprs.micEComment("]hello=") == "hello")
        #expect(Aprs.tidyComment(Aprs.micEComment("\"6,}"), symbol: ">") == "666 ft")
    }
}

struct ObjectTests {
    @Test func objectReportsRoundTrip() throws {
        let t = Date(timeIntervalSince1970: 1_764_590_400)   // 2025-12-01 12:00 UTC
        let live = Aprs.objectInfo(name: "SHELTER3", live: true, time: t, lat: 30.6954, lon: -88.0399, table: "/", symbol: "h", comment: "Cots needed, gen power")
        #expect(live.take(37) == ";SHELTER3 *011200z3041.72N/08802.39Wh")
        #expect(live.hasSuffix("Cots needed, gen power"))
        let p = try #require(parse("N4MAH>APZMHA:\(live)").position)
        #expect(p.objectName == "SHELTER3"); #expect(p.killed == false)
        #expect(near(p.lat, 30.6954, 0.0002)); #expect(near(p.lon, -88.0399, 0.0002))
        #expect(p.comment == "Cots needed, gen power")

        let kill = Aprs.objectInfo(name: "SHELTER3", live: false, time: t, lat: 30.6954, lon: -88.0399, table: "/", symbol: "h", comment: "")
        #expect(kill.at(10) == "_")
        #expect(parse("N4MAH>APZMHA:\(kill)").position?.killed == true)
        // Long names are cut to 9 characters, short ones padded.
        #expect(Aprs.objectInfo(name: "ABCDEFGHIJK", live: true, time: t, lat: 0, lon: 0, table: "/", symbol: ".", comment: "").take(11) == ";ABCDEFGHI*")
        #expect(Aprs.objectInfo(name: "X", live: true, time: t, lat: 0, lon: 0, table: "/", symbol: ".", comment: "").take(11) == ";X        *")
    }
}

struct PathTests {
    @Test func directOnRf() {
        let r = Path.route("WIDE1-1,WIDE2-1")
        #expect(r.direct)
        #expect(r.hops.isEmpty)
    }

    @Test func digipeatedOnRf() {
        let r = Path.route("N5DIG-1*,WIDE1*,K5ABC*,WIDE2*")
        #expect(!r.direct)
        #expect(r.hops == ["N5DIG-1", "K5ABC"])
    }

    @Test func lastStarMeansEarlierRepeated() {
        #expect(Path.route("N5DIG-1,K5ABC*,WIDE2-1").hops == ["N5DIG-1", "K5ABC"])
    }

    @Test func internetWithIgate() {
        let r = Path.route("WIDE1-1,WIDE2-1,qAR,N8JUC")
        #expect(r.igate == "N8JUC")
        #expect(r.direct)
        let r2 = Path.route("TCPIP*,qAC,T2TEST")
        #expect(r2.igate == nil)
        #expect(r2.hops.isEmpty)
    }
}

struct Utf8Tests {
    private func frame(_ info: [UInt8]) -> Ax25Frame { Ax25Frame(source: "KM4ACK-7", dest: "APY05D", path: ["WIDE1-1"], info: info) }

    @Test func emojiInAMessageShowsAsEmoji() {
        // What KM4ACK's reply was: a thumbs-up, sent as UTF-8.
        let m = Aprs.parse(frame(Array(":N4MAH-7  :👍{42".utf8))).data.message
        #expect(m?.text == "👍")
        #expect(m?.id == "42")
    }

    @Test func plainTextIsUnchanged() {
        #expect(Aprs.parse(frame(":SRARC    :test{41".latin1)).data.message?.text == "test")
    }

    @Test func oldSingleByteAccentsStayAsTheyWere() {
        // 0xE9 alone isn't valid UTF-8: it stays the Latin-1 é it always was.
        #expect(Aprs.parse(frame(Array(":N4MAH-7  :caf".utf8) + [0xE9])).data.message?.text == "café")
    }

    @Test func statusAndCommentToo() {
        #expect(Aprs.parse(frame(Array(">On the air 📻".utf8))).data == .status("On the air 📻"))
        #expect(Aprs.parse(frame(Array("!3044.58N/08905.98W#Café ☕".utf8))).data.position?.comment == "Café ☕")
    }

    @Test func packetsGoBackOutByteForByte() {
        let raw = Array(":N4MAH-7  :👍{42".utf8)
        #expect(Ax25Frame.fromTnc2(frame(raw).toTnc2())?.info == raw)
    }
}
