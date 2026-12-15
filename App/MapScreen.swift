import MapKit
import SwiftUI

struct MapScreen: View {
    @Environment(Engine.self) private var engine
    @State private var camera: MapCameraPosition = .userLocation(fallback: .automatic)
    @State private var selected: Station?

    var body: some View {
        VStack(spacing: 0) {
            LinkStatusBar()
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
        }
        .sheet(item: $selected) { s in
            StationSheet(station: engine.stations[s.id] ?? s)
                .presentationDetents([.medium, .large])
        }
    }
}

struct StationSheet: View {
    let station: Station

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
            }
            .navigationTitle("\(station.emoji)  \(station.id)")
            .navigationBarTitleDisplayMode(.inline)
        }
    }
}
