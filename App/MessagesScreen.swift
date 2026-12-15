import APRSCore
import SwiftUI

struct MessagesScreen: View {
    @Environment(Engine.self) private var engine
    @Binding var path: [String]
    @State private var composing = false
    @State private var newPeer = ""

    var body: some View {
        NavigationStack(path: $path) {
            List {
                ForEach(engine.book.peers, id: \.self) { peer in
                    NavigationLink(value: peer) { row(peer) }
                }
                .onDelete { idx in
                    for i in idx { engine.deleteConversation(engine.book.peers[i]) }
                }
            }
            .listStyle(.plain)
            .overlay {
                if engine.book.peers.isEmpty {
                    ContentUnavailableView("No messages", systemImage: "bubble.left.and.bubble.right",
                                           description: Text("Tap the pencil to write to a station."))
                }
            }
            .navigationTitle("Messages")
            .navigationDestination(for: String.self) { key in
                switch key {
                case GroupsScreen.key: GroupsScreen(open: { path.append($0) })
                case FriendsScreen.key: FriendsScreen(open: { path.append($0) })
                case MessageScreens.services: ServicesScreen(open: open)
                case MessageScreens.nets: NetsScreen(open: open)
                case MessageScreens.spot: SpotScreen(open: open)
                default: ConversationView(peer: key)
                }
            }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Menu {
                        Button("Friends", systemImage: "star") { path.append(FriendsScreen.key) }
                        Button("Groups & bulletins", systemImage: "person.3") { path.append(GroupsScreen.key) }
                        Button("Services", systemImage: "server.rack") { path.append(MessageScreens.services) }
                        Button("Nets", systemImage: "point.3.connected.trianglepath.dotted") { path.append(MessageScreens.nets) }
                        Button("Spot yourself", systemImage: "mappin.and.ellipse") { path.append(MessageScreens.spot) }
                    } label: { Image(systemName: "line.3.horizontal") }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button { newPeer = ""; composing = true } label: { Image(systemName: "square.and.pencil") }
                }
            }
            .alert("New message", isPresented: $composing) {
                TextField("Callsign", text: $newPeer)
                    .textInputAutocapitalization(.characters)
                    .autocorrectionDisabled()
                Button("Cancel", role: .cancel) {}
                Button("Write") {
                    let p = newPeer.ktTrimmed.uppercased()
                    if !p.isEmpty { path.append(p) }
                }
            } message: {
                Text("Callsign with SSID if it has one, e.g. N0CALL-9")
            }
        }
    }

    /// Opens a conversation, optionally with text ready in the compose box.
    private func open(_ peer: String, _ text: String?) {
        if let text { engine.draftFor[peer] = text }
        path.append(peer)
    }

    private func row(_ peer: String) -> some View {
        let last = engine.book.thread(peer).last
        let unread = engine.book.unread(peer)
        return HStack {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 4) {
                    Text(Room.isRoom(peer) ? Room.title(peer) : engine.show(peer)).font(.headline)
                    if engine.config.muted.contains(peer) { Image(systemName: "bell.slash").font(.caption).foregroundStyle(.secondary) }
                }
                if let last {
                    Text((last.outgoing ? "You: " : last.sender.map { "\($0): " } ?? "") + last.text).font(.subheadline).foregroundStyle(.secondary).lineLimit(2)
                }
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 4) {
                if let last { Text(last.time.formatted(.relative(presentation: .named))).font(.caption).foregroundStyle(.secondary) }
                if unread > 0 {
                    Text("\(unread)").font(.caption.bold()).foregroundStyle(.white)
                        .padding(.horizontal, 7).padding(.vertical, 2).background(.blue, in: Capsule())
                }
            }
        }
    }
}

struct ConversationView: View {
    @Environment(Engine.self) private var engine
    let peer: String
    @State private var draft = ""
    @State private var templates = false
    @FocusState private var typing: Bool

    private var thread: [ChatMessage] { engine.book.thread(peer) }

    var body: some View {
        VStack(spacing: 0) {
            if let warning = roomWarning {
                Text(warning).font(.caption).frame(maxWidth: .infinity).padding(8).background(.yellow.opacity(0.3))
            } else if !engine.canSend {
                Text("Sending is off: set your callsign and turn on sending in Settings.")
                    .font(.caption).frame(maxWidth: .infinity).padding(8).background(.yellow.opacity(0.3))
            } else if !engine.isVerified && !engine.radioUp {
                Text("No radio and no verified APRS-IS connection: messages wait until there is one.")
                    .font(.caption).frame(maxWidth: .infinity).padding(8).background(.yellow.opacity(0.3))
            }
            if BotPanel.has(peer) { BotPanel(peer: peer, startOpen: thread.isEmpty) }
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 8) {
                        ForEach(thread) { m in Bubble(m: m).id(m.id) }
                    }
                    .padding()
                }
                .onAppear { proxy.scrollTo(thread.last?.id, anchor: .bottom) }
                .onChange(of: thread.count) { proxy.scrollTo(thread.last?.id, anchor: .bottom) }
            }
            compose
        }
        .navigationTitle(Room.title(peer))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { menu }
        .onAppear {
            engine.openPeer = peer
            engine.markRead(peer)
            if let d = engine.draftFor.removeValue(forKey: peer) { draft = d; typing = true }
        }
        .sheet(isPresented: $templates) { TemplatesSheet { draft = $0 } }
        .onDisappear { if engine.openPeer == peer { engine.openPeer = nil } }
        .onChange(of: thread.count) { engine.markRead(peer) }
    }

    private var rfGroup: String? { peer.hasPrefix(Room.RF_GROUP) ? String(peer.dropFirst(Room.RF_GROUP.count)) : nil }
    private var group: String? { peer.hasPrefix(Room.GROUP) ? String(peer.dropFirst()) : nil }

    /// What's special about this room, if anything needs saying.
    private var roomWarning: String? {
        if let g = rfGroup {
            if !engine.config.rfGroups.contains(g) { return "Not listening to \(g): turn it on in the menu to see its posts." }
            if !engine.radioUp { return "RF groups go out on the radio only, and no radio is connected." }
        }
        if let g = group, engine.config.groups[g].map({ Date().timeIntervalSince($0) > 12 * 3600 }) ?? true {
            return "Not a member of \(g) on ANSRVR (membership lasts 12 hours). Posting joins it; or use Join in the menu."
        }
        return nil
    }

    @ToolbarContentBuilder private var menu: some ToolbarContent {
        ToolbarItem(placement: .topBarTrailing) {
            Menu {
                let muted = engine.config.muted.contains(peer)
                Button(muted ? "Notify me" : "Mute", systemImage: muted ? "bell" : "bell.slash") { engine.setMuted(peer, !muted) }
                if let g = group {
                    Button("Join or renew (12 h)", systemImage: "person.badge.plus") { engine.groupCommand(g, Messaging.keepGroup(g)) }
                    Button("Who's in it", systemImage: "list.bullet") { engine.groupCommand(g, Messaging.ROLL_CALL) }
                    Button("Leave", systemImage: "person.badge.minus") { engine.groupCommand(g, Messaging.leaveGroup(g)) }
                }
                if let g = rfGroup {
                    let on = engine.config.rfGroups.contains(g)
                    Button(on ? "Stop listening to \(g)" : "Listen to \(g)", systemImage: on ? "ear.trianglebadge.exclamationmark" : "ear") {
                        engine.setListening(rfGroup: g, !on)
                    }
                }
                if !Room.isRoom(peer) {
                    let blocked = engine.config.blocked.contains(peer)
                    Button(blocked ? "Unblock \(peer)" : "Block \(peer)", systemImage: "hand.raised", role: blocked ? nil : .destructive) {
                        engine.setBlocked(peer, !blocked)
                    }
                }
            } label: { Image(systemName: "ellipsis.circle") }
        }
    }

    private var compose: some View {
        let max = peer.hasPrefix(Room.GROUP) ? Messaging.STANDARD - "CQ \(peer.dropFirst()) ".count : engine.maxLength(peer)
        let parts = draft.ktTrimmed.isEmpty ? 0 : Messaging.split(draft, max: max).count
        return VStack(alignment: .trailing, spacing: 2) {
            HStack(alignment: .bottom) {
                Button { templates = true } label: { Image(systemName: "text.badge.plus").font(.title3) }
                TextField("Message", text: $draft, axis: .vertical)
                    .lineLimit(1...5)
                    .textFieldStyle(.roundedBorder)
                    .focused($typing)
                Button {
                    engine.sendMessage(to: peer, text: draft)
                    draft = ""
                } label: {
                    Image(systemName: "arrow.up.circle.fill").font(.title)
                }
                .disabled(draft.ktTrimmed.isEmpty)
            }
            if parts > 0 {
                Text(parts > 1 ? "\(draft.count) characters · \(parts) messages" : "\(draft.count)/\(max)")
                    .font(.caption2).foregroundStyle(.secondary)
            }
        }
        .padding(8)
        .background(.bar)
    }
}

private struct Bubble: View {
    @Environment(Engine.self) private var engine
    let m: ChatMessage

    var body: some View {
        HStack {
            if m.outgoing { Spacer(minLength: 40) }
            VStack(alignment: m.outgoing ? .trailing : .leading, spacing: 2) {
                if let s = m.sender, !m.outgoing { Text(s).font(.caption.bold()).foregroundStyle(.secondary) }
                Text(m.text)
                    .padding(.horizontal, 12).padding(.vertical, 8)
                    .background(m.outgoing ? Color.blue : Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 16))
                    .foregroundStyle(m.outgoing ? .white : .primary)
                    .textSelection(.enabled)
                Text(caption).font(.caption2).foregroundStyle(m.state == .failed || m.state == .rejected ? .red : .secondary)
            }
            .contextMenu {
                Button("Copy", systemImage: "doc.on.doc") { UIPasteboard.general.string = m.text }
                if m.outgoing && [.failed, .waiting, .stopped, .rejected].contains(m.state) {
                    Button("Send again", systemImage: "arrow.clockwise") { engine.retryMessage(m.id) }
                }
                if m.pending {
                    Button("Stop trying", systemImage: "stop.circle", role: .destructive) { engine.stopMessage(m.id) }
                }
            }
            if !m.outgoing { Spacer(minLength: 40) }
        }
    }

    private var caption: String {
        let t = m.time.formatted(date: .omitted, time: .shortened)
        guard m.outgoing else { return t }
        switch m.state {
        case .queued: return "\(t) · waiting to send"
        case .sent: return "\(t) · sent via \(m.via), no ack yet (try \(m.tries))"
        case .digipeated: return "\(t) · heard digipeated, no ack yet (try \(m.tries))"
        case .delivered: return "\(t) · delivered ✓"
        case .rejected: return "\(t) · rejected"
        case .failed: return "\(t) · not delivered (hold to send again)"
        case .waiting: return "\(t) · not delivered yet: goes again when they're heard"
        case .stopped: return "\(t) · stopped"
        case .posted: return "\(t) · sent"
        case .received: return t
        }
    }
}
