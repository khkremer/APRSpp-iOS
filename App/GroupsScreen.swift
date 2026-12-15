import APRSCore
import SwiftUI

/// RF groups, ANSRVR groups and bulletins (APRS++'s "Groups & nets").
struct GroupsScreen: View {
    static let key = "::groups"
    @Environment(Engine.self) private var engine
    var open: (String) -> Void
    @State private var rfName = ""
    @State private var joinName = ""

    var body: some View {
        Form {
            Section {
                ForEach(engine.config.rfGroups.sorted(), id: \.self) { g in
                    Button { open(Room.RF_GROUP + g) } label: {
                        LabeledContent(g, value: "listening · radio only")
                    }
                }
                .onDelete { idx in
                    let sorted = engine.config.rfGroups.sorted()
                    for i in idx { engine.setListening(rfGroup: sorted[i], false) }
                }
                HStack {
                    TextField("Add an RF group, e.g. SRARC", text: $rfName)
                        .textInputAutocapitalization(.characters).autocorrectionDisabled()
                    Button("Add") {
                        let g = clean(rfName, max: 9)
                        engine.setListening(rfGroup: g, true)
                        rfName = ""
                        open(Room.RF_GROUP + g)
                    }
                    .disabled(clean(rfName, max: 9).count < 2)
                }
            } header: { Text("RF groups (radio, no internet)") } footer: {
                Text("Like the message groups on Kenwood and Yaesu radios: a post is addressed to the group's name and every station listening for it shows it. Local, radio only, nothing to join. Posts go out twice and aren't acknowledged. Common names are CQ, QST and ALL.")
            }

            Section {
                ForEach(engine.config.groups.keys.sorted(), id: \.self) { g in
                    Button { open(Room.GROUP + g) } label: {
                        LabeledContent(g, value: membership(g))
                    }
                }
                HStack {
                    TextField("Join a group, e.g. HOTG", text: $joinName)
                        .textInputAutocapitalization(.characters).autocorrectionDisabled()
                    Button("Join") {
                        let g = clean(joinName, max: 9)
                        engine.groupCommand(g, Messaging.joinGroup(g))
                        joinName = ""
                        open(Room.GROUP + g)
                    }
                    .disabled(clean(joinName, max: 9).count < 2 || !engine.canSend)
                }
            } header: { Text("Internet groups (ANSRVR)") } footer: {
                Text("Run by ANSRVR, an APRS server: a post reaches everyone in the group, wherever they are. Joining lasts 12 hours; posting renews it.")
            }

            Section {
                ForEach(bulletinRooms, id: \.self) { r in
                    Button { open(r) } label: {
                        LabeledContent(Room.title(r), value: engine.book.unread(r) > 0 ? "\(engine.book.unread(r)) new" : "")
                    }
                }
            } header: { Text("Bulletins") } footer: {
                Text("Bulletins heard nearby (BLN0–9, announcements, group bulletins) collect here. Writing in a bulletin room sends one bulletin.")
            }
        }
        .navigationTitle("Groups & bulletins")
        .foregroundStyle(.primary)
    }

    /// Bulletin rooms with messages, and "all bulletins" always.
    private var bulletinRooms: [String] {
        let have = engine.book.peers.filter { $0.hasPrefix(Room.BULLETINS) }
        return have.contains("BLN:ALL") ? have : ["BLN:ALL"] + have
    }

    private func membership(_ g: String) -> String {
        guard let t = engine.config.groups[g] else { return "" }
        let left = 12 * 3600 - Date().timeIntervalSince(t)
        return left > 0 ? "member, \(Int(left / 3600)) h \(Int(left.truncatingRemainder(dividingBy: 3600) / 60)) min left" : "expired"
    }

    private func clean(_ s: String, max: Int) -> String {
        String(s.uppercased().filter { $0.isLetter || $0.isNumber || $0 == "-" }.prefix(max))
    }
}
