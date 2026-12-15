import APRSCore
import Foundation

/// The user's settings, kept in UserDefaults as JSON. (APRS++'s Config, the parts the app uses so far.)
/// Every field has a default and missing keys are filled in, so settings saved by an older version still load.
struct Config: Codable, Equatable {
    var callsign = ""
    var aprsIs = true
    var server = AprsIs.defaultServer
    var rangeKm = 100

    /// Sending is allowed (messages, acks, beacons). Off until the user turns it on.
    var transmit = false
    /// Table and symbol, e.g. "/>" for a car.
    var symbol = "/["
    var comment = ""
    var beaconFormat = Beacon.Format.micE
    var micEStatus = "En route"
    /// "off", "fixed" or "smart".
    var beaconMode = "off"
    var beaconMinutes = 10
    /// Smart beaconing preset: "car", "bike" or "walk".
    var smartPreset = "car"
    /// Answer "?APRSP" position queries with a beacon.
    var answerQueries = true

    /// "off": 67-character parts; "auto": up to 200 to stations that have sent us a long one; "always".
    var longMessages = "off"
    /// RF groups we listen to (posts addressed to the name, e.g. "SRARC").
    var rfGroups: [String] = []
    /// ANSRVR groups and when we last joined or posted (membership lasts 12 hours).
    var groups: [String: Date] = [:]
    /// Conversations without notifications, and stations whose messages are ignored.
    var muted: [String] = []
    var blocked: [String] = []

    /// Where beacons get our position: "phone", "radio" (its GPS, radio protocol only) or "map" (a fixed spot).
    var positionSource = "phone"
    var fixedLat: Double?
    var fixedLon: Double?
    /// The radio's positioning-system setting to restore when its GPS is turned back on (7: GPS, BeiDou, GLONASS).
    var radioGpsSystems = 7
    /// Relay other stations' packets on the radio: "off", "fillin" (WIDE1-1) or "wide" (also WIDE2-N).
    var digipeater = "off"

    /// Seconds before the first retry (each later wait one step longer), and copies sent before giving up.
    var retryStepS = 30
    var maxTries = 6
    /// The nearest weather report in the status bar.
    var showWeather = true

    /// Days to keep stations, weather, telemetry and the packet log (tracks: a day at most).
    var keepDays = 7

    /// Emergency: Mic-E emergency beacons every minute.
    var emergency = false
    /// Messages that failed go again when their station is heard (to friends they always wait).
    var retryWhenHeard = true
    /// Alert when a friend comes back on the air after [friendGapMin] minutes of silence.
    var friendAlerts = true
    var friendGapMin = 120
    /// Friends' alert distance in miles, by friend callsign.
    var proximity: [String: Int] = [:]
    /// Tactical names by callsign ("KK4ABC-9" → "Shelter 3").
    var tactical: [String: String] = [:]

    /// QRX: fetch waiting messages when QRX says there are some.
    var qrxAutoPull = false
    /// MAIL: add APMAIL to the beacon comment so MAIL delivers stored messages when it hears us.
    var mailAuto = false
    /// The user's own message templates, one per line.
    var templates = ""

    /// Keep running (APRS-IS, beacons, message retries) in the background, using location updates.
    var keepRunning = true

    /// "bluetooth" (a radio or TNC over Bluetooth LE) or "audio" (any radio through a Digirig: the phone is the modem).
    var radioKind = "bluetooth"
    var ptt = AudioModem.Ptt.vox
    var modemTxDelayMs = 300
    /// Transmit level, percent.
    var modemTxLevel = 50

    /// Connect to the chosen Bluetooth radio or TNC.
    var radioOn = false
    /// The device's CoreBluetooth identifier, and its name for display.
    var radioId = ""
    var radioName = ""
    /// KISS, or the radio's own protocol (BTECH/Radioddity with KISS TNC off).
    var radioProtocol = RadioLink.Mode.kiss
    /// Memory the radio should send APRS on: -1 leave the radio's setting alone, -2 the current channel, else a channel id.
    var radioDataChannel = -1
    /// Digipeater path for packets we send on the radio.
    var path = "WIDE1-1,WIDE2-1"
    /// Where our packets go: "all" (radio and APRS-IS), "rf", "is", or "rf_first" (APRS-IS only without a radio).
    var routing = "all"

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = Config()
        func v<T: Decodable>(_ k: CodingKeys, _ def: T) -> T { (try? c.decodeIfPresent(T.self, forKey: k)) ?? def }
        callsign = v(.callsign, d.callsign)
        aprsIs = v(.aprsIs, d.aprsIs)
        server = v(.server, d.server)
        rangeKm = v(.rangeKm, d.rangeKm)
        transmit = v(.transmit, d.transmit)
        symbol = v(.symbol, d.symbol)
        comment = v(.comment, d.comment)
        beaconFormat = v(.beaconFormat, d.beaconFormat)
        micEStatus = v(.micEStatus, d.micEStatus)
        beaconMode = v(.beaconMode, d.beaconMode)
        beaconMinutes = v(.beaconMinutes, d.beaconMinutes)
        smartPreset = v(.smartPreset, d.smartPreset)
        answerQueries = v(.answerQueries, d.answerQueries)
        keepRunning = v(.keepRunning, d.keepRunning)
        longMessages = v(.longMessages, d.longMessages)
        qrxAutoPull = v(.qrxAutoPull, d.qrxAutoPull)
        emergency = v(.emergency, d.emergency)
        keepDays = v(.keepDays, d.keepDays)
        retryStepS = v(.retryStepS, d.retryStepS)
        maxTries = v(.maxTries, d.maxTries)
        showWeather = v(.showWeather, d.showWeather)
        positionSource = v(.positionSource, d.positionSource)
        fixedLat = v(.fixedLat, d.fixedLat)
        fixedLon = v(.fixedLon, d.fixedLon)
        radioGpsSystems = v(.radioGpsSystems, d.radioGpsSystems)
        digipeater = v(.digipeater, d.digipeater)
        retryWhenHeard = v(.retryWhenHeard, d.retryWhenHeard)
        friendAlerts = v(.friendAlerts, d.friendAlerts)
        friendGapMin = v(.friendGapMin, d.friendGapMin)
        proximity = v(.proximity, d.proximity)
        tactical = v(.tactical, d.tactical)
        mailAuto = v(.mailAuto, d.mailAuto)
        templates = v(.templates, d.templates)
        rfGroups = v(.rfGroups, d.rfGroups)
        groups = v(.groups, d.groups)
        muted = v(.muted, d.muted)
        blocked = v(.blocked, d.blocked)
        radioOn = v(.radioOn, d.radioOn)
        radioKind = v(.radioKind, d.radioKind)
        ptt = v(.ptt, d.ptt)
        modemTxDelayMs = v(.modemTxDelayMs, d.modemTxDelayMs)
        modemTxLevel = v(.modemTxLevel, d.modemTxLevel)
        radioId = v(.radioId, d.radioId)
        radioName = v(.radioName, d.radioName)
        radioProtocol = v(.radioProtocol, d.radioProtocol)
        radioDataChannel = v(.radioDataChannel, d.radioDataChannel)
        path = v(.path, d.path)
        routing = v(.routing, d.routing)
    }

    private static let key = "config"

    static func load() -> Config {
        guard let data = UserDefaults.standard.data(forKey: key),
              let c = try? JSONDecoder().decode(Config.self, from: data) else { return Config() }
        return c
    }

    func save() {
        if let data = try? JSONEncoder().encode(self) { UserDefaults.standard.set(data, forKey: Self.key) }
    }

    /// Settings that need a new radio connection when they change.
    func sameRadio(as o: Config) -> Bool {
        radioOn == o.radioOn && radioId == o.radioId && radioProtocol == o.radioProtocol && radioKind == o.radioKind
            && (radioKind != "audio" || (ptt == o.ptt && modemTxDelayMs == o.modemTxDelayMs && modemTxLevel == o.modemTxLevel))
    }

    /// The path as a list ("WIDE1-1,WIDE2-1" → two entries).
    var pathList: [String] { path.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces).uppercased() }.filter { !$0.isEmpty } }

    /// Settings that need a new APRS-IS connection when they change.
    func sameLink(as o: Config) -> Bool {
        callsign == o.callsign && aprsIs == o.aprsIs && server == o.server
    }
}
