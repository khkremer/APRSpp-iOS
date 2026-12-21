import Foundation

/// The protocol side of a link to a radio or TNC over Bluetooth LE (APRS++'s RadioLink): KISS, or the radio's own
/// protocol (BTECH UV-PRO, Radioddity GA-5WB, Vero VR-N76 and relatives). The transport (CoreBluetooth in the app)
/// hands over what arrives and sends what [write] gives it; this side frames, reassembles and keeps the
/// one-request-at-a-time conversation with the radio.
@MainActor
public final class RadioLink {
    public enum Mode: String, Codable, Sendable {
        /// Packets only, KISS-framed (a TNC, or the radio with its KISS TNC on).
        case kiss
        /// The radio's own protocol (KISS TNC off): packets plus settings, channels, battery and GPS.
        case benshi
    }

    public let mode: Mode
    /// Sends to the transport. KISS: the KISS-framed bytes (the transport splits them to fit). Radio protocol: one
    /// bare message (group, command, body) per call, which is one BLE write.
    private let write: ([UInt8]) -> Void

    public var onFrame: (Ax25Frame) -> Void = { _ in }
    public var onInfo: (String) -> Void = { _ in }
    /// Radio-protocol events other than received packets: (event type, payload after the type byte).
    public var onEvent: (Int, [UInt8]) -> Void = { _, _ in }
    /// Radio protocol: the channel to send packets on (HTCommander uses the current channel), or nil for none.
    public var txChannel: () -> Int? = { nil }
    /// Radio protocol: true while the radio hears a signal or is transmitting, so we wait before sending.
    public var channelBusy: () -> Bool = { false }

    private let kiss = Kiss.Decoder()
    private let joiner = Benshi.Reassembler()
    /// Waiting requests by command, each with a token so a stale timeout can't end a later request.
    private var pending: [Int: (token: Int, c: CheckedContinuation<[UInt8]?, Never>)] = [:]
    private var nextToken = 0
    private var requestBusy = false
    private var requestWaiters: [CheckedContinuation<Void, Never>] = []
    private var outbox: [[UInt8]] = []
    private var sending = false
    private var toldAboutStatus = false
    public private(set) var closed = false

    /// Bytes received, for diagnostics.
    public private(set) var received = 0

    public init(mode: Mode, write: @escaping ([UInt8]) -> Void) {
        self.mode = mode
        self.write = write
    }

    // MARK: - Receiving

    /// One notification from the transport.
    public func receive(_ data: [UInt8]) {
        received += data.count
        switch mode {
        case .kiss:
            for f in kiss.feed(data) {
                // Data frames on any port; command frames (low nibble set) aren't packets.
                guard let first = f.first, first & 0x0F == 0 else { continue }
                if let frame = Ax25Frame.decode(Array(f.dropFirst())) { onFrame(frame) }
                else { onInfo("TNC sent a frame that isn't AX.25: " + hex(Array(f.prefix(48)))) }
            }
        case .benshi:
            // Over BLE each notification is one bare message.
            guard let m = Benshi.parseBare(data), m.group == Benshi.GROUP_BASIC else { return }
            if m.isReply {
                pending.removeValue(forKey: m.command)?.c.resume(returning: m.body)
            } else if m.command == Benshi.EVENT_NOTIFICATION, let type = m.body.first {
                if Int(type) == Benshi.EVENT_DATA_RXD {
                    if let ax = joiner.feed(m.body) {
                        if let frame = Ax25Frame.decode(ax) { onFrame(frame) }
                        else { onInfo("Radio passed on data that isn't AX.25: " + hex(Array(ax.prefix(48)))) }
                    }
                } else {
                    onEvent(Int(type), Array(m.body.dropFirst()))
                }
            }
        }
    }

    // MARK: - Requests (radio protocol)

    /// Asks the radio something and waits for the reply body (status byte first), or nil after [timeout].
    /// Replies carry no sequence number, so requests go one at a time.
    public func request(_ command: Int, _ body: [UInt8] = [], timeout: Duration = .seconds(3)) async -> [UInt8]? {
        guard mode == .benshi, !closed else { return nil }
        await acquire()
        defer { release() }
        guard !closed else { return nil }
        nextToken += 1
        let token = nextToken
        return await withCheckedContinuation { (c: CheckedContinuation<[UInt8]?, Never>) in
            pending[command] = (token, c)
            write(Array(Benshi.frame(command, body).dropFirst(4)))
            Task { [weak self] in
                try? await Task.sleep(for: timeout)
                guard let self, let p = self.pending[command], p.token == token else { return }
                self.pending[command] = nil
                p.c.resume(returning: nil)
            }
        }
    }

    private func acquire() async {
        if !requestBusy { requestBusy = true; return }
        await withCheckedContinuation { requestWaiters.append($0) }
    }

    private func release() {
        if requestWaiters.isEmpty { requestBusy = false } else { requestWaiters.removeFirst().resume() }
    }

    /// Asks the radio to send events (status changes and received packets), as APRS++ does when the link opens
    /// (Links.kt). No reply is awaited.
    public func registerForEvents() {
        guard mode == .benshi, !closed else { return }
        write(Array(Benshi.frame(Benshi.REGISTER_NOTIFICATION, [UInt8(Benshi.EVENT_HT_STATUS_CHANGED)]).dropFirst(4)))
    }

    /// Asks [command] and returns the reply's data (after the status byte) when the status is success.
    public func ask(_ command: Int, _ body: [UInt8] = []) async -> [UInt8]? {
        guard let r = await request(command, body), r.first == 0 else { return nil }
        return Array(r.dropFirst())
    }

    // MARK: - Sending packets

    /// Sends a packet in the link's mode.
    public func send(_ frame: Ax25Frame) throws {
        let ax = try frame.encode()
        switch mode {
        case .kiss: write(Kiss.encode(ax))
        case .benshi:
            outbox.append(ax)
            if !sending { sending = true; Task { await sendLoop() } }
        }
    }

    /// Radio protocol, the way HTCommander does it: waits (up to 10 s) for a clear channel, then sends every piece in
    /// turn, each after the radio's reply to the one before. The reply's status is ignored: the UV-PRO (firmware 150)
    /// answers INCORRECT_STATE (6) yet transmits the packet, and stopping on it sent half packets. Only no answer at
    /// all stops a packet. Whether it really got out shows when a digipeater repeats it.
    private func sendLoop() async {
        defer { sending = false }
        while !outbox.isEmpty && !closed {
            let ax = outbox.removeFirst()
            var waited = 0
            while channelBusy() && waited < 10_000 { try? await Task.sleep(for: .milliseconds(200)); waited += 200 }
            let ch = txChannel()
            for body in Benshi.dataFragments(ax, channel: ch) {
                guard let r = await request(Benshi.HT_SEND_DATA, body), let st = r.first else {
                    onInfo("Radio didn't answer while sending a packet")
                    break
                }
                if st != 0 && !toldAboutStatus {
                    toldAboutStatus = true
                    onInfo("Radio answers \(Benshi.statusName(Int(st))) when sending (channel \(ch.map { String($0 + 1) } ?? "not given")); "
                           + "it still transmits, so the app carries on. A digipeater repeating you confirms it.")
                }
            }
        }
    }

    /// Ends the link: waiting requests get nil.
    public func close() {
        closed = true
        outbox.removeAll()
        for p in pending.values { p.c.resume(returning: nil) }
        pending.removeAll()
        for w in requestWaiters { w.resume() }
        requestWaiters.removeAll()
    }

    private func hex(_ b: [UInt8]) -> String { b.map { String(format: "%02X", $0) }.joined(separator: " ") }
}

/// What the radio told us about itself (radio protocol only).
public struct RadioInfo: Equatable, Sendable {
    public var dev: DevInfo?
    public var settings: RadioSettings?
    public var bss: BssInfo?
    public var status: RadioStatus?
    public var batteryPct: Int?
    public var channels: [RadioChannel] = []
    public var position: RadioPosition?
    public var loading = true

    public init() {}

    /// The channel APRS goes out on: the chosen data channel, or the current one.
    public var aprsChannel: RadioChannel? {
        guard let id = settings?.dataChannel ?? status?.channel ?? settings?.channelA else { return nil }
        return channels.first { $0.id == id }
    }
}
