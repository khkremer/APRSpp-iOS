import APRSCore
import SwiftUI

/// Choosing and setting up the Bluetooth radio or TNC (APRS++'s radio setup, BLE only).
struct RadioScreen: View {
    @Environment(Engine.self) private var engine
    @State private var path = ""

    var body: some View {
        @Bindable var engine = engine
        Form {
            Section {
                Toggle("Use a radio or TNC", isOn: $engine.config.radioOn)
                NavigationLink {
                    RadioPicker()
                } label: {
                    LabeledContent("Device", value: engine.config.radioName.isEmpty ? "Choose…" : engine.config.radioName)
                }
                Picker("Connection", selection: $engine.config.radioProtocol) {
                    Text("KISS").tag(RadioLink.Mode.kiss)
                    Text("Radio protocol").tag(RadioLink.Mode.benshi)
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
        .onDisappear { if path != engine.config.path { engine.config.path = path } }
    }

    @ViewBuilder private var radioDetails: some View {
        @Bindable var engine = engine
        let info = engine.radioInfo
        Section("This radio") {
            if let dev = info?.dev { LabeledContent("Firmware", value: "\(dev.softVer)") }
            if let pct = info?.batteryPct { LabeledContent("Battery", value: "\(pct)%") }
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
                if let ch = info?.aprsChannel { LabeledContent("APRS goes out on", value: ch.label) }
            }
        }
    }
}

/// Scans for Bluetooth LE devices and lets the user pick one.
struct RadioPicker: View {
    @Environment(Engine.self) private var engine
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let devices = engine.bluetooth.found.values.sorted { ($0.kiss ? 0 : 1, -$0.rssi) < ($1.kiss ? 0 : 1, -$1.rssi) }
        List {
            Section {
                ForEach(devices) { d in
                    Button {
                        engine.chooseRadio(id: d.id, name: d.name)
                        if d.kiss && engine.config.radioProtocol == .benshi { engine.config.radioProtocol = .kiss }
                        dismiss()
                    } label: {
                        HStack {
                            VStack(alignment: .leading) {
                                Text(d.name).foregroundStyle(.primary)
                                if d.kiss { Text("KISS TNC").font(.caption).foregroundStyle(.secondary) }
                            }
                            Spacer()
                            if d.id.uuidString == engine.config.radioId { Image(systemName: "checkmark") }
                            Text("\(d.rssi) dBm").font(.caption).foregroundStyle(.secondary).monospacedDigit()
                        }
                    }
                }
            } footer: {
                Text("Turn the radio's Bluetooth on (or put the TNC in range). Devices advertising the KISS service are listed first.")
            }
        }
        .overlay {
            if devices.isEmpty {
                if engine.bluetooth.state == .poweredOn || engine.bluetooth.state == .unknown {
                    ProgressView("Looking for Bluetooth devices…")
                } else {
                    ContentUnavailableView("Bluetooth is off", systemImage: "antenna.radiowaves.left.and.right.slash",
                                           description: Text("Turn Bluetooth on, and allow APRS++ to use it in the Settings app."))
                }
            }
        }
        .navigationTitle("Choose radio")
        .onAppear { engine.bluetooth.startScan() }
        .onDisappear { engine.bluetooth.stopScan() }
    }
}
