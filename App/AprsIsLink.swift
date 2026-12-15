import APRSCore
import Foundation
import Network

/// TCP connection to an APRS-IS server (port 14580): sends the login, then hands over each line it receives.
/// Network.framework tries IPv4 and IPv6 side by side, which covers what APRS++ does by hand
/// (rotate.aprs2.net lists IPv6 first, and some networks have none).
/// All callbacks run on the link's own queue.
final class AprsIsLink: @unchecked Sendable {
    private let queue = DispatchQueue(label: "aprs-is")
    private let conn: NWConnection
    private var buffer: [UInt8] = []
    private var closed = false

    private let onReady: () -> Void
    private let onLine: (String) -> Void
    /// The link has ended (not called after [close]); the text says why.
    private let onClose: (String) -> Void

    init(server: String, onReady: @escaping () -> Void, onLine: @escaping (String) -> Void, onClose: @escaping (String) -> Void) {
        conn = NWConnection(host: NWEndpoint.Host(server), port: NWEndpoint.Port(rawValue: AprsIs.port)!, using: .tcp)
        self.onReady = onReady
        self.onLine = onLine
        self.onClose = onClose
    }

    func start(login: String) {
        conn.stateUpdateHandler = { [weak self] state in
            guard let self else { return }
            switch state {
            case .ready:
                self.onReady()
                self.write(login)
                self.receive()
            case .waiting(let e): self.finish("can't reach the server: \(e.localizedDescription)")
            case .failed(let e): self.finish(e.localizedDescription)
            default: break
            }
        }
        conn.start(queue: queue)
    }

    private func receive() {
        conn.receive(minimumIncompleteLength: 1, maximumLength: 16384) { [weak self] data, _, done, error in
            guard let self, !self.closed else { return }
            if let data {
                self.buffer += data
                while let nl = self.buffer.firstIndex(of: 0x0A) {
                    var end = nl
                    if end > 0 && self.buffer[end - 1] == 0x0D { end -= 1 }
                    let line = String(latin1: self.buffer[0..<end])
                    self.buffer.removeFirst(nl + 1)
                    if !line.isEmpty { self.onLine(line) }
                }
                // A server that never sends a line end isn't speaking APRS-IS.
                if self.buffer.count > 65536 { self.finish("line too long"); return }
            }
            if let error { self.finish(error.localizedDescription); return }
            if done { self.finish("the server closed the connection"); return }
            self.receive()
        }
    }

    /// Sends one line (CR LF added).
    func write(_ line: String) {
        conn.send(content: Data((line + "\r\n").latin1), completion: .contentProcessed { _ in })
    }

    /// Ends the link without reporting it.
    func close() {
        queue.async {
            self.closed = true
            self.conn.cancel()
        }
    }

    private func finish(_ why: String) {
        guard !closed else { return }
        closed = true
        conn.cancel()
        onClose(why)
    }
}
