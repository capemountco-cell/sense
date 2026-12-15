import CoreBluetooth
import Foundation
import SenseKit

/// GATT identifiers (kept outside the main-actor class so delegate callbacks can read them).
private enum GATT {
    static let hrService = CBUUID(string: "180D")
    static let hrMeasurement = CBUUID(string: "2A37")
    static let infoService = CBUUID(string: "180A")
    static let batteryService = CBUUID(string: "180F")
    static let batteryLevel = CBUUID(string: "2A19")
    static let infoChars: [CBUUID: WritableKeyPath<BLEHeartRateManager.DeviceInfo, String?>] = [
        CBUUID(string: "2A29"): \.manufacturer, CBUUID(string: "2A24"): \.model, CBUUID(string: "2A27"): \.hardware,
        CBUUID(string: "2A26"): \.firmware, CBUUID(string: "2A28"): \.software,
    ]
}

/// Connects to standard Bluetooth heart-rate sensors (chest straps, arm bands) that expose
/// the Heart Rate service (0x180D), plus Device Information and Battery when available.
@MainActor
final class BLEHeartRateManager: NSObject, ObservableObject {
    enum Status: Equatable {
        case notStarted, off, unauthorized, unsupported, idle, scanning, connecting, connected, disconnected

        var label: String {
            switch self {
            case .notStarted: return "Not set up"
            case .off: return "Bluetooth is off"
            case .unauthorized: return "Bluetooth not allowed"
            case .unsupported: return "Bluetooth unavailable"
            case .idle: return "Not connected"
            case .scanning: return "Searching…"
            case .connecting: return "Connecting…"
            case .connected: return "Connected"
            case .disconnected: return "Disconnected"
            }
        }
    }

    struct Discovered: Identifiable, Equatable {
        var id: UUID
        var name: String
        var rssi: Int
    }

    struct DeviceInfo: Equatable {
        var manufacturer: String?
        var model: String?
        var hardware: String?
        var firmware: String?
        var software: String?
        var battery: Int?
    }

    @Published private(set) var status: Status = .notStarted
    @Published private(set) var discovered: [Discovered] = []
    @Published private(set) var connectedName: String?
    @Published private(set) var info = DeviceInfo()
    @Published private(set) var lastBPM: Int?
    @Published private(set) var sensorContact: Bool?
    @Published private(set) var lastReading: Date?

    var onHeartRate: ((Double, Date) -> Void)?

    private var central: CBCentralManager?
    private var peripherals: [UUID: CBPeripheral] = [:]
    private var current: CBPeripheral?
    private var userDisconnected = false
    private let store: DataStore

    init(store: DataStore) {
        self.store = store
        super.init()
    }

    var isConnected: Bool { status == .connected }

    /// Creates the Bluetooth manager (this is what shows the permission prompt).
    func activate() {
        guard central == nil else { return }
        central = CBCentralManager(delegate: self, queue: nil, options: [CBCentralManagerOptionShowPowerAlertKey: true])
    }

    func startScan() {
        activate()
        guard let central, central.state == .poweredOn else { return }
        discovered = []
        for p in central.retrieveConnectedPeripherals(withServices: [GATT.hrService]) {
            remember(p, rssi: 0)
        }
        central.scanForPeripherals(withServices: [GATT.hrService], options: [CBCentralManagerScanOptionAllowDuplicatesKey: false])
        if status != .connected { status = .scanning }
    }

    func stopScan() {
        central?.stopScan()
        if status == .scanning { status = .idle }
    }

    func connect(_ id: UUID) {
        guard let central, let p = peripherals[id] ?? central.retrievePeripherals(withIdentifiers: [id]).first else { return }
        if let cur = current, cur.identifier != id { central.cancelPeripheralConnection(cur) }
        userDisconnected = false
        current = p
        p.delegate = self
        status = .connecting
        connectedName = p.name ?? "Heart-rate sensor"
        central.stopScan()
        central.connect(p, options: nil)
    }

    func disconnect() {
        userDisconnected = true
        if let p = current { central?.cancelPeripheralConnection(p) }
        current = nil
        status = .idle
        lastBPM = nil
    }

    func forget() {
        disconnect()
        store.settings.lastSensorID = nil
        store.settings.lastSensorName = nil
        info = DeviceInfo()
        connectedName = nil
    }

    private func remember(_ p: CBPeripheral, rssi: Int) {
        peripherals[p.identifier] = p
        let item = Discovered(id: p.identifier, name: p.name ?? "Heart-rate sensor", rssi: rssi)
        if let i = discovered.firstIndex(where: { $0.id == item.id }) { discovered[i] = item } else { discovered.append(item) }
    }

    private func reconnectKnown() {
        guard let central, store.settings.autoConnect, current == nil,
              let raw = store.settings.lastSensorID, let id = UUID(uuidString: raw) else { return }
        if let p = central.retrievePeripherals(withIdentifiers: [id]).first {
            peripherals[id] = p
            connect(id)
        }
    }

    private func handleState(_ state: CBManagerState) {
        switch state {
        case .poweredOn:
            if status == .notStarted || status == .off { status = .idle }
            reconnectKnown()
        case .poweredOff: status = .off
        case .unauthorized: status = .unauthorized
        case .unsupported: status = .unsupported
        default: break
        }
    }
}

extension BLEHeartRateManager: CBCentralManagerDelegate {
    nonisolated func centralManagerDidUpdateState(_ central: CBCentralManager) {
        let state = central.state
        MainActor.assumeIsolated { handleState(state) }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
                                    advertisementData: [String: Any], rssi RSSI: NSNumber) {
        let r = RSSI.intValue
        MainActor.assumeIsolated {
            remember(peripheral, rssi: r)
            if store.settings.autoConnect, current == nil, store.settings.lastSensorID == peripheral.identifier.uuidString {
                connect(peripheral.identifier)
            }
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        MainActor.assumeIsolated {
            status = .connected
            connectedName = peripheral.name ?? "Heart-rate sensor"
            store.settings.lastSensorID = peripheral.identifier.uuidString
            store.settings.lastSensorName = connectedName
            peripheral.discoverServices([GATT.hrService, GATT.infoService, GATT.batteryService])
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        MainActor.assumeIsolated { status = .disconnected }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        MainActor.assumeIsolated {
            lastBPM = nil
            guard !userDisconnected else { return }
            status = .disconnected
            // A pending connect has no timeout: iOS reconnects as soon as the sensor is back in range.
            if store.settings.autoReconnect, let central = self.central {
                status = .connecting
                central.connect(peripheral, options: nil)
            }
        }
    }
}

extension BLEHeartRateManager: CBPeripheralDelegate {
    nonisolated func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        for s in peripheral.services ?? [] { peripheral.discoverCharacteristics(nil, for: s) }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        for c in service.characteristics ?? [] {
            if c.uuid == GATT.hrMeasurement {
                peripheral.setNotifyValue(true, for: c)
            } else if c.uuid == GATT.batteryLevel {
                peripheral.readValue(for: c)
                if c.properties.contains(.notify) { peripheral.setNotifyValue(true, for: c) }
            } else if GATT.infoChars[c.uuid] != nil {
                peripheral.readValue(for: c)
            }
        }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        guard let data = characteristic.value else { return }
        let uuid = characteristic.uuid
        let bytes = [UInt8](data)
        let now = Date()
        MainActor.assumeIsolated {
            if uuid == GATT.hrMeasurement {
                guard let m = HeartRateMeasurementParser.parse(bytes), m.bpm > 20, m.bpm < 250 else { return }
                lastBPM = m.bpm
                sensorContact = m.sensorContact
                lastReading = now
                // Skip readings the sensor flags as having no skin contact.
                if m.sensorContact == false { return }
                onHeartRate?(Double(m.bpm), now)
            } else if uuid == GATT.batteryLevel {
                info.battery = bytes.first.map(Int.init)
            } else if let key = GATT.infoChars[uuid] {
                info[keyPath: key] = String(decoding: bytes, as: UTF8.self).trimmingCharacters(in: .controlCharacters)
            }
        }
    }
}
