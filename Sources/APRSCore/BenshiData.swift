import Foundation

/// Message bodies of the radio's own protocol, from benlink's bit layouts. Fields are packed MSB-first with
/// no padding, multi-byte values big-endian. Replies start with a status byte (0 = success).
public enum Bits {
    public static func get(_ b: [UInt8], _ offset: Int, _ width: Int) -> Int {
        var v = 0
        for i in 0..<width {
            let bit = offset + i
            v = (v << 1) | Int((b[bit / 8] >> (7 - bit % 8)) & 1)
        }
        return v
    }

    public static func set(_ b: inout [UInt8], _ offset: Int, _ width: Int, _ value: Int) {
        for i in 0..<width {
            let bit = offset + i
            let on = (value >> (width - 1 - i)) & 1 == 1
            let mask = UInt8(1 << (7 - bit % 8))
            b[bit / 8] = on ? b[bit / 8] | mask : b[bit / 8] & ~mask
        }
    }

    public static func signed(_ v: Int, _ width: Int) -> Int { v >= 1 << (width - 1) ? v - (1 << width) : v }
}

public struct DevInfo: Equatable, Sendable {
    public let vendorId: Int, productId: Int, hwVer: Int, softVer: Int
    public let channelCount: Int, regionCount: Int, supportsDmr: Bool, supportsSmartBeacon: Bool

    /// Body after the status byte (10 bytes).
    public static func parse(_ d: [UInt8]) -> DevInfo? {
        guard d.count >= 10 else { return nil }
        return DevInfo(
            vendorId: Bits.get(d, 0, 8), productId: Bits.get(d, 8, 16), hwVer: Bits.get(d, 24, 8), softVer: Bits.get(d, 32, 16),
            channelCount: Bits.get(d, 64, 8), regionCount: Bits.get(d, 54, 6),
            supportsDmr: Bits.get(d, 63, 1) == 1, supportsSmartBeacon: Bits.get(d, 77, 1) == 1
        )
    }
}

/// The radio's settings fields in order, as benlink names them (bit offset and width, most significant bit first),
/// for showing which settings changed. 176 bits = [RadioSettings.SIZE] bytes.
public enum SettingsFields {
    public struct Field: Equatable, Sendable { public let name: String; public let offset: Int; public let width: Int }

    public static let ALL: [Field] = {
        let widths: [(String, Int)] = [
            ("channel_a_lower", 4), ("channel_b_lower", 4), ("scan", 1), ("aghfp_call_mode", 1), ("double_channel", 2),
            ("squelch_level", 4), ("tail_elim", 1), ("auto_relay_en", 1), ("auto_power_on", 1), ("keep_aghfp_link", 1),
            ("mic_gain", 3), ("tx_hold_time", 4), ("tx_time_limit", 5), ("local_speaker", 2), ("bt_mic_gain", 3),
            ("adaptive_response", 1), ("dis_tone", 1), ("power_saving_mode", 1), ("auto_power_off", 3), ("auto_share_loc_ch", 5),
            ("hm_speaker", 2), ("positioning_system", 4), ("time_offset", 6), ("use_freq_range_2", 1), ("ptt_lock", 1),
            ("leading_sync_bit_en", 1), ("pairing_at_power_on", 1), ("screen_timeout", 5), ("kiss_upload_tx_msg", 1), ("kiss_en", 1),
            ("imperial_unit", 1), ("channel_a_upper", 4), ("channel_b_upper", 4), ("wx_mode", 2), ("noaa_ch", 4),
            ("vfo1_tx_power_x", 2), ("vfo2_tx_power_x", 2), ("dis_digital_mute", 1), ("signaling_ecc_en", 1), ("ch_data_lock", 1),
            ("auto_share_loc_ch_upper", 3), ("kiss_tx_delay", 8), ("kiss_tx_tail", 8), ("vox_en", 1), ("vox_level", 3),
            ("dis_bt_mic", 1), ("vox_delay", 3), ("ns_en", 1), ("alarm_volume", 4), ("use_custom_location", 1),
            ("gpwpl_upload_en", 1), ("vfo1_mod_freq_x", 1), ("custom_location_lat", 24), ("custom_location_lon", 24),
        ]
        var at = 0
        return widths.map { n, w in defer { at += w }; return Field(name: n, offset: at, width: w) }
    }()

    public struct Change: Equatable, Sendable {
        public let field: String, offset: Int, width: Int, before: Int, after: Int
    }

    /// Fields whose value differs between two settings reads (bits past the known fields are reported as "unknown").
    public static func diff(_ a: [UInt8], _ b: [UInt8]) -> [Change] {
        var out: [Change] = []
        for f in ALL {
            if (f.offset + f.width + 7) / 8 > min(a.count, b.count) { break }
            let x = Bits.get(a, f.offset, f.width), y = Bits.get(b, f.offset, f.width)
            if x != y { out.append(Change(field: f.name, offset: f.offset, width: f.width, before: x, after: y)) }
        }
        let known = (ALL.last!.offset + ALL.last!.width) / 8
        if known < min(a.count, b.count) {
            for i in known..<min(a.count, b.count) where a[i] != b[i] {
                out.append(Change(field: "unknown byte \(i)", offset: i * 8, width: 8, before: Int(a[i]), after: Int(b[i])))
            }
        }
        return out
    }
}

/// What differs between two reads of the same block: settings by field name, anything else by byte and bit.
public enum BlockDiff {
    public static func describe(_ block: String, _ a: [UInt8]?, _ b: [UInt8]?) -> [String] {
        if a == nil && b == nil { return [] }
        guard let a, let b else { return ["\(block): " + (a == nil ? "no answer → answered" : "answered → no answer")] }
        if block == "settings" {
            return SettingsFields.diff(a, b).map { "settings \($0.field) (bits \($0.offset)–\($0.offset + $0.width - 1)): \($0.before) → \($0.after)" }
        }
        var out: [String] = []
        if a.count != b.count { out.append("\(block): length \(a.count) → \(b.count)") }
        func bin(_ x: UInt8) -> String { String(x, radix: 2).padStart(8, "0") }
        for i in 0..<min(a.count, b.count) where a[i] != b[i] { out.append("\(block) byte \(i): \(bin(a[i])) → \(bin(b[i]))") }
        return out
    }
}

/// The radio's general settings (22 bytes). Kept as raw bytes so a write changes only the fields we touch.
public struct RadioSettings: Equatable, Sendable {
    public let raw: [UInt8]

    private func f(_ off: Int, _ w: Int) -> Int { Bits.get(raw, off, w) }

    public var channelA: Int { (f(72, 4) << 4) | f(0, 4) }
    public var channelB: Int { (f(76, 4) << 4) | f(4, 4) }
    public var squelch: Int { f(12, 4) }
    public var kissEnabled: Bool { f(70, 1) == 1 }
    public var kissTxDelay: Int { f(96, 8) }
    public var kissTxTail: Int { f(104, 8) }
    /// 0–7.
    public var micGain: Int { f(20, 3) }
    public var noiseSuppression: Bool { f(120, 1) == 1 }
    public var vox: Bool { f(112, 1) == 1 }

    /// Which satellite systems the radio's GPS uses: 0 = GPS off. The UV-PRO uses 7 when on (found by comparing
    /// settings with its GPS on and off; benlink names the field positioning_system but doesn't say what it means).
    public var positioningSystem: Int { f(50, 4) }
    public var gpsOn: Bool { positioningSystem != 0 }

    public func withPositioningSystem(_ v: Int) -> RadioSettings {
        var r = raw
        Bits.set(&r, 50, 4, v & 0xF)
        return RadioSettings(raw: r)
    }

    /// Channel the radio sends APRS/location data on; nil means "the current channel".
    public var dataChannel: Int? { let v = (f(93, 3) << 5) | f(43, 5); return v == 0 ? nil : v - 1 }

    public func withDataChannel(_ ch: Int?) -> RadioSettings {
        var r = raw
        let v = ch.map { $0 + 1 } ?? 0
        Bits.set(&r, 43, 5, v & 0x1F)
        Bits.set(&r, 93, 3, v >> 5)
        return RadioSettings(raw: r)
    }

    /// benlink's layout is 22 bytes; the UV-PRO sends 26. All of it is kept, so a write sends back what was read.
    public static let SIZE = 22
    public static func parse(_ d: [UInt8]) -> RadioSettings? { d.count >= SIZE ? RadioSettings(raw: d) : nil }
}

/// One memory channel (25 bytes). Frequencies in Hz; sub-audio 0 = none, below 6700 = DCS, else CTCSS ×100.
public struct RadioChannel: Equatable, Sendable {
    public let id: Int, txHz: Int, rxHz: Int, txDisabled: Bool, name: String
    public let wide: Bool, highPower: Bool
    public var mediumPower = false, emphasisBypass = false

    public var powerLabel: String { highPower ? "high" : mediumPower ? "medium" : "low" }
    public var rxMhz: Double { Double(rxHz) / 1_000_000.0 }
    public var isAprs: Bool {
        (144_385_000...144_395_000).contains(rxHz) || (144_795_000...144_805_000).contains(rxHz) || (145_170_000...145_180_000).contains(rxHz)
    }
    public var label: String {
        (name.ktTrim().isEmpty ? "Channel \(id + 1)" : name) + " · " + String(format: "%.4f MHz", rxMhz)
    }

    public static let SIZE = 25
    public static func parse(_ d: [UInt8]) -> RadioChannel? {
        guard d.count >= SIZE else { return nil }
        let name = String(decoding: d[15..<25], as: UTF8.self).trimEnd(["\u{0}", " "])
        return RadioChannel(
            id: Bits.get(d, 0, 8), txHz: Bits.get(d, 10, 30), rxHz: Bits.get(d, 42, 30),
            txDisabled: Bits.get(d, 111, 1) == 1, name: name,
            wide: Bits.get(d, 107, 1) == 1, highPower: Bits.get(d, 105, 1) == 1,
            mediumPower: Bits.get(d, 110, 1) == 1, emphasisBypass: Bits.get(d, 108, 1) == 1
        )
    }
}

public struct RadioStatus: Equatable, Sendable {
    public let powerOn: Bool, inTx: Bool, squelchOpen: Bool, inRx: Bool
    public let scanning: Bool, gpsLocked: Bool, channel: Int, rssi: Int?

    /// 2-byte (old firmware) or 4-byte form.
    public static func parse(_ d: [UInt8]) -> RadioStatus? {
        guard d.count >= 2 else { return nil }
        let ext = d.count >= 4
        let lower = Bits.get(d, 8, 4)
        let upper = ext ? Bits.get(d, 26, 4) : 0
        return RadioStatus(
            powerOn: Bits.get(d, 0, 1) == 1, inTx: Bits.get(d, 1, 1) == 1, squelchOpen: Bits.get(d, 2, 1) == 1, inRx: Bits.get(d, 3, 1) == 1,
            scanning: Bits.get(d, 6, 1) == 1, gpsLocked: Bits.get(d, 12, 1) == 1,
            channel: (upper << 4) | lower,
            rssi: ext ? Bits.get(d, 16, 4) * 100 / 15 : nil
        )
    }
}

public struct RadioPosition: Equatable, Sendable {
    public let lat: Double, lon: Double, altitudeM: Int?, speedKmh: Int?, heading: Int?, time: Int?, accuracyM: Int?

    /// 6, 16 or 18 bytes depending on firmware. Degrees are signed 24-bit / 30000.
    public static func parse(_ d: [UInt8]) -> RadioPosition? {
        guard d.count >= 6 else { return nil }
        let lat = Double(Bits.signed(Bits.get(d, 0, 24), 24)) / 30000.0
        let lon = Double(Bits.signed(Bits.get(d, 24, 24), 24)) / 30000.0
        if lat == 0.0 && lon == 0.0 { return nil }
        if d.count < 16 { return RadioPosition(lat: lat, lon: lon, altitudeM: nil, speedKmh: nil, heading: nil, time: nil, accuracyM: nil) }
        let alt = Bits.signed(Bits.get(d, 48, 16), 16)
        let spd = Bits.get(d, 64, 16)
        let hdg = Bits.get(d, 80, 16)
        return RadioPosition(
            lat: lat, lon: lon,
            altitudeM: alt == -32768 ? nil : alt, speedKmh: spd == 0xFFFF ? nil : spd, heading: hdg == 0xFFFF ? nil : hdg,
            time: Bits.get(d, 96, 32), accuracyM: d.count >= 18 ? Bits.get(d, 128, 16) : nil
        )
    }
}

/// The radio's own beacon settings (50 or 52 bytes): we only read the packet format and its APRS identity.
public struct BssInfo: Equatable, Sendable {
    public let aprsFormat: Bool, callsign: String, ssid: Int, shareLocation: Bool, intervalS: Int

    public static func parse(_ d: [UInt8]) -> BssInfo? {
        guard d.count >= 50 else { return nil }
        return BssInfo(
            aprsFormat: Bits.get(d, 13, 1) == 1,
            callsign: String(decoding: d[40..<46], as: UTF8.self).trimEnd(["\u{0}", " "]),
            ssid: Bits.get(d, 16, 4),
            shareLocation: Bits.get(d, 11, 1) == 1,
            intervalS: Bits.get(d, 24, 8) * 10
        )
    }
}
