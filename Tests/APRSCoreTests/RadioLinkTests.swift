import Foundation
import Testing
@testable import APRSCore

/// A pretend radio in its own protocol: answers requests the way the UV-PRO does, and can send packets as
/// DATA_RXD events.
@MainActor
final class FakeRadio {
    var link: RadioLink!
    var written: [[UInt8]] = []
    /// Bodies of HT_SEND_DATA pieces it was given.
    var sentPieces: [[UInt8]] = []
    var answer = true
    var sendStatus: UInt8 = 0

    init(mode: RadioLink.Mode) {
        link = RadioLink(mode: mode) { [weak self] bytes in
            guard let self else { return }   // the link's last pieces can come after the test has ended
            self.written.append(bytes)
            guard mode == .benshi, self.answer, let m = Benshi.parseBare(bytes) else { return }
            let reply: [UInt8]
            switch m.command {
            case Benshi.GET_DEV_INFO: reply = [0, 1, 0x12, 0x34, 2, 0, 137, 0, 0, 0, 32]
            case Benshi.HT_SEND_DATA: self.sentPieces.append(m.body); reply = [self.sendStatus]
            default: reply = [5]   // INVALID_PARAMETER
            }
            // Replies arrive a moment later, as from the air.
            let msg = Array(Benshi.frame(m.command | 0x8000, reply).dropFirst(4))
            Task { @MainActor in self.link.receive(Self.setReplyBit(msg)) }
        }
    }

    /// Benshi.frame masks the reply bit off the command; set it again in the bare message.
    static func setReplyBit(_ m: [UInt8]) -> [UInt8] { var b = m; b[2] |= 0x80; return b }

    /// The radio passing on a received packet, in pieces of [size] bytes.
    func deliver(_ ax25: [UInt8], channel: Int? = 3) {
        for body in Benshi.dataFragments(ax25, channel: channel) {
            link.receive(Array(Benshi.frame(Benshi.EVENT_NOTIFICATION, [UInt8(Benshi.EVENT_DATA_RXD)] + body).dropFirst(4)))
        }
    }
}

@MainActor
struct RadioLinkTests {
    let frame = tnc2("N0CALL-9>APZ001,WIDE1-1,WIDE2-1:" + String(repeating: "x", count: 90))

    @Test func kissReceiveAndSend() throws {
        var got: [Ax25Frame] = []
        var out: [[UInt8]] = []
        let l = RadioLink(mode: .kiss) { out.append($0) }
        l.onFrame = { got.append($0) }
        let wire = Kiss.encode(try frame.encode())
        // Split across notifications, as BLE delivers it.
        l.receive(Array(wire[0..<20])); l.receive(Array(wire[20...]))
        // A KISS command frame (port 0, command 1) is ignored.
        l.receive([0xC0, 0x01, 0x05, 0xC0])
        #expect(got == [frame])
        try l.send(frame)
        #expect(out == [wire])
    }

    @Test func requestGetsReply() async {
        let r = FakeRadio(mode: .benshi)
        let info = await r.link.ask(Benshi.GET_DEV_INFO, Benshi.DEV_INFO_BODY)
        #expect(info.flatMap(DevInfo.parse)?.softVer == 137)
        #expect(r.written.first == [0, 2, 0, 4, 3])
        // A refused request: nil from ask, the status from request.
        #expect(await r.link.ask(Benshi.READ_SETTINGS) == nil)
        #expect(await r.link.request(Benshi.READ_SETTINGS) == [5])
    }

    @Test func registersForEvents() {
        let r = FakeRadio(mode: .benshi)
        r.link.registerForEvents()
        // FF 01 00 01 | 00 02 00 06 01, as upstream's BenshiTest: the bare message is the part after the header.
        #expect(r.written == [[0x00, 0x02, 0x00, 0x06, 0x01]])
        let k = FakeRadio(mode: .kiss)
        k.link.registerForEvents()
        #expect(k.written.isEmpty)
    }

    @Test func requestTimesOut() async {
        let r = FakeRadio(mode: .benshi)
        r.answer = false
        #expect(await r.link.request(Benshi.GET_DEV_INFO, timeout: .milliseconds(50)) == nil)
    }

    @Test func staleTimeoutDoesNotEndALaterRequest() async {
        let r = FakeRadio(mode: .benshi)
        r.answer = false
        #expect(await r.link.request(Benshi.GET_DEV_INFO, timeout: .milliseconds(30)) == nil)
        // The same command again, answered late: the first request's timer has fired already, but a second timer
        // from an answered request must not cut this one short either.
        r.answer = true
        #expect(await r.link.request(Benshi.GET_DEV_INFO, Benshi.DEV_INFO_BODY, timeout: .milliseconds(30)) != nil)
        r.answer = false
        async let slow = r.link.request(Benshi.GET_DEV_INFO, timeout: .milliseconds(200))
        try? await Task.sleep(for: .milliseconds(60))   // past the previous request's 30 ms timer
        r.link.receive(FakeRadio.setReplyBit(Array(Benshi.frame(Benshi.GET_DEV_INFO, [0, 1]).dropFirst(4))))
        #expect(await slow == [0, 1])
    }

    @Test func requestsGoOneAtATime() async {
        let r = FakeRadio(mode: .benshi)
        async let a = r.link.ask(Benshi.GET_DEV_INFO, Benshi.DEV_INFO_BODY)
        async let b = r.link.ask(Benshi.GET_DEV_INFO, Benshi.DEV_INFO_BODY)
        let (x, y) = await (a, b)
        #expect(x != nil && y != nil)
        #expect(r.written.count == 2)
    }

    @Test func receivesPacketsInPieces() throws {
        let r = FakeRadio(mode: .benshi)
        var got: [Ax25Frame] = []
        r.link.onFrame = { got.append($0) }
        r.deliver(try frame.encode())
        #expect(got == [frame])
    }

    @Test func otherEventsPassedOn() {
        let r = FakeRadio(mode: .benshi)
        var events: [(Int, [UInt8])] = []
        r.link.onEvent = { events.append(($0, $1)) }
        r.link.receive(Array(Benshi.frame(Benshi.EVENT_NOTIFICATION, [UInt8(Benshi.EVENT_HT_STATUS_CHANGED), 0xA0, 0x30]).dropFirst(4)))
        #expect(events.count == 1)
        #expect(events.first?.0 == Benshi.EVENT_HT_STATUS_CHANGED)
        #expect(events.first?.1 == [0xA0, 0x30])
    }

    @Test func sendsPacketInConfirmedPieces() async throws {
        let r = FakeRadio(mode: .benshi)
        r.sendStatus = 6   // INCORRECT_STATE: the UV-PRO says this and transmits anyway
        var infos: [String] = []
        r.link.onInfo = { infos.append($0) }
        r.link.txChannel = { 2 }
        try r.link.send(frame)
        for _ in 0..<50 where r.sentPieces.count < 3 { try await Task.sleep(for: .milliseconds(10)) }
        #expect(r.sentPieces.count == 3)
        #expect(r.sentPieces.last?.last == 2)   // the channel goes last in each piece
        // Reassembled, the pieces are the packet.
        let j = Benshi.Reassembler()
        let whole = r.sentPieces.compactMap { j.feed([UInt8(Benshi.EVENT_DATA_RXD)] + $0) }.first
        #expect(whole == (try frame.encode()))
        #expect(infos.count == 1)
    }

    @Test func closeReleasesWaiters() async {
        let r = FakeRadio(mode: .benshi)
        r.answer = false
        async let a = r.link.request(Benshi.GET_DEV_INFO, timeout: .seconds(30))
        try? await Task.sleep(for: .milliseconds(20))
        r.link.close()
        #expect(await a == nil)
    }
}

struct DigipeatedStateTests {
    @Test func digipeatedStaysPending() {
        var b = MessageBook()
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)
        b.send(to: "N0CALL", text: "hi", now: t0)
        _ = b.due(now: t0, canSend: true, via: "RF", jitter: { 0 })
        b.digipeated(to: "N0CALL", id: "1")
        #expect(b.messages[0].state == .digipeated)
        // Still retried until acked, and stays "digipeated".
        #expect(b.due(now: t0 + 31, canSend: true, via: "RF", jitter: { 0 }).count == 1)
        #expect(b.messages[0].state == .digipeated)
        b.ack(from: "N0CALL", id: "1")
        #expect(b.messages[0].state == .delivered)
    }
}
