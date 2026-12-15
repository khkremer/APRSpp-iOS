import SwiftUI

struct PacketsScreen: View {
    @Environment(Engine.self) private var engine
    @State private var search = ""
    @State private var showRaw = false

    private var shown: [PacketEntry] {
        guard !search.isEmpty else { return engine.packets }
        return engine.packets.filter { $0.line.localizedCaseInsensitiveContains(search) }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                LinkStatusBar()
                List(shown) { e in
                    VStack(alignment: .leading, spacing: 2) {
                        HStack {
                            Text(e.packet.source).font(.headline)
                            Spacer()
                            Text(e.time.formatted(date: .omitted, time: .standard)).font(.caption).foregroundStyle(.secondary)
                        }
                        Text(e.packet.data.summary).font(.subheadline).lineLimit(3)
                        if showRaw {
                            Text(e.line).font(.caption.monospaced()).foregroundStyle(.secondary).lineLimit(4)
                        }
                    }
                }
                .listStyle(.plain)
                .overlay {
                    if engine.packets.isEmpty { ContentUnavailableView("No packets yet", systemImage: "antenna.radiowaves.left.and.right") }
                }
            }
            .navigationTitle("Packets")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $search, prompt: "Callsign or text")
            .toolbar {
                Toggle(isOn: $showRaw) { Label("Raw", systemImage: "chevron.left.forwardslash.chevron.right") }
            }
        }
    }
}
