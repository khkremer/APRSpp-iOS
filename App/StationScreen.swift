import APRSCore
import Charts
import CoreLocation
import MapKit
import SwiftUI

/// Distance and direction from us, e.g. "3.2 mi NE" or "5.1 km NE".
func distanceText(_ me: CLLocation?, _ s: Station) -> String? {
    guard let me else { return nil }
    let dir = compass(Int(bearing(from: me.coordinate, to: s.coordinate)))
    return Units.distance(meters: me.distance(from: s.location)) + " " + dir
}

func bearing(from a: CLLocationCoordinate2D, to b: CLLocationCoordinate2D) -> Double {
    let φ1 = a.latitude * .pi / 180, φ2 = b.latitude * .pi / 180, Δλ = (b.longitude - a.longitude) * .pi / 180
    let y = sin(Δλ) * cos(φ2), x = cos(φ1) * sin(φ2) - sin(φ1) * cos(φ2) * cos(Δλ)
    return (atan2(y, x) * 180 / .pi + 360).truncatingRemainder(dividingBy: 360)
}

/// How a station's packet reached us, in words.
func routeText(_ s: Station) -> String {
    let r = Path.route(s.path)
    if s.via != "RF" { return "Via internet" + (r.igate.map { " · iGate \($0)" } ?? "") }
    if s.heardDirect { return "Heard direct on your radio" }
    return "Via " + (r.hops.isEmpty ? ["a digipeater"] : r.hops).joined(separator: " → ")
}

/// A station's page: overview, track, weather, telemetry and its packets (APRS++'s StationScreen).
struct StationScreen: View {
    @Environment(Engine.self) private var engine
    @Environment(\.dismiss) private var dismiss
    let call: String
    var message: (String) -> Void
    @State private var tab = "Overview"
    @State private var tactical = ""
    @State private var asked = false

    var body: some View {
        let s = engine.stations[call]
        let tabs = ["Overview", "Track"] + (engine.weather[call] != nil ? ["Weather"] : []) + (engine.telemetry[call] != nil ? ["Telemetry"] : []) + ["Packets"]
        NavigationStack {
            VStack(spacing: 0) {
                Picker("", selection: $tab) { ForEach(tabs, id: \.self) { Text($0) } }
                    .pickerStyle(.segmented).padding(.horizontal).padding(.bottom, 6)
                switch tab {
                case "Track": TrackTab(call: call, showOnMap: showOnMap)
                case "Weather": WeatherTab(rows: engine.weather[call] ?? [])
                case "Telemetry": TelemetryTab(call: call)
                case "Packets": PacketsTab(call: call)
                default: overview(s)
                }
            }
            .navigationTitle("\(s.map { engine.emoji(for: $0) } ?? "📍")  \(engine.show(call))")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } }
        }
        .onAppear { tactical = engine.config.tactical[call.uppercased()] ?? "" }
        .onDisappear { if Aprs.isValidCall(call) { engine.setTactical(call, tactical) } }
    }

    private func showOnMap() { engine.mapFocus = call; dismiss() }

    @ViewBuilder private func overview(_ s: Station?) -> some View {
        let isCall = Aprs.isValidCall(call) && !(s?.isObject ?? false)
        List {
            Section {
                if let s {
                    LabeledContent("Heard", value: s.lastHeard.formatted(.relative(presentation: .named)) + (s.via == "RF" ? " · on your radio" : " · over the internet"))
                    Text(routeText(s)).font(.subheadline)
                    LabeledContent("Position", value: String(format: "%.5f, %.5f", s.lat, s.lon) + " · " + Maidenhead.locator(lat: s.lat, lon: s.lon))
                    if let d = distanceText(engine.myPosition, s) { LabeledContent("From you", value: d) }
                    if !s.isWeather, let k = s.speedKnots, k > 0 {
                        LabeledContent("Moving", value: "\(Units.speed(knots: Double(k))), heading \(s.courseDeg ?? 0)°")
                    }
                    if !s.comment.isEmpty { Text(s.comment) }
                    if !s.path.isEmpty { LabeledContent("Path") { Text(s.path).font(.caption.monospaced()) } }
                } else {
                    Text("Not heard recently.").foregroundStyle(.secondary)
                }
                if let st = engine.statuses[call] { LabeledContent("Status", value: st) }
                if let w = engine.weather[call]?.last { LabeledContent("Latest weather") { Text(w.line).font(.caption) } }
            }
            Section {
                if isCall { Button("Send a message", systemImage: "bubble.left") { message(call) } }
                if s != nil {
                    Button("Show on map", systemImage: "map") { showOnMap() }
                    Button("Navigate (Apple Maps)", systemImage: "car") {
                        let item = MKMapItem(placemark: MKPlacemark(coordinate: s!.coordinate))
                        item.name = call
                        item.openInMaps(launchOptions: [MKLaunchOptionsDirectionsModeKey: MKLaunchOptionsDirectionsModeDriving])
                    }
                }
                if isCall {
                    Button(asked ? "Asked: its position comes back as a beacon" : "Ask for its position now", systemImage: "location.magnifyingglass") {
                        engine.askPosition(call); asked = true
                    }
                    .disabled(asked || !engine.canSend)
                    Link(destination: URL(string: "https://www.qrz.com/db/\(Friends.base(call))")!) { Label("Look up on QRZ", systemImage: "person.text.rectangle") }
                    Link(destination: URL(string: "https://aprs.fi/info/a/\(call)")!) { Label("Open on aprs.fi", systemImage: "safari") }
                }
            }
            if isCall {
                let friend = engine.friendFor(call)
                Section {
                    Toggle(isOn: Binding(get: { friend != nil }, set: { engine.setFriend(call, $0) })) {
                        Label(friend.map { "Friend (\($0.call))" } ?? "Friend", systemImage: "star")
                    }
                    if let f = friend {
                        Picker("Alert when within", selection: Binding(get: { engine.config.proximity[f.call] }, set: { engine.setProximity(f.call, meters: $0) })) {
                            Text("Off").tag(Int?.none)
                            ForEach(Units.proximitySteps(current: engine.config.proximity[f.call]), id: \.self) { Text(Units.proximityLabel($0)).tag(Int?.some($0)) }
                        }
                    }
                    TextField("Tactical name (e.g. Shelter 3)", text: $tactical).onSubmit { engine.setTactical(call, tactical) }
                } footer: {
                    if friend != nil { Text("Friends are followed over the internet wherever they go.") }
                }
            }
        }
    }
}

private struct TrackTab: View {
    @Environment(Engine.self) private var engine
    let call: String
    var showOnMap: () -> Void
    var body: some View {
        let pts = engine.tracks[call] ?? []
        List {
            Section {
                Button("Show on map", systemImage: "map", action: showOnMap)
            } footer: { Text("\(pts.count) positions in the last 24 h") }
            ForEach(Array(pts.enumerated().reversed()), id: \.offset) { i, p in
                let moved = i > 0 ? CLLocation(latitude: pts[i - 1].lat, longitude: pts[i - 1].lon).distance(from: CLLocation(latitude: p.lat, longitude: p.lon)) : nil
                HStack {
                    Text(p.time.formatted(date: .omitted, time: .shortened)).monospacedDigit()
                    Text(String(format: "%.4f, %.4f", p.lat, p.lon)).font(.caption.monospaced())
                    Spacer()
                    if let m = moved { Text(m < 1000 ? "\(Int(m)) m" : Units.distance(meters: m)).font(.caption).foregroundStyle(.secondary) }
                }
            }
        }
    }
}

private struct WeatherTab: View {
    let rows: [WeatherRow]
    /// A time picked by touching any chart (APRS++ 1.0.12): every chart marks the report nearest to it, and the line
    /// at the top shows that report.
    @State private var picked: Date?

    var body: some View {
        let day = rows.filter { $0.time > Date().addingTimeInterval(-86400) }
        let report = picked.flatMap { t in day.min { abs($0.time.timeIntervalSince(t)) < abs($1.time.timeIntervalSince(t)) } }
        List {
            if let r = report {
                Section("Report at \(r.time.formatted(date: .omitted, time: .shortened))") {
                    Text(r.line).font(.headline)
                    Button("Clear") { picked = nil }
                }
            } else if let last = rows.last { Section("Now") { Text(last.line).font(.headline) } }
            Section {
                chart("Temperature \(Units.tempUnit)", day, report) { $0.tempF.map { Units.tempValue(f: Double($0)) } }
                chart("Wind \(Units.speedUnit)", day, report) { $0.windMph.map { Units.mphToShown(Double($0)) } }
                chart("Humidity %", day, report) { $0.humidity.map(Double.init) }
                chart("Pressure mb", day, report) { $0.pressure.map { Double($0) / 10 } }
                chart("Rain last hour \(Units.rainUnit)", day, report) { $0.rain1h.map { Units.rainValue(hundredths: $0) } }
            } header: {
                Text(report == nil ? "Last 24 hours · touch a chart to see any report" : "Last 24 hours")
            }
        }
    }

    @ViewBuilder private func chart(_ title: String, _ rows: [WeatherRow], _ report: WeatherRow?, _ value: (WeatherRow) -> Double?) -> some View {
        let pts = rows.compactMap { r in value(r).map { (r.time, $0) } }
        // This chart's own point nearest the picked report (a station may skip a value in some reports).
        let sel = report.flatMap { r in pts.min { abs($0.0.timeIntervalSince(r.time)) < abs($1.0.timeIntervalSince(r.time)) } }
        if pts.count >= 2 {
            VStack(alignment: .leading) {
                Text("\(title) · " + (sel.map { "at \($0.0.formatted(date: .omitted, time: .shortened)) \(String(format: "%.1f", $0.1))" }
                                     ?? "now \(String(format: "%.1f", pts.last!.1))"))
                    .font(.caption).fontWeight(sel != nil ? .semibold : .regular)
                Chart {
                    ForEach(pts, id: \.0) { p in LineMark(x: .value("Time", p.0), y: .value(title, p.1)) }
                    if let sel {
                        RuleMark(x: .value("Time", sel.0)).foregroundStyle(.secondary.opacity(0.5))
                        PointMark(x: .value("Time", sel.0), y: .value(title, sel.1)).symbolSize(60)
                    }
                }
                .chartYScale(domain: .automatic(includesZero: false))
                .chartXSelection(value: $picked)
                .frame(height: 120)
            }
        }
    }
}

private struct TelemetryTab: View {
    @Environment(Engine.self) private var engine
    let call: String
    var body: some View {
        let rows = engine.telemetry[call] ?? []
        let meta = (engine.telemetryMeta[call] ?? TelemetryMeta()).core
        List {
            if let latest = rows.last {
                Section("Latest (#\(latest.seq))") {
                    ForEach(Array(latest.values.enumerated()), id: \.offset) { i, raw in
                        LabeledContent(meta.names.indices.contains(i) && !meta.names[i].isEmpty ? meta.names[i] : "Channel \(i + 1)",
                                       value: String(format: "%.2f", meta.scale(i, raw)) + (meta.units.indices.contains(i) ? " " + meta.units[i] : ""))
                    }
                    if !latest.bits.isEmpty { LabeledContent("Bits") { Text(latest.bits).monospaced() } }
                }
            }
            Section("Reports") {
                ForEach(rows.reversed()) { r in
                    Text("\(r.time.formatted(date: .omitted, time: .shortened))  #\(r.seq)  \(r.values.map { String(format: "%g", $0) }.joined(separator: ","))  \(r.bits)")
                        .font(.caption.monospaced())
                }
            }
        }
    }
}

private struct PacketsTab: View {
    @Environment(Engine.self) private var engine
    let call: String
    var body: some View {
        let mine = engine.packets.filter { $0.packet.source.uppercased() == call.uppercased() || $0.line.contains(";\(call)") || $0.line.contains(")\(call)") }
        List {
            if mine.isEmpty { Text("No packets kept from this station.").foregroundStyle(.secondary) }
            ForEach(mine) { p in
                VStack(alignment: .leading) {
                    Text("\(p.time.formatted(date: .abbreviated, time: .standard)) · \(p.via)").font(.caption2).foregroundStyle(.secondary)
                    Text(p.line).font(.caption.monospaced())
                }
            }
        }
    }
}

/// All stations heard: search, newest or nearest, radio or weather only; friends first.
struct StationsScreen: View {
    @Environment(Engine.self) private var engine
    var message: (String) -> Void
    @State private var query = ""
    // The sort and filter stay as left, across screens and restarts (APRS++ 1.0.12).
    @AppStorage("stations.sort") private var sort = "newest"
    @AppStorage("stations.only") private var only = "all"
    @State private var selected: String?

    var body: some View {
        let me = engine.myPosition
        let recent = engine.recentStations
        let list = recent.filter { s in
            (query.isEmpty || s.id.localizedCaseInsensitiveContains(query) || engine.show(s.id).localizedCaseInsensitiveContains(query))
                && (only == "rf" ? s.via == "RF" : only == "wx" ? s.isWeather : true)
        }
        let sorted = list.sorted { a, b in
            let fa = engine.friendFor(a.id) != nil, fb = engine.friendFor(b.id) != nil
            if fa != fb { return fa }
            if sort == "nearest", let me { return me.distance(from: a.location) < me.distance(from: b.location) }
            return a.lastHeard > b.lastHeard
        }
        NavigationStack {
            VStack(spacing: 0) {
                LinkStatusBar()
                HStack {
                    Picker("Sort", selection: $sort) { Text("Newest").tag("newest"); Text("Nearest").tag("nearest") }.pickerStyle(.segmented)
                    Picker("Show", selection: $only) { Text("All").tag("all"); Text("Radio").tag("rf"); Text("Weather").tag("wx") }.pickerStyle(.segmented)
                }
                .padding(.horizontal).padding(.vertical, 6)
                List(sorted) { s in
                    Button { selected = s.id } label: {
                        HStack(alignment: .top) {
                            Text(engine.emoji(for: s)).font(.title2).frame(minWidth: 36)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(engine.show(s.id) + (engine.friendFor(s.id) != nil ? " ⭐" : "")).font(.headline).foregroundStyle(.primary)
                                let sub = [s.comment, engine.statuses[s.id] ?? ""].filter { !$0.isEmpty }.joined(separator: " · ")
                                if !sub.isEmpty { Text(sub).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
                            }
                            Spacer()
                            VStack(alignment: .trailing, spacing: 2) {
                                if let d = distanceText(me, s) { Text(d).font(.caption) }
                                Text(s.lastHeard.formatted(.relative(presentation: .numeric))).font(.caption2).foregroundStyle(.secondary)
                                if s.via == "RF" { Text("RF").font(.caption2.bold()).foregroundStyle(.green) }
                            }
                        }
                    }
                }
                .listStyle(.plain)
                .searchable(text: $query, prompt: "Find a callsign")
            }
            .navigationTitle("Stations (\(recent.count))")
            .navigationBarTitleDisplayMode(.inline)
            .sheet(item: Binding(get: { selected.map(SelectedCall.init) }, set: { selected = $0?.id })) { c in
                StationScreen(call: c.id) { peer in selected = nil; message(peer) }
            }
        }
    }
}

struct SelectedCall: Identifiable { let id: String }
