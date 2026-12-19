import APRSCore
import MapKit
import CoreLocation
import SwiftUI

struct MapScreen: View {
    @Environment(Engine.self) private var engine
    @Environment(\.colorScheme) private var appScheme
    var openMessages: (String) -> Void
    @State private var camera: MapCameraPosition = .userLocation(fallback: .automatic)
    @State private var selected: Station?
    @State private var beaconMessage: String?
    @State private var pressedAt: CLLocationCoordinate2D?
    @State private var objectAt: CLLocationCoordinate2D?
    @State private var objectList = false
    @AppStorage("mapTrails") private var trails = true
    @AppStorage("mapDirect") private var direct = true
    /// The station opened with "Show on map": shown whatever the filters say.
    @State private var focused: String?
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
            MapReader { proxy in
            Map(position: $camera) {
                UserAnnotation()
                // Off screen, the map draws nothing: redrawing every station and trail on each packet while the app
                // runs in the background (CarPlay, other apps) is the suspect for the memory kill of 2026-12-16.
                let onScreen = engine.appActive
                let _ = RenderCount.count(onScreen)
                if onScreen {
                if trails {
                    ForEach(Array(engine.tracks.filter { $0.value.count > 1 && shown($0.key) }), id: \.key) { _, pts in
                        MapPolyline(coordinates: pts.map { CLLocationCoordinate2D(latitude: $0.lat, longitude: $0.lon) })
                            .stroke(.blue.opacity(0.6), lineWidth: 3)
                    }
                }
                if direct, let me = engine.myPosition {
                    // A line to each station heard directly on the radio (no digipeater) in the last half hour.
                    ForEach(visible.filter { $0.heardDirect && Date().timeIntervalSince($0.lastHeard) < 1800 }) { s in
                        MapPolyline(coordinates: [me.coordinate, s.coordinate]).stroke(.green.opacity(0.7), lineWidth: 2)
                    }
                }
                if let sel = selected, let route = route(for: sel) {
                    MapPolyline(coordinates: route).stroke(.orange, style: StrokeStyle(lineWidth: 4, lineCap: .round, dash: [10, 6]))
                }
                ForEach(visible) { s in
                    Annotation(engine.show(s.id), coordinate: s.coordinate, anchor: .center) {
                        Button { selected = s } label: {
                            Text(engine.emoji(for: s)).font(.title2)
                                .shadow(color: .white, radius: 2)
                        }
                        .buttonStyle(.plain)
                    }
                }
                ForEach(engine.objects.filter { $0.killsLeft == 0 }) { o in
                    Annotation(o.name, coordinate: CLLocationCoordinate2D(latitude: o.lat, longitude: o.lon), anchor: .center) {
                        Button { objectList = true } label: {
                            Text(o.emoji).font(.title2).padding(2).overlay(Circle().stroke(.orange, lineWidth: 2))
                        }
                        .buttonStyle(.plain)
                    }
                }
                if engine.config.positionSource == "map", let lat = engine.config.fixedLat, let lon = engine.config.fixedLon {
                    Marker("My set location", systemImage: "mappin", coordinate: CLLocationCoordinate2D(latitude: lat, longitude: lon)).tint(.purple)
                }
                }
            }
            // Long-press: set my location here, or place an object.
            .simultaneousGesture(
                LongPressGesture(minimumDuration: 0.6).sequenced(before: DragGesture(minimumDistance: 0, coordinateSpace: .local))
                    .onEnded { v in
                        if case .second(true, let drag?) = v, let c = proxy.convert(drag.location, from: .local) { pressedAt = c }
                    }
            )
            }
            // Setup › Map colors: match the app, or always light or dark (APRS++ 1.0.11).
            .environment(\.colorScheme, engine.config.mapColors == "light" ? .light : engine.config.mapColors == "dark" ? .dark : appScheme)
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
                    chip("Objects (\(engine.objects.filter { $0.killsLeft == 0 }.count))", .constant(false)) { objectList = true }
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
        #if DEBUG
        .onChange(of: engine.showMapKm) { _, km in
            guard let km, let me = engine.myPosition else { return }
            camera = .region(MKCoordinateRegion(center: me.coordinate, latitudinalMeters: km * 1000, longitudinalMeters: km * 1000))
            engine.showMapKm = nil
        }
        #endif
        .sheet(item: $selected) { s in
            StationScreen(call: s.id) { peer in
                selected = nil
                openMessages(peer)
            }
            .presentationDetents([.medium, .large])
        }
        .confirmationDialog(pressedAt.map { String(format: "%.5f, %.5f", $0.latitude, $0.longitude) } ?? "",
                            isPresented: Binding(get: { pressedAt != nil }, set: { if !$0 { pressedAt = nil } }), titleVisibility: .visible) {
            Button("Set my location here") { if let p = pressedAt { engine.setMapLocation(p) } }
            Button("Place an object here…") { objectAt = pressedAt }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("A set location is used for beacons instead of GPS (Settings → Position to go back).")
        }
        .sheet(item: Binding(get: { objectAt.map { Coord(c: $0) } }, set: { objectAt = $0?.c })) { p in
            PlaceObjectSheet(at: p.c)
        }
        .sheet(isPresented: $objectList) { ObjectsSheet() }
        .onChange(of: engine.mapFocus) { _, call in
            guard let call, let s = engine.stations[call] else { return }
            engine.mapFocus = nil
            focused = call
            // Centered on the station, as in APRS++, and wide enough for its track, up to about 2 degrees: one bad
            // point (0,0 from a tracker without a fix) must not zoom out to the whole world.
            let pts = engine.tracks[call] ?? []
            let dLat = pts.map { abs($0.lat - s.lat) }.filter { $0 < 1 }.max() ?? 0
            let dLon = pts.map { abs($0.lon - s.lon) }.filter { $0 < 1 }.max() ?? 0
            camera = .region(MKCoordinateRegion(center: s.coordinate, span: MKCoordinateSpan(latitudeDelta: max(0.02, dLat * 2.4),
                                                                                         longitudeDelta: max(0.02, dLon * 2.4))))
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
    private var visible: [Station] { engine.stations.values.filter(passes) }
    private func shown(_ call: String) -> Bool { engine.stations[call].map(passes) ?? false }
    /// "Radio only" and the "Show stations heard in the last" setting. "Heard direct" only draws lines, as in APRS++.
    private func passes(_ s: Station) -> Bool {
        s.id == focused || s.id == selected?.id || ((!rfOnly || s.via == "RF") && engine.isRecent(s))
    }

    /// The way a packet came: the station, the digipeaters we know positions for, then us (RF) or its iGate.
    private func route(for s: Station) -> [CLLocationCoordinate2D]? {
        let r = Path.route(s.path)
        var pts = [s.coordinate]
        for h in r.hops { if let d = engine.stations[h] { pts.append(d.coordinate) } }
        if s.via == "RF", let me = engine.myPosition { pts.append(me.coordinate) }
        else if let g = r.igate, let gs = engine.stations[g] { pts.append(gs.coordinate) }
        return pts.count > 1 ? pts : nil
    }

    private func chip(_ label: String, _ on: Binding<Bool>, action: (() -> Void)? = nil) -> some View {
        Button { if let action { action() } else { on.wrappedValue.toggle() } } label: {
            Text(label).font(.caption.bold()).padding(.horizontal, 10).padding(.vertical, 5)
                .background(on.wrappedValue ? Color.accentColor : Color(.systemBackground).opacity(0.85), in: Capsule())
                .foregroundStyle(on.wrappedValue ? .white : .primary)
        }
    }
}

private struct Coord: Identifiable { let c: CLLocationCoordinate2D; var id: String { "\(c.latitude),\(c.longitude)" } }

/// Place an object at a point: name, symbol, note, how long it stays, how often it's sent.
struct PlaceObjectSheet: View {
    @Environment(Engine.self) private var engine
    @Environment(\.dismiss) private var dismiss
    let at: CLLocationCoordinate2D
    @State private var name = ""
    @State private var note = ""
    @State private var symbol = "/."
    @State private var hours: Int? = 4
    @State private var useDate = false
    @State private var until = Date().addingTimeInterval(4 * 3600)
    @State private var interval = 10
    @State private var times: Int?

    var body: some View {
        let clean = String(name.uppercased().filter { $0.isLetter || $0.isNumber || $0 == "-" || $0 == " " }.prefix(9)).trimmingCharacters(in: .whitespaces)
        NavigationStack {
            Form {
                Section {
                    TextField("Name (up to 9 characters)", text: $name).textInputAutocapitalization(.characters).autocorrectionDisabled()
                    TextField("Note (up to 43 characters)", text: $note)
                } footer: { Text(String(format: "%.5f, %.5f · shown on everyone's map, e.g. SHELTER3, ROADBLOCK", at.latitude, at.longitude)) }
                Picker("Symbol", selection: $symbol) {
                    ForEach(MyObject.symbols, id: \.0) { s, label in
                        let c = Array(s)
                        Text(Symbols.emoji(table: c[0], symbol: c[1]) + " " + label).tag(s)
                    }
                }
                Section("Remove it") {
                    Picker("After", selection: $hours) {
                        ForEach([1, 4, 12, 24, 72], id: \.self) { h in Text(h < 24 ? "\(h) h" : "\(h / 24) day\(h > 24 ? "s" : "")").tag(Int?.some(h)) }
                        Text("Only when I remove it").tag(Int?.none)
                    }
                    .disabled(useDate)
                    Toggle("At a date and time", isOn: $useDate)
                    if useDate { DatePicker("When", selection: $until, in: Date()...) }
                }
                Section {
                    Picker("Send it", selection: $times) {
                        ForEach([1, 2, 3, 5], id: \.self) { n in Text(n == 1 ? "Once" : "\(n) times").tag(Int?.some(n)) }
                        Text("Until it's removed").tag(Int?.none)
                    }
                    if times != 1 { Picker("Every", selection: $interval) { ForEach([2, 5, 10, 20, 30], id: \.self) { Text("\($0) min").tag($0) } } }
                } footer: {
                    Text(times == nil ? "Sent every \(interval) min until it's removed or expires."
                         : times == 1 ? "Sent once, now. It stays on other stations' maps for a while, as their apps allow."
                         : "Sent \(times!) times, \(interval) min apart (the first one now), then it stops sending.")
                }
                if !engine.canSend { Text("Sending is off: it's saved and goes out once sending is on.").foregroundStyle(.red).font(.caption) }
            }
            .navigationTitle("Place an object")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Place") {
                        let expires = useDate ? until : hours.map { Date().addingTimeInterval(Double($0) * 3600) }
                        engine.placeObject(MyObject(name: clean, lat: at.latitude, lon: at.longitude, symbol: symbol,
                                                    comment: String(note.prefix(43)), expires: expires, intervalMin: interval, sendsLeft: times))
                        dismiss()
                    }
                    .disabled(clean.isEmpty)
                }
            }
        }
    }
}

struct ObjectsSheet: View {
    @Environment(Engine.self) private var engine
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            List {
                ForEach(engine.objects) { o in
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(o.emoji)  \(o.name)").font(.headline)
                        if !o.comment.isEmpty { Text(o.comment).font(.subheadline) }
                        Text(status(o)).font(.caption).foregroundStyle(.secondary)
                    }
                    .swipeActions {
                        if o.killsLeft == 0 { Button("Remove", role: .destructive) { engine.removeObject(o.id) } }
                    }
                }
            }
            .overlay { if engine.objects.isEmpty { ContentUnavailableView("No objects", systemImage: "mappin.slash", description: Text("Long-press the map to place one.")) } }
            .navigationTitle("Your objects")
            .toolbar { Button("Close") { dismiss() } }
        }
    }

    private func status(_ o: MyObject) -> String {
        if o.killsLeft > 0 { return "Being removed from everyone's maps…" }
        let sent = o.lastSent.map { "sent " + $0.formatted(.relative(presentation: .named)) } ?? "not sent yet"
        let until = o.expires.map { "until " + $0.formatted(date: .abbreviated, time: .shortened) } ?? "until you remove it"
        let how = switch o.sendsLeft {
        case nil: "Every \(o.intervalMin) min"
        case 0: "Done sending"
        case let left?: "\(left) more send\(left == 1 ? "" : "s"), every \(o.intervalMin) min"
        }
        return "\(how) · \(sent) · \(until). Swipe to remove."
    }
}
