import APRSCore
import CoreBluetooth
import Foundation

/// Bluetooth LE to a radio or TNC (APRS++'s BleTransport): scanning for devices, and one connection at a time.
/// KISS uses the Mobilinkd/RadioMail BLE KISS service (also KissTNC, APRSdroid's BLE builds, aprs.fi);
/// the radio's own protocol uses BTECH's control service, one message per write or notification.
/// Bluetooth Classic (SPP), which Android also offers, isn't available to iOS apps.
@MainActor @Observable
final class Bluetooth: NSObject {
    struct Found: Identifiable, Equatable {
        enum Kind { case kiss, radio, other }
        let id: UUID
        var name: String
        /// nil for a device already connected to the phone (not advertising, so no signal reading).
        var rssi: Int?
        var kind: Kind
        var relevant: Bool { kind != .other }
    }

    /// Model names of radios that speak the BTECH/Benshi protocol (or have a KISS TNC), and of BLE KISS TNCs,
    /// for devices that don't put their service in the advertisement. Matched case-insensitively.
    static let radioNames = ["UV-PRO", "UV-50PRO", "GMRS-PRO", "GA-5WB", "VR-N76", "VR-N7500", "VR-N7600", "BTECH", "BENSHI"]
    static let tncNames = ["KISSTNC", "MOBILINKD", "TNC"]

    static func kind(name: String, services: [CBUUID]) -> Found.Kind {
        let n = name.uppercased()
        if services.contains(kissService) || tncNames.contains(where: n.contains) { return .kiss }
        if services.contains(benshiService) || radioNames.contains(where: n.contains) { return .radio }
        return .other
    }

    static let kissService = CBUUID(string: "00000001-ba2a-46c9-ae49-01b0961f68bb")
    static let kissWrite = CBUUID(string: "00000002-ba2a-46c9-ae49-01b0961f68bb")
    static let kissNotify = CBUUID(string: "00000003-ba2a-46c9-ae49-01b0961f68bb")
    static let benshiService = CBUUID(string: "00001100-d102-11e1-9b23-00025b00a5a5")
    static let benshiWrite = CBUUID(string: "00001101-d102-11e1-9b23-00025b00a5a5")
    static let benshiNotify = CBUUID(string: "00001102-d102-11e1-9b23-00025b00a5a5")

    private(set) var state: CBManagerState = .unknown
    private(set) var found: [UUID: Found] = [:]
    private(set) var scanning = false

    var onStateChange: (() -> Void)?
    /// The connection is ready: notifications are on.
    var onReady: (() -> Void)?
    var onData: (([UInt8]) -> Void)?
    /// The connection ended or couldn't be made; the text says why.
    var onClosed: ((String) -> Void)?

    /// Made on first use, so the Bluetooth permission question only comes when a radio is wanted.
    private var central: CBCentralManager?
    private var peripheral: CBPeripheral?
    private var writeChar: CBCharacteristic?
    private var mode = RadioLink.Mode.kiss
    private var connectTimeout: Task<Void, Never>?
    private var ready = false

    /// Starts Bluetooth (asking permission the first time); [onStateChange] follows when it's ready.
    func activate() {
        // The restore identifier lets iOS relaunch the app in the background for the radio after it was ended.
        if central == nil {
            central = CBCentralManager(delegate: self, queue: nil, options: [CBCentralManagerOptionRestoreIdentifierKey: "radio"])
        }
    }

    var connectedName: String? { ready ? peripheral?.name : nil }
    /// The device we're connected or connecting to.
    var currentId: UUID? { peripheral?.identifier }

    // MARK: - Scanning

    func startScan() {
        activate()
        found = [:]
        scanning = true
        guard state == .poweredOn, let central else { return }
        // A radio already connected to the phone (e.g. paired in iOS Settings) stops advertising: list it too.
        for p in central.retrieveConnectedPeripherals(withServices: [Self.kissService, Self.benshiService]) {
            let services = p.services?.map(\.uuid) ?? []
            let kind = Self.kind(name: p.name ?? "", services: services)
            found[p.identifier] = Found(id: p.identifier, name: p.name ?? "Connected device", rssi: nil,
                                        kind: kind == .other ? .radio : kind)
        }
        // Everything is scanned (not only the two services): not every radio puts its service in the
        // advertisement, so the list is filtered by service or model name instead.
        central.scanForPeripherals(withServices: nil, options: [CBCentralManagerScanOptionAllowDuplicatesKey: true])
    }

    func stopScan() {
        scanning = false
        if state == .poweredOn { central?.stopScan() }
    }

    // MARK: - Connection

    /// Connects to a device seen before. False if iOS doesn't know it (choose it again).
    /// The request doesn't time out: iOS keeps it and connects when the radio is on and in range, also while the
    /// app is in the background.
    func connect(id: UUID, mode: RadioLink.Mode) -> Bool {
        guard state == .poweredOn, let central else { return false }
        // A connection iOS handed back after relaunching the app: carry on with it.
        if let p = peripheral, p.identifier == id {
            connectTimeout?.cancel()
            ready = false
            writeChar = nil
            self.mode = mode
            p.delegate = self
            if p.state == .connected { p.discoverServices([serviceIDs.0]) } else { central.connect(p) }
            return true
        }
        disconnect()
        guard let p = central.retrievePeripherals(withIdentifiers: [id]).first else { return false }
        self.mode = mode
        peripheral = p
        p.delegate = self
        central.connect(p)
        return true
    }

    /// True while a connection request is waiting for the radio.
    var waiting: Bool { peripheral != nil && !ready && peripheral?.state != .connected }

    /// Ends the connection without reporting it.
    func disconnect() {
        connectTimeout?.cancel()
        ready = false
        writeChar = nil
        if let p = peripheral { central?.cancelPeripheralConnection(p) }
        peripheral = nil
    }

    /// Writes to the radio. KISS bytes are split to fit; a radio-protocol message goes as one write.
    func write(_ bytes: [UInt8]) {
        guard ready, let p = peripheral, let c = writeChar else { return }
        let type: CBCharacteristicWriteType = c.properties.contains(.write) ? .withResponse : .withoutResponse
        let max = Swift.max(20, p.maximumWriteValueLength(for: type))
        if mode == .benshi {
            p.writeValue(Data(bytes), for: c, type: type)
        } else {
            var i = 0
            while i < bytes.count {
                p.writeValue(Data(bytes[i..<Swift.min(i + max, bytes.count)]), for: c, type: type)
                i += max
            }
        }
    }

    private func fail(_ why: String) {
        let had = peripheral != nil
        disconnect()
        if had { onClosed?(why) }
    }

    private var serviceIDs: (CBUUID, CBUUID, CBUUID) {
        mode == .benshi ? (Self.benshiService, Self.benshiWrite, Self.benshiNotify) : (Self.kissService, Self.kissWrite, Self.kissNotify)
    }
}

extension Bluetooth: CBCentralManagerDelegate {
    nonisolated func centralManager(_ c: CBCentralManager, willRestoreState dict: [String: Any]) {
        let restored = (dict[CBCentralManagerRestoredStatePeripheralsKey] as? [CBPeripheral]) ?? []
        MainActor.assumeIsolated {
            // Keep the radio iOS kept for us; connect(id:mode:) picks it up.
            if let p = restored.first {
                peripheral = p
                p.delegate = self
            }
        }
    }

    nonisolated func centralManagerDidUpdateState(_ c: CBCentralManager) {
        MainActor.assumeIsolated {
            state = c.state
            if state == .poweredOn && scanning { startScan() }
            onStateChange?()
        }
    }

    nonisolated func centralManager(_ c: CBCentralManager, didDiscover p: CBPeripheral, advertisementData: [String: Any], rssi: NSNumber) {
        let name = (advertisementData[CBAdvertisementDataLocalNameKey] as? String) ?? p.name
        let services = (advertisementData[CBAdvertisementDataServiceUUIDsKey] as? [CBUUID]) ?? []
        let id = p.identifier
        let r = rssi.intValue
        MainActor.assumeIsolated {
            // Unnamed devices are mostly phones, watches and headphones: leave them out.
            guard let name, !name.isEmpty, r < 0 else { return }
            var kind = Self.kind(name: name, services: services)
            // The service may only be in some advertisements (or the scan response): keep what was seen.
            if kind == .other, let old = found[id]?.kind { kind = old }
            found[id] = Found(id: id, name: name, rssi: r, kind: kind)
        }
    }

    nonisolated func centralManager(_ c: CBCentralManager, didConnect p: CBPeripheral) {
        MainActor.assumeIsolated {
            guard p === peripheral else { return }
            p.discoverServices([serviceIDs.0])
        }
    }

    nonisolated func centralManager(_ c: CBCentralManager, didFailToConnect p: CBPeripheral, error: Error?) {
        MainActor.assumeIsolated {
            guard p === peripheral else { return }
            fail("couldn't connect: \(error?.localizedDescription ?? "unknown error")")
        }
    }

    nonisolated func centralManager(_ c: CBCentralManager, didDisconnectPeripheral p: CBPeripheral, error: Error?) {
        MainActor.assumeIsolated {
            guard p === peripheral else { return }
            fail(error.map { "disconnected: \($0.localizedDescription)" } ?? "disconnected")
        }
    }
}

extension Bluetooth: CBPeripheralDelegate {
    nonisolated func peripheral(_ p: CBPeripheral, didDiscoverServices error: Error?) {
        MainActor.assumeIsolated {
            guard p === peripheral else { return }
            let (svc, tx, rx) = serviceIDs
            guard let s = p.services?.first(where: { $0.uuid == svc }) else {
                let kind = mode == .benshi ? "radio-protocol" : "KISS"
                let other = mode == .benshi ? "KISS" : "radio protocol"
                fail("the device has no \(kind) Bluetooth service; try \(other)")
                return
            }
            p.discoverCharacteristics([tx, rx], for: s)
        }
    }

    nonisolated func peripheral(_ p: CBPeripheral, didDiscoverCharacteristicsFor s: CBService, error: Error?) {
        MainActor.assumeIsolated {
            guard p === peripheral else { return }
            let (_, tx, rx) = serviceIDs
            guard let w = s.characteristics?.first(where: { $0.uuid == tx }),
                  let n = s.characteristics?.first(where: { $0.uuid == rx }) else {
                fail("the Bluetooth service is missing its read or write part")
                return
            }
            writeChar = w
            // The radio's control service is encrypted: iOS asks to pair the first time.
            p.setNotifyValue(true, for: n)
        }
    }

    nonisolated func peripheral(_ p: CBPeripheral, didUpdateNotificationStateFor c: CBCharacteristic, error: Error?) {
        MainActor.assumeIsolated {
            guard p === peripheral else { return }
            if let error {
                fail("the radio refused notifications (\(error.localizedDescription)); pairing may have been declined")
                return
            }
            connectTimeout?.cancel()
            ready = true
            onReady?()
        }
    }

    nonisolated func peripheral(_ p: CBPeripheral, didUpdateValueFor c: CBCharacteristic, error: Error?) {
        guard let v = c.value else { return }
        let bytes = [UInt8](v)
        let from = c.uuid
        MainActor.assumeIsolated {
            guard p === peripheral, ready, from == serviceIDs.2 else { return }
            onData?(bytes)
        }
    }
}
