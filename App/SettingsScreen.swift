import APRSCore
import SwiftUI

struct SettingsScreen: View {
    @Environment(Engine.self) private var engine
    /// Edited here and applied with Save, so typing a callsign doesn't reconnect on every letter.
    @State private var callsign = ""
    @State private var server = ""

    var body: some View {
        @Bindable var engine = engine
        NavigationStack {
            Form {
                Section {
                    TextField("Callsign with SSID, e.g. K5KHK-7", text: $callsign)
                        .textInputAutocapitalization(.characters)
                        .autocorrectionDisabled()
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
                    Picker("Range", selection: $engine.config.rangeKm) {
                        ForEach([25, 50, 100, 200, 500], id: \.self) { Text("\($0) km") }
                    }
                    LabeledContent("Status", value: engine.isState.label)
                } header: { Text("APRS-IS") } footer: {
                    Text("rotate.aprs2.net picks a working server for you; only change it if told to. "
                         + "Stations within the range of your position are shown, plus messages to you from anywhere.")
                }

                if callsign.uppercased() != engine.config.callsign || server != engine.config.server {
                    Section {
                        Button("Save") {
                            engine.config.callsign = callsign.uppercased().trimmingCharacters(in: .whitespaces)
                            engine.config.server = server.trimmingCharacters(in: .whitespaces)
                        }
                        .disabled(!callsign.isEmpty && !Aprs.isValidCall(callsign))
                    }
                }

                Section("Log") {
                    if engine.log.isEmpty { Text("Nothing yet").foregroundStyle(.secondary) }
                    ForEach(Array(engine.log.prefix(50).enumerated()), id: \.offset) { _, line in
                        Text(line).font(.caption.monospaced())
                    }
                }

                Section {
                    LabeledContent("Version", value: Engine.version)
                } footer: {
                    Text("An iOS port of APRS++ by Michael N4MAH. Free software under the GNU GPL version 3 or later.")
                }
            }
            .navigationTitle("Settings")
            .onAppear {
                callsign = engine.config.callsign
                server = engine.config.server
            }
        }
    }
}
