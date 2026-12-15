import APRSCore
import AVFoundation
import Foundation

/// Software 1200-baud modem over a sound card (a Digirig, another USB audio interface, or a headset adapter), the way
/// APRS++'s AudioModemLink works. Receives continuously; transmits after the channel has been quiet.
/// iOS gives apps no access to the Digirig's serial port (RTS) or the CM108's GPIO, so the radio is keyed by its own
/// VOX, or by the Digirig Lite's VOX circuit with a tone on the right channel.
final class AudioModem {
    enum Ptt: String, CaseIterable, Codable {
        case vox, voxTone
        var label: String { self == .vox ? "Radio's VOX" : "Digirig Lite VOX (tone on the right channel)" }
    }

    private let engine = AVAudioEngine()
    private let player = AVAudioPlayerNode()
    private let ptt: Ptt
    private let txDelayMs: Int
    private let txLevel: Float
    private let onFrame: @MainActor (Ax25Frame) -> Void
    private let onInfo: @MainActor (String) -> Void
    private let lock = NSLock()
    private var demod: AfskDemodulator?
    private var sampleRate = 48000.0
    private var outFormat: AVAudioFormat?
    private var queue: [[Float]] = []
    private var sending = false
    private(set) var running = false

    init(ptt: Ptt, txDelayMs: Int, txLevel: Float, onFrame: @escaping @MainActor (Ax25Frame) -> Void, onInfo: @escaping @MainActor (String) -> Void) {
        self.ptt = ptt; self.txDelayMs = txDelayMs; self.txLevel = txLevel; self.onFrame = onFrame; self.onInfo = onInfo
    }

    /// Input level 0…1 for the meter, and whether a packet is being heard right now.
    var level: Float { lock.withLock { demod?.level ?? 0 } }
    var busy: Bool { lock.withLock { demod?.busy ?? false } }

    /// The audio route in use, e.g. "USB Audio Device → USB Audio Device".
    var route: String {
        let r = AVAudioSession.sharedInstance().currentRoute
        return (r.inputs.first?.portName ?? "no input") + " → " + (r.outputs.first?.portName ?? "no output")
    }

    var usbConnected: Bool { AVAudioSession.sharedInstance().availableInputs?.contains { $0.portType == .usbAudio } ?? false }

    func start() throws {
        let s = AVAudioSession.sharedInstance()
        // Measurement mode: no voice processing, automatic gain or noise suppression on the packet audio.
        try s.setCategory(.playAndRecord, mode: .measurement, options: [.mixWithOthers])
        if let usb = s.availableInputs?.first(where: { $0.portType == .usbAudio }) { try? s.setPreferredInput(usb) }
        try s.setPreferredSampleRate(48000)
        try s.setActive(true)

        let input = engine.inputNode
        let inFormat = input.outputFormat(forBus: 0)
        guard inFormat.sampleRate > 0, inFormat.channelCount > 0 else { throw ModemError("No audio input (microphone permission, or the interface isn't plugged in)") }
        sampleRate = inFormat.sampleRate
        let d = AfskDemodulator(sampleRate: Int(sampleRate)) { [weak self] bytes in
            guard let self, let f = Ax25Frame.decode(bytes) else { return }
            let cb = self.onFrame
            Task { @MainActor in cb(f) }
        }
        lock.withLock { demod = d }
        input.installTap(onBus: 0, bufferSize: 2048, format: inFormat) { [weak self] buf, _ in
            guard let self, let ch = buf.floatChannelData?[0] else { return }
            let n = Int(buf.frameLength)
            let samples = UnsafeBufferPointer(start: ch, count: n)
            self.lock.withLock { self.demod?.feed(samples) }
        }

        let channels: AVAudioChannelCount = ptt == .voxTone ? 2 : 1
        guard let fmt = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: channels) else { throw ModemError("Unsupported audio format") }
        outFormat = fmt
        engine.attach(player)
        engine.connect(player, to: engine.mainMixerNode, format: fmt)
        try engine.start()
        player.play()
        running = true
        let text = "Audio modem on \(route), \(Int(sampleRate)) Hz, PTT: \(ptt.label)" + (usbConnected ? "" : " (no USB audio interface found)")
        let info = onInfo
        Task { @MainActor in info(text) }
    }

    func stop() {
        running = false
        engine.inputNode.removeTap(onBus: 0)
        player.stop()
        engine.stop()
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    func send(_ frame: Ax25Frame) throws {
        guard running else { throw ModemError("Audio modem not running") }
        let audio = AfskModulator(sampleRate: Int(sampleRate), amplitude: txLevel).modulate(try frame.encode(), txDelayMs: txDelayMs)
        enqueue(audio)
    }

    /// A 3-second test signal (alternating tones) for setting the transmit level. Transmits!
    func testTone() {
        guard running else { return }
        let sr = Int(sampleRate), n = sr * 3
        enqueue((0..<n).map { i in txLevel * Float(sin(2 * .pi * Double((i / (sr / 4)) % 2 == 0 ? 1200 : 2200) * Double(i) / Double(sr))) })
    }

    private func enqueue(_ audio: [Float]) {
        let start = lock.withLock { () -> Bool in
            queue.append(audio)
            if sending { return false }
            sending = true
            return true
        }
        if start { Task.detached { await self.transmitLoop() } }
    }

    /// Waits for a quiet channel (up to 10 s, plus a random slot against collisions), then plays the packet.
    private func transmitLoop() async {
        while running {
            guard let audio = lock.withLock({ queue.isEmpty ? nil : queue.removeFirst() }) else { break }
            var waited = 0
            while busy && waited < 10_000 { try? await Task.sleep(for: .milliseconds(100)); waited += 100 }
            try? await Task.sleep(for: .milliseconds(Int.random(in: 0...300)))
            guard let fmt = outFormat, let buf = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: AVAudioFrameCount(audio.count)) else { continue }
            buf.frameLength = AVAudioFrameCount(audio.count)
            audio.withUnsafeBufferPointer { src in buf.floatChannelData![0].update(from: src.baseAddress!, count: audio.count) }
            if fmt.channelCount == 2 {
                // Digirig Lite VOX: a tone on the right channel keys its VOX circuit while the packet plays on the left.
                let r = buf.floatChannelData![1]
                for i in 0..<audio.count { r[i] = 0.8 * Float(sin(2 * .pi * 1000 * Double(i) / sampleRate)) }
            }
            await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
                player.scheduleBuffer(buf, completionCallbackType: .dataPlayedBack) { _ in c.resume() }
            }
        }
        lock.withLock { sending = false }
        // A packet queued while we were finishing.
        if lock.withLock({ !queue.isEmpty && !sending }) { lock.withLock { sending = true }; await transmitLoop() }
    }
}

struct ModemError: Error, CustomStringConvertible {
    let description: String
    init(_ d: String) { description = d }
}
