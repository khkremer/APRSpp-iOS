import Foundation
import Testing
@testable import APRSCore

struct RoomTests {
    let t0 = Date(timeIntervalSince1970: 1_800_000_000)
    func msg(_ text: String, id: String?) -> AprsData.Message { AprsData.Message(addressee: "K5KHK-7", text: text, id: id, replyAck: nil) }

    @Test func groupRelayGoesToRoom() {
        var b = MessageBook()
        let r = b.receive(from: "ANSRVR", msg("CQ HOTG N0CALL: hello all", id: "5"), via: "APRS-IS", now: t0, viewing: "#HOTG")
        #expect(r.ack == ":ANSRVR   :ack5")
        #expect(r.stored?.peer == "#HOTG")
        #expect(r.stored?.sender == "ANSRVR")
        #expect(r.stored?.text == "N0CALL: hello all")
        #expect(r.stored?.read == true)   // the room was open
    }

    @Test func groupPostWiredThroughAnsrvr() {
        var b = MessageBook()
        let parts = b.send(to: "#hotg", text: String(repeating: "a", count: 70), now: t0)
        // 67 minus "CQ HOTG " leaves 59 per part, counter included.
        #expect(parts.count == 2)
        #expect(parts.allSatisfy { $0.text.count <= 59 })
        #expect(parts[0].text.hasSuffix(" (1/2)"))
        let tx = b.due(now: t0, canSend: true, via: "APRS-IS", jitter: { 0 })
        #expect(tx.count == 1)   // one in flight to ANSRVR
        #expect(tx[0].info.hasPrefix(":ANSRVR   :CQ HOTG aaa"))
        // ANSRVR's ack reaches the room's message.
        b.ack(from: "ANSRVR", id: parts[0].msgId!)
        #expect(b.messages[0].state == .delivered)
        b.groupCommand("hotg", Messaging.joinGroup("HOTG"), now: t0)
        #expect(MessageBook.wire(b.messages.last!) == ("ANSRVR", "J HOTG"))
    }

    @Test func peopleGetEveryMessageAtOnceServicesOneAtATime() {
        var b = MessageBook()
        _ = b.send(to: "N4MAH-7", text: "first", now: t0)
        _ = b.send(to: "N4MAH-7", text: "second", now: t0 + 1)
        _ = b.send(to: "WLNK-1", text: "L", now: t0 + 2)
        _ = b.send(to: "WLNK-1", text: "R 1", now: t0 + 3)
        let tx = b.due(now: t0 + 5, canSend: true, via: "APRS-IS", jitter: { 0 })
        #expect(tx.filter { $0.info.hasPrefix(":N4MAH-7  :") }.count == 2)   // the second doesn't wait for the first's ack
        #expect(tx.filter { $0.info.hasPrefix(":WLNK-1   :") }.count == 1)  // Winlink: in order, one at a time
        #expect(MessageBook.isPersonCall("K5KHK") && MessageBook.isPersonCall("n4mah-15") && MessageBook.isPersonCall("2E0ABC"))
        #expect(!MessageBook.isPersonCall("WLNK-1") && !MessageBook.isPersonCall("ANSRVR") && !MessageBook.isPersonCall("EMAIL-2"))
    }

    @Test func bulletinsCollectAndRepeatsDropped() {
        var b = MessageBook()
        let bl = Messaging.bulletin("BLN1WX")!
        #expect(b.bulletin(from: "n0call", bl, text: "Storm warning ", via: "RF", now: t0)?.peer == "BLN:WX")
        #expect(b.bulletin(from: "N0CALL", bl, text: "Storm warning", via: "RF", now: t0 + 600) == nil)
        #expect(b.bulletin(from: "N0CALL", Messaging.bulletin("BLN3")!, text: "Net tonight", via: "RF", now: t0)?.peer == "BLN:ALL")
        // Ours: no ID, sent once.
        b.send(to: "BLN:WX", text: "All clear", now: t0)
        let tx = b.due(now: t0, canSend: true, via: "RF", jitter: { 0 })
        #expect(tx.map(\.info) == [":BLN0WX   :All clear"])
        #expect(b.messages.last?.state == .posted)
    }

    @Test func rfGroupSentTwiceOnRadioOnly() {
        var b = MessageBook()
        #expect(b.rfGroupPost(from: "N0CALL", group: "srarc", text: "Meeting at 7", via: "RF", now: t0)?.peer == "GRP:SRARC")
        #expect(b.rfGroupPost(from: "N0CALL", group: "SRARC", text: "Meeting at 7", via: "RF", now: t0 + 60) == nil)
        b.send(to: "GRP:SRARC", text: "On my way", now: t0)
        // No radio: waits.
        #expect(b.due(now: t0, canSend: true, via: "APRS-IS", canSendRF: false).isEmpty)
        let first = b.due(now: t0, canSend: true, via: "RF", canSendRF: true, jitter: { 0 })
        #expect(first.map(\.info) == [":SRARC    :On my way"])
        #expect(first[0].rfOnly)
        #expect(b.due(now: t0 + 30, canSend: true, via: "RF", canSendRF: true, jitter: { 0 }).isEmpty)
        #expect(b.due(now: t0 + 61, canSend: true, via: "RF", canSendRF: true, jitter: { 0 }).count == 1)
        #expect(b.messages.last?.state == .posted)
    }

    @Test func longMessages() {
        var b = MessageBook()
        #expect(b.maxLength("N0CALL", longMessages: "auto") == 67)
        _ = b.receive(from: "N0CALL", msg(String(repeating: "x", count: 100), id: "1"), via: "", now: t0)
        #expect(b.maxLength("N0CALL", longMessages: "auto") == 200)
        #expect(b.maxLength("N0CALL", longMessages: "off") == 67)
        #expect(b.maxLength("K1ABC", longMessages: "always") == 200)
        #expect(b.maxLength("ANSRVR", longMessages: "always") == 67)
        #expect(b.maxLength("#HOTG", longMessages: "always") == 67)
    }

    @Test func oldFilesStillLoad() throws {
        let old = #"{"messages":[],"counter":7,"maxTries":6,"retryStep":30}"#
        let b = try JSONDecoder().decode(MessageBook.self, from: Data(old.utf8))
        #expect(b.longPeers.isEmpty)
        #expect(Room.title("GRP:SRARC") == "SRARC · RF group")
    }
}

struct ServicesTests {
    @Test func maidenhead() {
        #expect(Maidenhead.locator(lat: 33.7, lon: -84.4) == "EM73tq")
        #expect(Maidenhead.locator(lat: 51.477, lon: -0.0015) == "IO91xl")
    }

    @Test func netCheckIn() {
        #expect(Net.all[0].checkIn(where: "EM73") == ("#HOTG", "hello from EM73"))
        #expect(Net.all[2].checkIn(where: "EM73") == ("APRSPH", "CQ hello from EM73"))
        #expect(Service.named("wxbot")?.name == "Weather forecast")
    }
}

struct FriendsAndTacticalTests {
    let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    @Test func friendMessagesWaitAndGoWhenHeard() {
        var b = MessageBook()
        b.maxTries = 1
        b.send(to: "N4XYZ-9", text: "hi", now: t0)
        b.send(to: "K1ABC", text: "yo", now: t0)
        _ = b.due(now: t0, canSend: true, via: "RF", isFriend: { $0.hasPrefix("N4XYZ") }, jitter: { 0 })
        _ = b.due(now: t0 + 400, canSend: true, via: "RF", isFriend: { $0.hasPrefix("N4XYZ") }, jitter: { 0 })
        #expect(b.messages.map(\.state) == [.waiting, .failed])
        #expect(b.justFailed.count == 2)
        // Heard again: the waiting one goes; the failed one only with retryFailed.
        #expect(b.heard("N4XYZ-9", now: t0 + 500, isFriend: true, retryFailed: false) == ["hi"])
        #expect(b.heard("K1ABC", now: t0 + 500, isFriend: false, retryFailed: false).isEmpty)
        #expect(b.heard("K1ABC", now: t0 + 500, isFriend: false, retryFailed: true) == ["yo"])
        #expect(b.messages.map(\.state) == [.queued, .queued])
        #expect(b.messages[0].cycles == 1)
    }

    @Test func oldMessagesStillLoad() throws {
        let old = #"{"messages":[{"id":"6F1A3B0C-0000-4000-8000-000000000001","peer":"N0CALL","outgoing":true,"text":"hi","state":"sent","time":800000000,"tries":1,"read":true,"via":"APRS-IS"}],"counter":1}"#
        let b = try JSONDecoder().decode(MessageBook.self, from: Data(old.utf8))
        #expect(b.messages.first?.cycles == 0)
        #expect(b.messages.first?.state == .sent)
    }

    @Test func tactical() {
        let names = ["KK4ABC-9": "Shelter 3", "N0CALL": "Net control; main"]
        let msgs = Tactical.messages(names)
        #expect(msgs == ["KK4ABC-9=Shelter 3;N0CALL=Net control, main"])
        #expect(Tactical.parse(msgs[0]) == ["KK4ABC-9": "Shelter 3", "N0CALL": "Net control, main"])
        #expect(Tactical.parse("NOT A CALL=x;=y;K1ABC=").isEmpty)
    }
}

struct ModemRateTests {
    @Test(arguments: [44100, 48000])
    func loopbackAtSoundCardRates(rate: Int) throws {
        let f = Ax25Frame.fromTnc2("N0CALL-9>APZKHK,WIDE1-1:!3345.00N/08423.00W>test at \(rate)")!
        var got: [Ax25Frame] = []
        let d = AfskDemodulator(sampleRate: rate) { if let x = Ax25Frame.decode($0) { got.append(x) } }
        // Quiet, the packet, quiet: as from the radio.
        let audio = [Float](repeating: 0, count: rate / 10) + AfskModulator(sampleRate: rate, amplitude: 0.4).modulate(try f.encode(), txDelayMs: 300)
            + [Float](repeating: 0, count: rate / 10)
        d.feed(audio)
        #expect(got.first == f)
    }
}
