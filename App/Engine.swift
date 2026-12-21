import APRSCore
import AVFoundation
import CoreLocation
import Foundation
import UIKit
import UserNotifications
import WidgetKit

/// A station (or object) last heard, as the map shows it.
struct Station: Identifiable, Equatable, Codable {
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
    /// When our own radio last heard it without a digipeater. Kept apart from [path], which an internet copy replaces.
    var directAt: Date?

    /// Heard direct, by the same half-hour rule as "RF" (Engine.mergeVia): later packets that came another way
    /// don't hide it at once.
    var heardDirect: Bool { !isObject && via == "RF" && directAt.map { lastHeard.timeIntervalSince($0) < 1800 } == true }

    var coordinate: CLLocationCoordinate2D { .init(latitude: lat, longitude: lon) }
    var emoji: String { Symbols.emoji(table: symbolTable, symbol: symbol) }
    var isWeather: Bool { symbol == "_" }
    var location: CLLocation { CLLocation(latitude: lat, longitude: lon) }

    init(id: String, lat: Double, lon: Double, symbolTable: Character, symbol: Character, comment: String, courseDeg: Int?,
         speedKnots: Int?, lastHeard: Date, via: String, path: String, isObject: Bool = false, directAt: Date? = nil) {
        self.id = id; self.lat = lat; self.lon = lon; self.symbolTable = symbolTable; self.symbol = symbol; self.comment = comment
        self.courseDeg = courseDeg; self.speedKnots = speedKnots; self.lastHeard = lastHeard; self.via = via; self.path = path
        self.isObject = isObject; self.directAt = directAt
    }

    private enum CodingKeys: String, CodingKey { case id, lat, lon, symbolTable, symbol, comment, courseDeg, speedKnots, lastHeard, via, path, isObject, directAt }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        lat = try c.decode(Double.self, forKey: .lat)
        lon = try c.decode(Double.self, forKey: .lon)
        symbolTable = (try c.decode(String.self, forKey: .symbolTable)).first ?? "/"
        symbol = (try c.decode(String.self, forKey: .symbol)).first ?? "/"
        comment = try c.decode(String.self, forKey: .comment)
        courseDeg = try c.decodeIfPresent(Int.self, forKey: .courseDeg)
        speedKnots = try c.decodeIfPresent(Int.self, forKey: .speedKnots)
        lastHeard = try c.decode(Date.self, forKey: .lastHeard)
        via = try c.decode(String.self, forKey: .via)
        path = try c.decode(String.self, forKey: .path)
        isObject = try c.decodeIfPresent(Bool.self, forKey: .isObject) ?? false
        directAt = try c.decodeIfPresent(Date.self, forKey: .directAt)
        // History from before directAt: only a path without a q construct came from our radio.
        if directAt == nil, via == "RF", !path.contains("qA"), Path.route(path).direct { directAt = lastHeard }
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id); try c.encode(lat, forKey: .lat); try c.encode(lon, forKey: .lon)
        try c.encode(String(symbolTable), forKey: .symbolTable); try c.encode(String(symbol), forKey: .symbol)
        try c.encode(comment, forKey: .comment); try c.encodeIfPresent(courseDeg, forKey: .courseDeg)
        try c.encodeIfPresent(speedKnots, forKey: .speedKnots); try c.encode(lastHeard, forKey: .lastHeard)
        try c.encode(via, forKey: .via); try c.encode(path, forKey: .path); try c.encode(isObject, forKey: .isObject)
        try c.encodeIfPresent(directAt, forKey: .directAt)
    }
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
            // After Quit nothing reconnects until Start.
            if !stopped {
                if !config.sameLink(as: oldValue) { reconnect() } else { updateFilter() }
                if !config.sameRadio(as: oldValue) { restartRadio() }
            }
            if config.radioDataChannel != oldValue.radioDataChannel, let l = radioLink { Task { await applyDataChannel(l) } }
            if config.beaconMode != oldValue.beaconMode || config.emergency != oldValue.emergency {
                location.setFast(config.beaconMode == "smart" || config.emergency)
            }
            if config.keepRunning != oldValue.keepRunning && !stopped { location.setBackground(config.keepRunning) }
            if config.retryStepS != oldValue.retryStepS || config.maxTries != oldValue.maxTries { applyRetries() }
            if config.units != oldValue.units { Units.shared.metric = Units.resolve(config.units) }
        }
    }

    private(set) var isState: LinkState = .off
    private(set) var packets: [PacketEntry] = []
    private(set) var stations: [String: Station] = [:]
    /// Status texts (">…") by station.
    private(set) var statuses: [String: String] = [:]
    /// Positions over the last day, weather and telemetry reports, telemetry descriptions.
    private(set) var tracks: [String: [TrackPoint]] = [:]
    private(set) var weather: [String: [WeatherRow]] = [:]
    private(set) var telemetry: [String: [TelemetryRow]] = [:]
    private(set) var telemetryMeta: [String: TelemetryMeta] = [:]
    private var historyDirty = false
    /// A station to show on the map (from a station page or the Stations list).
    var mapFocus: String?
    /// Connection events, newest first.
    private(set) var log: [String] = []

    private(set) var book = MessageBook.load()
    /// The conversation on screen, so its new messages count as read and don't notify.
    var openPeer: String?
    /// A conversation to bring up (a tapped notification); the UI clears it.
    var showPeer: String?

    private(set) var lastBeacon: Date?
    /// Digipeaters heard repeating our last beacon.
    private(set) var heardBy: [String] = []
    private var lastBeaconCourse: Double?
    private var lastQueryAnswer = Date.distantPast

    let location = LocationProvider()
    let bluetooth = Bluetooth()

    enum RadioState: Equatable {
        case off, noRadio, bluetoothOff, connecting, waiting, connected
        case reconnecting(String)

        var label: String {
            switch self {
            case .off: return "Off"
            case .noRadio: return "No radio chosen"
            case .bluetoothOff: return "Bluetooth is off or not allowed"
            case .connecting: return "Connecting…"
            case .waiting: return "Waiting for the radio (on and in range?)"
            case .connected: return "Connected"
            case .reconnecting(let why): return "Reconnecting: \(why)"
            }
        }
    }

    private(set) var radioState: RadioState = .off
    /// What the radio said about itself (radio protocol only).
    private(set) var radioInfo: RadioInfo?
    private var radioLink: RadioLink?
    private var radioRetry: Task<Void, Never>?
    private var radioWait: Double = 5

    private var link: AprsIsLink?
    private var lastFilter = ""
    private var lastLineAt = Date()
    private var retry: Task<Void, Never>?
    private var ticker: Task<Void, Never>?
    private var started = false

    /// After Quit (APRS++ 1.0.10): radio, internet, GPS, beacons and retries are off until Start, and the app
    /// shows a stopped screen. iOS apps can't close themselves; left like this, iOS suspends the app with nothing
    /// running. The next launch starts normally, as on Android.
    private(set) var stopped = false
    /// Show "Quit APRS++?" (the power button, Settings): quitting always asks first.
    var askQuit = false

    /// The app is on screen (scene active); set by the app. For the memory log, and the map draws nothing while false.
    var appActive = true
    @ObservationIgnored private var locationCount = 0
    @ObservationIgnored private var memLast = (mb: 0, loc: 0, rf: 0, inet: 0, map: 0, mapBg: 0)
    @ObservationIgnored private var memWarned = false

    static let maxPackets = 3000
    nonisolated static let maxTrackPoints = 2000
    static let trackMinGap: TimeInterval = 15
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
        loadHistory()
        applyRetries()
        Units.shared.metric = Units.resolve(config.units)
        NotificationCenter.default.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main) { [weak self] n in
            let reason = (n.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt).flatMap(AVAudioSession.RouteChangeReason.init)
            guard reason == .newDeviceAvailable || reason == .oldDeviceUnavailable else { return }
            Task { @MainActor in self?.audioRouteChanged() }
        }
        location.setFast(config.beaconMode == "smart" || config.emergency)
        location.setBackground(config.keepRunning)
        location.onUpdate = { [weak self] loc in
            guard let self else { return }
            self.locationCount += 1
            // The spot set on the map wins; the radio's GPS, when it's the source and has a fresh fix, too.
            guard self.config.positionSource == "phone" || (self.config.positionSource == "radio" && !self.radioFixFresh) else { return }
            self.updateFilter()
            self.checkSmartBeacon(loc)
        }
        location.start()
        bluetooth.onStateChange = { [weak self] in
            // Bluetooth became ready (or was switched on again): connect if we should be and aren't.
            guard let self, !self.stopped, self.config.radioOn, self.radioLink == nil else { return }
            self.restartRadio()
        }
        restartRadio()
        #if DEBUG
        let screenshots = ProcessInfo.processInfo.arguments.contains("-screenshots")   // no permission prompt over them
        #else
        let screenshots = false
        #endif
        if !screenshots { UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge]) { _, _ in } }
        #if DEBUG
        // "-show stations" opens a screen at launch, like an aprspp://show/… link (screenshots; no "Open in" prompt).
        let args = ProcessInfo.processInfo.arguments
        if let i = args.firstIndex(of: "-show"), i + 1 < args.count {
            let s = args[i + 1]
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(2))
                self.open(url: URL(string: "aprspp://show/" + s)!)
            }
        }
        #endif
        reconnect()
        startTicker()
    }

    private func startTicker() {
        ticker?.cancel()
        ticker = Task { [weak self] in
            var n = 0
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard let self else { return }
                n += 1
                self.pump()
                if n % 60 == 0 { self.saveHistory() }
                if n % 60 == 0, self.appActive { self.screenMinute += 1 }
                if n % 5 == 0 { self.updateWidget(); self.memoryCheck(minute: n % 60 == 0) }
                if n % 15 == 0 { self.checkTimedBeacon(); self.objectTick() }
                // The server sends a comment line every 20 s or so; silence for much longer means the link is
                // dead (the app was suspended, or the network changed under it).
                if n % 30 == 0, case .connected = self.isState, Date().timeIntervalSince(self.lastLineAt) > 90 {
                    self.note("APRS-IS: no data for 90 s, reconnecting")
                    self.reconnect()
                }
            }
        }
    }

    // MARK: - Quit (APRS++ 1.0.10)

    /// Messages not delivered yet: they wait through Quit and go out after Start.
    var pendingCount: Int { book.messages.filter(\.pending).count }

    /// Stops everything: radio, internet, GPS, beacons, retries. An emergency beacon is ended first (with a
    /// normal beacon, given a moment to go out), as upstream does, so it doesn't come back on at the next start.
    func quit() {
        guard !stopped else { return }
        let wasEmergency = config.emergency
        if wasEmergency { setEmergency(false) }
        Task { @MainActor [weak self] in
            if wasEmergency { try? await Task.sleep(for: .seconds(2)) }
            self?.shutDown()
        }
    }

    private func shutDown() {
        guard !stopped else { return }
        stopped = true
        ticker?.cancel(); ticker = nil
        retry?.cancel(); retry = nil
        link?.close(); link = nil
        isState = .off
        radioRetry?.cancel(); radioRetry = nil
        closeRadio()
        stopModem()
        radioState = .off
        location.stop()
        saveHistory(force: true)
        book.save()
        updateWidget()
        note("Quit: radio, internet, GPS and beacons stopped")
        MemoryLog.write("quit  mem \(MemoryLog.footprintMB()) MB")
    }

    /// Start after Quit.
    func resume() {
        guard stopped else { return }
        stopped = false
        note("Started again")
        MemoryLog.write("start again")
        location.setBackground(config.keepRunning)
        location.start()
        restartRadio()
        reconnect()
        startTicker()
    }

    /// Back in the foreground: a link that died while suspended is replaced straight away.
    func becameActive() {
        guard started, !stopped else { return }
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
        let loc = myPosition?.coordinate
        // b/ follows friends wherever they are.
        return AprsIs.filter(callsign: config.callsign, lat: loc?.latitude, lon: loc?.longitude, rangeKm: config.rangeKm,
                             friends: friends.map { ($0.call, $0.exact) })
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

    // MARK: - Radio (Bluetooth LE)

    func restartRadio() {
        radioRetry?.cancel()
        // The same radio again (after a drop, or the connection iOS restored at relaunch): keep the Bluetooth
        // side, connect(id:mode:) carries on with it.
        let same = config.radioOn && config.radioKind == "bluetooth" && bluetooth.currentId != nil && bluetooth.currentId == UUID(uuidString: config.radioId)
        closeRadio(keepBluetooth: same)
        stopModem()
        guard config.radioOn else { radioState = .off; return }
        if config.radioKind == "audio" { startModem(); return }
        guard let id = UUID(uuidString: config.radioId) else { radioState = .noRadio; return }
        bluetooth.activate()
        switch bluetooth.state {
        case .poweredOn: break
        // Still starting up: onStateChange calls back.
        case .unknown, .resetting: radioState = .connecting; return
        default: radioState = .bluetoothOff; return
        }
        radioState = .connecting
        bluetooth.onReady = { [weak self] in self?.radioReady() }
        bluetooth.onData = { [weak self] bytes in self?.radioLink?.receive(bytes) }
        bluetooth.onClosed = { [weak self] why in self?.radioClosed(why) }
        if !bluetooth.connect(id: id, mode: config.radioProtocol) {
            radioState = .noRadio
            note("Radio: this phone doesn't know \(config.radioName) any more; choose it again")
            return
        }
        // After a few seconds without a connection, say we're waiting for the radio rather than "connecting".
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(8))
            guard let self, self.radioState == .connecting, self.bluetooth.waiting else { return }
            self.radioState = .waiting
        }
    }

    private func closeRadio(keepBluetooth: Bool = false) {
        bluetooth.onClosed = nil
        if !keepBluetooth { bluetooth.disconnect() }
        radioLink?.close()
        radioLink = nil
        radioInfo = nil
    }

    private func radioReady() {
        let bt = bluetooth
        let link = RadioLink(mode: config.radioProtocol) { bytes in bt.write(bytes) }
        link.onFrame = { [weak self] f in self?.receive(f, via: "RF") }
        link.onInfo = { [weak self] t in self?.note("Radio: \(t)") }
        link.onEvent = { [weak self] type, data in self?.radioEvent(type, data) }
        // HTCommander sends on the current channel (VFO A).
        link.txChannel = { [weak self] in self?.radioInfo?.settings?.channelA }
        link.channelBusy = { [weak self] in
            guard let st = self?.radioInfo?.status else { return false }
            return (st.rssi ?? 0) > 0 || st.inTx
        }
        radioLink = link
        radioState = .connected
        radioWait = 5
        note("Radio: connected to \(bluetooth.connectedName ?? config.radioName) (\(config.radioProtocol == .benshi ? "radio protocol" : "KISS"))")
        if config.radioProtocol == .benshi {
            // Without this the radio passes on nothing it hears (iOS port: missed until 2026-12-21).
            link.registerForEvents()
            Task { await radioSession(link) }
        }
    }

    private func radioClosed(_ why: String) {
        let wasUp = radioLink != nil
        radioLink?.close()
        radioLink = nil
        radioInfo = nil
        note("Radio: \(why)")
        guard config.radioOn else { radioState = .off; return }
        // A working connection that dropped (out of range, radio off): ask again at once. iOS holds the request
        // and connects when the radio is back, even with the app in the background, where timers don't run.
        if wasUp {
            radioWait = 5
            restartRadio()
            return
        }
        // Something went wrong while setting up (wrong service, pairing declined): wait longer each time.
        let wait = radioWait
        radioWait = min(radioWait * 2, 60)
        radioState = .reconnecting("\(why) · in \(Int(wait)) s")
        radioRetry?.cancel()
        radioRetry = Task { [weak self] in
            try? await Task.sleep(for: .seconds(wait))
            guard !Task.isCancelled else { return }
            self?.restartRadio()
        }
    }

    /// Radio protocol: reads everything once, applies the chosen APRS channel, then keeps battery and status fresh.
    private func radioSession(_ link: RadioLink) async {
        var info = RadioInfo()
        if let d = await link.ask(Benshi.GET_DEV_INFO, Benshi.DEV_INFO_BODY) { info.dev = DevInfo.parse(d) }
        if info.dev == nil { note("Radio didn't answer the device-info request; is its KISS TNC still on? (Then choose KISS.)") }
        if let d = await link.ask(Benshi.READ_SETTINGS) { info.settings = RadioSettings.parse(d) }
        if let d = await link.ask(Benshi.READ_BSS_SETTINGS, Benshi.BSS_BODY) { info.bss = BssInfo.parse(d) }
        if let d = await link.ask(Benshi.GET_HT_STATUS) { info.status = RadioStatus.parse(d) }
        info.batteryPct = await readBattery(link)
        guard radioLink === link else { return }
        radioInfo = info
        var channels: [RadioChannel] = []
        for i in 0..<min(info.dev?.channelCount ?? 0, 256) {
            if let d = await link.ask(Benshi.READ_RF_CH, [UInt8(i)]), let ch = RadioChannel.parse(d) { channels.append(ch) }
            guard radioLink === link else { return }
        }
        radioInfo?.channels = channels
        radioInfo?.loading = false
        if let dev = info.dev {
            note("Radio: firmware \(dev.softVer), \(channels.count) channels, battery \(info.batteryPct.map { "\($0)%" } ?? "?")")
        }
        await applyDataChannel(link)
        var n = 0
        while radioLink === link && !link.closed {
            try? await Task.sleep(for: .seconds(10))
            guard radioLink === link else { return }
            n += 1
            if config.positionSource == "radio" { await readRadioPosition(link) }
            guard n % 6 == 0 else { continue }
            if let pct = await readBattery(link) { radioInfo?.batteryPct = pct }
            if let d = await link.ask(Benshi.GET_HT_STATUS), let st = RadioStatus.parse(d) { radioInfo?.status = st }
            await refreshRadioSettings()
        }
    }

    /// Reads the radio's settings again: they can be changed on the radio while we're connected (KISS TNC, squelch…).
    func refreshRadioSettings() async {
        guard let link = radioLink, link.mode == .benshi, radioInfo?.settings != nil,
              let s = await link.ask(Benshi.READ_SETTINGS).flatMap(RadioSettings.parse),
              radioLink === link, radioInfo?.settings != s else { return }
        radioInfo?.settings = s
    }

    @ObservationIgnored private var radioStill = StillFilter()

    private func readRadioPosition(_ link: RadioLink) async {
        guard let r = await link.request(Benshi.GET_POSITION) else { return }
        let p = r.first == 0 ? RadioPosition.parse(Array(r.dropFirst())) : nil
        radioInfo?.position = p
        guard let p else { return }
        let speed = p.speedKmh.map { Double($0) / 3.6 } ?? -1
        radioFix = radioStill.filter(CLLocation(coordinate: CLLocationCoordinate2D(latitude: p.lat, longitude: p.lon), altitude: Double(p.altitudeM ?? 0),
                              horizontalAccuracy: Double(p.accuracyM ?? 10), verticalAccuracy: p.altitudeM == nil ? -1 : 10,
                              course: p.heading.map(Double.init) ?? -1, speed: speed, timestamp: Date()))
        updateFilter()
        if let f = radioFix { checkSmartBeacon(f) }
    }

    /// Turns the radio's GPS on or off: reads its settings, changes only the GPS field, writes them back and reads
    /// them again to check. Returns a message for the user.
    func setRadioGps(_ on: Bool) async -> String {
        guard let l = radioLink, config.radioProtocol == .benshi else { return "Needs the radio connected with the radio protocol." }
        guard let cur = await l.ask(Benshi.READ_SETTINGS).flatMap(RadioSettings.parse) else { return "Couldn't read the radio's settings; try again." }
        if cur.gpsOn == on { radioInfo?.settings = cur; return "The radio's GPS is already \(on ? "on" : "off")." }
        if cur.gpsOn { config.radioGpsSystems = cur.positioningSystem }
        let target = on ? ((1...15).contains(config.radioGpsSystems) ? config.radioGpsSystems : 7) : 0
        let want = cur.withPositioningSystem(target)
        var w = await l.request(Benshi.WRITE_SETTINGS, want.raw)
        // benlink writes the 22-byte layout; the UV-PRO reads out 26. Send what it gave us, or 22 if it refuses that.
        if w?.first != 0 && want.raw.count > RadioSettings.SIZE { w = await l.request(Benshi.WRITE_SETTINGS, Array(want.raw.prefix(RadioSettings.SIZE))) }
        guard w?.first == 0 else { return "The radio refused the change (status \(w?.first.map(String.init) ?? "none")). Nothing was changed." }
        try? await Task.sleep(for: .milliseconds(500))
        guard let after = await l.ask(Benshi.READ_SETTINGS).flatMap(RadioSettings.parse) else {
            return "Sent, but couldn't read the settings back to check. Look at the radio's GPS menu."
        }
        radioInfo?.settings = after
        let others = SettingsFields.diff(want.raw, after.raw).filter { $0.field != "positioning_system" }
        let msg = after.positioningSystem != target ? "The radio didn't take the change (GPS setting is \(after.positioningSystem))."
            : !others.isEmpty ? "GPS turned \(on ? "on" : "off"), but other settings also differ: " + others.map(\.field).joined(separator: ", ")
            : "The radio's GPS is now \(on ? "on" : "off")."
        note("Radio GPS: \(msg)")
        return msg
    }

    private func readBattery(_ link: RadioLink) async -> Int? {
        // status, power-status type (2 bytes), value
        guard let r = await link.request(Benshi.READ_STATUS, Benshi.BATTERY_PERCENT_BODY), r.first == 0, r.count >= 4 else { return nil }
        return Int(r[3])
    }

    /// Points the radio's APRS/data channel at the memory chosen in settings (some radios forget it).
    private func applyDataChannel(_ link: RadioLink) async {
        let want = config.radioDataChannel
        guard want != -1 else { return }
        // All settings are written back together: start from what the radio has now, not from an old copy.
        await refreshRadioSettings()
        guard radioLink === link, let s = radioInfo?.settings else { return }
        let target: Int? = want == -2 ? nil : want
        guard s.dataChannel != target else { return }
        let updated = s.withDataChannel(target)
        let r = await link.request(Benshi.WRITE_SETTINGS, updated.raw)
        if r?.first == 0 {
            radioInfo?.settings = updated
            note("Radio: APRS now goes out on " + (radioInfo?.aprsChannel?.label ?? "the current channel"))
        } else {
            note("Radio refused the APRS channel change (status \(r?.first.map(String.init) ?? "none"))")
        }
    }

    private func radioEvent(_ type: Int, _ data: [UInt8]) {
        switch type {
        case Benshi.EVENT_HT_STATUS_CHANGED: if let st = RadioStatus.parse(data) { radioInfo?.status = st }
        case Benshi.EVENT_HT_SETTINGS_CHANGED: if let st = RadioSettings.parse(data) { radioInfo?.settings = st }
        case Benshi.EVENT_HT_CH_CHANGED:
            if let ch = RadioChannel.parse(data), let i = radioInfo?.channels.firstIndex(where: { $0.id == ch.id }) { radioInfo?.channels[i] = ch }
        default: break
        }
    }

    /// Chooses the radio to use (from the scan list).
    func chooseRadio(id: UUID, name: String) {
        config.radioName = name
        config.radioId = id.uuidString
        config.radioOn = true
    }

    // MARK: - Sending

    /// A frame from us: on the radio with our path, on APRS-IS without one (the server line gets TCPIP*).
    /// Text goes as UTF-8 (ASCII is unchanged; emoji and accents show on phones and newer radios).
    private func ourFrame(_ info: String, dest: String = Beacon.TOCALL, rf: Bool) -> Ax25Frame {
        Ax25Frame(source: myCall, dest: dest, path: rf ? config.pathList : [], info: Array(info.utf8))
    }

    /// The radio link is up.
    var radioUp: Bool { radioLink.map { !$0.closed } ?? modem?.running ?? false }

    /// Sends a frame on the radio: the Bluetooth link or the sound-card modem.
    private func rfSend(_ f: Ax25Frame) throws {
        if let m = modem { try m.send(f); return }
        guard let r = radioLink, !r.closed else { throw ModemError("No radio connected") }
        try r.send(f)
    }

    // MARK: - Sound-card modem (Digirig)

    private(set) var modem: AudioModem?

    private func startModem() {
        radioState = .connecting
        AVAudioApplication.requestRecordPermission { [weak self] ok in
            Task { @MainActor in
                guard let self, self.config.radioOn, self.config.radioKind == "audio" else { return }
                guard ok else { self.radioState = .reconnecting("microphone not allowed (Settings → APRS++)"); return }
                let m = AudioModem(ptt: self.config.ptt, txDelayMs: self.config.modemTxDelayMs, txLevel: Float(self.config.modemTxLevel) / 100,
                                   onFrame: { [weak self] f in self?.receive(f, via: "RF") },
                                   onInfo: { [weak self] t in self?.note(t) })
                do {
                    try m.start()
                    self.modem = m
                    self.radioState = .connected
                } catch {
                    self.radioState = .reconnecting("\(error) · tap to retry in Settings → Radio")
                    self.note("Audio modem: \(error)")
                }
            }
        }
    }

    private func stopModem() {
        modem?.stop()
        modem = nil
    }

    /// Restarts the modem when the audio route changes (the interface plugged in or out).
    func audioRouteChanged() {
        guard !stopped, config.radioOn, config.radioKind == "audio" else { return }
        note("Audio route changed: restarting the modem")
        restartRadio()
    }

    /// Which links our packets go out on, by the routing setting and what's connected ("RF", "IS").
    /// Why nothing can go out right now (no link to send on), in words that say what to check.
    var notSendingWhy: String {
        let isWhy: String
        switch isState {
        case .off: isWhy = config.aprsIs ? "APRS-IS isn't connected" : "APRS-IS is turned off (Settings → APRS-IS)"
        case .connecting, .connected(nil): isWhy = "APRS-IS is still logging in: try again in a few seconds"
        case .connected(false):
            isWhy = Aprs.isValidCall(config.callsign)
                ? "the APRS-IS server didn't verify \(myCall), so the link is receive-only (Settings → Log shows its answer)"
                : "APRS-IS is receive-only without a valid callsign (Settings → Station)"
        case .connected(true): isWhy = "APRS-IS is connected"
        case .failed(let why): isWhy = "APRS-IS isn't connected (\(why))"
        }
        switch config.routing {
        case "rf": return "Sending is set to the radio only (Settings → Radio → Send on), and no radio is connected."
        case "is": return "Sending is set to APRS-IS only, and " + isWhy + "."
        default: return "No radio is connected, and " + isWhy + "."
        }
    }

    private func txLinks() -> [String] {
        let rf = radioUp, inet = isVerified
        switch config.routing {
        case "rf": return rf ? ["RF"] : []
        case "is": return inet ? ["IS"] : []
        case "rf_first": return rf ? ["RF"] : (inet ? ["IS"] : [])
        default: return (rf ? ["RF"] : []) + (inet ? ["IS"] : [])
        }
    }

    /// Sends an info field from us on [links] (by default, as routing says). Returns the links it went out on.
    @discardableResult
    private func transmit(_ info: String, dest: String = Beacon.TOCALL, links: [String]? = nil) -> [String] {
        guard canSend else { return [] }
        var sent: [String] = []
        for l in links ?? txLinks() {
            if l == "RF", radioUp {
                let f = ourFrame(info, dest: dest, rf: true)
                do {
                    try rfSend(f)
                    sent.append(l)
                    addPacket(PacketEntry(time: Date(), via: "TX RF", packet: Aprs.parse(f), line: f.toTnc2()))
                } catch {
                    note("Can't send on the radio: \(error) (check your callsign and path)")
                }
            } else if l == "IS", isVerified, let link {
                let f = ourFrame(info, dest: dest, rf: false)
                link.write(AprsIs.line(for: f))
                sent.append(l)
                addPacket(PacketEntry(time: Date(), via: "TX APRS-IS", packet: Aprs.parse(f), line: AprsIs.line(for: f)))
            }
        }
        return sent
    }

    /// Sends what the message queue says is due (every second).
    /// Changes the message book on a copy and stores it only if something changed. Any write to [book], even of the
    /// same value, makes every view that shows messages redraw, and with them the whole tab view and the map. The
    /// pump runs every second and heardFrom on every packet, so writing unconditionally redrew the map that often,
    /// in the background too (suspect for the memory kill of 2026-12-16).
    @discardableResult
    private func changeBook<T>(_ change: (inout MessageBook) -> T) -> T {
        var b = book
        let result = change(&b)
        if b != book { book = b }
        return result
    }

    private func pump() {
        let before = book
        let links = txLinks()
        let tx = changeBook { $0.due(now: Date(), canSend: canSend && !links.isEmpty, via: links.map { $0 == "RF" ? "RF" : "APRS-IS" }.joined(separator: "+"),
                                     canSendRF: canSend && radioUp, isFriend: { [friends] c in friends.contains { $0.matches(c) } }) }
        for m in book.justFailed {
            let to = MessageBook.wire(m).to
            alert(title: "Not delivered to \(show(to))",
                  body: "\"\(m.text)\"" + (m.state == .waiting || config.retryWhenHeard ? " · goes again when they're heard" : ""), peer: m.peer,
                  category: m.state == .waiting ? "failed-waiting" : "failed", messageId: m.id)
        }
        // RF group posts are local: radio only.
        for t in tx { transmit(t.info, links: t.rfOnly ? ["RF"] : links) }
        if book != before { book.save() }
    }

    func sendMessage(to peer: String, text: String) {
        guard !text.ktTrimmed.isEmpty else { return }
        // Anything to APRSLink may bring its login challenge back, which botReply then answers.
        if peer == Bots.WINLINK || peer == "WLNK-1" { winlinkLoginAt = Date() }
        // Posting with CQ also subscribes us on ANSRVR for 12 hours.
        if peer.hasPrefix(Room.GROUP) { config.groups[String(peer.dropFirst())] = Date() }
        book.send(to: peer, text: text, maxLength: maxLength(peer), now: Date())
        book.save()
        pump()
    }

    // MARK: - Position source, digipeater, objects

    /// The radio's last GPS fix (radio protocol, when it's the position source).
    private(set) var radioFix: CLLocation?
    private var radioFixFresh: Bool { radioFix.map { Date().timeIntervalSince($0.timestamp) < 60 } ?? false }

    /// The position beacons, filters and distances use: the spot set on the map, the radio's GPS (falling back to the
    /// phone's when it has no fresh fix), or the phone's.
    var myPosition: CLLocation? {
        switch config.positionSource {
        case "map":
            guard let lat = config.fixedLat, let lon = config.fixedLon else { return location.last }
            return CLLocation(coordinate: CLLocationCoordinate2D(latitude: lat, longitude: lon), altitude: 0, horizontalAccuracy: 0,
                              verticalAccuracy: -1, course: -1, speed: -1, timestamp: Date())
        case "radio": return radioFixFresh ? radioFix : location.last
        default: return location.last
        }
    }

    /// Where the position comes from right now, in words.
    var positionText: String {
        switch config.positionSource {
        case "map": return config.fixedLat == nil ? "Set on the map (not set yet: long-press the map)" : "Set on the map"
        case "radio": return radioFixFresh ? "Radio GPS" : "Radio GPS (no fresh fix: using the phone's)"
        default: return "Phone GPS"
        }
    }

    /// "Set my location here": beacons use this spot instead of any GPS.
    func setMapLocation(_ c: CLLocationCoordinate2D) {
        config.fixedLat = (c.latitude * 100000).rounded() / 100000
        config.fixedLon = (c.longitude * 100000).rounded() / 100000
        config.positionSource = "map"
        updateFilter()
    }

    private var relayed: [String: Date] = [:]
    /// Packets relayed since the app started.
    private(set) var relayCount = 0

    /// Relays a packet heard on the radio, if the digipeater is on and the path asks for it.
    private func digipeat(_ frame: Ax25Frame) {
        let mode = Digipeater.mode(config.digipeater)
        guard mode != .off, canSend, radioUp, let out = Digipeater.relay(frame, myCall: myCall, mode: mode) else { return }
        let now = Date()
        let key = frame.source + ">" + frame.dest + ":" + frame.infoText
        relayed = relayed.filter { now.timeIntervalSince($0.value) < 30 }
        guard relayed[key] == nil else { return }
        relayed[key] = now
        do {
            try rfSend(out)
            relayCount += 1
            addPacket(PacketEntry(time: now, via: "TX RF", packet: Aprs.parse(out), line: out.toTnc2()))
        } catch {
            note("Digipeat failed: \(error)")
        }
    }

    private(set) var objects: [MyObject] = MyObject.load()

    /// Places an object and sends it right away (when we can; otherwise at the next chance).
    func placeObject(_ o: MyObject) {
        var o = o
        if !transmit(o.report(live: true)).isEmpty { o.lastSent = Date() }
        objects.append(o)
        MyObject.save(objects)
    }

    /// Takes an object off the map: "killed" reports (three, 30 s apart) so other stations drop it too.
    func removeObject(_ id: UUID) {
        guard let i = objects.firstIndex(where: { $0.id == id }) else { return }
        if objects[i].lastSent == nil { objects.remove(at: i); MyObject.save(objects); return }   // never went out
        let sent = !transmit(objects[i].report(live: false)).isEmpty
        objects[i].killsLeft = sent ? 2 : 3
        if sent { objects[i].lastSent = Date() }
        MyObject.save(objects)
    }

    /// Every 15 s: resend objects when due, expire them, and finish removals.
    private func objectTick() {
        let now = Date()
        var changed = false
        for o in objects {
            guard let i = objects.firstIndex(where: { $0.id == o.id }) else { continue }
            if o.killsLeft > 0 {
                guard now.timeIntervalSince(o.lastSent ?? .distantPast) >= 30, canSend else { continue }
                let sent = !transmit(o.report(live: false)).isEmpty
                let left = sent ? o.killsLeft - 1 : o.killsLeft
                if left <= 0 { objects.remove(at: i) } else { objects[i].killsLeft = left; if sent { objects[i].lastSent = now } }
                changed = true
            } else if let e = o.expires, now >= e {
                removeObject(o.id)
            } else if now.timeIntervalSince(o.lastSent ?? .distantPast) >= Double(o.intervalMin * 60), canSend {
                if !transmit(o.report(live: true)).isEmpty { objects[i].lastSent = now; changed = true }
            }
        }
        if changed { MyObject.save(objects) }
    }

    // MARK: - Retries, notification actions, weather, diagnostics

    private func applyRetries() {
        book.retryStep = TimeInterval(config.retryStepS)
        book.maxTries = config.maxTries
    }

    /// Buttons on a "not delivered" notification.
    func messageAction(_ id: UUID, _ action: String) {
        switch action {
        case "retry": retryMessage(id)
        case "wait": book.wait(id); book.save()
        case "stop": stopMessage(id)
        default: break
        }
    }

    /// Packets heard per link, for the diagnostics report.
    private(set) var rfHeard = 0
    private(set) var isHeard = 0
    @ObservationIgnored private var rfLastAt: Date?
    @ObservationIgnored private var isLastAt: Date?

    /// The weather to show in the status bar: anything from the last hour, nearest first; else up to 3 hours old.
    var nearestWeather: (row: WeatherRow, call: String, where: String?)? {
        let now = Date()
        let candidates = weather.compactMap { call, rows -> (WeatherRow, String, Double?)? in
            guard let r = rows.last, now.timeIntervalSince(r.time) < 3 * 3600, r.tempF != nil || r.windMph != nil else { return nil }
            let d = stations[call].flatMap { s in myPosition.map { $0.distance(from: s.location) } }
            return (r, call, d)
        }
        let best = candidates.min { a, b in
            let fa = now.timeIntervalSince(a.0.time) < 3600, fb = now.timeIntervalSince(b.0.time) < 3600
            if fa != fb { return fa }
            return (a.2 ?? .infinity) < (b.2 ?? .infinity)
        }
        guard let best else { return nil }
        let wherePart = stations[best.1].flatMap { distanceText(myPosition, $0) }
        return (best.0, best.1, wherePart)
    }

    /// The diagnostics report: every part of the station. Doesn't change anything.
    private(set) var diag: [String] = []

    func runDiagnostics() {
        var out: [String] = []
        func ago(_ t: Date?) -> String { t.map { "\(Int(Date().timeIntervalSince($0)))s ago" } ?? "never" }
        let c = config
        out.append("APRS++ for iOS \(Self.version) · iOS \(UIDevice.current.systemVersion) · \(UIDevice.current.model)")
        out.append("== Summary ==")
        out.append("Call sign: \(c.callsign.isEmpty ? "(not set)" : c.callsign)" + (!c.callsign.isEmpty && !Aprs.isValidCall(c.callsign) ? " — NOT VALID" : "")
                   + " · sending \(c.transmit ? "allowed" : "OFF") · routing \(c.routing)")
        out.append("Radio: \(c.radioOn ? c.radioName : "off") · \(c.radioProtocol.rawValue) · \(radioState.label) · heard \(rfHeard) packets, last \(ago(rfLastAt))")
        out.append("Internet (APRS-IS): \(c.aprsIs ? "on" : "off") · \(c.server.isEmpty ? AprsIs.defaultServer : c.server) · \(isState.label) · heard \(isHeard) packets, last \(ago(isLastAt))")
        out.append("Position: from \(c.positionSource) · " + (myPosition.map { String(format: "%.5f, %.5f, ±%.0f m, ", $0.coordinate.latitude, $0.coordinate.longitude, $0.horizontalAccuracy) + ago($0.timestamp) } ?? "none yet")
                   + " · location permission \(location.authorization.rawValue) · background \(c.keepRunning ? "on" : "off")")
        out.append("Beacons: \(c.beaconMode)" + (c.beaconMode == "fixed" ? " every \(c.beaconMinutes) min" : "") + " · format \(c.beaconFormat.rawValue) · last \(ago(lastBeacon))"
                   + (c.emergency ? " · EMERGENCY ON" : "") + " · path \(c.path)" + (heardBy.isEmpty ? "" : " · repeated by " + heardBy.joined(separator: ", ")))
        out.append("Digipeater: \(c.digipeater)" + (c.digipeater != "off" ? " · relayed \(relayCount)" : ""))
        out.append("Messages: \(book.messages.count) stored, \(book.messages.filter(\.pending).count) being sent · retries every \(c.retryStepS) s, \(c.maxTries) copies")
        if !WidgetSnapshot.available { out.append("Widget: not working — this build isn't signed with the App Group (Signing & Capabilities in Xcode)") }
        else { out.append("Widget: \(WidgetSnapshot.fileInfo) · \(widgetReloads) updates" + (widgetError.map { " · WRITE FAILED: \($0)" } ?? "")) }
        out.append("Stations: \(stations.count) · friends \(friends.count) · objects \(objects.count)")
        if let i = radioInfo {
            out.append("")
            out.append("== Bluetooth radio ==")
            if let d = i.dev { out.append("Radio: vendor \(d.vendorId) product \(d.productId) hw \(d.hwVer) firmware \(d.softVer), \(d.channelCount) channels") }
            if let s = i.settings {
                out.append("Settings: squelch \(s.squelch), KISS TNC \(s.kissEnabled ? "on" : "off"), KISS TX delay \(s.kissTxDelay * 10) ms, tail \(s.kissTxTail * 10) ms, data channel \(s.dataChannel.map { String($0 + 1) } ?? "current")")
                out.append("Audio: mic gain \(s.micGain)/7, noise suppression \(s.noiseSuppression ? "ON" : "off"), VOX \(s.vox ? "on" : "off"), GPS \(s.gpsOn ? "on" : "off")")
            }
            if let ch = i.aprsChannel {
                out.append("APRS goes out on: \(ch.label)" + (ch.txDisabled ? " — TX DISABLED" : "") + (ch.isAprs ? "" : " — not an APRS frequency"))
                out.append("That channel: \(ch.wide ? "wide" : "NARROW"), \(ch.powerLabel) power, TX " + String(format: "%.4f MHz", Double(ch.txHz) / 1e6))
            }
            if let b = i.bss { out.append("Radio's own beacon: format \(b.aprsFormat ? "APRS" : "BSS"), \(b.callsign)-\(b.ssid), sharing \(b.shareLocation ? "on" : "off")") }
            if let p = i.batteryPct { out.append("Battery: \(p)%") }
            if let st = i.status {
                out.append("Status: \(st.inTx ? "transmitting" : st.inRx ? "receiving" : "idle"), squelch \(st.squelchOpen ? "open" : "closed"), GPS \(st.gpsLocked ? "locked" : "no fix"), channel \(st.channel + 1)")
            }
            if i.settings?.kissEnabled == true, config.radioProtocol == .benshi {
                out.append("⚠️ The radio's KISS TNC is on, but Connection is set to Radio protocol, which needs it off. Turn it off on the radio, or set Connection to KISS.")
            }
            // Things upstream found stop digipeaters hearing the radio.
            if let s = i.settings, s.kissEnabled == false || config.radioProtocol == .kiss, s.kissTxDelay < 20 {
                out.append("⚠️ KISS TX delay is \(s.kissTxDelay * 10) ms: digipeaters miss the start of packets. Set about 300 ms on the radio.")
            }
            if i.settings?.noiseSuppression == true { out.append("⚠️ Noise suppression is on: it can distort packet tones. Try it off.") }
        }
        out.append("")
        out.append("== Memory (now \(MemoryLog.footprintMB()) MB; one line a minute) ==")
        out.append(contentsOf: MemoryLog.tail(20))
        out.append("")
        out.append("== Recent notes ==")
        out.append(contentsOf: log.prefix(12).reversed())
        diag = out
    }

    // MARK: - Widget

    private var lastWidget: Data?
    /// The last widget write: nil when it worked, otherwise why it failed.
    @ObservationIgnored private var widgetError: String?
    @ObservationIgnored private var widgetReloads = 0
    @ObservationIgnored private var lastWidgetKey: Data?
    @ObservationIgnored private var lastWidgetReload = Date.distantPast
    /// The widget's emergency button: show the confirmation.
    var askEmergency = false

    /// Writes what the widget shows when it changed, and asks it to redraw.
    private func updateWidget() {
        let last = book.messages.last { !$0.outgoing && $0.state == .received && !$0.text.hasPrefix("📍") }
        let window = TimeInterval(30 * 60)
        let now = Date()
        let on = friends.filter { $0.lastHeard.map { now.timeIntervalSince($0) < window } ?? false }.map { f -> (String, Double?) in
            let call = f.heardAs.isEmpty ? f.call : f.heardAs
            let d = stations[call].flatMap { s in myPosition.map { $0.distance(from: s.location) } }
            return ((f.name.isEmpty ? call : f.name) + (stations[call].flatMap { distanceText(myPosition, $0) }.map { " " + $0 } ?? ""), d)
        }.sorted { ($0.1 ?? .infinity) < ($1.1 ?? .infinity) }.map(\.0)
        var s = WidgetSnapshot(radioUp: radioUp, radioConfigured: config.radioOn, internetUp: { if case .connected = isState { return true }; return false }(),
                               lastFrom: last.map { m in m.sender.map { "\($0) in \(Room.title(m.peer))" } ?? show(m.peer) },
                               lastText: last?.text, lastTime: last?.time, lastPeer: last?.peer, friendsOn: on, unread: book.unread(), emergency: config.emergency)
        s.updated = .distantPast   // not part of the comparison
        guard let d = try? JSONEncoder().encode(s), d != lastWidget else { return }
        // iOS allows a widget some 40-70 reloads a day while the app is in the background (none counted while it's on
        // screen). Status, messages and who is on the air go out at once (at most every 30 s); a friend's distance
        // changing as someone drives only every 15 minutes.
        var key = s
        key.friendsOn = on.map { $0.split(separator: " ").first.map(String.init) ?? $0 }
        let keyData = try? JSONEncoder().encode(key)
        let since = now.timeIntervalSince(lastWidgetReload)
        let important = keyData != lastWidgetKey
        guard appActive || (important ? since >= 30 : since >= 15 * 60) else { return }
        lastWidget = d
        lastWidgetKey = keyData
        lastWidgetReload = now
        s.updated = now
        widgetError = s.save()
        if widgetError != nil { lastWidget = nil }   // try again next time
        widgetReloads += 1
        WidgetCenter.shared.reloadAllTimelines()
    }

    /// Links from the widget: aprspp://messages/PEER, aprspp://emergency.
    func open(url: URL) {
        guard url.scheme == "aprspp" else { return }
        switch url.host {
        case "messages":
            let peer = url.path.removingPercentEncoding?.trimmingCharacters(in: CharacterSet(charactersIn: "/")) ?? ""
            showPeer = peer.isEmpty ? nil : peer
        case "emergency":
            // Already on: opening the app shows the red banner on the map. Off: ask first, never start by itself.
            if !config.emergency { askEmergency = true }
        #if DEBUG
        case "show":
            // Debug builds only, for screenshots: aprspp://show/stations, aprspp://show/station/CALL, aprspp://show/radio.
            let parts = url.pathComponents.filter { $0 != "/" }
            // show/quit: the Quit question; show/stopped: quit straight away (to test the stopped screen).
            if parts == ["quit"] { askQuit = true; return }
            if parts == ["stopped"] { quit(); return }
            show = parts.isEmpty ? nil : parts.joined(separator: "/")
        #endif
        default: break
        }
    }

    #if DEBUG
    /// A screen to open, from an aprspp://show/… link (debug builds only, for screenshots).
    var show: String?
    /// Map width to show around our position, in km (aprspp://show/map/40).
    var showMapKm: Double?
    #endif

    // MARK: - History

    /// A station heard on RF within the last half hour stays "RF" even if the internet also reports it.
    private func mergeVia(_ old: Station?, _ via: String, _ now: Date) -> String {
        if via != "RF", let o = old, o.via == "RF", now.timeIntervalSince(o.lastHeard) < 1800 { return "RF" }
        return via
    }

    /// Weather reports and telemetry, kept for the station page.
    private func recordExtras(_ pkt: AprsPacket) {
        let now = Date()
        let src = pkt.source.uppercased()
        let info = pkt.frame.infoText
        var wx: WeatherReport?
        var call = src
        if case .position(let p) = pkt.data, p.symbol == "_", var w = Weather.parse(p.comment) {
            // The position parser has already taken "DDD/SSS" as course/speed: for a weather station it's the wind.
            if w.windDir == nil && w.windMph == nil { w.windDir = p.courseDeg; w.windMph = p.speedKnots }
            wx = w
            call = p.objectName ?? src
        } else if info.hasPrefix("_") && info.count > 9 {
            wx = Weather.parse(String(info.dropFirst(9)))
        }
        if let wx {
            let row = WeatherRow(time: now, wx)
            // The same report often arrives through several paths: skip identical copies within two minutes.
            if let last = weather[call]?.last, now.timeIntervalSince(last.time) < 120, last.same(as: row) {} else {
                weather[call, default: []].append(row); historyDirty = true
            }
        }
        if let t = Telemetry.parse(info) {
            telemetry[src, default: []].append(TelemetryRow(time: now, seq: t.seq, values: t.values, bits: t.bits)); historyDirty = true
        }
        // PARM/UNIT/EQNS: a station describes its own telemetry in messages to itself.
        if case .message(let m) = pkt.data, m.addressee.uppercased() == src,
           let n = Telemetry.applyMeta((telemetryMeta[src] ?? TelemetryMeta()).core, m.text.ktTrimmed) {
            telemetryMeta[src] = TelemetryMeta(names: n.names, units: n.units, eqns: n.eqns); historyDirty = true
        }
    }

    private func loadHistory() {
        var h = History.load()
        h.trim(keepDays: config.keepDays, now: Date())
        stations = h.stations; statuses = h.statuses; tracks = h.tracks; weather = h.weather
        telemetry = h.telemetry; telemetryMeta = h.meta
        packets = h.packets.reversed().compactMap { p in
            guard let f = Ax25Frame.fromTnc2(p.line) else { return nil }
            return PacketEntry(time: p.time, via: p.via, packet: Aprs.parse(f), line: p.line)
        }.reversed()
    }

    /// Trims and saves what's been heard (every minute when something changed, and when the app goes to the background).
    func saveHistory(force: Bool = false) {
        guard historyDirty || force else { return }
        historyDirty = false
        var h = History(stations: stations, statuses: statuses, tracks: tracks, weather: weather, telemetry: telemetry, meta: telemetryMeta,
                        packets: packets.reversed().map { SavedPacket(time: $0.time, via: $0.via, line: $0.line) })
        h.trim(keepDays: config.keepDays, now: Date())
        stations = h.stations; statuses = h.statuses; tracks = h.tracks; weather = h.weather; telemetry = h.telemetry
        h.save()
    }

    /// Starts the map and logs afresh; messages too if [messages] (ones still being sent are kept).
    func clearHistory(messages: Bool) {
        stations = [:]; statuses = [:]; tracks = [:]; weather = [:]; telemetry = [:]; telemetryMeta = [:]; packets = []
        emergencyAlerted = [:]
        if messages { book.clearAll(); book.save(); updateBadge() }
        saveHistory(force: true)
        note("History cleared" + (messages ? " (with messages)" : ""))
    }

    // MARK: - Friends, tactical names, emergency

    static let EMERGENCY_RATE = 60
    private(set) var friends: [Friend] = Friend.load()
    private var friendAlerted: [String: Date] = [:]
    private var emergencyAlerted: [String: Date] = [:]
    private var nearNow: [String: Bool] = [:]
    /// A received TACTICAL list waiting for "use these names?".
    var tacticalOffer: (from: String, names: [String: String])?
    private var tacticalSeen: [String: Date] = [:]

    /// Counts minutes in the foreground, so the map and the list drop old stations even when nothing is heard.
    private(set) var screenMinute = 0

    /// Heard within the "Show stations heard in the last" setting; friends always are (APRS++'s isRecent).
    func isRecent(_ s: Station) -> Bool {
        _ = screenMinute
        return config.showMinutes <= 0 || Date().timeIntervalSince(s.lastHeard) <= Double(config.showMinutes) * 60 || friendFor(s.id) != nil
    }

    var recentStations: [Station] { stations.values.filter(isRecent) }

    func friendFor(_ call: String) -> Friend? { friends.first { $0.matches(call) } }

    /// "Shelter 3 (KK4ABC-9)", or the callsign.
    func show(_ call: String) -> String { config.tactical[call.uppercased()].map { "\($0) (\(call))" } ?? call }

    private func saveFriends() { Friend.save(friends); updateFilter() }

    func addFriend(_ call: String, name: String = "", exact: Bool = false) {
        let c = call.ktTrimmed.uppercased()
        guard !c.isEmpty else { return }
        friends.removeAll { $0.call == c }
        // Already heard? Start from then, so adding someone who's on the air doesn't alert straight away.
        let st = stations.values.filter { exact || c.contains("-") ? $0.id == c : Friends.base($0.id) == c }.max { $0.lastHeard < $1.lastHeard }
        friends.append(Friend(call: c, name: name.ktTrimmed, exact: exact && !c.contains("-"), lastHeard: st?.lastHeard, heardAs: st?.id ?? "", via: st?.via ?? ""))
        saveFriends()
    }

    func updateFriend(_ f: Friend) {
        guard let i = friends.firstIndex(where: { $0.call == f.call }) else { return }
        friends[i] = f
        saveFriends()
    }

    func removeFriend(_ call: String) { friends.removeAll { $0.call == call }; config.proximity[call] = nil; saveFriends() }

    /// The station page's Friend switch: this station's base callsign (all its SSIDs), or remove the friend it matches.
    func setFriend(_ call: String, _ on: Bool) {
        if on { addFriend(Friends.base(call)) } else if let f = friendFor(call) { removeFriend(f.call) }
    }

    /// Any packet from [call]: re-send messages waiting for it, note friends, alert when one comes back.
    private func heardFrom(_ call: String, via: String) {
        let now = Date()
        let f = friendFor(call)
        let again = changeBook { $0.heard(call, now: now, isFriend: f != nil, retryFailed: config.retryWhenHeard) }
        if !again.isEmpty {
            for t in again { note("\(call) heard again: re-sending \"\(t.prefix(30))\"") }
            book.save()
        }
        guard var f, let i = friends.firstIndex(where: { $0.call == f.call }) else { return }
        let gap = TimeInterval(config.friendGapMin * 60)
        let back = f.lastHeard.map { now.timeIntervalSince($0) > gap } ?? true
        // RF wins over the internet for half an hour, as for stations.
        let how = via == "RF" ? "RF" : (f.via == "RF" && f.lastHeard.map { now.timeIntervalSince($0) < 1800 } == true ? "RF" : "IS")
        if f.lastHeard.map({ now.timeIntervalSince($0) > 30 }) ?? true || f.heardAs != call || f.via != how {
            f.lastHeard = now; f.heardAs = call; f.via = how
            friends[i] = f
            Friend.save(friends)
        }
        if back && f.bell && config.friendAlerts && now.timeIntervalSince(friendAlerted[f.call] ?? .distantPast) > gap {
            friendAlerted[f.call] = now
            let who = f.name.isEmpty ? call : "\(f.name) (\(call))"
            alert(title: "Friend on the air", body: "\(who) is on the air · heard " + (how == "RF" ? "on the radio" : "over the internet"), peer: call)
        }
    }

    func setProximity(_ call: String, meters: Int?) { config.proximity[call.uppercased()] = meters }

    private func checkProximity(_ call: String, lat: Double, lon: Double) {
        guard let f = friendFor(call), let limit = config.proximity[f.call], let me = myPosition else { return }
        let meters = me.distance(from: CLLocation(latitude: lat, longitude: lon))
        // Alert on the way in, once; re-armed after they've been outside (with a margin so the edge doesn't chatter).
        if meters <= Double(limit) && nearNow[f.call] != true {
            nearNow[f.call] = true
            let who = f.name.isEmpty ? show(call) : "\(f.name) (\(call))"
            alert(title: "Friend nearby", body: "\(who) is \(Units.distance(meters: meters)) away", peer: call)
        } else if meters > Double(limit) * 1.15 {
            nearNow[f.call] = false
        }
    }

    func setTactical(_ call: String, _ label: String?) {
        let l = label?.ktTrimmed ?? ""
        config.tactical[call.uppercased()] = l.isEmpty ? nil : String(l.prefix(20))
    }

    /// Sends all our tactical names as TACTICAL messages (no acks). Returns how many messages.
    @discardableResult
    func shareTactical() -> Int {
        let parts = Tactical.messages(config.tactical)
        for p in parts { book.send(to: Tactical.ADDRESSEE, text: p, now: Date(), withId: false) }
        book.save(); pump()
        return parts.count
    }

    private func tacticalReceived(from: String, _ text: String) {
        let names = Tactical.parse(text)
        guard !names.isEmpty, !names.allSatisfy({ config.tactical[$0.key] == $0.value }) else { return }
        let key = from + "|" + text
        if Date().timeIntervalSince(tacticalSeen[key] ?? .distantPast) < 6 * 3600 { return }   // asked already
        tacticalSeen[key] = Date()
        if let cur = tacticalOffer, cur.from == from { tacticalOffer = (from, cur.names.merging(names) { $1 }) } else { tacticalOffer = (from, names) }
    }

    func answerTacticalOffer(_ use: Bool) {
        if use, let o = tacticalOffer { config.tactical.merge(o.names) { $1 } }
        tacticalOffer = nil
    }

    /// Asks [call] for its position now ("?APRSP"); its beacon comes back as a normal position report.
    func askPosition(_ call: String) {
        book.send(to: call, text: "?APRSP", now: Date(), withId: false)
        book.save(); pump()
    }

    /// Emergency on: the first emergency beacon now. Off: a normal beacon tells everyone it's over.
    func setEmergency(_ on: Bool) {
        if on && stopped { resume() }
        config.emergency = on
        beaconNow()
    }

    /// A notification that isn't a message (friends, emergencies, failures); tapping it opens [peer]'s conversation.
    private func alert(title: String, body: String, peer: String, category: String? = nil, messageId: UUID? = nil) {
        let c = UNMutableNotificationContent()
        if let category { c.categoryIdentifier = category }
        if let messageId { c.userInfo["messageId"] = messageId.uuidString }
        c.title = title
        c.body = body
        c.sound = .default
        c.userInfo["peer"] = peer
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: UUID().uuidString, content: c, trigger: nil))
    }

    // MARK: - Services

    private var winlinkLoginAt = Date.distantPast
    private var winlinkAnsweredAt = Date.distantPast
    private var winlinkListAfterLogin = false
    private var otaAskedAt = Date.distantPast
    private var qrxPulledAt = Date.distantPast
    /// Text to put in a conversation's compose box when it opens (service examples, net check-ins, templates).
    var draftFor: [String: String] = [:]

    /// The beacon comment, with APMAIL added when MAIL should deliver to us.
    private var beaconComment: String {
        let c = config.comment
        if config.mailAuto && c.range(of: #"\b(APMAIL|ALLMSG)\b"#, options: .regularExpression) == nil { return (c + " APMAIL").ktTrimmed }
        return c
    }

    /// Things a service asks for that the app can answer by itself.
    private func botReply(from: String, _ text: String) {
        let now = Date()
        switch from {
        case Bots.WINLINK, "WLNK-1":
            if Bots.winlinkInvalid(text) {
                let left = Bots.winlinkAttemptsLeft(text)
                // Never answer again by ourselves: each try costs one of the few attempts.
                if left == 0 { note("Winlink login failed: no attempts left. Wait a while, then Log in again.") }
                else if now.timeIntervalSince(winlinkAnsweredAt) < 600 { note("Winlink didn't accept the password answer (\(left.map(String.init) ?? "?") left): check the saved password.") }
                else { note("Winlink is still waiting for the answer to its login challenge: tap Log in, and send nothing else to WLNK until then.") }
                return
            }
            if Bots.winlinkLoggedIn(text) {
                if winlinkListAfterLogin { winlinkListAfterLogin = false; sendMessage(to: from, text: Bots.WINLINK_LIST) }
                return
            }
            // Answer the challenge when we've written to APRSLink in the last 10 minutes and know the password.
            guard let positions = Bots.winlinkChallenge(text), now.timeIntervalSince(winlinkLoginAt) < 600 else { return }
            guard let pw = Keychain.get(Keychain.winlinkPassword) else { note("Winlink wants your password: set it in the Winlink panel"); return }
            guard let answer = Bots.winlinkResponse(pw, positions) else { note("Winlink asked for password letters \(positions), but the saved password is too short"); return }
            sendMessage(to: from, text: answer)
            winlinkLoginAt = .distantPast
            winlinkAnsweredAt = now
        case Bots.OTA:
            // HOST and CHASE both need a fresh position report from us within 5 minutes.
            if Bots.otaWantsBeacon(text) && now.timeIntervalSince(otaAskedAt) < 600 {
                let r = beaconNow()
                note(r == nil ? "APRS OTA: position sent" : "APRS OTA wanted a position: \(r!)")
            }
        case Bots.QRX:
            let waiting = text.lowercased().hasPrefix("new msg") || text.uppercased().hasPrefix("QRX:")
            if waiting && config.qrxAutoPull && now.timeIntervalSince(qrxPulledAt) > 300 {
                qrxPulledAt = now
                sendMessage(to: from, text: "RLY ALL")
            }
        default: break
        }
    }

    /// Winlink: log in and list the mail. A challenge APRSLink is still waiting on (from the last hour) is answered
    /// instead, since whatever we send would be taken as the answer.
    func winlinkLogin(_ to: String = Bots.WINLINK) {
        winlinkListAfterLogin = true
        let waiting = Bots.winlinkPendingChallenge(book.recent(from: to, since: Date().addingTimeInterval(-3600)))
        if let waiting, let pw = Keychain.get(Keychain.winlinkPassword) {
            guard let answer = Bots.winlinkResponse(pw, waiting) else { note("Winlink asked for password letters \(waiting), but the saved password is too short"); return }
            note("Answering Winlink's waiting login challenge")
            sendMessage(to: to, text: answer)
            winlinkAnsweredAt = Date()
            winlinkLoginAt = .distantPast
        } else {
            sendMessage(to: to, text: Bots.WINLINK_LIST)
        }
    }

    /// Sends to the APRS OTA bot; HOST and CHASE arm the automatic position report it will ask for.
    func otaCommand(_ text: String) {
        let t = text.ktTrimmed
        if ["HOST", "QRV", "CHASE"].contains(where: { t.uppercased().hasPrefix($0) }) { otaAskedAt = Date() }
        sendMessage(to: Bots.OTA, text: t)
    }

    /// Our grid square (4 characters), for net check-ins.
    var gridSquare: String? {
        myPosition.map { String(Maidenhead.locator(lat: $0.coordinate.latitude, lon: $0.coordinate.longitude).prefix(4)) }
    }

    /// Longest single message to [peer].
    func maxLength(_ peer: String) -> Int { book.maxLength(peer, longMessages: config.longMessages) }

    /// Sends an ANSRVR command (join, renew, leave, roll call) for [group] and notes it in the group's room.
    func groupCommand(_ group: String, _ command: String) {
        let g = group.uppercased()
        if command.hasPrefix("J ") || command.hasPrefix("K ") { config.groups[g] = Date() }
        if command.hasPrefix("U ") { config.groups[g] = nil }
        book.groupCommand(g, command, now: Date())
        book.save()
        pump()
    }

    func setMuted(_ peer: String, _ on: Bool) {
        config.muted.removeAll { $0 == peer }
        if on { config.muted.append(peer) }
    }

    func setBlocked(_ call: String, _ on: Bool) {
        config.blocked.removeAll { $0 == call }
        if on { config.blocked.append(call) }
    }

    func setListening(rfGroup g: String, _ on: Bool) {
        config.rfGroups.removeAll { $0 == g }
        if on { config.rfGroups.append(g) }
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
        guard let loc = myPosition else { return "No location yet." }
        guard !txLinks().isEmpty else { return notSendingWhy }
        let course = loc.movingCourse.map { Int($0) }
        let b = Beacon.build(
            lat: loc.coordinate.latitude, lon: loc.coordinate.longitude,
            courseDeg: course, speedKnots: course == nil ? nil : loc.knots,
            altitudeM: loc.verticalAccuracy > 0 ? Int(loc.altitude) : nil,
            symbol: config.symbol, comment: beaconComment, format: config.beaconFormat, micEStatus: config.micEStatus,
            emergency: config.emergency
        )
        let sent = transmit(b.info, dest: b.dest)
        guard !sent.isEmpty else { return "Couldn't send." }
        lastBeacon = Date()
        lastBeaconCourse = loc.movingCourse
        heardBy = []   // start over: which digipeaters repeat this one
        return nil
    }

    private var secondsSinceBeacon: Int { lastBeacon.map { Int(Date().timeIntervalSince($0)) } ?? Int.max / 2 }

    /// Fixed-interval beacons, and the smart beacon's slow rate when no GPS updates arrive (parked indoors).
    private func checkTimedBeacon() {
        guard canSend, !txLinks().isEmpty else { return }
        if config.emergency { if secondsSinceBeacon >= Self.EMERGENCY_RATE { beaconNow() }; return }
        switch config.beaconMode {
        case "fixed": if secondsSinceBeacon >= config.beaconMinutes * 60 { beaconNow() }
        case "smart": if secondsSinceBeacon >= config.smartBeacon.slowRate { beaconNow() }
        default: break
        }
    }

    private func checkSmartBeacon(_ loc: CLLocation) {
        guard config.positionSource != "map" || config.emergency else { return }
        guard config.beaconMode == "smart" || config.emergency, canSend, !txLinks().isEmpty else { return }
        let sb = config.smartBeacon
        if config.emergency {
            if secondsSinceBeacon >= min(sb.rate(loc.speedMph), Self.EMERGENCY_RATE) { beaconNow() }
            return
        }
        if sb.due(secondsSinceLast: secondsSinceBeacon, speedMph: loc.speedMph, course: loc.movingCourse, lastCourse: lastBeaconCourse) {
            beaconNow()
        }
    }

    /// When the next automatic beacon goes, in words.
    var beaconPlan: String {
        if config.emergency { return "Emergency: every minute" }
        switch config.beaconMode {
        case "fixed": return "Every \(config.beaconMinutes) min while the app is open"
        case "smart":
            let r = config.smartBeacon.rate(myPosition?.speedMph ?? 0)
            return "Smart: every " + (r >= 120 ? "\(r / 60) min" : "\(r) s") + " at this speed, sooner on turns"
        default: return "Only when you tap Beacon"
        }
    }

    // MARK: - Received packets

    func receive(_ frame: Ax25Frame, via: String) {
        if via == "RF" { digipeat(frame); rfHeard += 1; rfLastAt = Date() } else { isHeard += 1; isLastAt = Date() }
        let pkt = Aprs.parse(frame)
        addPacket(PacketEntry(time: Date(), via: via, packet: pkt, line: frame.toTnc2()))
        let src = pkt.source.uppercased()
        // Third-party packets ("}") are an iGate's transmission, not the station's own.
        let direct = via == "RF" && !frame.infoText.hasPrefix("}") && Path.route(frame.path.joined(separator: ",")).direct
        if !myCall.isEmpty && src == myCall {
            // Our own packet heard back on the radio through a digipeater: it made it on the air.
            if via == "RF" && frame.path.contains(where: { $0.hasSuffix("*") }) {
                // Who repeated it: the digipeaters marked used, by callsign (not WIDEn-N aliases).
                let digis = frame.path.filter { $0.hasSuffix("*") }.map { String($0.dropLast()) }
                    .filter { Aprs.isValidCall($0) && !$0.hasPrefix("WIDE") }
                if !digis.isEmpty, let b = lastBeacon, Date().timeIntervalSince(b) < 120 {
                    for d in digis where !heardBy.contains(d) { heardBy.append(d) }
                }
                if case .message(let m) = pkt.data, let id = m.id { book.digipeated(to: m.addressee, id: id); book.save() }
            }
            return
        }
        heardFrom(src, via: via)
        recordExtras(pkt)
        switch pkt.data {
        case .position(let p):
            let name = p.objectName ?? pkt.source
            if p.killed { stations[name] = nil; return }
            if p.objectName == nil { checkProximity(name, lat: p.lat, lon: p.lon) }
            if p.emergency, Date().timeIntervalSince(emergencyAlerted[name] ?? .distantPast) > 600 {
                emergencyAlerted[name] = Date()
                alert(title: "🚨 Emergency: \(show(name))", body: String(format: "%.5f, %.5f %@", p.lat, p.lon, p.comment).ktTrimmed, peer: name)
            }
            // Weather stations' "DDD/SSS" is wind, which the position parser took as course/speed.
            var comment = p.comment
            if p.symbol == "_", let c = p.courseDeg, let s = p.speedKnots { comment = String(format: "%03d/%03d", c, s) + comment }
            let now = Date()
            let old = stations[name]
            stations[name] = Station(
                id: name, lat: p.lat, lon: p.lon, symbolTable: p.symbolTable, symbol: p.symbol,
                comment: (p.emergency ? "🚨 EMERGENCY · " : "") + Aprs.tidyComment(comment, symbol: p.symbol),
                courseDeg: p.symbol == "_" ? nil : p.courseDeg, speedKnots: p.symbol == "_" ? nil : p.speedKnots,
                lastHeard: now, via: mergeVia(old, via, now), path: pkt.frame.path.joined(separator: ","), isObject: p.objectName != nil,
                directAt: direct ? now : old?.directAt
            )
            // A track point when the station has moved (about 20 m) or every 10 minutes. iOS port: at most one
            // every 15 s and the newest 2,000 per station. A tracker beaconing every second (KC4QLP-9, 2026-12-15)
            // otherwise leaves thousands of points, and the map redraws them all on every packet.
            // 0,0 is a tracker without a GPS fix, not a place it has been.
            let last = tracks[name]?.last
            if !(p.lat == 0 && p.lon == 0), last.map({ now.timeIntervalSince($0.time) >= Self.trackMinGap
                          && (CLLocation(latitude: $0.lat, longitude: $0.lon).distance(from: CLLocation(latitude: p.lat, longitude: p.lon)) > 20
                              || now.timeIntervalSince($0.time) > 600) }) ?? true {
                tracks[name, default: []].append(TrackPoint(lat: p.lat, lon: p.lon, time: now))
                if let c = tracks[name]?.count, c > Self.maxTrackPoints { tracks[name]?.removeFirst(c - Self.maxTrackPoints) }
            }
            historyDirty = true
        case .status(let text):
            statuses[src] = text
            if var s = stations[src] {
                let now = Date()
                s.via = mergeVia(s, via, now); s.lastHeard = now
                if direct { s.directAt = now }
                stations[src] = s
            }
            historyDirty = true
        case .message(let m):
            guard !config.blocked.contains(src) else { break }
            let to = m.addressee.uppercased()
            if !myCall.isEmpty && to == myCall {
                incoming(from: src, m, via: via)
            } else if to == Tactical.ADDRESSEE {
                tacticalReceived(from: src, m.text)
            } else if config.rfGroups.contains(to) {
                if let s = book.rfGroupPost(from: src, group: to, text: m.text, via: via, now: Date(), viewing: openPeer) {
                    book.save(); notify(s); updateBadge()
                }
            } else if let b = Messaging.bulletin(to) {
                // Bulletins are kept (unread), not announced.
                if book.bulletin(from: src, b, text: m.text, via: via, now: Date(), viewing: openPeer) != nil {
                    book.save(); updateBadge()
                }
            }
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
        let r = book.receive(from: peer, m, via: via, now: now, viewing: openPeer)
        // Answer on the link it came in on.
        if let ack = r.ack { transmit(ack, links: [via == "RF" ? "RF" : "IS"]) }
        if r.positionQuery {
            let answered = config.answerQueries && canSend && now.timeIntervalSince(lastQueryAnswer) > 60
            if answered { lastQueryAnswer = now; beaconNow() }
            book.note(peer: peer, text: answered ? "📍 Asked for your position: sent it" : "📍 Asked for your position (not answered)",
                      now: now, read: openPeer == peer)
        }
        book.save()
        if let s = r.stored { notify(s); botReply(from: peer, s.text) }
        updateBadge()
    }

    /// A notification for a new message, unless its conversation is open or muted.
    private func notify(_ m: ChatMessage) {
        guard openPeer != m.peer, !config.muted.contains(m.peer) else { return }
        let c = UNMutableNotificationContent()
        c.title = Room.title(m.peer) + (m.sender.map { " · \($0)" } ?? "")
        c.body = m.text
        c.sound = .default
        c.threadIdentifier = m.peer
        c.userInfo = ["peer": m.peer]
        // Reply from the notification (not in rooms the user only reads).
        if !m.peer.hasPrefix(Room.BULLETINS) { c.categoryIdentifier = "message" }
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: m.id.uuidString, content: c, trigger: nil))
    }

    private func updateBadge() {
        UNUserNotificationCenter.current().setBadgeCount(book.unread())
    }

    private func addPacket(_ e: PacketEntry) {
        historyDirty = true
        packets.insert(e, at: 0)
        if packets.count > Self.maxPackets { packets.removeLast(packets.count - Self.maxPackets) }
    }

    /// Every 5 s: writes a memory log line each minute, and straight away when memory has grown 150 MB since the
    /// last line (to catch a climb before iOS kills the app).
    private func memoryCheck(minute: Bool) {
        let mb = MemoryLog.footprintMB()
        let climbing = mb > memLast.mb + 150
        guard minute || climbing else { return }
        let trackPoints = tracks.values.reduce(0) { $0 + $1.count }
        let longest = tracks.max { $0.value.count < $1.value.count }
        let line = "\(appActive ? "fg" : "bg")  mem \(mb) MB  threads \(MemoryLog.threadCount())  regions \(MemoryLog.regionCount())"
            + "  since last: loc \(locationCount - memLast.loc) rf \(rfHeard - memLast.rf) inet \(isHeard - memLast.inet)"
            + " map \(RenderCount.map - memLast.map) (bg \(RenderCount.mapInBackground - memLast.mapBg))"
            + "  stations \(stations.count) trackpts \(trackPoints)" + (longest.map { " (most \($0.value.count) \($0.key))" } ?? "")
            + "  packets \(packets.count) log \(log.count) msgs \(book.messages.count)"
            + "  inet \(isState.label) radio \(radioState.label)" + (climbing && !minute ? "  CLIMBING" : "")
        MemoryLog.write(line)
        memLast = (mb, locationCount, rfHeard, isHeard, RenderCount.map, RenderCount.mapInBackground)
        if mb > 1000 && !memWarned {
            memWarned = true
            note("Memory use is high (\(mb) MB). Please send the Diagnostics report (Settings).")
        }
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
