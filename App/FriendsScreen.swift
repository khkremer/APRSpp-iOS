import APRSCore
import SwiftUI

/// Friends: who's on the air, alerts, and their alert distance (APRS++'s Friends section).
struct FriendsScreen: View {
    static let key = "::friends"
    @Environment(Engine.self) private var engine
    var open: (String) -> Void
    @State private var editing: Friend?
    @State private var adding = false

    var body: some View {
        let online = TimeInterval(30 * 60)
        let sorted = engine.friends.sorted { ($0.lastHeard ?? .distantPast) > ($1.lastHeard ?? .distantPast) }
        List {
            ForEach(sorted) { f in
                let on = f.lastHeard.map { Date().timeIntervalSince($0) < online } ?? false
                HStack {
                    Circle().fill(on ? .green : .gray.opacity(0.4)).frame(width: 10, height: 10)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(f.label).font(.headline)
                        Text(heard(f)).font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button { var g = f; g.bell.toggle(); engine.updateFriend(g) } label: {
                        Image(systemName: f.bell ? "bell.fill" : "bell.slash")
                    }
                    .buttonStyle(.borderless)
                }
                .contentShape(Rectangle())
                .contextMenu {
                    let target = f.heardAs.isEmpty ? f.call : f.heardAs
                    Button("Message \(target)", systemImage: "bubble.left") { open(target) }
                    Button("Edit", systemImage: "pencil") { editing = f }
                    Button("Remove friend", systemImage: "trash", role: .destructive) { engine.removeFriend(f.call) }
                }
                .onTapGesture { editing = f }
            }
            .onDelete { idx in for i in idx { engine.removeFriend(sorted[i].call) } }
        }
        .overlay {
            if engine.friends.isEmpty {
                ContentUnavailableView("No friends yet", systemImage: "star",
                                       description: Text("Add a callsign to see when they're on the air, wherever they are. Tap + or use the Friend switch on a station."))
            }
        }
        .navigationTitle("Friends")
        .toolbar { Button { adding = true } label: { Image(systemName: "plus") } }
        .sheet(isPresented: $adding) { FriendEditor(friend: nil) }
        .sheet(item: $editing) { FriendEditor(friend: $0) }
    }

    private func heard(_ f: Friend) -> String {
        guard let t = f.lastHeard else { return "Not heard yet" }
        var s = "\(f.heardAs.isEmpty ? f.call : f.heardAs) · \(t.formatted(.relative(presentation: .named))) · \(f.via == "RF" ? "radio" : "internet")"
        if let st = engine.stations[f.heardAs], let me = engine.myPosition {
            s += " · " + Units.distance(meters: me.distance(from: CLLocation(latitude: st.lat, longitude: st.lon)))
        }
        return s
    }
}

import CoreLocation

private struct FriendEditor: View {
    @Environment(Engine.self) private var engine
    @Environment(\.dismiss) private var dismiss
    let friend: Friend?
    @State private var call = ""
    @State private var name = ""
    @State private var exact = false
    @State private var near: Int?

    var body: some View {
        let c = call.ktTrimmed.uppercased()
        NavigationStack {
            Form {
                Section {
                    TextField("Callsign, e.g. N4XYZ", text: $call)
                        .textInputAutocapitalization(.characters).autocorrectionDisabled()
                        .disabled(friend != nil)
                    TextField("Name (optional)", text: $name)
                    if !c.contains("-") {
                        Toggle("Only \(c.isEmpty ? "this callsign" : c) itself, not its other SSIDs (-7, -9…)", isOn: $exact)
                    }
                } footer: {
                    Text("With an SSID, only that one station counts. Leave it off to follow all of them. They don't have to have been heard yet.")
                }
                Picker("Alert when within", selection: $near) {
                    Text("Off").tag(Int?.none)
                    ForEach(Units.proximitySteps(current: friend.flatMap { engine.config.proximity[$0.call] }), id: \.self) { Text(Units.proximityLabel($0)).tag(Int?.some($0)) }
                }
            }
            .navigationTitle(friend == nil ? "Add a friend" : "Edit friend")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        if var f = friend {
                            f.name = name.ktTrimmed; f.exact = exact && !c.contains("-")
                            engine.updateFriend(f)
                        } else {
                            engine.addFriend(c, name: name, exact: exact)
                        }
                        engine.setProximity(c, meters: near)
                        dismiss()
                    }
                    .disabled(Friends.base(c).count < 3)
                }
            }
            .onAppear {
                if let f = friend { call = f.call; name = f.name; exact = f.exact; near = engine.config.proximity[f.call] }
            }
        }
    }
}
