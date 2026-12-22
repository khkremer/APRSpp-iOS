import APRSCore
import SwiftUI

struct SettingsScreen: View {
    @Environment(Engine.self) private var engine
    /// Edited here and applied when editing ends (Return, another field, or leaving the screen),
    /// so typing a callsign doesn't reconnect on every letter.
    @State private var callsign = ""
    @State private var server = ""
    @State private var confirmEmergency = false
    @State private var clearAsk = false
    @FocusState private var focus: Field?

    private static func showLabel(_ min: Int) -> String {
        switch min {
        case ...0: "Everything kept"
        case ..<60: "\(min) minutes"
        case 60: "1 hour"
        case ...1440: "\(min / 60) hours"
        default: "\(min / 1440) days"
        }
    }
    private enum Field { case callsign, server }

    var body: some View {
        @Bindable var engine = engine
        NavigationStack {
            Form {
                Section {
                    TextField("Callsign with SSID, e.g. K5KHK-7", text: $callsign)
                        .textInputAutocapitalization(.characters)
                        .autocorrectionDisabled()
                        .focused($focus, equals: .callsign)
                        .submitLabel(.done)
                        .onSubmit(apply)
                    if !callsign.isEmpty && !Aprs.isValidCall(callsign) {
                        Text("Not a valid callsign (3–6 letters and digits, SSID 0–15).").font(.caption).foregroundStyle(.red)
                    }
                } header: { Text("Station") } footer: {
                    Text("Without a callsign APRS-IS gives a receive-only feed.")
                }

                Section {
                    Toggle("Connect to APRS-IS", isOn: $engine.config.aprsIs)
                    TextField("Server", text: $server)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                        .focused($focus, equals: .server)
                        .submitLabel(.done)
                        .onSubmit(apply)
                    Picker("Range", selection: $engine.config.rangeKm) {
                        ForEach([25, 50, 100, 200, 500], id: \.self) { km in Text(Units.metric ? "\(km) km" : "\(Int((Double(km) / 1.609344).rounded())) mi").tag(km) }
                    }
                    LabeledContent("Status", value: engine.isState.label)
                } header: { Text("APRS-IS") } footer: {
                    Text("rotate.aprs2.net picks a working server for you; only change it if told to. "
                         + "Stations within the range of your position are shown, plus messages to you from anywhere.")
                }

                Section {
                    NavigationLink {
                        RadioScreen()
                    } label: {
                        LabeledContent("Radio", value: engine.config.radioOn ? engine.radioState.label : "Off")
                    }
                } header: { Text("Radio") } footer: {
                    Text("A Bluetooth LE radio or TNC puts the app on the air (RF).")
                }

                Section {
                    Toggle("Allow sending", isOn: $engine.config.transmit)
                } header: { Text("Sending") } footer: {
                    Text("Messages, acks and position beacons go out on the radio, and on APRS-IS once the server has verified your callsign's passcode.")
                }

                Section {
                    Picker("Symbol", selection: $engine.config.symbol) {
                        ForEach(Beacon.COMMON_SYMBOLS, id: \.self) { s in
                            Text(Symbols.emoji(table: s.first!, symbol: s.last!) + "  " + symbolName(s)).tag(s)
                        }
                    }
                    TextField("Comment", text: $engine.config.comment)
                    Picker("Format", selection: $engine.config.beaconFormat) {
                        Text("Mic-E (shortest)").tag(Beacon.Format.micE)
                        Text("Compressed").tag(Beacon.Format.compressed)
                        Text("Plain").tag(Beacon.Format.plain)
                    }
                    if engine.config.beaconFormat == .micE {
                        Picker("Mic-E status", selection: $engine.config.micEStatus) {
                            ForEach(MicE.STATUSES.filter { $0 != MicE.EMERGENCY }, id: \.self) { Text($0) }
                        }
                    }
                    Picker("Automatic beacons", selection: $engine.config.beaconMode) {
                        Text("Off").tag("off")
                        Text("Every few minutes").tag("fixed")
                        Text("Smart beaconing").tag("smart")
                    }
                    if engine.config.beaconMode == "fixed" {
                        Stepper("Every \(engine.config.beaconMinutes) min", value: $engine.config.beaconMinutes, in: 1...60)
                    }
                    if engine.config.beaconMode == "smart" {
                        Picker("Moving by", selection: Binding(get: { engine.config.smartPreset }, set: { v in
                            // Custom starts from the preset that was chosen, so it's a small change rather than a blank form.
                            if v == "custom" && engine.config.smartPreset != "custom" {
                                let from = SmartBeacon.preset(engine.config.smartPreset)
                                engine.config.sbBase = engine.config.smartPreset
                                engine.config.sbFastSpeed = from.fastSpeed; engine.config.sbFastRate = from.fastRate
                                engine.config.sbSlowSpeed = from.slowSpeed; engine.config.sbSlowRate = from.slowRate
                            }
                            engine.config.smartPreset = v
                        })) {
                            Text("Car").tag("car"); Text("Bike").tag("bike"); Text("Walking").tag("walk"); Text("Custom").tag("custom")
                        }
                        if engine.config.smartPreset == "custom" { CustomSmartBeacon() }
                        Text(smartSummary(engine.config.smartBeacon) + " Uses GPS often, so it costs some battery.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Toggle("Answer position requests", isOn: $engine.config.answerQueries)
                    LabeledContent("Last beacon", value: engine.lastBeacon?.formatted(date: .omitted, time: .shortened) ?? "not yet")
                } header: { Text("Position beacons") } footer: {
                    Text(engine.beaconPlan + (engine.config.keepRunning ? "." : ", while the app is open."))
                }

                Section {
                    Picker("Long messages", selection: $engine.config.longMessages) {
                        Text("Off").tag("off"); Text("Automatic").tag("auto"); Text("Always").tag("always")
                    }
                    Picker("First retry after", selection: $engine.config.retryStepS) { ForEach([10, 30, 60], id: \.self) { Text("\($0) s").tag($0) } }
                    Picker("Copies before giving up", selection: $engine.config.maxTries) { ForEach([3, 6, 10], id: \.self) { Text("\($0)").tag($0) } }
                    Toggle("Send again when the station is heard", isOn: $engine.config.retryWhenHeard)
                    if !engine.config.blocked.isEmpty {
                        NavigationLink("Blocked stations (\(engine.config.blocked.count))") { BlockedList() }
                    }
                } header: { Text("Messages") } footer: {
                    switch engine.config.longMessages {
                    case "auto": Text("A station gets long messages (up to 200 characters) once it has sent you one. Others get 67-character parts.")
                    case "always": Text("Up to 200 characters in one message. Some radios cut them off at 67 characters and still acknowledge them.")
                    default: Text("Longer text is split into 67-character parts, which every station can read.")
                    }
                }

                Section {
                    Toggle("Alert when a friend is back on the air", isOn: $engine.config.friendAlerts)
                    Stepper("After \(engine.config.friendGapMin / 60) h of silence", value: $engine.config.friendGapMin, in: 30...720, step: 30)
                    NavigationLink("Tactical names (\(engine.config.tactical.count))") { TacticalList() }
                } header: { Text("Friends") } footer: {
                    Text("Friends are in Messages → ☰ → Friends. Tactical names (\"Shelter 3\") show instead of callsigns; set one on a station's page.")
                }

                Section {
                    Picker("Beacons use", selection: $engine.config.positionSource) {
                        Text("Phone GPS").tag("phone"); Text("Radio GPS").tag("radio"); Text("Set on the map").tag("map")
                    }
                    LabeledContent("Now", value: engine.positionText)
                    if let p = engine.myPosition {
                        LabeledContent("Position", value: String(format: "%.5f, %.5f", p.coordinate.latitude, p.coordinate.longitude)
                                       + " · " + Maidenhead.locator(lat: p.coordinate.latitude, lon: p.coordinate.longitude))
                    }
                } header: { Text("Position") } footer: {
                    switch engine.config.positionSource {
                    case "map": Text("Long-press the map and choose \"Set my location here\". Good for a fixed station indoors.")
                    case "radio": Text("The radio's GPS, read every 10 s (radio protocol only; turn its GPS on in Settings → Radio). The phone's GPS fills in when the radio has no fix.")
                    default: Text("The phone's GPS.")
                    }
                }

                Section {
                    Toggle(isOn: Binding(get: { engine.config.emergency }, set: { on in if on { confirmEmergency = true } else { engine.setEmergency(false) } })) {
                        Label("Emergency", systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red)
                    }
                } footer: {
                    Text("Beacons with the Mic-E EMERGENCY status every minute, which alerts every station and APRS client nearby. Only for a real emergency.")
                }

                Section {
                    Toggle("Keep running in the background", isOn: $engine.config.keepRunning)
                } header: { Text("Background") } footer: {
                    Text(engine.config.keepRunning
                         ? "APRS-IS, beacons and message retries carry on with the app closed, using location updates (the blue pill in the status bar). Costs some battery. Swiping the app away stops it."
                         : "The app pauses when you leave it. A connected radio still wakes it for incoming packets and messages; APRS-IS and timed beacons wait until you come back.")
                }

                Section {
                    Picker("Units", selection: $engine.config.units) {
                        Text("Automatic").tag("auto"); Text("Miles, °F").tag("imperial"); Text("Kilometres, °C").tag("metric")
                    }
                } footer: {
                    Text("For distances, speeds, temperature and rain everywhere in the app. Automatic follows your phone's region (now: \(Units.fromRegion() ? "kilometres" : "miles")).")
                }
                Section {
                    Picker("Map colors", selection: $engine.config.mapColors) {
                        Text("Match the app").tag("app"); Text("Always light").tag("light"); Text("Always dark").tag("dark")
                    }
                    Toggle("Keep the screen on", isOn: $engine.config.keepScreenOn)
                } header: { Text("Map and screen") } footer: {
                    Text("The map can stay light while the app is dark (easier to read in sunlight), or dark while the app is light (easier on the eyes at night). Keep the screen on is for a car mount: it applies only while APRS++ is open in front.")
                }
                Section {
                    Toggle("Nearest weather in the status bar", isOn: $engine.config.showWeather)
                    Picker("Show stations heard in the last", selection: $engine.config.showMinutes) {
                        ForEach([15, 30, 60, 120, 240, 480, 720, 1440, 4320, 0], id: \.self) { Text(Self.showLabel($0)).tag($0) }
                    }
                    Stepper("Keep history for \(engine.config.keepDays) day\(engine.config.keepDays == 1 ? "" : "s")", value: $engine.config.keepDays, in: 1...30)
                    Button("Clear stations and packets", role: .destructive) { clearAsk = true }
                } header: { Text("History") } footer: {
                    Text("Stations not heard for longer drop off the map and the list, but aren't deleted. Friends always show.\n\nHistory: stations, weather, telemetry and the packet log are kept for the days chosen; tracks for a day at most.")
                }
                .confirmationDialog("Clear history?", isPresented: $clearAsk, titleVisibility: .visible) {
                    Button("Clear stations and packets", role: .destructive) { engine.clearHistory(messages: false) }
                    Button("Clear everything, messages too", role: .destructive) { engine.clearHistory(messages: true) }
                } message: { Text("Messages still being sent are kept.") }

                Section("Log") {
                    if engine.log.isEmpty { Text("Nothing yet").foregroundStyle(.secondary) }
                    ForEach(Array(engine.log.prefix(50).enumerated()), id: \.offset) { _, line in
                        Text(line).font(.caption.monospaced())
                    }
                }

                Section {
                    Button("Quit APRS++…", role: .destructive) { engine.askQuit = true }
                } footer: { Text("Stops the radio, the internet, GPS, beacons and notifications until you start APRS++ again. Just leaving the app keeps it listening.") }

                Section {
                    NavigationLink("Diagnostics report") { DiagnosticsScreen() }
                } footer: { Text("For when something isn't working: a summary of every part of the station, to copy or share.") }

                Section {
                    LabeledContent("Version", value: Engine.versionAndBuild)
                    Link("N4MAH on QRZ (APRS++)", destination: URL(string: "https://www.qrz.com/db/N4MAH")!)
                    Link("K5KHK on QRZ (iOS port)", destination: URL(string: "https://www.qrz.com/db/K5KHK")!)
                    Link("APRS++ website", destination: URL(string: "https://aprs.linology.tech")!)
                    Link("User guide (iOS)", destination: URL(string: "https://khk.net/apps/aprspp/")!)
                    Link("Source code (GitHub)", destination: URL(string: "https://github.com/khkremer/APRSpp-iOS")!)
                } header: { Text("About") } footer: {
                    Text("APRS++ for iOS is a port of APRS++, created for the community, free of charge, by Michael N4MAH. Ported to iOS by Karl Heinz Kremer, K5KHK. Free software under the GNU GPL version 3 or later, with the author's permission for App Store distribution. Listening needs no licence; transmitting, on the radio or through the internet, needs an amateur radio licence. Map data © Apple and its providers. APRS was created by Bob Bruninga, WB4APR (SK); APRS is a registered trademark of APRS Software and Bob Bruninga.")
                }
            }
            .navigationTitle("Settings")
            .confirmationDialog("Send emergency beacons?", isPresented: $confirmEmergency, titleVisibility: .visible) {
                Button("Start emergency beacons", role: .destructive) { engine.setEmergency(true) }
            } message: {
                Text("Every station and APRS client nearby will be alerted. Use it only when life or property is in danger.")
            }
            .onAppear {
                callsign = engine.config.callsign
                server = engine.config.server
            }
            .onChange(of: focus) { _, _ in apply() }
            .onDisappear(perform: apply)
        }
    }
}

extension SettingsScreen {
    /// Stores the callsign and server as typed (callsign in capitals). An invalid callsign is kept too, so it
    /// isn't lost; it just logs in receive-only and can't send until it's fixed.
    private func apply() {
        let c = callsign.ktTrimmed.uppercased()
        let s = server.ktTrimmed
        if c != callsign { callsign = c }
        if c != engine.config.callsign { engine.config.callsign = c }
        if s != engine.config.server { engine.config.server = s }
    }
}

private func symbolName(_ s: String) -> String {
    switch s {
    case "/[": return "Person"
    case "/>": return "Car"
    case "/-": return "House"
    case "/k": return "Pickup"
    case "/b": return "Bicycle"
    case "/<": return "Motorcycle"
    case "/j": return "Jeep"
    case "/v": return "Van"
    default: return s
    }
}

private struct BlockedList: View {
    @Environment(Engine.self) private var engine
    var body: some View {
        List {
            ForEach(engine.config.blocked, id: \.self) { Text($0) }
                .onDelete { idx in for i in idx { engine.setBlocked(engine.config.blocked[i], false) } }
        }
        .navigationTitle("Blocked")
    }
}

private struct TacticalList: View {
    @Environment(Engine.self) private var engine
    @State private var sent: Int?
    var body: some View {
        List {
            Section {
                ForEach(engine.config.tactical.keys.sorted(), id: \.self) { k in
                    LabeledContent(engine.config.tactical[k] ?? "", value: k)
                }
                .onDelete { idx in
                    let keys = engine.config.tactical.keys.sorted()
                    for i in idx { engine.setTactical(keys[i], nil) }
                }
            } footer: { Text("Set a name on a station's page (tap it on the map). Names other stations share are offered to you.") }
            Section {
                Button("Share these names (TACTICAL message)") { sent = engine.shareTactical() }
                    .disabled(engine.config.tactical.isEmpty || !engine.canSend)
                if let sent { Text("Sent as \(sent) message(s)").font(.caption) }
            }
        }
        .navigationTitle("Tactical names")
    }
}

private struct DiagnosticsScreen: View {
    @Environment(Engine.self) private var engine
    var body: some View {
        let text = engine.diag.joined(separator: "\n")
        List {
            Section {
                Button("Run") { engine.runDiagnostics() }
                if !text.isEmpty {
                    Button("Copy") { UIPasteboard.general.string = text }
                    ShareLink(item: text) { Label("Share", systemImage: "square.and.arrow.up") }
                }
            } footer: { Text("Looks at every part of the station. It doesn't change anything.") }
            if !text.isEmpty {
                Section { Text(text).font(.caption2.monospaced()).textSelection(.enabled) }
            }
        }
        .navigationTitle("Diagnostics")
        .onAppear { if engine.diag.isEmpty { engine.runDiagnostics() } }
    }
}

/// "Stopped (under 5 mph): every 30 min · at 60 mph and faster: every 90 s · …" in the user's units.
private func smartSummary(_ sb: SmartBeacon) -> String {
    func every(_ s: Int) -> String { s >= 120 && s % 60 == 0 ? "every \(s / 60) min" : "every \(s) s" }
    return "Stopped (under \(Units.speed(mph: sb.slowSpeed))): \(every(sb.slowRate)) · at \(Units.speed(mph: sb.fastSpeed)) and faster: "
        + "\(every(sb.fastRate)) · in between, more often as you speed up · after a turn: right away."
}

/// Custom smart beaconing (APRS++ 1.0.7): "Moving fast: above [60] mph, every [90] s" and "Stopped: below [5] mph,
/// every [30] min". Speeds are typed in the user's units and kept in mph.
private struct CustomSmartBeacon: View {
    @Environment(Engine.self) private var engine

    var body: some View {
        let c = engine.config
        line("Moving fast: above", speed: c.sbFastSpeed, rate: c.sbFastRate, unit: "s", div: 1) { s, r in
            engine.config.sbFastSpeed = s; engine.config.sbFastRate = r
        }
        line("Stopped: below", speed: c.sbSlowSpeed, rate: c.sbSlowRate, unit: "min", div: 60) { s, r in
            engine.config.sbSlowSpeed = s; engine.config.sbSlowRate = r
        }
        if c.sbFastSpeed <= c.sbSlowSpeed {
            Text("\"Moving fast\" needs a higher speed than \"Stopped\"; until then it uses \(Units.speed(mph: c.sbSlowSpeed + 1)).")
                .font(.caption).foregroundStyle(.red)
        }
        if c.sbSlowRate < c.sbFastRate {
            Text("\"Stopped\" should beacon less often than \"Moving fast\"; until then it uses the same rate.").font(.caption).foregroundStyle(.red)
        }
        Text("In between, the faster you go the more often it beacons. Turns still send a beacon straight away, as in the "
             + "\(["bike": "Bike", "walk": "Walking"][c.sbBase] ?? "Car") preset this started from.").font(.caption).foregroundStyle(.secondary)
    }

    private func line(_ label: String, speed: Double, rate: Int, unit: String, div: Int, save: @escaping (Double, Int) -> Void) -> some View {
        HStack(spacing: 6) {
            Text(label)
            Spacer()
            NumberField(value: Int(Units.mphToShown(speed).rounded()), suffix: Units.speedUnit) { v in save(Units.shownToMph(Double(v)), rate) }
            Text("every")
            NumberField(value: rate / div, suffix: unit) { v in save(speed, v * div) }
        }
    }
}

/// A small whole-number field that saves on every valid edit (1–999).
private struct NumberField: View {
    let value: Int
    let suffix: String
    let save: (Int) -> Void
    @State private var text = ""

    var body: some View {
        HStack(spacing: 2) {
            TextField("", text: $text)
                .keyboardType(.numberPad)
                .multilineTextAlignment(.trailing)
                .frame(width: 40)
                .onChange(of: text) { _, t in
                    let digits = String(t.filter(\.isNumber).prefix(3))
                    if digits != t { text = digits }
                    if let v = Int(digits), v > 0 { save(v) }
                }
            Text(suffix).font(.caption).foregroundStyle(.secondary)
        }
        .onAppear { text = "\(value)" }
        .onChange(of: value) { _, v in if Int(text) != v { text = "\(v)" } }
    }
}
