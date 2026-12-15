import APRSCore
import CoreLocation
import Foundation
import UserNotifications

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
    /// An object or item someone placed, not a station.
    var isObject = false

    var coordinate: CLLocationCoordinate2D { .init(latitude: lat, longitude: lon) }
    var emoji: String { Symbols.emoji(table: symbolTable, symbol: symbol) }
}

/// One packet received or sent, for the packet list.
struct PacketEntry: Identifiable {
    let id = UUID()
    let time: Date
    /// "APRS-IS" for received, "TX APRS-IS" for ours.
    let via: String
    let packet: AprsPacket
    let line: String
    var outgoing: Bool { via.hasPrefix("TX") }
}

/// Runs the station: the APRS-IS link, what's been heard, messages and beacons (and later radios).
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
            if config.beaconMode != oldValue.beaconMode { location.setFast(config.beaconMode == "smart") }
        }
    }

    private(set) var isState: LinkState = .off
    private(set) var packets: [PacketEntry] = []
    private(set) var stations: [String: Station] = [:]
    /// Connection events, newest first.
    private(set) var log: [String] = []

    private(set) var book = MessageBook.load()
    /// The conversation on screen, so its new messages count as read and don't notify.
    var openPeer: String?
    /// A conversation to bring up (a tapped notification); the UI clears it.
    var showPeer: String?

    private(set) var lastBeacon: Date?
    private var lastBeaconCourse: Double?
    private var lastQueryAnswer = Date.distantPast

    let location = LocationProvider()

    private var link: AprsIsLink?
    private var lastFilter = ""
    private var lastLineAt = Date()
    private var retry: Task<Void, Never>?
    private var ticker: Task<Void, Never>?
    private var started = false

    static let maxPackets = 1000
    static let software = "APRSpp-iOS"
    static var version: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0" }

    var myCall: String { config.callsign.uppercased() }
    /// Sending is on and the callsign can log in with a passcode.
    var canSend: Bool { config.transmit && Aprs.isValidCall(config.callsign) }
    /// The server accepted our passcode, so what we send goes out.
    var isVerified: Bool { isState == .connected(verified: true) }

    func start() {
        guard !started else { return }
        started = true
        location.setFast(config.beaconMode == "smart")
        location.onUpdate = { [weak self] loc in
            self?.updateFilter()
            self?.checkSmartBeacon(loc)
        }
        location.start()
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge]) { _, _ in }
        reconnect()
        ticker = Task { [weak self] in
            var n = 0
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard let self else { return }
                n += 1
                self.pump()
                if n % 15 == 0 { self.checkTimedBeacon() }
                // The server sends a comment line every 20 s or so; silence for much longer means the link is
                // dead (the app was suspended, or the network changed under it).
                if n % 30 == 0, case .connected = self.isState, Date().timeIntervalSince(self.lastLineAt) > 90 {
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

    // MARK: - Sending

    /// A frame from us. Text goes as UTF-8 (ASCII is unchanged; emoji and accents show on phones and newer radios).
    private func ourFrame(_ info: String, dest: String = Beacon.TOCALL) -> Ax25Frame {
        Ax25Frame(source: myCall, dest: dest, path: [], info: Array(info.utf8))
    }

    /// Sends on APRS-IS if we may. True if it went out.
    @discardableResult
    private func transmit(_ f: Ax25Frame) -> Bool {
        guard canSend, isVerified, let link else { return false }
        link.write(AprsIs.line(for: f))
        addPacket(PacketEntry(time: Date(), via: "TX APRS-IS", packet: Aprs.parse(f), line: AprsIs.line(for: f)))
        return true
    }

    /// Sends what the message queue says is due (every second).
    private func pump() {
        let before = book
        let tx = book.due(now: Date(), canSend: canSend && isVerified, via: "APRS-IS")
        for t in tx { transmit(ourFrame(t.info)) }
        if book != before { book.save() }
    }

    func sendMessage(to peer: String, text: String) {
        guard !text.ktTrimmed.isEmpty else { return }
        book.send(to: peer, text: text, now: Date())
        book.save()
        pump()
    }

    func retryMessage(_ id: UUID) { book.retry(id); book.save(); pump() }
    func stopMessage(_ id: UUID) { book.stop(id); book.save() }
    func markRead(_ peer: String) { book.markRead(peer); book.save(); updateBadge() }
    func deleteConversation(_ peer: String) { book.deleteThread(peer); book.save(); updateBadge() }

    // MARK: - Beacons

    /// Sends our position now. Returns why not, if it couldn't.
    @discardableResult
    func beaconNow() -> String? {
        guard canSend else { return "Set your callsign and turn on sending in Settings first." }
        guard let loc = location.last else { return "No location yet." }
        guard isVerified else { return "Not connected to APRS-IS with a verified login." }
        let course = loc.movingCourse.map { Int($0) }
        let b = Beacon.build(
            lat: loc.coordinate.latitude, lon: loc.coordinate.longitude,
            courseDeg: course, speedKnots: course == nil ? nil : loc.knots,
            altitudeM: loc.verticalAccuracy > 0 ? Int(loc.altitude) : nil,
            symbol: config.symbol, comment: config.comment, format: config.beaconFormat, micEStatus: config.micEStatus
        )
        guard transmit(ourFrame(b.info, dest: b.dest)) else { return "Couldn't send." }
        lastBeacon = Date()
        lastBeaconCourse = loc.movingCourse
        return nil
    }

    private var secondsSinceBeacon: Int { lastBeacon.map { Int(Date().timeIntervalSince($0)) } ?? Int.max / 2 }

    /// Fixed-interval beacons, and the smart beacon's slow rate when no GPS updates arrive (parked indoors).
    private func checkTimedBeacon() {
        guard canSend, isVerified else { return }
        switch config.beaconMode {
        case "fixed": if secondsSinceBeacon >= config.beaconMinutes * 60 { beaconNow() }
        case "smart": if secondsSinceBeacon >= SmartBeacon.preset(config.smartPreset).slowRate { beaconNow() }
        default: break
        }
    }

    private func checkSmartBeacon(_ loc: CLLocation) {
        guard config.beaconMode == "smart", canSend, isVerified else { return }
        let sb = SmartBeacon.preset(config.smartPreset)
        if sb.due(secondsSinceLast: secondsSinceBeacon, speedMph: loc.speedMph, course: loc.movingCourse, lastCourse: lastBeaconCourse) {
            beaconNow()
        }
    }

    /// When the next automatic beacon goes, in words.
    var beaconPlan: String {
        switch config.beaconMode {
        case "fixed": return "Every \(config.beaconMinutes) min while the app is open"
        case "smart":
            let r = SmartBeacon.preset(config.smartPreset).rate(location.last?.speedMph ?? 0)
            return "Smart: every " + (r >= 120 ? "\(r / 60) min" : "\(r) s") + " at this speed, sooner on turns"
        default: return "Only when you tap Beacon"
        }
    }

    // MARK: - Received packets

    func receive(_ frame: Ax25Frame, via: String) {
        let pkt = Aprs.parse(frame)
        addPacket(PacketEntry(time: Date(), via: via, packet: pkt, line: frame.toTnc2()))
        let src = pkt.source.uppercased()
        // Our own packets coming back: nothing to do.
        if !myCall.isEmpty && src == myCall { return }
        switch pkt.data {
        case .position(let p):
            let name = p.objectName ?? pkt.source
            if p.killed { stations[name] = nil; return }
            // Weather stations' "DDD/SSS" is wind, which the position parser took as course/speed.
            var comment = p.comment
            if p.symbol == "_", let c = p.courseDeg, let s = p.speedKnots { comment = String(format: "%03d/%03d", c, s) + comment }
            stations[name] = Station(
                id: name, lat: p.lat, lon: p.lon, symbolTable: p.symbolTable, symbol: p.symbol,
                comment: (p.emergency ? "🚨 EMERGENCY · " : "") + Aprs.tidyComment(comment, symbol: p.symbol),
                courseDeg: p.symbol == "_" ? nil : p.courseDeg, speedKnots: p.symbol == "_" ? nil : p.speedKnots,
                lastHeard: Date(), via: via, path: pkt.frame.path.joined(separator: ","), isObject: p.objectName != nil
            )
        case .message(let m) where !myCall.isEmpty && m.addressee.uppercased() == myCall:
            incoming(from: src, m, via: via)
        case .ack(let to, let id) where to.uppercased() == myCall:
            book.ack(from: src, id: id); book.save()
        case .rej(let to, let id) where to.uppercased() == myCall:
            book.rej(from: src, id: id); book.save()
        default:
            break
        }
    }

    private func incoming(from peer: String, _ m: AprsData.Message, via: String) {
        let now = Date()
        let r = book.receive(from: peer, m, via: via, now: now, viewing: openPeer == peer)
        if let ack = r.ack { transmit(ourFrame(ack)) }
        if r.positionQuery {
            let answered = config.answerQueries && canSend && now.timeIntervalSince(lastQueryAnswer) > 60
            if answered { lastQueryAnswer = now; beaconNow() }
            book.note(peer: peer, text: answered ? "📍 Asked for your position: sent it" : "📍 Asked for your position (not answered)",
                      now: now, read: openPeer == peer)
        }
        book.save()
        if let s = r.stored, openPeer != peer { notify(s) }
        updateBadge()
    }

    private func notify(_ m: ChatMessage) {
        let c = UNMutableNotificationContent()
        c.title = m.peer
        c.body = m.text
        c.sound = .default
        c.threadIdentifier = m.peer
        c.userInfo = ["peer": m.peer]
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: m.id.uuidString, content: c, trigger: nil))
    }

    private func updateBadge() {
        UNUserNotificationCenter.current().setBadgeCount(book.unread())
    }

    private func addPacket(_ e: PacketEntry) {
        packets.insert(e, at: 0)
        if packets.count > Self.maxPackets { packets.removeLast(packets.count - Self.maxPackets) }
    }

    private func note(_ text: String) {
        let stamp = Date().formatted(date: .omitted, time: .standard)
        log.insert("\(stamp)  \(text)", at: 0)
        if log.count > 200 { log.removeLast() }
    }
}

extension MessageBook {
    private static var url: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("messages.json")
    }

    static func load() -> MessageBook {
        guard let data = try? Data(contentsOf: url), let b = try? JSONDecoder().decode(MessageBook.self, from: data) else { return MessageBook() }
        return b
    }

    func save() {
        if let data = try? JSONEncoder().encode(self) { try? data.write(to: Self.url, options: .atomic) }
    }
}

extension String {
    var ktTrimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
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
