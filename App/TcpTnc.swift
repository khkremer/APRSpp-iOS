import Foundation
import Network

/// KISS over TCP: a TNC on the network (Graywolf, Dire Wolf on a Raspberry Pi, a KISS server), e.g. "192.168.1.50:8001"
/// (APRS++ 1.0.12's TcpTransport). Only the connection: RadioLink does the KISS framing, as over Bluetooth.
/// Callbacks come on the main actor.
@MainActor
final class TcpTnc {
    var onReady: () -> Void = {}
    var onData: ([UInt8]) -> Void = { _ in }
    var onClosed: (String) -> Void = { _ in }

    private var conn: NWConnection?
    private let queue = DispatchQueue(label: "aprspp.tcptnc")

    /// "host:port" → host and port (Dire Wolf's usual KISS port, 8001, when none is given).
    nonisolated static func parse(_ address: String) -> (host: String, port: UInt16)? {
        let a = address.trimmingCharacters(in: .whitespaces)
        guard !a.isEmpty else { return nil }
        if let i = a.lastIndex(of: ":"), let p = UInt16(a[a.index(after: i)...].trimmingCharacters(in: .whitespaces)) {
            let host = String(a[..<i]).trimmingCharacters(in: CharacterSet(charactersIn: " []"))
            return host.isEmpty ? nil : (host, p)
        }
        return (a, 8001)
    }

    func connect(_ address: String) {
        close()
        guard let (host, port) = Self.parse(address), let p = NWEndpoint.Port(rawValue: port) else { onClosed("No address set"); return }
        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true
        tcp.enableKeepalive = true
        tcp.connectionTimeout = 5
        let c = NWConnection(host: NWEndpoint.Host(host), port: p, using: NWParameters(tls: nil, tcp: tcp))
        conn = c
        c.stateUpdateHandler = { [weak self] state in
            Task { @MainActor in
                guard let self, self.conn === c else { return }
                switch state {
                case .ready: self.onReady(); self.receive(c)
                case .waiting(let e): self.fail(c, "can't reach \(host):\(port) (\(Self.text(e)))")
                case .failed(let e): self.fail(c, Self.text(e))
                case .cancelled: break
                default: break
                }
            }
        }
        c.start(queue: queue)
    }

    private func receive(_ c: NWConnection) {
        c.receive(minimumIncompleteLength: 1, maximumLength: 4096) { [weak self] data, _, done, error in
            Task { @MainActor in
                guard let self, self.conn === c else { return }
                if let data, !data.isEmpty { self.onData([UInt8](data)) }
                if let error { self.fail(c, Self.text(error)) }
                else if done { self.fail(c, "the TNC closed the connection") }
                else { self.receive(c) }
            }
        }
    }

    private func fail(_ c: NWConnection, _ why: String) {
        guard conn === c else { return }
        conn = nil
        c.cancel()
        onClosed(why)
    }

    /// "Connection refused" rather than NWError's long description.
    private nonisolated static func text(_ e: NWError) -> String {
        if case .posix(let code) = e { return String(cString: strerror(code.rawValue)) }
        return e.localizedDescription
    }

    func write(_ bytes: [UInt8]) {
        conn?.send(content: Data(bytes), completion: .contentProcessed { _ in })
    }

    func close() {
        conn?.cancel()
        conn = nil
    }
}
