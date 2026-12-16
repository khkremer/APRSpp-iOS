import Foundation

/// One message in a conversation, ours or theirs (APRS++'s Message table, for one-to-one conversations).
public struct ChatMessage: Codable, Identifiable, Equatable, Sendable {
    public enum State: String, Codable, Sendable {
        /// Ours, not sent yet.
        case queued
        /// Ours, sent at least once, no ack yet (retries continue).
        case sent
        /// Ours, heard repeated by a digipeater: it made it on the air (retries continue until the ack).
        case digipeated
        case delivered
        case rejected
        /// Ours, out of tries.
        case failed
        /// Ours, out of tries to a friend: goes again when they're heard.
        case waiting
        /// Ours, given up by the user.
        case stopped
        /// Ours, sent without an ID (nobody acks it): done after one transmission.
        case posted
        /// Theirs.
        case received
    }

    public var id = UUID()
    /// The conversation: a station (upper case), or a room: "#GROUP" (ANSRVR group), "BLN:ALL" / "BLN:GROUP"
    /// (bulletins), "GRP:NAME" (RF group).
    public var peer: String
    public var outgoing: Bool
    public var text: String
    public var msgId: String?
    public var state: State
    public var time: Date
    public var tries = 0
    public var nextTry: Date?
    public var read = true
    /// The link it came in on or last went out on.
    public var via = ""
    /// In a room: who wrote it (incoming only).
    public var sender: String?
    /// How many times it was sent again from the start because the station was heard after it had failed.
    public var cycles = 0

    public init(peer: String, outgoing: Bool, text: String, msgId: String?, state: State, time: Date, read: Bool = true, via: String = "") {
        self.peer = peer; self.outgoing = outgoing; self.text = text; self.msgId = msgId; self.state = state
        self.time = time; self.read = read; self.via = via
    }

    public var pending: Bool { outgoing && (state == .queued || state == .sent || state == .digipeated) }

    private enum CodingKeys: String, CodingKey { case id, peer, outgoing, text, msgId, state, time, tries, nextTry, read, via, sender, cycles }

    /// Tolerant of files from older versions (fields added later get their defaults).
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        peer = try c.decode(String.self, forKey: .peer)
        outgoing = try c.decode(Bool.self, forKey: .outgoing)
        text = try c.decode(String.self, forKey: .text)
        msgId = try c.decodeIfPresent(String.self, forKey: .msgId)
        state = (try? c.decode(State.self, forKey: .state)) ?? .received
        time = try c.decode(Date.self, forKey: .time)
        tries = try c.decodeIfPresent(Int.self, forKey: .tries) ?? 0
        nextTry = try c.decodeIfPresent(Date.self, forKey: .nextTry)
        read = try c.decodeIfPresent(Bool.self, forKey: .read) ?? true
        via = try c.decodeIfPresent(String.self, forKey: .via) ?? ""
        sender = try c.decodeIfPresent(String.self, forKey: .sender)
        cycles = try c.decodeIfPresent(Int.self, forKey: .cycles) ?? 0
    }
}

/// Thread keys that aren't a station.
public enum Room {
    public static let RF_GROUP = "GRP:"
    public static let BULLETINS = "BLN:"
    public static let GROUP = "#"

    public static func isRoom(_ peer: String) -> Bool { peer.hasPrefix(GROUP) || peer.hasPrefix(BULLETINS) || peer.hasPrefix(RF_GROUP) }

    /// How a thread key reads on screen.
    public static func title(_ peer: String) -> String {
        if peer.hasPrefix(GROUP) { return "\(peer.dropFirst()) group" }
        if peer.hasPrefix(RF_GROUP) { return "\(peer.dropFirst(RF_GROUP.count)) · RF group" }
        if peer == "BLN:ALL" { return "Bulletins" }
        if peer.hasPrefix(BULLETINS) { return "Bulletins · \(peer.dropFirst(BULLETINS.count))" }
        if let s = Service.named(peer) { return "\(peer) · \(s.name)" }
        return peer
    }

    /// Services that only take 67-character messages.
    public static let SERVICES_67: Set<String> = ["OTA", "SOTA", "ANSRVR", "SMS", "EMAIL-2", "WXBOT", "WXNOW", "WHO-IS", "REPEAT",
        "APRSPH", "QRX", "MPAD", "APSPOT", "APRS2SOTA", "WLNK-1", "WLNK", "FIND", "MAIL"]
}

/// Conversations and the outgoing queue, with APRS++'s rules: duplicates dropped, acks answered, our messages
/// retried with growing waits until acked. Services get one message in flight at a time so lines arrive in order.
/// Pure state; the app persists it and does the sending.
public struct MessageBook: Codable, Equatable, Sendable {
    public private(set) var messages: [ChatMessage] = []
    private var counter = 0
    /// Messages that ran out of tries in the last call to due(), for a "not delivered" notification.
    public private(set) var justFailed: [ChatMessage] = []
    /// Times a failed message is sent again from the start when its station is heard (more for friends).
    public static let MAX_CYCLES = 3, FRIEND_MAX_CYCLES = 10
    /// Stations that have sent us a long message (over 67 characters): they get long ones back in "auto" mode.
    public private(set) var longPeers: Set<String> = []

    /// Copies sent before a message counts as not delivered.
    public var maxTries = 6
    /// Seconds before the first retry; each later wait is one step longer (capped at 5 minutes).
    public var retryStep: TimeInterval = 30

    public init() {}

    private enum CodingKeys: String, CodingKey { case messages, counter, longPeers, maxTries, retryStep }

    /// Tolerant of files written by older versions (fields added later get their defaults).
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        messages = try c.decodeIfPresent([ChatMessage].self, forKey: .messages) ?? []
        counter = try c.decodeIfPresent(Int.self, forKey: .counter) ?? 0
        longPeers = try c.decodeIfPresent(Set<String>.self, forKey: .longPeers) ?? []
        maxTries = try c.decodeIfPresent(Int.self, forKey: .maxTries) ?? 6
        retryStep = try c.decodeIfPresent(TimeInterval.self, forKey: .retryStep) ?? 30
    }

    // MARK: - Incoming

    public struct Received: Equatable, Sendable {
        /// The ack to send back (an info field), if the message had an ID.
        public var ack: String?
        /// The message as stored; nil for a duplicate or a position query.
        public var stored: ChatMessage?
        /// "?APRSP" / "?APRS?": the sender asks for our position.
        public var positionQuery = false
    }

    /// A message addressed to us. [viewing] is the conversation the user has open (its messages are stored as read).
    /// A group relay from ANSRVR ("CQ HOTG text" or "N:HOTG text") goes in the group's room, credited to its writer.
    public mutating func receive(from peer: String, _ m: AprsData.Message, via: String, now: Date, viewing: String? = nil) -> Received {
        let peer = peer.uppercased()
        if m.text.count > Messaging.STANDARD { longPeers.insert(peer) }
        // A reply-ack ({id}ack) acknowledges one of ours.
        if let r = m.replyAck { mark(peer: peer, id: r, .delivered) }
        var out = Received(ack: m.id.map { Aprs.ackInfo(to: peer, id: $0) })
        let dup: Bool
        if let id = m.id {
            dup = messages.contains { !$0.outgoing && $0.peer == peer && $0.msgId == id && now.timeIntervalSince($0.time) < 30 * 60 }
        } else {
            dup = messages.contains { !$0.outgoing && $0.peer == peer && $0.text == m.text && now.timeIntervalSince($0.time) < 5 * 60 }
        }
        if dup { return out }
        let q = m.text.ktTrim().uppercased()
        if q == "?APRSP" || q == "?APRS?" { out.positionQuery = true; return out }
        let post = Messaging.groupPost(m.text)
        let room = post.map { Room.GROUP + $0.group } ?? peer
        var msg = ChatMessage(peer: room, outgoing: false, text: post?.text ?? m.text, msgId: m.id, state: .received, time: now,
                              read: viewing == room, via: via)
        if post != nil { msg.sender = peer }
        messages.append(msg)
        out.stored = msg
        return out
    }

    /// A bulletin (to BLN0–9, BLNA–Z or BLNn<GROUP>): they collect in one room per group ("BLN:WX", or
    /// "BLN:ALL"). Bulletins repeat every few minutes for hours, so one we have from the last day is dropped.
    public mutating func bulletin(from: String, _ b: Messaging.Bulletin, text: String, via: String, now: Date, viewing: String? = nil) -> ChatMessage? {
        roomPost(room: Room.BULLETINS + (b.group ?? "ALL"), from: from, text: text, via: via, now: now, viewing: viewing, within: 24 * 3600)
    }

    /// A message to one of our RF groups (addressed to "SRARC", say), in that group's room. Senders often send
    /// more than one copy and digipeaters repeat them, so a copy from the last half hour is dropped.
    public mutating func rfGroupPost(from: String, group: String, text: String, via: String, now: Date, viewing: String? = nil) -> ChatMessage? {
        roomPost(room: Room.RF_GROUP + group.uppercased(), from: from, text: text, via: via, now: now, viewing: viewing, within: 30 * 60)
    }

    private mutating func roomPost(room: String, from: String, text: String, via: String, now: Date, viewing: String?, within: TimeInterval) -> ChatMessage? {
        let from = from.uppercased(), text = text.ktTrim()
        if messages.contains(where: { $0.peer == room && $0.sender == from && $0.text == text && now.timeIntervalSince($0.time) < within }) { return nil }
        var m = ChatMessage(peer: room, outgoing: false, text: text, msgId: nil, state: .received, time: now, read: viewing == room, via: via)
        m.sender = from
        messages.append(m)
        return m
    }

    /// A note in a conversation that isn't a real message (e.g. "asked for your position").
    public mutating func note(peer: String, text: String, now: Date, read: Bool = false) {
        messages.append(ChatMessage(peer: peer.uppercased(), outgoing: false, text: text, msgId: nil, state: .received, time: now, read: read))
    }

    /// Our message to [peer] heard back through a digipeater.
    public mutating func digipeated(to peer: String, id: String) {
        guard let i = messages.lastIndex(where: { $0.outgoing && Self.wire($0).to == peer.uppercased() && $0.msgId == id }),
              messages[i].state == .sent || messages[i].state == .queued else { return }
        messages[i].state = .digipeated
    }

    public mutating func ack(from peer: String, id: String) { mark(peer: peer.uppercased(), id: id, .delivered) }
    public mutating func rej(from peer: String, id: String) { mark(peer: peer.uppercased(), id: id, .rejected) }

    private mutating func mark(peer: String, id: String, _ state: ChatMessage.State) {
        guard let i = messages.lastIndex(where: { $0.outgoing && Self.wire($0).to == peer && $0.msgId == id }) else { return }
        messages[i].state = state
        messages[i].nextTry = nil
    }

    // MARK: - Outgoing

    /// Longest message for [peer]: 67, or 200 if long messages are on ("always", or "auto" once it has sent us one).
    public func maxLength(_ peer: String, longMessages: String) -> Int {
        if Room.isRoom(peer) || Room.SERVICES_67.contains(peer) { return Messaging.STANDARD }
        if longMessages == "always" || (longMessages == "auto" && longPeers.contains(peer)) { return Messaging.LONG }
        return Messaging.STANDARD
    }

    /// Queues [text] to [peer], split into parts of at most [maxLength] characters. Returns the stored parts.
    /// [peer] may be a room: "#GROUP" posts through ANSRVR ("CQ GROUP text", the prefix counted in the length),
    /// "BLN:…" bulletins and "GRP:…" RF group posts go without an ID (nobody acknowledges them).
    @discardableResult
    public mutating func send(to peer: String, text: String, maxLength: Int = Messaging.STANDARD, now: Date, withId: Bool = true) -> [ChatMessage] {
        let to = peer.uppercased().ktTrim()
        let withId = withId && !to.hasPrefix(Room.BULLETINS) && !to.hasPrefix(Room.RF_GROUP)
        let limit = to.hasPrefix(Room.GROUP) ? Messaging.STANDARD - "CQ \(to.dropFirst()) ".count : maxLength
        let parts = Messaging.split(text, max: limit).filter { !$0.isEmpty }
        // Each part a little later than the last, so sorting by time keeps the order they were written.
        let last = messages.last?.time ?? .distantPast
        var t = max(now, last.addingTimeInterval(0.001))
        var out: [ChatMessage] = []
        for p in parts {
            let m = ChatMessage(peer: to, outgoing: true, text: p, msgId: withId ? nextId() : nil, state: .queued, time: t)
            messages.append(m); out.append(m)
            t = t.addingTimeInterval(0.001)
        }
        return out
    }

    /// A command to ANSRVR for [group] (join, renew, leave, roll call), noted in the group's room.
    public mutating func groupCommand(_ group: String, _ command: String, now: Date) {
        let last = messages.last?.time ?? .distantPast
        messages.append(ChatMessage(peer: Room.GROUP + group.uppercased(), outgoing: true, text: command, msgId: nextId(), state: .queued,
                                    time: max(now, last.addingTimeInterval(0.001))))
    }

    /// Where a stored message really goes, and the text: a group post becomes "CQ GROUP text" to ANSRVR, a bulletin
    /// goes to BLN0 (BLN0GROUP), an RF group post to the group's name.
    public static func wire(_ m: ChatMessage) -> (to: String, text: String) {
        let p = m.peer
        if p.hasPrefix(Room.GROUP) {
            let g = String(p.dropFirst())
            let command = m.text == Messaging.ROLL_CALL || ["J", "K", "U", "D"].contains(where: { m.text == "\($0) \(g)" || m.text.hasPrefix("\($0) \(g) ") })
            return (Messaging.ANSRVR, command ? m.text : Messaging.postToGroup(g, m.text))
        }
        if p.hasPrefix(Room.BULLETINS) {
            let g = String(p.dropFirst(Room.BULLETINS.count))
            return (Messaging.bulletinAddressee(g == "ALL" ? nil : g), m.text)
        }
        if p.hasPrefix(Room.RF_GROUP) { return (String(p.dropFirst(Room.RF_GROUP.count)), m.text) }
        return (p, m.text)
    }

    /// Message IDs 1–99999, as APRS++ numbers them.
    private mutating func nextId() -> String {
        counter = counter % 99999 + 1
        return String(counter)
    }

    public struct Transmission: Equatable, Sendable {
        public let messageId: UUID
        /// The info field to send.
        public let info: String
        /// An RF group post: radio only (local, works without the internet).
        public var rfOnly = false
    }

    /// What to transmit now. Marks those as sent and schedules their next try; gives up on messages out of tries.
    /// Services (Winlink, QRX, ANSRVR, WXBOT…) get one message with an ID in flight at a time, oldest first: email lines
    /// and commands must arrive in order. People don't: each message goes out right away with its own retries, so one
    /// that isn't acknowledged doesn't hold up the next (APRS++ 1.0.8). [canSend] false: nothing goes out (but
    /// nothing is used up either). [jitter] adds a little randomness to the waits.
    /// [canSendRF]: the radio is up, for RF group posts. RF group posts go out twice, a minute apart, to get past a
    /// collision; bulletins once.
    /// [isFriend]: messages to friends that run out of tries wait (state .waiting) instead of failing.
    /// A ham callsign (letters and a digit, like N4MAH-7), as opposed to a service name like WLNK-1, ANSRVR or EMAIL-2.
    public static func isPersonCall(_ call: String) -> Bool { personRx.matches(call.uppercased()) }
    private static let personRx = Rx(#"^[A-Z0-9]{1,3}[0-9][A-Z]{1,4}(-[0-9]{1,2})?$"#)

    public mutating func due(now: Date, canSend: Bool, via: String, canSendRF: Bool = false, isFriend: (String) -> Bool = { _ in false },
                             jitter: () -> TimeInterval = { Double.random(in: 0..<5) }) -> [Transmission] {
        justFailed = []
        var busy = Set<String>()
        var out: [Transmission] = []
        let order = messages.indices.filter { messages[$0].pending }.sorted { messages[$0].time < messages[$1].time }
        for i in order {
            let m = messages[i]
            let (to, text) = Self.wire(m)
            if m.msgId != nil && !Self.isPersonCall(to) && !busy.insert(to).inserted { continue }
            if let n = m.nextTry, n > now { continue }
            if m.tries >= maxTries {
                messages[i].state = isFriend(to) ? .waiting : .failed
                messages[i].nextTry = nil
                justFailed.append(messages[i])
                continue
            }
            let rfGroup = m.peer.hasPrefix(Room.RF_GROUP)
            guard rfGroup ? canSendRF : canSend else { continue }
            out.append(Transmission(messageId: m.id, info: Aprs.messageInfo(to: to, text: text, id: m.msgId), rfOnly: rfGroup))
            messages[i].via = rfGroup ? "RF" : via
            messages[i].tries += 1
            if rfGroup && m.tries == 0 {
                messages[i].state = .sent
                messages[i].nextTry = now.addingTimeInterval(60 + jitter() * 2)
                continue
            }
            if m.msgId == nil { messages[i].state = .posted; messages[i].nextTry = nil; continue }
            if m.state == .queued { messages[i].state = .sent }
            let wait = min(retryStep * Double(messages[i].tries), 300) + jitter()
            messages[i].nextTry = now.addingTimeInterval(wait)
        }
        return out
    }

    /// [call] was heard: messages to it that are waiting (and failed ones, with [retryFailed]) from the last two
    /// weeks go again from the start, a limited number of times. Returns the texts re-sent.
    @discardableResult
    public mutating func heard(_ call: String, now: Date, isFriend: Bool, retryFailed: Bool) -> [String] {
        let call = call.uppercased()
        let max = isFriend ? Self.FRIEND_MAX_CYCLES : Self.MAX_CYCLES
        var out: [String] = []
        for i in messages.indices {
            let m = messages[i]
            guard m.outgoing, m.state == .waiting || (retryFailed && m.state == .failed), Self.wire(m).to == call,
                  m.cycles < max, now.timeIntervalSince(m.time) < 14 * 24 * 3600 else { continue }
            messages[i].state = .queued; messages[i].tries = 0; messages[i].nextTry = nil; messages[i].cycles += 1
            out.append(m.text)
        }
        return out
    }

    /// Sends a failed or stopped message again from the start.
    public mutating func retry(_ id: UUID) {
        guard let i = messages.firstIndex(where: { $0.id == id }), messages[i].outgoing else { return }
        messages[i].state = .queued; messages[i].tries = 0; messages[i].nextTry = nil
    }

    /// Holds a failed message until its station is heard again.
    public mutating func wait(_ id: UUID) {
        guard let i = messages.firstIndex(where: { $0.id == id }), messages[i].outgoing else { return }
        messages[i].state = .waiting; messages[i].nextTry = nil
    }

    /// Stops retrying a message.
    public mutating func stop(_ id: UUID) {
        guard let i = messages.firstIndex(where: { $0.id == id }), messages[i].pending else { return }
        messages[i].state = .stopped; messages[i].nextTry = nil
    }

    // MARK: - Reading

    /// Conversation partners, most recent first.
    public var peers: [String] {
        var seen = Set<String>(), out: [String] = []
        for m in messages.reversed() where seen.insert(m.peer).inserted { out.append(m.peer) }
        return out
    }

    public func thread(_ peer: String) -> [ChatMessage] { messages.filter { $0.peer == peer } }

    /// Texts received from [peer] since [since], newest first.
    public func recent(from peer: String, since: Date) -> [String] {
        messages.reversed().filter { !$0.outgoing && $0.peer == peer && $0.time >= since }.map(\.text)
    }

    public func unread(_ peer: String? = nil) -> Int { messages.filter { !$0.read && (peer == nil || $0.peer == peer) }.count }

    public mutating func markRead(_ peer: String) {
        for i in messages.indices where messages[i].peer == peer && !messages[i].read { messages[i].read = true }
    }

    public mutating func deleteThread(_ peer: String) { messages.removeAll { $0.peer == peer } }

    /// Deletes every message except ours still being sent.
    public mutating func clearAll() { messages.removeAll { !$0.pending } }
}
