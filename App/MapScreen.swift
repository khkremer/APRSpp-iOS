import APRSCore
import MapKit
import SwiftUI

struct MapScreen: View {
    @Environment(Engine.self) private var engine
    var openMessages: (String) -> Void
    @State private var camera: MapCameraPosition = .userLocation(fallback: .automatic)
    @State private var selected: Station?
    @State private var beaconMessage: String?

    var body: some View {
        VStack(spacing: 0) {
            LinkStatusBar()
            if engine.config.emergency {
                Button { engine.setEmergency(false) } label: {
                    Text("🚨 EMERGENCY beacons every minute · tap to end").font(.caption.bold()).frame(maxWidth: .infinity).padding(6)
                }
                .background(.red).foregroundStyle(.white)
            }
            Map(position: $camera) {
                UserAnnotation()
                ForEach(Array(engine.stations.values)) { s in
                    Annotation(s.id, coordinate: s.coordinate, anchor: .center) {
                        Button { selected = s } label: {
                            Text(s.emoji).font(.title2)
                                .shadow(color: .white, radius: 2)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .mapControls {
                MapUserLocationButton()
                MapCompass()
                MapScaleView()
            }
            .overlay(alignment: .bottomLeading) {
                Button {
                    beaconMessage = engine.beaconNow() ?? "Position sent."
                } label: {
                    Label("Beacon", systemImage: "dot.radiowaves.left.and.right")
                }
                .buttonStyle(.borderedProminent)
                .padding()
            }
        }
        .sheet(item: $selected) { s in
            StationSheet(station: engine.stations[s.id] ?? s) { peer in
                selected = nil
                openMessages(peer)
            }
            .presentationDetents([.medium, .large])
        }
        .alert(beaconMessage ?? "", isPresented: Binding(get: { beaconMessage != nil }, set: { if !$0 { beaconMessage = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            if let last = engine.lastBeacon {
                Text("Last beacon \(last.formatted(date: .omitted, time: .shortened)). \(engine.beaconPlan)."
                     + (engine.heardBy.isEmpty ? "" : " Repeated by " + engine.heardBy.joined(separator: ", ") + "."))
            }
        }
    }
}

struct StationSheet: View {
    @Environment(Engine.self) private var engine
    let station: Station
    var message: (String) -> Void
    @State private var tactical = ""
    @State private var asked = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    if !station.comment.isEmpty { Text(station.comment) }
                    LabeledContent("Position", value: String(format: "%.5f, %.5f", station.lat, station.lon))
                    if let c = station.courseDeg, let s = station.speedKnots, s > 0 {
                        LabeledContent("Moving", value: "\(Int((Double(s) * 1.15078).rounded())) mph, heading \(c)°")
                    }
                    LabeledContent("Heard", value: station.lastHeard.formatted(.relative(presentation: .named)))
                    LabeledContent("Via", value: station.via)
                    if !station.path.isEmpty { LabeledContent("Path", value: station.path) }
                }
                if !station.isObject && Aprs.isValidCall(station.id) {
                    let call = station.id.uppercased()
                    let friend = engine.friendFor(call)
                    Section {
                        Button("Send a message", systemImage: "bubble.left") { message(call) }
                        Button(asked ? "Asked: its position comes back as a beacon" : "Ask for its position now", systemImage: "location.magnifyingglass") {
                            engine.askPosition(call); asked = true
                        }
                        .disabled(asked || !engine.canSend)
                        Toggle(isOn: Binding(get: { friend != nil }, set: { engine.setFriend(call, $0) })) {
                            Label(friend.map { "Friend (\($0.call))" } ?? "Friend", systemImage: "star")
                        }
                        if let f = friend {
                            Picker("Alert when within", selection: Binding(get: { engine.config.proximity[f.call] }, set: { engine.setProximity(f.call, miles: $0) })) {
                                Text("Off").tag(Int?.none)
                                ForEach([1, 2, 5, 10, 25], id: \.self) { Text("\($0) mi").tag(Int?.some($0)) }
                            }
                        }
                        TextField("Tactical name (e.g. Shelter 3)", text: $tactical)
                            .onSubmit { engine.setTactical(call, tactical) }
                    }
                }
            }
            .onAppear { tactical = engine.config.tactical[station.id.uppercased()] ?? "" }
            .onDisappear { if !station.isObject { engine.setTactical(station.id, tactical) } }
            .navigationTitle("\(station.emoji)  \(engine.show(station.id))")
            .navigationBarTitleDisplayMode(.inline)
        }
    }
}
