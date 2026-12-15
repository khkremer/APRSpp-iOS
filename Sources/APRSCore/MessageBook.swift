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
        /// Ours, given up by the user.
        case stopped
        /// Ours, sent without an ID (nobody acks it): done after one transmission.
        case posted
        /// Theirs.
        case received
    }

    public var id = UUID()
    /// The other station (upper case).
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

    public init(peer: String, outgoing: Bool, text: String, msgId: String?, state: State, time: Date, read: Bool = true, via: String = "") {
        self.peer = peer; self.outgoing = outgoing; self.text = text; self.msgId = msgId; self.state = state
        self.time = time; self.read = read; self.via = via
    }

    public var pending: Bool { outgoing && (state == .queued || state == .sent || state == .digipeated) }
}

/// Conversations and the outgoing queue, with APRS++'s rules: duplicates dropped, acks answered, our messages
/// retried with growing waits until acked, one message in flight per station so parts arrive in order.
/// Pure state; the app persists it and does the sending.
public struct MessageBook: Codable, Equatable, Sendable {
    public private(set) var messages: [ChatMessage] = []
    private var counter = 0

    /// Copies sent before a message counts as not delivered.
    public var maxTries = 6
    /// Seconds before the first retry; each later wait is one step longer (capped at 5 minutes).
    public var retryStep: TimeInterval = 30

    public init() {}

    // MARK: - Incoming

    public struct Received: Equatable, Sendable {
        /// The ack to send back (an info field), if the message had an ID.
        public var ack: String?
        /// The message as stored; nil for a duplicate or a position query.
        public var stored: ChatMessage?
        /// "?APRSP" / "?APRS?": the sender asks for our position.
        public var positionQuery = false
    }

    /// A message addressed to us. [viewing] is true while the user has this conversation open (stored as read).
    public mutating func receive(from peer: String, _ m: AprsData.Message, via: String, now: Date, viewing: Bool = false) -> Received {
        let peer = peer.uppercased()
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
        let msg = ChatMessage(peer: peer, outgoing: false, text: m.text, msgId: m.id, state: .received, time: now, read: viewing, via: via)
        messages.append(msg)
        out.stored = msg
        return out
    }

    /// A note in a conversation that isn't a real message (e.g. "asked for your position").
    public mutating func note(peer: String, text: String, now: Date, read: Bool = false) {
        messages.append(ChatMessage(peer: peer.uppercased(), outgoing: false, text: text, msgId: nil, state: .received, time: now, read: read))
    }

    /// Our message to [peer] heard back through a digipeater.
    public mutating func digipeated(to peer: String, id: String) {
        guard let i = messages.lastIndex(where: { $0.outgoing && $0.peer == peer.uppercased() && $0.msgId == id }),
              messages[i].state == .sent || messages[i].state == .queued else { return }
        messages[i].state = .digipeated
    }

    public mutating func ack(from peer: String, id: String) { mark(peer: peer.uppercased(), id: id, .delivered) }
    public mutating func rej(from peer: String, id: String) { mark(peer: peer.uppercased(), id: id, .rejected) }

    private mutating func mark(peer: String, id: String, _ state: ChatMessage.State) {
        guard let i = messages.lastIndex(where: { $0.outgoing && $0.peer == peer && $0.msgId == id }) else { return }
        messages[i].state = state
        messages[i].nextTry = nil
    }

    // MARK: - Outgoing

    /// Queues [text] to [peer], split into parts of at most [maxLength] characters. Returns the stored parts.
    @discardableResult
    public mutating func send(to peer: String, text: String, maxLength: Int = Messaging.STANDARD, now: Date, withId: Bool = true) -> [ChatMessage] {
        let to = peer.uppercased().ktTrim()
        let parts = Messaging.split(text, max: maxLength).filter { !$0.isEmpty }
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

    /// Message IDs 1–99999, as APRS++ numbers them.
    private mutating func nextId() -> String {
        counter = counter % 99999 + 1
        return String(counter)
    }

    public struct Transmission: Equatable, Sendable {
        public let messageId: UUID
        /// The info field to send.
        public let info: String
    }

    /// What to transmit now. Marks those as sent and schedules their next try; gives up on messages out of tries.
    /// One message with an ID in flight per station, oldest first. [canSend] false: nothing goes out (but
    /// nothing is used up either). [jitter] adds a little randomness to the waits.
    public mutating func due(now: Date, canSend: Bool, via: String, jitter: () -> TimeInterval = { Double.random(in: 0..<5) }) -> [Transmission] {
        var busy = Set<String>()
        var out: [Transmission] = []
        let order = messages.indices.filter { messages[$0].pending }.sorted { messages[$0].time < messages[$1].time }
        for i in order {
            let m = messages[i]
            if m.msgId != nil && !busy.insert(m.peer).inserted { continue }
            if let n = m.nextTry, n > now { continue }
            if m.tries >= maxTries { messages[i].state = .failed; messages[i].nextTry = nil; continue }
            guard canSend else { continue }
            out.append(Transmission(messageId: m.id, info: Aprs.messageInfo(to: m.peer, text: m.text, id: m.msgId)))
            messages[i].via = via
            messages[i].tries += 1
            if m.msgId == nil { messages[i].state = .posted; messages[i].nextTry = nil; continue }
            if m.state == .queued { messages[i].state = .sent }
            let wait = min(retryStep * Double(messages[i].tries), 300) + jitter()
            messages[i].nextTry = now.addingTimeInterval(wait)
        }
        return out
    }

    /// Sends a failed or stopped message again from the start.
    public mutating func retry(_ id: UUID) {
        guard let i = messages.firstIndex(where: { $0.id == id }), messages[i].outgoing else { return }
        messages[i].state = .queued; messages[i].tries = 0; messages[i].nextTry = nil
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

    public func unread(_ peer: String? = nil) -> Int { messages.filter { !$0.read && (peer == nil || $0.peer == peer) }.count }

    public mutating func markRead(_ peer: String) {
        for i in messages.indices where messages[i].peer == peer && !messages[i].read { messages[i].read = true }
    }

    public mutating func deleteThread(_ peer: String) { messages.removeAll { $0.peer == peer } }
}
