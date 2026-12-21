import APRSCore
import SwiftUI

/// Choosing and setting up the Bluetooth radio or TNC (APRS++'s radio setup, BLE only).
struct RadioScreen: View {
    @Environment(Engine.self) private var engine
    @State private var path = ""
    @State private var gpsBusy = false
    @State private var gpsMessage: String?
    @State private var tcpAddress = ""

    var body: some View {
        @Bindable var engine = engine
        Form {
            Section {
                Toggle("Use a radio", isOn: $engine.config.radioOn)
                Picker("Radio type", selection: $engine.config.radioKind) {
                    Text("Bluetooth radio or TNC").tag("bluetooth")
                    Text("Audio interface (Digirig)").tag("audio")
                    Text("TNC on the network").tag("tcp")
                }
            } footer: {
                Text(engine.config.radioKind == "bluetooth" ? "For the UV-PRO, GA-5WB and similar radios, or a Bluetooth TNC: the radio does the packet modem work."
                     : engine.config.radioKind == "audio" ? "Any radio with a Digirig (or another USB audio interface) plugged into the phone: the phone does the packet modem work."
                     : "A TNC or modem reached over the network with KISS over TCP: Graywolf, Dire Wolf (on a Raspberry Pi, say), or another KISS server.")
            }

            if engine.config.radioKind == "audio" { modemSettings } else if engine.config.radioKind == "tcp" { tcpSettings } else {
            Section {
                NavigationLink {
                    RadioPicker()
                } label: {
                    LabeledContent("Device", value: engine.config.radioName.isEmpty ? "Choose…" : engine.config.radioName)
                }
                Picker("Connection", selection: $engine.config.radioProtocol) {
                    Text("KISS (TNC or KISS TNC on)").tag(RadioLink.Mode.kiss)
                    Text("Radio protocol (KISS TNC off)").tag(RadioLink.Mode.benshi)
                }
                LabeledContent("Status", value: engine.radioState.label)
            } footer: {
                Text(engine.config.radioProtocol == .benshi
                     ? "For BTECH UV-PRO, Radioddity GA-5WB, Vero VR-N76 and relatives with their KISS TNC off. The app talks to the radio directly: packets, battery, channels. The first connection needs the radio in Bluetooth pairing mode; iOS asks to pair. Close the radio's own app first: the radio talks to one app at a time."
                     : "A KISS TNC over Bluetooth LE (KissTNC, Mobilinkd), or one of the radios above with its KISS TNC turned on. The radio or TNC does the packet modem work.")
            }

            if engine.config.radioProtocol == .benshi, engine.radioState == .connected {
                radioDetails
            }
            }

            Section {
                Picker("Digipeater", selection: $engine.config.digipeater) {
                    Text("Off").tag("off"); Text("Fill-in (WIDE1-1)").tag("fillin"); Text("Wide (WIDE1 and WIDE2)").tag("wide")
                }
                if engine.config.digipeater != "off" { LabeledContent("Relayed since start", value: "\(engine.relayCount)") }
            } header: { Text("Digipeater") } footer: {
                Text("Relay other stations' packets on the radio, for areas where no digipeater hears them. Fill-in suits a home or field station; Wide only where a wide-area digipeater is missing. Needs sending on.")
            }

            Section {
                TextField("Path", text: $path)
                    .textInputAutocapitalization(.characters)
                    .autocorrectionDisabled()
                    .onSubmit { engine.config.path = path }
                Picker("Send on", selection: $engine.config.routing) {
                    Text("Radio and APRS-IS").tag("all")
                    Text("Radio first, else APRS-IS").tag("rf_first")
                    Text("Radio only").tag("rf")
                    Text("APRS-IS only").tag("is")
                }
            } header: { Text("Sending") } footer: {
                Text("WIDE1-1,WIDE2-1 suits most places; use WIDE1-1 alone near busy digipeaters. Sending also needs \"Allow sending\" in Settings.")
            }
        }
        .navigationTitle("Radio")
        .onAppear { path = engine.config.path }
        .task { await engine.refreshRadioSettings() }
        .onDisappear { if path != engine.config.path { engine.config.path = path } }
    }

    private func warn(_ t: String) -> some View { Text("⚠️ " + t).font(.caption).foregroundStyle(.red) }

    /// KISS over TCP (APRS++ 1.0.12): the TNC's address, saved when editing ends so typing doesn't reconnect on every letter.
    private var tcpSettings: some View {
        Section {
            TextField("Address and port, e.g. 192.168.1.50:8001", text: $tcpAddress)
                .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                .onSubmit { engine.config.tcpAddress = tcpAddress.trimmingCharacters(in: .whitespaces) }
                .onAppear { tcpAddress = engine.config.tcpAddress }
                .onDisappear { engine.config.tcpAddress = tcpAddress.trimmingCharacters(in: .whitespaces) }
            LabeledContent("Status", value: engine.radioState.label)
        } footer: {
            Text("The computer running the TNC and its KISS port (Dire Wolf's usual port is 8001). Your phone must be on the same network, or reach it through a VPN. In the background the connection lasts only while \"Keep running in background\" is on.")
        }
    }

    @ViewBuilder private var modemSettings: some View {
        @Bindable var engine = engine
        Section {
            LabeledContent("Status", value: engine.radioState.label)
            if let m = engine.modem {
                LabeledContent("Audio", value: m.route)
                TimelineView(.periodic(from: .now, by: 0.25)) { _ in
                    HStack {
                        Text("Input level")
                        ProgressView(value: Double(min(1, m.level * 2)))
                        if m.busy { Text("packet").font(.caption).foregroundStyle(.green) }
                    }
                }
            }
            Button("Restart the modem") { engine.restartRadio() }
        } header: { Text("Sound-card modem") } footer: {
            Text("Plug the Digirig in (USB-C, or Lightning with Apple's camera adapter) before turning this on. Set the radio's volume so the input level sits around the middle on packets.")
        }
        Section {
            Picker("Keying (PTT)", selection: $engine.config.ptt) {
                ForEach(AudioModem.Ptt.allCases, id: \.self) { Text($0.label).tag($0) }
            }
            Stepper("TX delay \(engine.config.modemTxDelayMs) ms", value: $engine.config.modemTxDelayMs, in: 100...1000, step: 50)
            VStack(alignment: .leading) {
                Text("Transmit level \(engine.config.modemTxLevel)%")
                Slider(value: Binding(get: { Double(engine.config.modemTxLevel) }, set: { engine.config.modemTxLevel = Int($0) }), in: 5...100, step: 5)
            }
            Button("Send a 3-second test tone (transmits!)") { engine.modem?.testTone() }.disabled(engine.modem == nil)
        } header: { Text("Transmitting") } footer: {
            Text("iOS can't key a Digirig Mobile's serial PTT: set the radio to VOX, or use a Digirig Lite's VOX with the right-channel tone. A longer TX delay gives the VOX time to key up. Set the level so a radio nearby hears a clear, not distorted, tone.")
        }
    }

    @ViewBuilder private var radioDetails: some View {
        @Bindable var engine = engine
        let info = engine.radioInfo
        Section("This radio") {
            if let dev = info?.dev { LabeledContent("Firmware", value: "\(dev.softVer)") }
            if let pct = info?.batteryPct { LabeledContent("Battery", value: "\(pct)%") }
            if let st = info?.settings {
                Text("Squelch \(st.squelch) · KISS TX delay \(st.kissTxDelay * 10) ms · mic gain \(st.micGain)/7").font(.caption)
                if st.kissEnabled { warn("The radio's KISS TNC is on, but Connection above is set to Radio protocol, which needs it off: packets may not get through. Turn it off on the radio (General Settings › KISS TNC), or set Connection to KISS.") }
                if st.kissTxDelay < 15 { warn("KISS TX delay is \(st.kissTxDelay * 10) ms: digipeaters may miss the start of packets. About 300 ms is safer (radio menu › KISS TNC).") }
                if st.noiseSuppression { warn("Noise suppression is on: it can distort packet tones so digipeaters can't decode them. Try it off.") }
                if st.squelch == 0 { warn("Squelch is 0 (open): the radio may never find the channel clear to send.") }
            }
            if let b = info?.bss, !b.aprsFormat { warn("The radio's own beacons use BTECH's BSS format, not APRS.") }
            if let s = info?.settings {
                Toggle("Radio's GPS", isOn: Binding(get: { s.gpsOn }, set: { on in
                    gpsBusy = true
                    Task { gpsMessage = await engine.setRadioGps(on); gpsBusy = false }
                }))
                .disabled(gpsBusy)
                if let st = info?.status { LabeledContent("GPS fix", value: st.gpsLocked ? "locked" : "none") }
                if let m = gpsMessage { Text(m).font(.caption).foregroundStyle(.secondary) }
            }
            if let bss = info?.bss, !bss.callsign.isEmpty {
                LabeledContent("Radio's own beacon", value: "\(bss.callsign)-\(bss.ssid)" + (bss.shareLocation ? ", every \(bss.intervalS) s" : ", off"))
            }
            if info?.loading ?? true {
                HStack { ProgressView(); Text("Reading channels…").foregroundStyle(.secondary) }
            } else if let channels = info?.channels, !channels.isEmpty {
                Picker("APRS channel", selection: $engine.config.radioDataChannel) {
                    Text("Leave as the radio has it").tag(-1)
                    Text("The current channel").tag(-2)
                    ForEach(channels, id: \.id) { ch in
                        Text((ch.isAprs ? "📡 " : "") + ch.label).tag(ch.id)
                    }
                }
                if let ch = info?.aprsChannel {
                    LabeledContent("APRS goes out on", value: ch.label)
                    Text("\(ch.wide ? "Wide" : "Narrow") · \(ch.powerLabel) power · TX " + String(format: "%.4f MHz", Double(ch.txHz) / 1e6)).font(.caption)
                    if !ch.isAprs { warn("Not an APRS frequency: beacons and messages would go out here.") }
                    if ch.txDisabled { warn("This channel has transmit turned off.") }
                    if !ch.wide { warn("Narrow halves packet audio; APRS expects wide (25 kHz).") }
                }
            }
        }
    }
}

/// Scans for Bluetooth LE devices and lets the user pick one: radios and TNCs only, unless asked for all.
struct RadioPicker: View {
    @Environment(Engine.self) private var engine
    @Environment(\.dismiss) private var dismiss
    @State private var showAll = false
    @State private var find = ""

    var body: some View {
        // Radios and TNCs first, each group A to Z (a steady order while the scan goes on).
        let all = engine.bluetooth.found.values.sorted { ($0.relevant ? 0 : 1, $0.name.lowercased()) < ($1.relevant ? 0 : 1, $1.name.lowercased()) }
        let devices = showAll ? all : all.filter(\.relevant)
        let q = find.trimmingCharacters(in: .whitespaces)
        let shown = q.isEmpty ? devices : devices.filter { $0.name.localizedCaseInsensitiveContains(q) }
        List {
            Section {
                ForEach(shown) { d in
                    Button { choose(d) } label: { row(d) }
                }
                if !devices.isEmpty && shown.isEmpty { Text("No device matches \"\(q)\".").foregroundStyle(.secondary) }
            } footer: {
                Text("Turn the radio's Bluetooth on (or put the TNC in range). Radios are recognised by their Bluetooth service or model name (UV-PRO, GA-5WB, VR-N76…); KISS TNCs by the KISS service.")
            }
            Section {
                Toggle("Show all Bluetooth devices", isOn: $showAll)
            } footer: {
                Text("If your radio or TNC isn't listed, it may not say what it is: show everything and pick it by name.")
            }
        }
        .overlay {
            if devices.isEmpty {
                if engine.bluetooth.state == .poweredOn || engine.bluetooth.state == .unknown {
                    ProgressView("Looking for radios and TNCs…")
                } else {
                    ContentUnavailableView("Bluetooth is off", systemImage: "antenna.radiowaves.left.and.right.slash",
                                           description: Text("Turn Bluetooth on, and allow APRS++ to use it in the Settings app."))
                }
            }
        }
        .navigationTitle("Choose radio")
        .searchable(text: $find, prompt: "Search \(devices.count) devices")
        .onAppear { engine.bluetooth.startScan() }
        .onDisappear { engine.bluetooth.stopScan() }
    }

    private func choose(_ d: Bluetooth.Found) {
        engine.chooseRadio(id: d.id, name: d.name)
        // Pick the connection type that matches what the device says it is.
        switch d.kind {
        case .kiss: engine.config.radioProtocol = .kiss
        case .radio: engine.config.radioProtocol = .benshi
        case .other: break
        }
        dismiss()
    }

    private func row(_ d: Bluetooth.Found) -> some View {
        HStack {
            VStack(alignment: .leading) {
                Text(d.name).foregroundStyle(.primary)
                switch d.kind {
                case .kiss: Text("KISS TNC").font(.caption).foregroundStyle(.secondary)
                case .radio: Text("Radio").font(.caption).foregroundStyle(.secondary)
                case .other: EmptyView()
                }
            }
            Spacer()
            if d.id.uuidString == engine.config.radioId { Image(systemName: "checkmark") }
            Text(d.rssi.map { "\($0) dBm" } ?? "connected").font(.caption).foregroundStyle(.secondary).monospacedDigit()
        }
    }
}
