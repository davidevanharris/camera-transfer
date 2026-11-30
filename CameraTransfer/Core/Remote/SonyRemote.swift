import Foundation
import CoreBluetooth

/// Sony "Bluetooth Rmt Ctrl" GATT protocol (the one the RMT-P1BT remote uses).
/// Sources: coral/freemote (src/BLECamera.cpp, notes.md), gkoh/furble (lib/furble/Sony.h). Not yet tested on an A7CR.
enum SonyBLEProtocol {
    static let service = CBUUID(string: "8000FF00-FF00-FFFF-FFFF-FFFFFFFFFFFF")
    static let command = CBUUID(string: "FF01")
    static let notify = CBUUID(string: "FF02")

    /// Sony's Bluetooth company ID 0x012D, little-endian, followed by type 0x0003 (camera).
    static let manufacturerPrefix: [UInt8] = [0x2D, 0x01, 0x03, 0x00]

    static let halfDown: [UInt8] = [0x01, 0x07]
    static let halfUp: [UInt8] = [0x01, 0x06]
    static let fullDown: [UInt8] = [0x01, 0x09]
    static let fullUp: [UInt8] = [0x01, 0x08]
    static let recordDown: [UInt8] = [0x01, 0x0F]
    static let recordUp: [UInt8] = [0x01, 0x0E]

    enum Event: Equatable {
        case focusAcquired, focusLost, shutterFired, shutterReady, recordingStarted, recordingStopped
    }

    static func event(from data: Data) -> Event? {
        let bytes = [UInt8](data)
        guard bytes.count >= 3, bytes[0] == 0x02 else { return nil }
        let on = bytes[2] == 0x20
        switch bytes[1] {
        case 0x3F: return on ? .focusAcquired : .focusLost
        case 0xA0: return on ? .shutterFired : .shutterReady
        case 0xD5: return on ? .recordingStarted : .recordingStopped
        default: return nil
        }
    }

    static func isSonyCamera(manufacturerData: Data?) -> Bool {
        guard let data = manufacturerData else { return false }
        return [UInt8](data.prefix(4)) == manufacturerPrefix
    }
}

/// Remote control for the Sony A7CR over Bluetooth: focus (half-press), shutter and video start/stop.
/// Live view and settings need Sony's Wi-Fi "PC Remote" protocol, which is not implemented yet.
actor SonyRemote: CameraRemote {
    nonisolated let camera: RemoteCameraID = .sony
    private let ble = SonyBLERemote()

    init() {}

    var capabilities: RemoteCapabilities { [.shutter, .halfPress, .video] }

    func connect(log: @escaping @Sendable (String) -> Void) async throws {
        try await ble.connect(log: log)
    }

    func disconnect() async {
        await ble.disconnect()
    }

    func takePicture() async throws {
        // freemote: always half down -> full down -> full up -> half up, or the camera can stop responding.
        try await ble.write(SonyBLEProtocol.halfDown)
        try await Task.sleep(nanoseconds: 400_000_000)
        try await ble.write(SonyBLEProtocol.fullDown)
        try await Task.sleep(nanoseconds: 80_000_000)
        try await ble.write(SonyBLEProtocol.fullUp)
        try await ble.write(SonyBLEProtocol.halfUp)
    }

    func halfPress(_ pressed: Bool) async throws {
        try await ble.write(pressed ? SonyBLEProtocol.halfDown : SonyBLEProtocol.halfUp)
    }

    func startRecording() async throws {
        try await pressRecord()
    }

    func stopRecording() async throws {
        try await pressRecord()
    }

    private func pressRecord() async throws {
        try await ble.write(SonyBLEProtocol.recordDown)
        try await Task.sleep(nanoseconds: 80_000_000)
        try await ble.write(SonyBLEProtocol.recordUp)
    }
}

/// CoreBluetooth plumbing for the Sony remote. All CoreBluetooth callbacks run on `queue`.
final class SonyBLERemote: NSObject, CBCentralManagerDelegate, CBPeripheralDelegate, @unchecked Sendable {
    private static let rememberedKey = "sonyRemotePeripheral"

    private let queue = DispatchQueue(label: "SonyBLERemote")
    private var central: CBCentralManager?
    private var peripheral: CBPeripheral?
    private var commandCharacteristic: CBCharacteristic?
    private var log: (@Sendable (String) -> Void)?

    private var poweredOn: OneShot<Void>?
    private var found: OneShot<CBPeripheral>?
    private var connected: OneShot<Void>?
    private var ready: OneShot<Void>?
    private var writeDone: OneShot<Void>?

    func connect(log: @escaping @Sendable (String) -> Void) async throws {
        self.log = log
        try await waitForPoweredOn()
        let target = try await findCamera()
        log("Connecting to \(target.name ?? "Sony camera") over Bluetooth")
        try await withTimeout(15, "Bluetooth connection") { continuation in
            self.connected = continuation
            self.central?.connect(target, options: nil)
        }
        UserDefaults.standard.set(target.identifier.uuidString, forKey: Self.rememberedKey)
        try await withTimeout(15, "finding the remote-control service") { continuation in
            self.ready = continuation
            target.delegate = self
            target.discoverServices([SonyBLEProtocol.service])
        }
        log("Bluetooth remote ready. If iOS asks to pair, accept it; the camera must be on its Pairing screen the first time.")
    }

    func disconnect() async {
        queue.sync {
            if let peripheral { central?.cancelPeripheralConnection(peripheral) }
            peripheral = nil
            commandCharacteristic = nil
        }
    }

    /// Writes one command, retrying once: the first write may trigger iOS's pairing dialog and fail.
    func write(_ bytes: [UInt8]) async throws {
        do {
            try await writeOnce(bytes)
        } catch let error as CBATTError where error.code == .insufficientAuthentication || error.code == .insufficientEncryption {
            log?("Camera asked to pair. Accept the pairing request, then try again.")
            try await Task.sleep(nanoseconds: 3_000_000_000)
            try await writeOnce(bytes)
        }
    }

    private func writeOnce(_ bytes: [UInt8]) async throws {
        try await withTimeout(5, "sending a command") { continuation in
            guard let peripheral = self.peripheral, let characteristic = self.commandCharacteristic else {
                continuation.resume(throwing: RemoteError.notConnected)
                return
            }
            self.writeDone = continuation
            peripheral.writeValue(Data(bytes), for: characteristic, type: .withResponse)
        }
    }

    // MARK: Steps

    private func waitForPoweredOn() async throws {
        try await withTimeout(10, "Bluetooth to switch on") { continuation in
            if let central = self.central, central.state == .poweredOn {
                continuation.resume()
                return
            }
            self.poweredOn = continuation
            if self.central == nil {
                self.central = CBCentralManager(delegate: self, queue: self.queue)
            } else {
                self.centralManagerDidUpdateState(self.central!)
            }
        }
    }

    private func findCamera() async throws -> CBPeripheral {
        if let id = UserDefaults.standard.string(forKey: Self.rememberedKey).flatMap(UUID.init(uuidString:)),
           let known = queue.sync(execute: { central?.retrievePeripherals(withIdentifiers: [id]).first }) {
            log?("Using the Sony camera paired before")
            return known
        }
        log?("Looking for a Sony camera with Bluetooth Rmt Ctrl switched on...")
        return try await withTimeout(20, "finding the camera over Bluetooth") { continuation in
            self.found = continuation
            self.central?.scanForPeripherals(withServices: nil, options: nil)
        }
    }

    /// Runs `start` on the CoreBluetooth queue and fails with a timeout if nobody resumes the continuation in time.
    private func withTimeout<T>(_ seconds: Double, _ step: String,
                                _ start: @escaping (OneShot<T>) -> Void) async throws -> T {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<T, Error>) in
            let once = OneShot(continuation)
            queue.async { start(once) }
            queue.asyncAfter(deadline: .now() + seconds) {
                once.resume(throwing: RemoteError.timeout(step))
            }
        }
    }

    // MARK: CBCentralManagerDelegate

    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        switch central.state {
        case .poweredOn:
            poweredOn?.resume(); poweredOn = nil
        case .unauthorized:
            poweredOn?.resume(throwing: RicohBLEError.unauthorized); poweredOn = nil
        case .poweredOff:
            poweredOn?.resume(throwing: RicohBLEError.bluetoothOff); poweredOn = nil
        case .unsupported:
            poweredOn?.resume(throwing: RicohBLEError.unsupported); poweredOn = nil
        default:
            break
        }
    }

    func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
                        advertisementData: [String: Any], rssi RSSI: NSNumber) {
        let data = advertisementData[CBAdvertisementDataManufacturerDataKey] as? Data
        let services = advertisementData[CBAdvertisementDataServiceUUIDsKey] as? [CBUUID] ?? []
        guard SonyBLEProtocol.isSonyCamera(manufacturerData: data) || services.contains(SonyBLEProtocol.service) else { return }
        central.stopScan()
        self.peripheral = peripheral
        found?.resume(returning: peripheral); found = nil
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        self.peripheral = peripheral
        connected?.resume(); connected = nil
    }

    func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        connected?.resume(throwing: error ?? RicohBLEError.disconnected); connected = nil
    }

    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        commandCharacteristic = nil
        log?("Sony camera disconnected over Bluetooth")
        writeDone?.resume(throwing: RicohBLEError.disconnected); writeDone = nil
    }

    // MARK: CBPeripheralDelegate

    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        guard let service = peripheral.services?.first(where: { $0.uuid == SonyBLEProtocol.service }) else {
            ready?.resume(throwing: RemoteError.protocolError("the camera has no Bluetooth remote service. Turn on MENU > Network > Bluetooth > Bluetooth Rmt Ctrl."))
            ready = nil
            return
        }
        peripheral.discoverCharacteristics([SonyBLEProtocol.command, SonyBLEProtocol.notify], for: service)
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        let characteristics = service.characteristics ?? []
        commandCharacteristic = characteristics.first { $0.uuid == SonyBLEProtocol.command }
        if let notify = characteristics.first(where: { $0.uuid == SonyBLEProtocol.notify }) {
            peripheral.setNotifyValue(true, for: notify)
        }
        if commandCharacteristic != nil {
            ready?.resume()
        } else {
            ready?.resume(throwing: RemoteError.protocolError("remote command characteristic FF01 not found"))
        }
        ready = nil
    }

    func peripheral(_ peripheral: CBPeripheral, didWriteValueFor characteristic: CBCharacteristic, error: Error?) {
        if let error {
            writeDone?.resume(throwing: error)
        } else {
            writeDone?.resume()
        }
        writeDone = nil
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        guard let data = characteristic.value, let event = SonyBLEProtocol.event(from: data) else { return }
        log?("Camera: \(event)")
    }
}

/// Resumes a continuation exactly once, whichever of the result or the timeout comes first.
final class OneShot<T>: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<T, Error>?

    init(_ continuation: CheckedContinuation<T, Error>) {
        self.continuation = continuation
    }

    func resume(returning value: T) {
        take()?.resume(returning: value)
    }

    func resume(throwing error: Error) {
        take()?.resume(throwing: error)
    }

    private func take() -> CheckedContinuation<T, Error>? {
        lock.lock()
        defer { lock.unlock() }
        let value = continuation
        continuation = nil
        return value
    }
}

extension OneShot where T == Void {
    func resume() {
        resume(returning: ())
    }
}
