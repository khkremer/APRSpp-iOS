import Foundation
import Testing
@testable import APRSCore

struct MessageBookTests {
    let t0 = Date(timeIntervalSince1970: 1_800_000_000)
    func msg(_ text: String, id: String?, replyAck: String? = nil) -> AprsData.Message {
        AprsData.Message(addressee: "K5KHK-7", text: text, id: id, replyAck: replyAck)
    }

    @Test func incomingIsAckedAndDuplicatesDropped() {
        var b = MessageBook()
        let r = b.receive(from: "n0call", msg("hi", id: "12"), via: "APRS-IS", now: t0)
        #expect(r.ack == ":N0CALL   :ack12")
        #expect(r.stored?.text == "hi")
        #expect(b.unread("N0CALL") == 1)
        // The same ID again (a retry): acked again, not stored twice.
        let again = b.receive(from: "N0CALL", msg("hi", id: "12"), via: "APRS-IS", now: t0 + 60)
        #expect(again.ack == ":N0CALL   :ack12")
        #expect(again.stored == nil)
        // Without an ID: same text within 5 minutes is a duplicate, later it's new.
        #expect(b.receive(from: "N0CALL", msg("yo", id: nil), via: "", now: t0).ack == nil)
        #expect(b.receive(from: "N0CALL", msg("yo", id: nil), via: "", now: t0 + 60).stored == nil)
        #expect(b.receive(from: "N0CALL", msg("yo", id: nil), via: "", now: t0 + 400).stored != nil)
        #expect(b.thread("N0CALL").count == 3)
    }

    @Test func positionQuery() {
        var b = MessageBook()
        let r = b.receive(from: "N0CALL", msg("?APRSP", id: "3"), via: "", now: t0)
        #expect(r.positionQuery)
        #expect(r.stored == nil)
        #expect(r.ack != nil)
    }

    @Test func sendRetryAndAck() {
        var b = MessageBook()
        b.send(to: "n0call", text: "hello", now: t0)
        var tx = b.due(now: t0, canSend: true, via: "APRS-IS", jitter: { 0 })
        #expect(tx.map(\.info) == [":N0CALL   :hello{1"])
        // Not due again until the first wait (30 s) is over.
        #expect(b.due(now: t0 + 10, canSend: true, via: "APRS-IS", jitter: { 0 }).isEmpty)
        tx = b.due(now: t0 + 30, canSend: true, via: "APRS-IS", jitter: { 0 })
        #expect(tx.count == 1)
        #expect(b.messages[0].tries == 2)
        // The second wait is twice as long.
        #expect(b.messages[0].nextTry == t0 + 90)
        b.ack(from: "N0CALL", id: "1")
        #expect(b.messages[0].state == .delivered)
        #expect(b.due(now: t0 + 1000, canSend: true, via: "APRS-IS").isEmpty)
    }

    @Test func givesUpAfterMaxTries() {
        var b = MessageBook()
        b.maxTries = 2
        b.send(to: "N0CALL", text: "x", now: t0)
        var now = t0
        for _ in 0..<2 { _ = b.due(now: now, canSend: true, via: "", jitter: { 0 }); now += 400 }
        #expect(b.due(now: now, canSend: true, via: "").isEmpty)
        #expect(b.messages[0].state == .failed)
        b.retry(b.messages[0].id)
        #expect(b.due(now: now, canSend: true, via: "").count == 1)
    }

    @Test func oneInFlightPerServiceInOrder() {
        var b = MessageBook()
        let long = (1...30).map { "word\($0)" }.joined(separator: " ")
        let parts = b.send(to: "EMAIL-2", text: long, now: t0)
        #expect(parts.count > 1)
        b.send(to: "W1AW", text: "other", now: t0)
        let tx = b.due(now: t0, canSend: true, via: "", jitter: { 0 })
        // The first part to the service and the message to W1AW; the second part waits for the first's ack.
        #expect(tx.count == 2)
        #expect(tx[0].info.hasPrefix(":EMAIL-2  :word1 "))
        #expect(tx[0].info.hasSuffix("(1/\(parts.count)){1"))
        b.ack(from: "EMAIL-2", id: "1")
        let next = b.due(now: t0 + 1, canSend: true, via: "", jitter: { 0 })
        #expect(next.count == 1)
        #expect(next[0].info.contains("(2/\(parts.count))"))
    }

    @Test func partsToAPersonGoTogether() {
        var b = MessageBook()
        let long = (1...30).map { "word\($0)" }.joined(separator: " ")
        let parts = b.send(to: "N0CALL", text: long, now: t0)
        // Since APRS++ 1.0.8 a person's messages don't wait for each other's acks.
        #expect(b.due(now: t0, canSend: true, via: "", jitter: { 0 }).count == parts.count)
    }

    @Test func nothingUsedUpWhileOffline() {
        var b = MessageBook()
        b.send(to: "N0CALL", text: "x", now: t0)
        #expect(b.due(now: t0, canSend: false, via: "").isEmpty)
        #expect(b.messages[0].tries == 0)
        #expect(b.messages[0].state == .queued)
    }

    @Test func replyAckAndRej() {
        var b = MessageBook()
        b.send(to: "N0CALL", text: "a", now: t0)
        b.send(to: "W1AW", text: "b", now: t0)
        _ = b.due(now: t0, canSend: true, via: "")
        _ = b.receive(from: "N0CALL", msg("sure", id: "7", replyAck: "1"), via: "", now: t0 + 5)
        #expect(b.messages[0].state == .delivered)
        b.rej(from: "W1AW", id: "2")
        #expect(b.messages[1].state == .rejected)
    }

    @Test func peersAndReading() throws {
        var b = MessageBook()
        _ = b.receive(from: "A1AA", msg("1", id: nil), via: "", now: t0)
        _ = b.receive(from: "B2BB", msg("2", id: nil), via: "", now: t0 + 1)
        #expect(b.peers == ["B2BB", "A1AA"])
        b.markRead("B2BB")
        #expect(b.unread() == 1)
        let data = try JSONEncoder().encode(b)
        #expect(try JSONDecoder().decode(MessageBook.self, from: data) == b)
    }
}

struct BeaconBuildTests {
    @Test func formats() {
        let plain = Beacon.build(lat: 30.5705, lon: -88.1302, courseDeg: nil, speedKnots: nil, altitudeM: nil,
                                 symbol: "/>", comment: "hi", format: .plain)
        #expect(plain.dest == Beacon.TOCALL)
        #expect(plain.info == "=3034.23N/08807.81W>hi")
        let mice = Beacon.build(lat: 30.5705, lon: -88.1302, courseDeg: 90, speedKnots: 20, altitudeM: 10,
                                symbol: "/>", comment: "hi", format: .micE)
        let p = Aprs.parse(Ax25Frame(source: "K5KHK-7", dest: mice.dest, path: [], info: mice.info.latin1)).data.position
        #expect(p?.courseDeg == 90)
        #expect(p?.speedKnots == 20)
        #expect(p?.micEStatus == "En route")
        let sos = Beacon.build(lat: 30.5, lon: -88.1, courseDeg: nil, speedKnots: nil, altitudeM: nil,
                               symbol: "/[", comment: "help", format: .plain, emergency: true)
        let e = Aprs.parse(Ax25Frame(source: "K5KHK-7", dest: sos.dest, path: [], info: sos.info.latin1)).data.position
        #expect(e?.emergency == true)
        #expect(e?.comment == "EMERGENCY help")
    }
}
