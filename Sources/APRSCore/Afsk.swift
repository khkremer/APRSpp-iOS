import Foundation

/// Bell 202 AFSK at 1200 baud, the modem behind 2 m APRS: HDLC framing (flags, bit stuffing, CRC-16/X.25),
/// NRZI (a 0 bit flips the tone), 1200 Hz mark and 2200 Hz space.
public enum Hdlc {
    public static func crc<C: Collection>(_ data: C) -> Int where C.Element == UInt8 {
        var crc = 0xFFFF
        for b in data {
            crc ^= Int(b)
            for _ in 0..<8 { crc = crc & 1 != 0 ? (crc >> 1) ^ 0x8408 : crc >> 1 }
        }
        return crc ^ 0xFFFF
    }

    /// The bits to send for one frame: [leadFlags] lead-in flags, the stuffed frame with its CRC, then closing flags.
    public static func bits(_ frame: [UInt8], leadFlags: Int, tailFlags: Int = 3) -> [Bool] {
        var out: [Bool] = []
        out.reserveCapacity(frame.count * 10 + (leadFlags + tailFlags) * 8)
        func flag() { for k in 0..<8 { out.append((0x7E >> k) & 1 == 1) } }
        for _ in 0..<leadFlags { flag() }
        let c = crc(frame)
        let body = frame + [UInt8(c & 0xFF), UInt8(c >> 8)]
        var ones = 0
        for b in body {
            for k in 0..<8 {
                let bit = (b >> k) & 1 == 1
                out.append(bit)
                if bit { ones += 1; if ones == 5 { out.append(false); ones = 0 } } else { ones = 0 }
            }
        }
        for _ in 0..<tailFlags { flag() }
        return out
    }

    /// Collects bits into frames; [onFrame] gets each frame whose CRC checks (CRC removed).
    public final class Decoder {
        private let onFrame: ([UInt8]) -> Void
        private var buf: [UInt8] = []
        private var cur = 0
        private var nbits = 0
        private var ones = 0
        private var inFrame = false

        public init(onFrame: @escaping ([UInt8]) -> Void) { self.onFrame = onFrame }

        public func bit(_ b: Bool) {
            if b {
                ones += 1
                if ones > 6 { inFrame = false; reset() }   // abort / idle
                push(true)
                return
            }
            // A zero: after five ones it's stuffing, after six it's the end of a flag.
            switch ones {
            case 5: ones = 0; return
            case 6: ones = 0; endFlag(); return
            default: break
            }
            ones = 0
            push(false)
        }

        private func push(_ b: Bool) {
            guard inFrame else { return }
            cur |= (b ? 1 : 0) << nbits
            nbits += 1
            if nbits == 8 {
                buf.append(UInt8(cur)); cur = 0; nbits = 0
                if buf.count > 400 { inFrame = false; reset() }
            }
        }

        private func endFlag() {
            // The flag's leading 0 and six 1s went in as 7 extra bits; the frame is whole only if they're all that's left over.
            if inFrame && nbits == 7 && buf.count >= 17 { checkFrame(buf) }
            inFrame = true
            reset()
        }

        private func checkFrame(_ bytes: [UInt8]) {
            let n = bytes.count
            let c = crc(bytes[0..<(n - 2)])
            let got = Int(bytes[n - 2]) | (Int(bytes[n - 1]) << 8)
            if c == got { onFrame(Array(bytes[0..<(n - 2)])) }
        }

        private func reset() { buf.removeAll(keepingCapacity: true); cur = 0; nbits = 0 }
    }
}

/// Turns frames into audio samples (floats, -1..1). Phase-continuous, so there are no clicks between tones.
public final class AfskModulator {
    private let sampleRate: Int
    private let amplitude: Float
    private var phase = 0.0

    public init(sampleRate: Int, amplitude: Float = 0.5) { self.sampleRate = sampleRate; self.amplitude = amplitude }

    public func modulate(_ frame: [UInt8], txDelayMs: Int = 300) -> [Float] {
        let lead = max(1, txDelayMs * 1200 / 1000 / 8)
        let bits = Hdlc.bits(frame, leadFlags: lead)
        let spb = Double(sampleRate) / 1200.0
        var out = [Float](repeating: 0, count: Int(Double(bits.count) * spb) + 1)
        var tone = true   // mark
        var t = 0.0
        var i = 0
        for b in bits {
            if !b { tone.toggle() }
            let f = tone ? 1200.0 : 2200.0
            t += spb
            while i < Int(t) && i < out.count {
                phase += 2 * .pi * f / Double(sampleRate)
                if phase > 2 * .pi { phase -= 2 * .pi }
                out[i] = Float(sin(phase)) * amplitude
                i += 1
            }
        }
        return Array(out[0..<i])
    }
}

/// Decodes AFSK from audio samples. Several demodulators run side by side, each with a different balance
/// between the mark and space tones, because radios and cables tilt the audio (de-emphasis, speaker and mic
/// response) and no single setting copes with all of them; a frame is reported once whichever finds it first.
public final class AfskDemodulator {
    private let onFrame: ([UInt8]) -> Void
    private var recent: [[UInt8]] = []
    private var slicers: [Slicer] = []
    private let core: Correlator
    /// Recent audio level 0..1 (peak), for the level meter.
    public private(set) var level: Float = 0
    private var peak: Float = 0
    private var count = 0

    public init(sampleRate: Int, onFrame: @escaping ([UInt8]) -> Void) {
        self.onFrame = onFrame
        core = Correlator(sampleRate)
        slicers = [0.5, 0.71, 1.0, 1.41, 2.0, 2.83].map { gain in Slicer(sampleRate, Float(gain)) }
        for s in slicers { s.hdlc = Hdlc.Decoder { [weak self] f in self?.deliver(f) } }
    }

    /// True while the tones look like packet audio (for "is the channel busy?").
    public var busy: Bool { slicers.contains { $0.dcd } }

    private func deliver(_ f: [UInt8]) {
        if recent.contains(f) { return }
        recent.append(f); if recent.count > 8 { recent.removeFirst() }
        onFrame(f)
    }

    public func feed<C: Collection>(_ samples: C) where C.Element == Float {
        for s in samples {
            peak = max(peak * 0.9999, abs(s))
            count += 1
            if count % 2400 == 0 { level = peak }
            let (m, sp) = core.step(s)
            for sl in slicers { sl.step(m, sp) }
        }
    }

    /// Mark and space energy per sample: complex correlation over one bit time, after a band-pass.
    private final class Correlator {
        private let n: Int
        private let bp: Biquad
        private var win: [Float]
        private var w = 0
        private var mc: [Double], ms: [Double], sc: [Double], ss: [Double]

        init(_ sr: Int) {
            n = sr / 1200
            bp = Biquad.bandPass(sr, 1700.0, 0.9)
            win = [Float](repeating: 0, count: n)
            let k = (0..<n).map { Double($0) }
            let srd = Double(sr)
            mc = k.map { cos(2 * .pi * 1200 * $0 / srd) }; ms = k.map { sin(2 * .pi * 1200 * $0 / srd) }
            sc = k.map { cos(2 * .pi * 2200 * $0 / srd) }; ss = k.map { sin(2 * .pi * 2200 * $0 / srd) }
        }

        func step(_ x: Float) -> (Float, Float) {
            win[w] = Float(bp.step(Double(x)))
            w = (w + 1) % n
            var a = 0.0, b = 0.0, c = 0.0, d = 0.0
            win.withUnsafeBufferPointer { wb in
                for k in 0..<n {
                    let v = Double(wb[(w + k) % n])
                    a += v * mc[k]; b += v * ms[k]; c += v * sc[k]; d += v * ss[k]
                }
            }
            return (Float((a * a + b * b).squareRoot()), Float((c * c + d * d).squareRoot()))
        }
    }

    /// Clock recovery (a PLL that nudges toward tone transitions), NRZI decoding and HDLC.
    private final class Slicer {
        private let spaceGain: Float
        private let lp: Biquad
        var hdlc: Hdlc.Decoder!
        private var clock = 0.0
        private let stepSize: Double
        private var last = false
        private var lastBit = false
        private var quality = 0.0
        private(set) var dcd = false

        init(_ sr: Int, _ spaceGain: Float) {
            self.spaceGain = spaceGain
            lp = Biquad.lowPass(sr, 1100.0, 0.7)
            stepSize = 1200.0 / Double(sr)
        }

        func step(_ mark: Float, _ space: Float) {
            let d = lp.step(Double(mark - space * spaceGain))
            let tone = d > 0
            if tone != last {
                // A transition should land on a bit boundary (clock = 0.5 after the shift below); pull toward it.
                let err = clock - 0.5
                clock -= err * 0.3
                quality = quality * 0.98 + (abs(err) < 0.15 ? 0.02 : 0.0)
                dcd = quality > 0.4
                last = tone
            }
            clock += stepSize
            if clock >= 1.0 {
                clock -= 1.0
                // Sample in the middle of the bit: a tone change since the last bit is a 0.
                hdlc.bit(tone == lastBit)
                lastBit = tone
            }
        }
    }
}

/// A second-order IIR filter (RBJ cookbook).
public final class Biquad {
    private let b0, b1, b2, a1, a2: Double
    private var x1 = 0.0, x2 = 0.0, y1 = 0.0, y2 = 0.0

    public init(_ b0: Double, _ b1: Double, _ b2: Double, _ a1: Double, _ a2: Double) {
        self.b0 = b0; self.b1 = b1; self.b2 = b2; self.a1 = a1; self.a2 = a2
    }

    public func step(_ x: Double) -> Double {
        let y = b0 * x + b1 * x1 + b2 * x2 - a1 * y1 - a2 * y2
        x2 = x1; x1 = x; y2 = y1; y1 = y
        return y
    }

    public static func bandPass(_ sr: Int, _ f: Double, _ q: Double) -> Biquad {
        let w = 2 * .pi * f / Double(sr), al = sin(w) / (2 * q), a0 = 1 + al
        return Biquad(al / a0, 0.0, -al / a0, -2 * cos(w) / a0, (1 - al) / a0)
    }

    public static func lowPass(_ sr: Int, _ f: Double, _ q: Double) -> Biquad {
        let w = 2 * .pi * f / Double(sr), al = sin(w) / (2 * q), c = cos(w), a0 = 1 + al
        return Biquad((1 - c) / 2 / a0, (1 - c) / a0, (1 - c) / 2 / a0, -2 * c / a0, (1 - al) / a0)
    }
}
