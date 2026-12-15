// Ported from APRS++ core/src/test (AfskTest, BenshiTest, BenshiDataTest, SettingsFieldsTest).
import Foundation
import Testing
@testable import APRSCore

func hex(_ s: String) -> [UInt8] { s.split(separator: " ").map { UInt8($0, radix: 16)! } }

struct AfskTests {
    let frame = try! tnc2("N4MAH-7>APZMHA,WIDE1-1,WIDE2-1:=3034.23N/08807.81W[Test from the audio modem").encode()

    private func decode(_ samples: [Float], _ sr: Int) -> [[UInt8]] {
        var got: [[UInt8]] = []
        let d = AfskDemodulator(sampleRate: sr) { got.append($0) }
        // Feed in chunks, as audio arrives in real life.
        var i = 0
        while i < samples.count { let n = min(1024, samples.count - i); d.feed(samples[i..<(i + n)]); i += n }
        return got
    }

    private func withSilence(_ x: [Float], _ sr: Int) -> [Float] {
        [Float](repeating: 0, count: sr / 4) + x + [Float](repeating: 0, count: sr / 4)
    }

    @Test(arguments: [48000, 44100, 22050, 16000])
    func roundTripAtCommonSampleRates(sr: Int) {
        let got = decode(withSilence(AfskModulator(sampleRate: sr).modulate(frame), sr), sr)
        #expect(got.count == 1, "sample rate \(sr)")
        #expect(got.first == frame)
    }

    @Test func survivesNoiseAndTilt() {
        let sr = 48000
        let clean = withSilence(AfskModulator(sampleRate: sr, amplitude: 0.3).modulate(frame), sr)
        var rnd = SeededRandom(1)
        // De-emphasis-like tilt (a one-pole low-pass) plus noise at roughly 12 dB below the signal.
        var y = 0.0
        let tilted = clean.map { s -> Float in
            y = 0.75 * y + 0.25 * Double(s)
            return Float(y * 2.5 + rnd.gaussian() * 0.06)
        }
        let got = decode(tilted, sr)
        #expect(got.count == 1)
        #expect(got.first == frame)
    }

    @Test func twoFramesBackToBack() throws {
        let sr = 48000
        let m = AfskModulator(sampleRate: sr)
        let other = try tnc2("KC3ABC>APRS::N4MAH-7  :hello{1").encode()
        #expect(decode(withSilence(m.modulate(frame) + m.modulate(other, txDelayMs: 50), sr), sr).count == 2)
    }

    /// The UV-PRO's beacon recorded off an FT-65 speaker with a phone (2026-11-30); the desktop decoder read it.
    @Test func decodesRealRecording() throws {
        let url = try #require(Bundle.module.url(forResource: "uvpro-beacon-22050", withExtension: "raw"))
        let bytes = [UInt8](try Data(contentsOf: url))
        let samples = stride(from: 0, to: bytes.count - 1, by: 2).map { Float(Int16(bitPattern: UInt16(bytes[$0]) | UInt16(bytes[$0 + 1]) << 8)) / 32768 }
        // The exact frame the desktop decoder recovered from the same recording (the Mic-E speed byte is 0x1C).
        let expected = hex("a6 a0 66 a8 64 a8 e0 9c 68 9a 82 90 40 6e ae 92 88 8a 62 40 62 ae 92 88 8a 64 40 63 03 f0 " +
            "60 74 5f 6b 6c 20 1c 5b 2f 22 33 5c 7d 77 69 6e 6c 69 6e 6b")
        let got = decode(samples, 22050)
        #expect(got.contains(expected), "decoded \(got.count) frame(s)")
    }
}

struct BenshiTests {
    @Test func getDevInfoFrame() {
        #expect(Benshi.frame(Benshi.GET_DEV_INFO) == hex("FF 01 00 00 00 02 00 04"))
        #expect(Benshi.frame(Benshi.REGISTER_NOTIFICATION, [1]) == hex("FF 01 00 01 00 02 00 06 01"))
    }

    @Test func decoderHandlesNoiseSplitsAndReplies() {
        let reply = hex("FF 01 00 02 00 02 80 04 00 2A")
        let d = Benshi.Decoder()
        #expect(d.feed(hex("C0 00 11") + reply[0..<5]).isEmpty)
        let msgs = d.feed(reply[5...])
        #expect(msgs.count == 1)
        #expect(msgs.first?.command == Benshi.GET_DEV_INFO)
        #expect(msgs.first?.isReply == true)
        #expect(msgs.first?.body == hex("00 2A"))
    }

    @Test func sendAndReassembleRoundTrip() throws {
        let ax25 = try tnc2("N0CALL>APZ001,WIDE1-1,WIDE2-1:" + String(repeating: "x", count: 90)).encode()
        let bodies = Benshi.dataFragments(ax25, channel: 0)
        // Header: piece number, 0x40 (channel given), 0x80 on the last; the channel is the last byte.
        #expect(bodies.map { $0[0] } == [0x40, 0x41, 0xC2])
        #expect(bodies.last?.last == 0)
        #expect(Benshi.dataFragments([1, 2], channel: nil).first?[0] == 0x80)
        let frames = bodies.map { Benshi.frame(Benshi.HT_SEND_DATA, $0) }
        #expect(frames.count == 3)
        let r = Benshi.Reassembler()
        let d = Benshi.Decoder()
        var out: [UInt8]? = nil
        for (i, f) in frames.enumerated() {
            let m = try #require(d.feed(f).first)
            #expect(m.command == Benshi.HT_SEND_DATA)
            // The radio reports received packets as DATA_RXD events with the same fragment layout.
            out = r.feed([UInt8(Benshi.EVENT_DATA_RXD)] + m.body)
            if i < frames.count - 1 { #expect(out == nil) }
        }
        #expect(out == ax25)
    }

    @Test func reassemblerDropsChannelByte() {
        #expect(Benshi.Reassembler().feed(hex("02 C0 AA BB 05")) == hex("AA BB"))
    }
}

/// Builds bodies bit by bit from benlink's layouts, then checks our parsers read them back.
struct BenshiDataTests {
    final class W {
        var b: [UInt8]; var off = 0
        init(_ size: Int) { b = [UInt8](repeating: 0, count: size) }
        func put(_ width: Int, _ v: Int) { Bits.set(&b, off, width, v); off += width }
        func bytes(_ s: String, _ n: Int) {
            var x = Array(s.utf8.prefix(n)); x += [UInt8](repeating: 0, count: n - x.count)
            for c in x { put(8, Int(c)) }
        }
    }

    @Test func bitsRoundTrip() {
        var b = [UInt8](repeating: 0, count: 4)
        Bits.set(&b, 3, 13, 0x1ABC); #expect(Bits.get(b, 3, 13) == 0x1ABC)
        #expect(Bits.signed(0xFFFFFF, 24) == -1)
    }

    @Test func devInfo() throws {
        let w = W(10)
        w.put(8, 1); w.put(16, 0x1234); w.put(8, 2); w.put(16, 137)
        w.put(6, 0); w.put(6, 3); w.put(1, 0); w.put(1, 0); w.put(1, 1); w.put(1, 0)   // flags, regions=3, vfo
        w.put(8, 256 - 1); w.put(4, 2); w.put(1, 0); w.put(1, 1); w.put(2, 0)
        let d = try #require(DevInfo.parse(w.b))
        #expect(d.productId == 0x1234); #expect(d.softVer == 137); #expect(d.channelCount == 255)
        #expect(d.regionCount == 3); #expect(d.supportsSmartBeacon); #expect(!d.supportsDmr)
    }

    @Test func settingsFieldsAndDataChannelWrite() throws {
        let w = W(22)
        w.put(4, 5); w.put(4, 6)                 // channel a/b lower
        w.put(1, 0); w.put(1, 0); w.put(2, 0); w.put(4, 3)   // scan, aghfp, double, squelch 3
        w.put(4, 0); w.put(3, 0); w.put(4, 0); w.put(5, 0); w.put(2, 0); w.put(3, 0); w.put(3, 0); w.put(3, 0)
        w.put(5, 20)                             // auto_share_loc_ch lower 5 bits (raw 20 -> channel 19)
        w.put(2, 0); w.put(4, 0); w.put(6, 0); w.put(4, 0); w.put(5, 0)
        w.put(1, 0); w.put(1, 1); w.put(1, 0)    // kiss_upload, kiss_en, imperial
        w.put(4, 1); w.put(4, 0)                 // channel a upper -> a = 0x15 = 21
        w.put(2, 0); w.put(4, 0); w.put(2, 0); w.put(2, 0); w.put(3, 0)
        w.put(3, 0)                              // auto_share_loc_ch upper
        w.put(8, 30); w.put(8, 5)                // kiss tx delay / tail
        #expect(w.off == 96 + 16)
        let s = try #require(RadioSettings.parse(w.b))
        #expect(s.channelA == 21); #expect(s.channelB == 6); #expect(s.squelch == 3)
        #expect(s.kissEnabled); #expect(s.kissTxDelay == 30); #expect(s.kissTxTail == 5)
        #expect(s.micGain == 0); #expect(!s.noiseSuppression)
        #expect(s.dataChannel == 19)
        let s2 = s.withDataChannel(40)
        #expect(s2.dataChannel == 40)
        #expect(s.withDataChannel(nil).dataChannel == nil)
        // Nothing else changed.
        #expect(s.squelch == s2.squelch); #expect(s.kissTxDelay == s2.kissTxDelay); #expect(s.channelA == s2.channelA)
        let diff = (0..<176).filter { Bits.get(s.raw, $0, 1) != Bits.get(s2.raw, $0, 1) }.count
        #expect((1...8).contains(diff))
    }

    @Test func channel() throws {
        let w = W(25)
        w.put(8, 7); w.put(2, 0); w.put(30, 144_390_000); w.put(2, 0); w.put(30, 144_390_000)
        w.put(16, 0); w.put(16, 0)
        w.put(1, 0); w.put(1, 1); w.put(1, 0); w.put(1, 1)  // scan, max power, talkaround, wide
        w.put(3, 0); w.put(1, 1)                            // pre_de_emph, sign, med power, tx_disable
        w.put(4, 0); w.put(4, 0)
        w.bytes("APRS", 10)
        let c = try #require(RadioChannel.parse(w.b))
        #expect(c.id == 7); #expect(c.rxHz == 144_390_000); #expect(c.isAprs); #expect(c.txDisabled)
        #expect(c.name == "APRS"); #expect(c.wide); #expect(c.highPower)
        #expect(c.powerLabel == "high")
    }

    @Test func statusAndPosition() throws {
        let w = W(4)
        w.put(1, 1); w.put(1, 0); w.put(1, 1); w.put(1, 1); w.put(2, 0); w.put(1, 0); w.put(1, 0)
        w.put(4, 3); w.put(1, 1); w.put(3, 0)
        w.put(4, 15); w.put(6, 0); w.put(4, 2); w.put(2, 0)
        let st = try #require(RadioStatus.parse(w.b))
        #expect(st.powerOn); #expect(st.squelchOpen); #expect(st.gpsLocked); #expect(st.channel == 0x23); #expect(st.rssi == 100)

        let p = W(18)
        p.put(24, jround(30.5705 * 30000)); p.put(24, jround(-88.1302 * 30000) + (1 << 24))
        p.put(16, 25); p.put(16, 0xFFFF); p.put(16, 90); p.put(32, 1_764_500_000); p.put(16, 4)
        let pos = try #require(RadioPosition.parse(p.b))
        #expect(near(pos.lat, 30.5705, 1e-4)); #expect(near(pos.lon, -88.1302, 1e-4))
        #expect(pos.altitudeM == 25); #expect(pos.speedKmh == nil); #expect(pos.heading == 90); #expect(pos.accuracyM == 4)
    }

    @Test func bss() throws {
        let w = W(50)
        w.put(8, 0); w.put(3, 0); w.put(1, 1); w.put(1, 0); w.put(1, 1)   // share location, packet format APRS
        w.put(2, 0); w.put(4, 7); w.put(4, 0); w.put(8, 6)                // ssid 7, interval 60 s
        w.put(32, 0); w.bytes("", 12); w.bytes("", 18); w.bytes("/[", 2); w.bytes("N4MAH", 6)
        let b = try #require(BssInfo.parse(w.b))
        #expect(b.aprsFormat); #expect(b.callsign == "N4MAH"); #expect(b.ssid == 7); #expect(b.shareLocation); #expect(b.intervalS == 60)
    }
}

struct SettingsFieldsTests {
    @Test func layoutMatchesKnownFields() {
        func at(_ n: String) -> SettingsFields.Field { SettingsFields.ALL.first { $0.name == n }! }
        // The offsets the app already relies on (RadioSettings) and benlink's table.
        #expect(at("squelch_level").offset == 12)
        #expect(at("positioning_system").offset == 50); #expect(at("positioning_system").width == 4)
        #expect(at("kiss_en").offset == 70)
        #expect(at("kiss_tx_delay").offset == 96)
        #expect(at("ns_en").offset == 120)
        #expect(SettingsFields.ALL.last.map { $0.offset + $0.width } == 176)
    }

    @Test func diffNamesTheChangedField() {
        let a = [UInt8](repeating: 0, count: 22)
        var b = a
        b[6] |= 0x04   // positioning_system's lowest bit (bit 53)
        let d = SettingsFields.diff(a, b)
        #expect(d.count == 1)
        #expect(d.first?.field == "positioning_system"); #expect(d.first?.before == 0); #expect(d.first?.after == 1)
    }

    @Test func blockDiffShowsBits() {
        #expect(BlockDiff.describe("advanced", [0, 8], [0, 0]) == ["advanced byte 1: 00001000 → 00000000"])
        #expect(BlockDiff.describe("position", [0], nil) == ["position: answered → no answer"])
        #expect(BlockDiff.describe("bss", [1, 2], [1, 2]) == [])
    }

    @Test func gpsSwitchFromTheRealRadio() throws {
        // The UV-PRO's settings, GPS on then off (from the APRS++ author's radio, 2026-12-04).
        func h(_ s: String) -> [UInt8] { stride(from: 0, to: s.count, by: 2).map { UInt8(s.sub($0, $0 + 2), radix: 16)! } }
        let on = try #require(RadioSettings.parse(h("441128061a011cc0a90000201e05087800000000000000000000")))
        let off = try #require(RadioSettings.parse(h("441128061a0100c0a90000201e05087800000000000000000000")))
        #expect(on.raw.count == 26)
        #expect(on.positioningSystem == 7); #expect(on.gpsOn)
        #expect(off.positioningSystem == 0); #expect(!off.gpsOn)
        // Switching changes exactly that field and nothing else.
        #expect(on.withPositioningSystem(0).raw == off.raw)
        #expect(off.withPositioningSystem(7).raw == on.raw)
        #expect(on.kissTxDelay == 30)
    }
}
