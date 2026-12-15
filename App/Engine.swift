import APRSCore
import CoreLocation
import Foundation

/// A station (or object) last heard, as the map shows it.
struct Station: Identifiable, Equatable {
    /// The object's name, or the sender's callsign.
    let id: String
    var lat: Double
    var lon: Double
    var symbolTable: Character
    var symbol: Character
    var comment: String
    var courseDeg: Int?
    var speedKnots: Int?
    var lastHeard: Date
    var via: String
    var path: String

    var coordinate: CLLocationCoordinate2D { .init(latitude: lat, longitude: lon) }
    var emoji: String { Symbols.emoji(table: symbolTable, symbol: symbol) }
}

/// One received packet, for the packet list.
struct PacketEntry: Identifiable {
    let id = UUID()
    let time: Date
    let via: String
    let packet: AprsPacket
    let line: String
}

/// Runs the station: the APRS-IS link, what's been heard, and (later) radios, beacons and messages.
/// APRS++ keeps all of this in its Engine; this one grows a piece at a time.
@MainActor @Observable
final class Engine {
    enum LinkState: Equatable {
        case off
        case connecting
        case connected(verified: Bool?)
        case failed(String)

        var label: String {
            switch self {
            case .off: return "Off"
            case .connecting: return "Connecting…"
            case .connected(nil): return "Connected"
            case .connected(true): return "Connected (verified)"
            case .connected(false): return "Connected (receive only)"
            case .failed(let why): return "Not connected: \(why)"
            }
        }
    }

    var config = Config.load() {
        didSet {
            guard config != oldValue else { return }
            config.save()
            if !config.sameLink(as: oldValue) { reconnect() } else { updateFilter() }
        }
    }

    private(set) var isState: LinkState = .off
    private(set) var packets: [PacketEntry] = []
    private(set) var stations: [String: Station] = [:]
    /// Connection events, newest first.
    private(set) var log: [String] = []

    let location = LocationProvider()

    private var link: AprsIsLink?
    private var lastFilter = ""
    private var lastLineAt = Date()
    private var retry: Task<Void, Never>?
    private var watchdog: Task<Void, Never>?
    private var started = false

    static let maxPackets = 1000
    static let software = "APRSpp-iOS"
    static var version: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0" }

    func start() {
        guard !started else { return }
        started = true
        location.onUpdate = { [weak self] _ in self?.updateFilter() }
        location.start()
        reconnect()
        // The server sends a comment line every 20 s or so; silence for much longer means the link is dead
        // (the app was suspended, or the network changed under it).
        watchdog = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(30))
                guard let self else { return }
                if case .connected = self.isState, Date().timeIntervalSince(self.lastLineAt) > 90 {
                    self.note("APRS-IS: no data for 90 s, reconnecting")
                    self.reconnect()
                }
            }
        }
    }

    /// Back in the foreground: a link that died while suspended is replaced straight away.
    func becameActive() {
        guard started else { return }
        switch isState {
        case .failed: reconnect()
        case .connected where Date().timeIntervalSince(lastLineAt) > 60: reconnect()
        default: break
        }
    }

    // MARK: - APRS-IS

    func reconnect() {
        retry?.cancel()
        link?.close()
        link = nil
        guard config.aprsIs else { isState = .off; return }
        isState = .connecting
        let filter = currentFilter()
        lastFilter = filter
        let login = AprsIs.login(callsign: config.callsign, software: Self.software, version: Self.version, filter: filter)
        let server = config.server.isEmpty ? AprsIs.defaultServer : config.server
        var me: AprsIsLink?
        let l = AprsIsLink(
            server: server,
            onReady: { [weak self] in Task { @MainActor in
                guard let self, self.link === me else { return }
                self.lastLineAt = Date()
                self.isState = .connected(verified: nil)
                self.note("APRS-IS: connected to \(server), filter \(filter)")
            } },
            onLine: { [weak self] line in Task { @MainActor in
                guard let self, self.link === me else { return }
                self.handle(line)
            } },
            onClose: { [weak self] why in Task { @MainActor in
                guard let self, self.link === me else { return }
                self.link = nil
                self.isState = .failed(why)
                self.note("APRS-IS: \(why)")
                self.scheduleRetry()
            } }
        )
        me = l
        link = l
        l.start(login: login)
    }

    private func scheduleRetry() {
        retry?.cancel()
        retry = Task { [weak self] in
            try? await Task.sleep(for: .seconds(15))
            guard !Task.isCancelled, let self, case .failed = self.isState else { return }
            self.reconnect()
        }
    }

    private func currentFilter() -> String {
        let loc = location.last?.coordinate
        return AprsIs.filter(callsign: config.callsign, lat: loc?.latitude, lon: loc?.longitude, rangeKm: config.rangeKm)
    }

    /// Tells the server about a new position or range, on the open connection.
    private func updateFilter() {
        guard case .connected = isState, let link else { return }
        let f = currentFilter()
        guard f != lastFilter else { return }
        lastFilter = f
        link.write("#filter \(f)")
        note("APRS-IS: filter \(f)")
    }

    private func handle(_ line: String) {
        lastLineAt = Date()
        switch AprsIs.classify(line) {
        case .logresp(let verified, let text):
            isState = .connected(verified: verified)
            note("APRS-IS: \(text)")
            // The phone's position may have arrived while the link was being set up.
            updateFilter()
        case .frame(let f):
            receive(f, via: "APRS-IS")
        case .comment, .junk:
            break
        }
    }

    // MARK: - Received packets

    func receive(_ frame: Ax25Frame, via: String) {
        let pkt = Aprs.parse(frame)
        packets.insert(PacketEntry(time: Date(), via: via, packet: pkt, line: frame.toTnc2()), at: 0)
        if packets.count > Self.maxPackets { packets.removeLast(packets.count - Self.maxPackets) }
        if case .position(let p) = pkt.data {
            let name = p.objectName ?? pkt.source
            if p.killed { stations[name] = nil; return }
            stations[name] = Station(
                id: name, lat: p.lat, lon: p.lon, symbolTable: p.symbolTable, symbol: p.symbol,
                comment: Aprs.tidyComment(p.comment, symbol: p.symbol), courseDeg: p.courseDeg, speedKnots: p.speedKnots,
                lastHeard: Date(), via: via, path: pkt.frame.path.joined(separator: ",")
            )
        }
    }

    private func note(_ text: String) {
        let stamp = Date().formatted(date: .omitted, time: .standard)
        log.insert("\(stamp)  \(text)", at: 0)
        if log.count > 200 { log.removeLast() }
    }
}

extension AprsData {
    /// One line for the packet list.
    var summary: String {
        switch self {
        case .position(let p):
            let name = p.objectName.map { "Object \($0): " } ?? ""
            let at = String(format: "%.4f, %.4f", p.lat, p.lon)
            let c = Aprs.tidyComment(p.comment, symbol: p.symbol)
            return name + Symbols.emoji(table: p.symbolTable, symbol: p.symbol) + " " + at + (c.isEmpty ? "" : " · " + c)
        case .message(let m): return "→ \(m.addressee): \(m.text)"
        case .ack(let to, let id): return "ack \(id) → \(to)"
        case .rej(let to, let id): return "rej \(id) → \(to)"
        case .status(let s): return "Status: \(s)"
        case .other(let s): return s
        }
    }
}
