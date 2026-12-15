import APRSCore
import MapKit
import CoreLocation
import SwiftUI

struct MapScreen: View {
    @Environment(Engine.self) private var engine
    var openMessages: (String) -> Void
    @State private var camera: MapCameraPosition = .userLocation(fallback: .automatic)
    @State private var selected: Station?
    @State private var beaconMessage: String?
    @AppStorage("mapTrails") private var trails = true
    @AppStorage("mapDirect") private var direct = false
    @AppStorage("mapRfOnly") private var rfOnly = false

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
                if trails {
                    ForEach(Array(engine.tracks.filter { $0.value.count > 1 && shown($0.key) }), id: \.key) { _, pts in
                        MapPolyline(coordinates: pts.map { CLLocationCoordinate2D(latitude: $0.lat, longitude: $0.lon) })
                            .stroke(.blue.opacity(0.6), lineWidth: 3)
                    }
                }
                if direct, let me = engine.location.last {
                    // Stations heard directly on the radio (no digipeater).
                    ForEach(visible.filter { $0.via == "RF" && Path.route($0.path).direct }) { s in
                        MapPolyline(coordinates: [me.coordinate, s.coordinate]).stroke(.green.opacity(0.7), lineWidth: 2)
                    }
                }
                if let sel = selected, let route = route(for: sel) {
                    MapPolyline(coordinates: route).stroke(.orange, style: StrokeStyle(lineWidth: 4, lineCap: .round, dash: [10, 6]))
                }
                ForEach(visible) { s in
                    Annotation(engine.show(s.id), coordinate: s.coordinate, anchor: .center) {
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
            .overlay(alignment: .topLeading) {
                HStack(spacing: 6) {
                    chip("Trails", $trails)
                    chip("Heard direct", $direct)
                    chip("Radio only", $rfOnly)
                }
                .padding(8)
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
            StationScreen(call: s.id) { peer in
                selected = nil
                openMessages(peer)
            }
            .presentationDetents([.medium, .large])
        }
        .onChange(of: engine.mapFocus) { _, call in
            guard let call, let s = engine.stations[call] else { return }
            engine.mapFocus = nil
            let pts = (engine.tracks[call] ?? []).map { CLLocationCoordinate2D(latitude: $0.lat, longitude: $0.lon) } + [s.coordinate]
            let lats = pts.map(\.latitude), lons = pts.map(\.longitude)
            let span = MKCoordinateSpan(latitudeDelta: max(0.02, (lats.max()! - lats.min()!) * 1.4), longitudeDelta: max(0.02, (lons.max()! - lons.min()!) * 1.4))
            camera = .region(MKCoordinateRegion(center: CLLocationCoordinate2D(latitude: (lats.max()! + lats.min()!) / 2, longitude: (lons.max()! + lons.min()!) / 2), span: span))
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

extension MapScreen {
    private var visible: [Station] { engine.stations.values.filter { !rfOnly || $0.via == "RF" } }
    private func shown(_ call: String) -> Bool { !rfOnly || engine.stations[call]?.via == "RF" }

    /// The way a packet came: the station, the digipeaters we know positions for, then us (RF) or its iGate.
    private func route(for s: Station) -> [CLLocationCoordinate2D]? {
        let r = Path.route(s.path)
        var pts = [s.coordinate]
        for h in r.hops { if let d = engine.stations[h] { pts.append(d.coordinate) } }
        if s.via == "RF", let me = engine.location.last { pts.append(me.coordinate) }
        else if let g = r.igate, let gs = engine.stations[g] { pts.append(gs.coordinate) }
        return pts.count > 1 ? pts : nil
    }

    private func chip(_ label: String, _ on: Binding<Bool>) -> some View {
        Button { on.wrappedValue.toggle() } label: {
            Text(label).font(.caption.bold()).padding(.horizontal, 10).padding(.vertical, 5)
                .background(on.wrappedValue ? Color.accentColor : Color(.systemBackground).opacity(0.85), in: Capsule())
                .foregroundStyle(on.wrappedValue ? .white : .primary)
        }
    }
}
