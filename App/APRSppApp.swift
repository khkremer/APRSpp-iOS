import SwiftUI

@main
struct APRSppApp: App {
    @State private var engine = Engine()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environment(engine)
                .task { engine.start() }
                .onChange(of: scenePhase) { _, phase in
                    if phase == .active { engine.becameActive() }
                }
        }
    }
}

struct ContentView: View {
    var body: some View {
        TabView {
            MapScreen()
                .tabItem { Label("Map", systemImage: "map") }
            PacketsScreen()
                .tabItem { Label("Packets", systemImage: "list.bullet.rectangle") }
            SettingsScreen()
                .tabItem { Label("Settings", systemImage: "gearshape") }
        }
    }
}

/// A one-line connection status, shown over the map and the packet list.
struct LinkStatusBar: View {
    @Environment(Engine.self) private var engine

    var body: some View {
        HStack(spacing: 6) {
            Circle().fill(color).frame(width: 8, height: 8)
            Text("APRS-IS: " + engine.isState.label).lineLimit(1)
            Spacer()
            Text("\(engine.stations.count) stations").monospacedDigit()
        }
        .font(.caption)
        .padding(.horizontal, 12).padding(.vertical, 6)
        .background(.bar)
    }

    private var color: Color {
        switch engine.isState {
        case .connected: return .green
        case .connecting: return .yellow
        case .failed: return .red
        case .off: return .gray
        }
    }
}
