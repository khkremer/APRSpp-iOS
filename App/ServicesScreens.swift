import APRSCore
import SwiftUI

/// Screens that aren't a conversation, opened from the Messages menu by these keys.
enum MessageScreens {
    static let services = "::services"
    static let nets = "::nets"
    static let spot = "::spot"
}

/// The list of APRS services, with examples that open the conversation ready to send.
struct ServicesScreen: View {
    @Environment(Engine.self) private var engine
    var open: (String, String?) -> Void

    var body: some View {
        List {
            Section {
                Button("Spot yourself (POTA, SOTA, WWFF)") { open(MessageScreens.spot, nil) }
                Button("Nets: check in") { open(MessageScreens.nets, nil) }
            }
            Section {
                ForEach(Service.all, id: \.call) { s in
                    VStack(alignment: .leading, spacing: 6) {
                        Button { open(s.call, nil) } label: {
                            Text("\(s.name) · \(s.call)").font(.headline)
                        }
                        Text(s.about).font(.caption).foregroundStyle(.secondary)
                        HStack {
                            ForEach(s.examples.prefix(3), id: \.self) { e in
                                Button(e) { open(s.call, e) }.buttonStyle(.bordered).controlSize(.mini).lineLimit(1)
                            }
                        }
                    }
                    .buttonStyle(.borderless)
                    .padding(.vertical, 4)
                }
            } footer: {
                Text("Services answer messages. Tap an example to open the conversation with it ready to send.")
            }
        }
        .navigationTitle("Services")
    }
}

struct NetsScreen: View {
    @Environment(Engine.self) private var engine
    var open: (String, String?) -> Void

    var body: some View {
        let place = engine.gridSquare ?? engine.config.callsign
        List {
            Section {
                ForEach(Net.all, id: \.name) { n in
                    Button {
                        let c = n.checkIn(where: place)
                        open(c.peer, c.text)
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(n.name).font(.headline).foregroundStyle(.primary)
                            if !n.about.isEmpty { Text(n.about).font(.subheadline).foregroundStyle(.primary) }
                            Text("To \(n.to): \(n.template)").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            } footer: {
                Text("Tap a net to check in: the message is ready to edit, with your grid square for [your town].")
            }
            Link("Schedules and rosters on aprsnets.com", destination: URL(string: "https://aprsnets.com")!)
        }
        .navigationTitle("Nets")
    }
}

struct SpotScreen: View {
    @Environment(Engine.self) private var engine
    var open: (String, String?) -> Void
    @State private var activity = "POTA"
    @State private var ref = ""
    @State private var mhz = ""
    @State private var mode = "SSB"
    @State private var comment = ""
    @State private var test = false

    var body: some View {
        let sota = activity == "SOTA"
        let to = sota ? Bots.APRS2SOTA : Bots.APSPOT
        let text = sota ? Bots.aprs2sota(ref: ref, mhz: mhz, mode: mode, comment: comment, test: test, qrt: false)
                        : Bots.apspot(activity: activity, ref: ref, mhz: mhz, mode: mode, comment: comment, test: test)
        let ok = !ref.ktTrimmed.isEmpty && Double(mhz) != nil && text.count <= 67
        Form {
            Picker("Program", selection: $activity) {
                ForEach(["POTA", "SOTA", "WWFF", "SIOTA"], id: \.self) { Text($0) }
            }
            .pickerStyle(.segmented)
            TextField(sota ? "Summit, e.g. W4G/NG-001" : "Reference, e.g. US-1234", text: $ref)
                .textInputAutocapitalization(.characters).autocorrectionDisabled()
            TextField("Frequency in MHz, e.g. 14.285", text: $mhz).keyboardType(.decimalPad)
            Picker("Mode", selection: $mode) {
                ForEach(sota ? Bots.SOTA_MODES : Bots.POTA_MODES, id: \.self) { Text($0) }
            }
            TextField("Comment (optional)", text: $comment)
            Toggle("Test only (checks the spot without posting it)", isOn: $test)
            Section {
                Text("Sends to \(to): \(text)").font(.caption).foregroundStyle(text.count > 67 ? .red : .secondary)
                Button("Post spot") { engine.sendMessage(to: to, text: text); open(to, nil) }.disabled(!ok || !engine.canSend)
                if sota {
                    Button("QRT") {
                        engine.sendMessage(to: to, text: Bots.aprs2sota(ref: ref, mhz: mhz, mode: mode, comment: comment, test: false, qrt: true))
                        open(to, nil)
                    }.disabled(!ok)
                }
                Button("Open the \(to) conversation") { open(to, nil) }
            } footer: {
                Text(sota ? "APRS2SOTA only accepts callsigns its operator has approved: email G0LGS (sotaspots.co.uk) once to be added."
                          : "APSPOT posts POTA spots to pota.app and parksnpeaks.org; WWFF and SiOTA to parksnpeaks.org. You need to be a user there.")
            }
        }
        .navigationTitle("Spot yourself")
    }
}

/// Built-in and user templates for the compose box.
struct TemplatesSheet: View {
    @Environment(Engine.self) private var engine
    @Environment(\.dismiss) private var dismiss
    var pick: (String) -> Void

    static let groups: [(String, [String])] = [
        ("Everyday", ["On my way", "Running late", "Arrived", "Where are you?", "Call me when you can", "Can't talk now, will reply soon", "QSL, thanks", "73!"]),
        ("POTA/SOTA", ["Activating now, see spots", "Need a few more QSOs", "Moving to 20m", "QRT, thanks all", "Hunting, please QSY"]),
        ("Nets", ["Checking in", "Nothing for the net", "Standing by", "Checking out, 73"]),
        ("Emergency", ["I'm OK", "Need help at my position", "No injuries", "Please relay", "Send help"]),
    ]

    var body: some View {
        let mine = engine.config.templates.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        NavigationStack {
            List {
                ForEach((mine.isEmpty ? [] : [("Mine", mine)]) + Self.groups, id: \.0) { name, items in
                    Section(name) {
                        ForEach(items, id: \.self) { t in Button(t) { pick(t); dismiss() } }
                    }
                }
                Section {
                    NavigationLink("Edit my templates") { MyTemplates() }
                }
            }
            .navigationTitle("Templates")
            .toolbar { Button("Close") { dismiss() } }
        }
        .presentationDetents([.medium, .large])
    }
}

private struct MyTemplates: View {
    @Environment(Engine.self) private var engine
    @State private var text = ""
    var body: some View {
        Form {
            Section {
                TextEditor(text: $text).frame(minHeight: 200)
            } footer: { Text("One template per line.") }
        }
        .navigationTitle("My templates")
        .onAppear { text = engine.config.templates }
        .onDisappear { engine.config.templates = text }
    }
}

// MARK: - Guided panels

/// Guided controls at the top of a service's conversation; nothing for other conversations.
struct BotPanel: View {
    @Environment(Engine.self) private var engine
    let peer: String
    @State private var open: Bool

    init(peer: String, startOpen: Bool) {
        self.peer = peer
        _open = State(initialValue: startOpen)
    }

    static func has(_ peer: String) -> Bool {
        [Bots.WINLINK, "WLNK-1", Bots.QRX, Bots.MAIL, Bots.OTA, Bots.APSPOT, Bots.APRS2SOTA, "SOTA"].contains(peer)
    }

    var body: some View {
        DisclosureGroup(isExpanded: $open) {
            VStack(alignment: .leading, spacing: 8) { content }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.top, 6)
        } label: {
            Text(title).font(.subheadline.bold())
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
        .background(Color(.secondarySystemBackground))
    }

    private var title: String {
        switch peer {
        case Bots.WINLINK, "WLNK-1": return "Winlink email (APRSLink)"
        case Bots.QRX: return "QRX mailbox (holds messages 7 days)"
        case Bots.MAIL: return "MAIL: messages for stations off the air"
        case Bots.OTA: return "APRS OTA: activations with QSLs over APRS"
        case Bots.APSPOT: return "POTA/WWFF/SiOTA spots"
        default: return "SOTA spots"
        }
    }

    @ViewBuilder private var content: some View {
        switch peer {
        case Bots.WINLINK, "WLNK-1": WinlinkPanel(peer: peer)
        case Bots.QRX: QrxPanel()
        case Bots.MAIL: MailPanel()
        case Bots.OTA: OtaPanel()
        case Bots.APSPOT:
            Chips([("Recent POTA spots", "spots pota"), ("Recent WWFF", "spots wwff"), ("Usage", "usage aprs")]) { engine.sendMessage(to: peer, text: $0) }
        default:
            Chips([("Recent spots", "/spots"), ("My last spots", "/mylast"), ("Help", "/help")]) { engine.sendMessage(to: peer, text: $0) }
        }
    }
}

/// A wrapping row of small buttons.
private struct Chips: View {
    let items: [(String, String)]
    let action: (String) -> Void
    init(_ items: [(String, String)], action: @escaping (String) -> Void) { self.items = items; self.action = action }
    var body: some View {
        ChipFlow {
            ForEach(items, id: \.0) { label, value in
                Button(label) { action(value) }.buttonStyle(.bordered).controlSize(.small)
            }
        }
    }
}

/// Lays out children left to right, wrapping to new lines.
struct ChipFlow: Layout {
    var spacing: CGFloat = 6
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 320
        var x: CGFloat = 0, y: CGFloat = 0, row: CGFloat = 0
        for v in subviews {
            let s = v.sizeThatFits(.unspecified)
            if x > 0 && x + s.width > width { x = 0; y += row + spacing; row = 0 }
            x += s.width + spacing; row = max(row, s.height)
        }
        return CGSize(width: width, height: y + row)
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, row: CGFloat = 0
        for v in subviews {
            let s = v.sizeThatFits(.unspecified)
            if x > bounds.minX && x + s.width > bounds.maxX { x = bounds.minX; y += row + spacing; row = 0 }
            v.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(s))
            x += s.width + spacing; row = max(row, s.height)
        }
    }
}

private struct Hint: View {
    let text: String
    init(_ t: String) { text = t }
    var body: some View { Text(text).font(.caption2).foregroundStyle(.secondary) }
}

private struct WinlinkPanel: View {
    @Environment(Engine.self) private var engine
    let peer: String
    @State private var dialog: String?
    @State private var password = ""
    @State private var number = 1
    @State private var forward = ""
    @State private var to = ""
    @State private var subject = ""
    @State private var bodyText = ""

    var body: some View {
        let has = Keychain.has(Keychain.winlinkPassword)
        ChipFlow {
            Button("Log in") { if has { engine.winlinkLogin(peer) } else { dialog = "password" } }
            Button("Check mail") { if has { engine.winlinkLogin(peer) } else { engine.sendMessage(to: peer, text: Bots.WINLINK_LIST) } }
            Button("Read…") { dialog = "read" }
            Button("New email") { to = ""; subject = ""; bodyText = ""; dialog = "new" }
            Button("One-line email") { to = ""; bodyText = ""; dialog = "sms" }
            Button("Log out") { engine.sendMessage(to: peer, text: Bots.WINLINK_BYE) }
            Button(has ? "Password ✓" : "Set password") { password = ""; dialog = "password" }
        }
        .buttonStyle(.bordered).controlSize(.small)
        Hint("Log in answers Winlink's challenge for you and lists your mail. Check mail lists up to 5 messages, numbered for Read, Reply, Delete and Forward. For mail alerts, put WINLINK in your beacon comment.")
            .sheet(item: Binding(get: { dialog.map(SheetID.init) }, set: { dialog = $0?.id })) { d in
                NavigationStack { sheet(d.id) }.presentationDetents([.medium, .large])
            }
    }

    @ViewBuilder private func sheet(_ d: String) -> some View {
        switch d {
        case "password":
            Form {
                SecureField("Password", text: $password)
                Text("Kept in this phone's Keychain. Only 3 of its characters go over the air, mixed with 3 random ones.").font(.caption)
                if Keychain.has(Keychain.winlinkPassword) {
                    Button("Forget the saved password", role: .destructive) { Keychain.set(Keychain.winlinkPassword, nil); dialog = nil }
                }
            }
            .navigationTitle("Winlink password")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dialog = nil } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save and log in") {
                        Keychain.set(Keychain.winlinkPassword, password)
                        dialog = nil
                        if !password.isEmpty { engine.winlinkLogin(peer) }
                    }
                }
            }
        case "read":
            Form {
                Picker("Message number", selection: $number) { ForEach(1...5, id: \.self) { Text("\($0)") } }.pickerStyle(.segmented)
                Button("Read") { engine.sendMessage(to: peer, text: "R\(number)"); dialog = nil }
                Button("Reply") { engine.sendMessage(to: peer, text: "Y\(number)"); dialog = nil }
                Button("Delete", role: .destructive) { engine.sendMessage(to: peer, text: "K\(number)"); dialog = nil }
                Section {
                    TextField("Forward to (address or callsign)", text: $forward).keyboardType(.emailAddress).textInputAutocapitalization(.never)
                    Button("Forward") { engine.sendMessage(to: peer, text: "F\(number) \(forward.ktTrimmed)"); dialog = nil }.disabled(forward.ktTrimmed.isEmpty)
                }
            }
            .navigationTitle("Message (from Check mail)")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dialog = nil } } }
        default:
            let sms = d == "sms"
            Form {
                TextField("To: address, callsign or alias", text: $to).keyboardType(.emailAddress).textInputAutocapitalization(.never).autocorrectionDisabled()
                if !sms { TextField("Subject", text: $subject) }
                Section {
                    TextField(sms ? "Message" : "Message", text: $bodyText, axis: .vertical).lineLimit(sms ? 1...3 : 4...12)
                } footer: { if !sms { Text("Each line goes as one APRS message.") } }
            }
            .navigationTitle(sms ? "One-line email" : "New email")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dialog = nil } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Send") {
                        let addr = to.ktTrimmed
                        if sms {
                            engine.sendMessage(to: peer, text: "SMS \(addr) \(bodyText)".ktTrimmed)
                        } else {
                            // SP opens the email, each following message is a line of it, /EX sends it. They go one at a
                            // time in order, so /EX only goes after every line.
                            engine.sendMessage(to: peer, text: Bots.winlinkSend(to: addr, subject: subject))
                            for line in bodyText.split(separator: "\n").map({ String($0).ktTrimmed }).filter({ !$0.isEmpty }) {
                                for part in Messaging.wrap(line) { engine.sendMessage(to: peer, text: part) }
                            }
                            engine.sendMessage(to: peer, text: Bots.WINLINK_END)
                        }
                        dialog = nil
                    }
                    .disabled(to.ktTrimmed.isEmpty || bodyText.ktTrimmed.isEmpty)
                }
            }
        }
    }
}

private struct SheetID: Identifiable { let id: String }

private struct QrxPanel: View {
    @Environment(Engine.self) private var engine
    var body: some View {
        @Bindable var engine = engine
        let msgs = engine.book.thread(Bots.QRX)
        let status = msgs.last(where: { !$0.outgoing && Bots.qrxStatus($0.text) != nil }).flatMap { Bots.qrxStatus($0.text) }
        let notRegistered = msgs.last(where: { !$0.outgoing }).map { Bots.qrxError($0.text) == "NOREG" } ?? false
        Text(notRegistered ? "Not registered yet: tap Register."
             : status.map { $0.messages == 0 ? "Mailbox empty" : "\($0.messages) waiting from \($0.senders) station(s)" } ?? "Tap Check to see what's waiting.")
            .font(.caption.bold())
        Chips([("Check", "QS"), ("Deliver all", "RLY ALL"), ("Who's waiting", "W"), ("Clear", "CLR"), ("Register", "REG"), ("Unregister", "UNREG")]) {
            engine.sendMessage(to: Bots.QRX, text: $0)
        }
        Toggle("Deliver automatically when QRX says messages are waiting", isOn: $engine.config.qrxAutoPull).font(.caption)
        Hint("Delivered messages arrive from the original sender, in their own conversations. QRX allows about 15 commands per 5 minutes.")
    }
}

private struct MailPanel: View {
    @Environment(Engine.self) private var engine
    @State private var to = ""
    @State private var text = ""

    var body: some View {
        @Bindable var engine = engine
        let group = to.hasPrefix("#")
        let target = group ? "#" + to.dropFirst().lowercased() : to.uppercased()
        let validTo = group ? target.count > 1 : Aprs.isValidCall(target)
        let line = (group ? target : "@" + target) + " " + text.ktTrimmed
        if let last = engine.book.thread(Bots.MAIL).last(where: { !$0.outgoing })?.text {
            Text(last.lowercased().hasPrefix("no messages found") ? "Mailbox empty" : last).font(.caption.bold())
        }
        Chips([("Check my mail", "APRSM"), ("Delete my mail", "del")]) { engine.sendMessage(to: Bots.MAIL, text: $0) }
        TextField("To: a callsign, or #group", text: $to)
            .textInputAutocapitalization(.characters).autocorrectionDisabled().textFieldStyle(.roundedBorder)
        TextField("Message", text: $text).textFieldStyle(.roundedBorder)
        if !text.ktTrimmed.isEmpty {
            Text("\(line.count) / 67 with the address").font(.caption2).foregroundStyle(line.count > 67 ? .red : .secondary)
        }
        ChipFlow {
            Button("Leave it") { engine.sendMessage(to: Bots.MAIL, text: line); text = "" }
                .disabled(!validTo || text.ktTrimmed.isEmpty || line.count > 67)
            if group {
                Button("Join group") { engine.sendMessage(to: Bots.MAIL, text: "join " + target.dropFirst()) }.disabled(!validTo)
                Button("Leave group") { engine.sendMessage(to: Bots.MAIL, text: "unjoin " + target.dropFirst()) }.disabled(!validTo)
            }
        }
        .buttonStyle(.bordered).controlSize(.small)
        Toggle("Deliver my mail automatically when MAIL hears my beacon", isOn: $engine.config.mailAuto).font(.caption)
        Hint("This adds APMAIL to the end of your beacon comment. Use it on one device per callsign. Group posts last 3 days; you leave a group after 1 day.")
    }
}

private struct OtaPanel: View {
    @Environment(Engine.self) private var engine
    @State private var dialog: String?
    @State private var target = ""
    @State private var text = ""

    var body: some View {
        let msgs = engine.book.thread(Bots.OTA)
        let hosts = msgs.last(where: { !$0.outgoing && Bots.otaCq($0.text) != nil }).flatMap { Bots.otaCq($0.text) }
        let qsld = Set(msgs.filter { $0.outgoing && $0.text.uppercased().hasPrefix("QSL ") }.compactMap { $0.text.split(separator: " ").dropFirst().first.map { $0.uppercased() } })
        var seen = Set<String>()
        let callers = msgs.filter { !$0.outgoing }.compactMap { Bots.otaCaller($0.text) }.filter { seen.insert($0).inserted && !qsld.contains($0) }
        Text("Host (needs your radio)").font(.caption.bold())
        ChipFlow {
            Button("Host an op") { text = ""; dialog = "host" }
            Button("Info") { engine.otaCommand("INFO") }
            Button("Chasers") { engine.otaCommand("CHASERS") }
            Button("Stay 30 min") { engine.otaCommand("STAY") }
            Button("Blast") { text = ""; dialog = "blast" }
            Button("Done") { engine.otaCommand("DONE 73") }
        }
        .buttonStyle(.bordered).controlSize(.small)
        if !callers.isEmpty {
            Text("Calling you:").font(.caption)
            ChipFlow {
                ForEach(callers, id: \.self) { cs in Button("QSL \(cs)") { engine.otaCommand("QSL \(cs) thx for the contact 73") } }
            }
            .buttonStyle(.bordered).controlSize(.small)
        }
        Text("Chase").font(.caption.bold())
        ChipFlow {
            Button("Who's on the air") { engine.otaCommand("CQ!") }
            ForEach(hosts ?? [], id: \.station) { h in
                Button("\(h.station) \(h.grid ?? "") \(h.minutesLeft.map { "\($0)m" } ?? "")".ktTrimmed) { target = h.station; text = "greetings 73"; dialog = "chase" }
            }
        }
        .buttonStyle(.bordered).controlSize(.small)
        if let hosts, hosts.isEmpty { Text("No ops on the air right now.").font(.caption) }
        Hint("HOST and CHASE make the bot ask for your position; the app sends it automatically.")
            .alert(dialog == "host" ? "Host an op" : dialog == "blast" ? "Message all your chasers" : "Chase \(target)",
                   isPresented: Binding(get: { dialog != nil }, set: { if !$0 { dialog = nil } })) {
                TextField(dialog == "host" ? "e.g. POTA K-1234 on 2m" : dialog == "blast" ? "Message" : "Greeting", text: $text)
                Button("Cancel", role: .cancel) {}
                Button("Send") {
                    let t = String(text.prefix(50))
                    switch dialog {
                    case "host": engine.otaCommand("HOST \(t)")
                    case "blast": engine.otaCommand("BLAST \(t)")
                    default: engine.otaCommand("CHASE \(target) \(t)")
                    }
                }
            }
    }
}
