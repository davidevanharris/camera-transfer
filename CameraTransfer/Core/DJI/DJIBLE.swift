import Foundation
import CoreBluetooth
import Observation

/// GATT identifiers of DJI Osmo cameras (DJI R SDK docs, Q&A section 1; osmo-sync section 2.2).
enum DJIBLEUUID {
    static let service = CBUUID(string: "FFF0")
    /// Camera -> phone notifications (R SDK and DUML frames).
    static let notify = CBUUID(string: "FFF4")
    /// Phone -> camera writes. Reported as write-without-response only on an Action 5 Pro.
    static let write = CBUUID(string: "FFF5")
}

/// Pure helpers for scanning and logging (unit tested).
enum DJIBLEDecoding {
    /// DJI's Bluetooth company id 0x08AA ("AA 08" on air).
    static let companyID: UInt16 = 0x08AA

    /// Manufacturer data as CoreBluetooth reports it (company id first): DJI's check is
    /// bytes 0, 1 and 4 == AA, 08, FA (DJI R SDK Q&A section 4).
    static func isDJIManufacturerData(_ data: [UInt8]) -> Bool {
        data.count >= 5 && data[0] == 0xAA && data[1] == 0x08 && data[4] == 0xFA
    }

    /// Model id: the first byte after the company id (Osmosis: byte 1 can be 0x01 on newer firmware,
    /// the id is byte 0 alone). 0x18 = Osmo Action 6.
    static func modelID(_ data: [UInt8]) -> UInt8? {
        guard data.count >= 3, data[0] == 0xAA, data[1] == 0x08 else { return nil }
        return data[2]
    }

    static func modelName(_ id: UInt8) -> String? {
        switch id {
        case 0x14: return "Osmo Action 4"
        case 0x15: return "Osmo Action 5 Pro"
        case 0x17: return "Osmo 360"
        case 0x18: return "Osmo Action 6"
        case 0x19: return "Osmo Nano"
        case 0x20: return "Osmo Pocket 3"
        default: return nil
        }
    }

    static func looksLikeCamera(name: String?, manufacturerData: [UInt8]?, services: [CBUUID]) -> Bool {
        if let data = manufacturerData, isDJIManufacturerData(data) { return true }
        if services.contains(DJIBLEUUID.service) { return true }
        guard let name else { return false }
        return name.uppercased().hasPrefix("OSMO")
    }
}

/// One waiter per characteristic: a second request for the same one (the watchdog re-subscribing
/// while the shutter is pressed) fails the earlier waiter instead of leaving it waiting forever.
enum DJIWaiterSlot {
    static func store<Key: Hashable, Waiter>(_ waiter: Waiter, for key: Key, in waiters: inout [Key: Waiter],
                                             failDisplaced: (Waiter) -> Void) {
        if let displaced = waiters.updateValue(waiter, forKey: key) { failDisplaced(displaced) }
    }
}

enum DJIBLEError: LocalizedError {
    case bluetoothOff
    case unauthorized
    case unsupported
    case noCameraFound
    case timeout(String)
    case disconnected
    case serviceMissing
    case characteristicMissing(String)
    case notConnected

    var errorDescription: String? {
        switch self {
        case .bluetoothOff: return "Bluetooth is off. Turn it on in Control Center or Settings."
        case .unauthorized: return "Bluetooth is off for \(AppIdentity.displayName). Turn it on in \(AppIdentity.settingsPath("Bluetooth"))."
        case .unsupported: return "This device does not support Bluetooth LE."
        case .noCameraFound: return "No DJI camera was found nearby. Switch the camera on (wake it with a button if it is asleep), make sure its wireless connection is on (swipe down > Settings > Wireless Connection), keep it close and try again."
        case .timeout(let step): return "Timed out while \(step) over Bluetooth."
        case .disconnected: return "The camera's Bluetooth connection dropped."
        case .serviceMissing: return "The camera does not offer DJI's Bluetooth service FFF0."
        case .characteristicMissing(let name): return "The camera's Bluetooth service has no \(name) characteristic."
        case .notConnected: return "Not connected to the camera over Bluetooth."
        }
    }
}

struct DJIDiscoveredCamera: Identifiable, Equatable {
    let id: UUID
    let name: String
    let rssi: Int
    let modelID: UInt8?
    let isDJI: Bool

    var modelName: String? { modelID.flatMap(DJIBLEDecoding.modelName) }
}

/// One Bluetooth LE link to a DJI camera, used either for DJI's remote protocol (R SDK) or for the
/// media path's DUML pairing/wake (never both at once: osmo-sync reports that mixing them on one
/// connection drops it). All state lives on the main actor; CoreBluetooth calls back on the main queue.
///
/// iOS limits, honestly: CoreBluetooth cannot advertise custom manufacturer data, so DJI's "WKP"
/// wake-from-sleep advertisement cannot be sent from an iPhone, and the app cannot choose the ATT
/// MTU (iOS negotiates it; the size is logged).
@MainActor
@Observable
final class DJIBLE {
    static let shared = DJIBLE()
    private static let rememberedIDKey = "djiBLEPeripheralID"
    private static let rememberedNameKey = "djiBLEPeripheralName"
    private static let maxLogLines = 5000
    /// Minimum gap between two frames written to FFF5 (osmo-sync: at least 10 ms, 100-500 ms is safe).
    private static let writeGap: TimeInterval = 0.06

    enum Purpose: String {
        case remote = "remote control (DJI R SDK)"
        case media = "Wi-Fi transfer (DUML)"
    }

    enum Stage: Equatable {
        case idle
        case scanning
        case connecting
        case discovering
        case ready(String)
        case failed(String)

        var label: String {
            switch self {
            case .idle: return "Bluetooth idle"
            case .scanning: return "Looking for DJI cameras…"
            case .connecting: return "Connecting over Bluetooth…"
            case .discovering: return "Reading the camera's Bluetooth services…"
            case .ready(let purpose): return "Bluetooth connected for \(purpose)"
            case .failed(let message): return message
            }
        }
    }

    private(set) var stage: Stage = .idle
    private(set) var discovered: [DJIDiscoveredCamera] = []
    private(set) var rememberedID: UUID?
    private(set) var rememberedName: String?
    private(set) var purpose: Purpose?
    private(set) var isConnected = false

    /// Also tells CameraBatteryStore, so a battery value pushed over Bluetooth counts as current only
    /// while the link is up, and the camera shows as connected in the status header and list.
    private func setConnected(_ connected: Bool) {
        isConnected = connected
        DJIBatteryReporter.bluetoothLink(connected: connected)
    }
    private(set) var log: [String] = []

    /// Frames for the current owner (remote controller or media wake).
    @ObservationIgnored var onFrame: ((DJIIncomingFrame) -> Void)?
    /// Called once when the link closes or drops, with the reason.
    @ObservationIgnored var onLinkClosed: ((String) -> Void)?

    @ObservationIgnored private var central: CBCentralManager?
    @ObservationIgnored private var proxy: DJIBLEDelegateProxy?
    @ObservationIgnored private var peripheral: CBPeripheral?
    @ObservationIgnored private var peripheralsByID: [UUID: CBPeripheral] = [:]
    @ObservationIgnored private var writeCharacteristic: CBCharacteristic?
    @ObservationIgnored private var notifyCharacteristic: CBCharacteristic?
    @ObservationIgnored private var streams: [CBUUID: DJIFrameStream] = [:]
    @ObservationIgnored private var poweredOnWaiters: [CheckedContinuation<Void, Error>] = []
    @ObservationIgnored private var scanWaiter: (token: Int, continuation: CheckedContinuation<CBPeripheral, Error>)?
    @ObservationIgnored private var connectWaiter: (token: Int, continuation: CheckedContinuation<Void, Error>)?
    @ObservationIgnored private var servicesWaiter: (token: Int, continuation: CheckedContinuation<Void, Error>)?
    @ObservationIgnored private var characteristicsWaiter: (token: Int, continuation: CheckedContinuation<Void, Error>)?
    @ObservationIgnored private var notifyStateWaiters: [CBUUID: (token: Int, continuation: CheckedContinuation<Void, Error>)] = [:]
    @ObservationIgnored private var writeWaiters: [CBUUID: (token: Int, continuation: CheckedContinuation<Void, Error>)] = [:]
    @ObservationIgnored private var frameWaiters: [UUID: FrameWaiter] = [:]
    @ObservationIgnored private var recentFrames: [(index: Int, frame: DJIIncomingFrame)] = []
    @ObservationIgnored private var frameIndex = 0
    @ObservationIgnored private var servicesLeft = 0
    @ObservationIgnored private var nextToken = 0
    /// System uptime of the last write (monotonic: a clock change never stretches the pause).
    @ObservationIgnored private var lastWriteAt: TimeInterval?
    @ObservationIgnored private var loggedAdvertisements: Set<UUID> = []
    @ObservationIgnored private var pushCounts: [String: Int] = [:]
    @ObservationIgnored private var rawLogged = 0
    @ObservationIgnored private var closingOnPurpose = false

    private struct FrameWaiter {
        let after: Int
        let match: (DJIIncomingFrame) -> Bool
        let continuation: CheckedContinuation<DJIIncomingFrame?, Never>
    }

    private static let timeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss.SSS"
        formatter.locale = Locale(identifier: "en_US_POSIX")
        return formatter
    }()

    init() {
        let defaults = UserDefaults.standard
        rememberedID = defaults.string(forKey: DJIBLE.rememberedIDKey).flatMap(UUID.init(uuidString:))
        rememberedName = defaults.string(forKey: DJIBLE.rememberedNameKey)
    }

    // MARK: Log

    /// Adds a line to the DJI debug log (also used by the datalink and HTTP code).
    func appendLog(_ text: String) {
        log.append("\(DJIBLE.timeFormatter.string(from: Date())) \(text)")
        if log.count > DJIBLE.maxLogLines {
            log.removeFirst(log.count - DJIBLE.maxLogLines)
        }
    }

    /// Thread-safe logger for non-main-actor code (datalink, HTTP).
    nonisolated static func logFromAnywhere(_ text: String) {
        Task { @MainActor in
            DJIBLE.shared.appendLog(text)
        }
    }

    func clearLog() {
        log = []
        pushCounts = [:]
        rawLogged = 0
    }

    private func bleLog(_ text: String) {
        appendLog("BLE: \(text)")
    }

    // MARK: Camera selection

    func startScan() {
        Task {
            do {
                try await waitUntilPoweredOn()
                beginScan()
            } catch {
                stage = .failed(CameraError.userMessage(for: error, baseURL: nil))
            }
        }
    }

    func stopScan() {
        central?.stopScan()
        if stage == .scanning { stage = .idle }
    }

    func choose(_ camera: DJIDiscoveredCamera) {
        stopScan()
        if let old = peripheral, old.identifier != camera.id {
            close(reason: "another camera was chosen")
        }
        remember(id: camera.id, name: camera.name)
        bleLog("Selected \(camera.name) (\(camera.id.uuidString))\(camera.modelName.map { ", \($0)" } ?? "")")
    }

    func forget() {
        close(reason: "camera forgotten")
        rememberedID = nil
        rememberedName = nil
        UserDefaults.standard.removeObject(forKey: DJIBLE.rememberedIDKey)
        UserDefaults.standard.removeObject(forKey: DJIBLE.rememberedNameKey)
        DJIIdentityStore.setRemoteKnown(false)
        DJIIdentityStore.setMediaPaired(false)
        stage = .idle
        bleLog("Forgot the camera. On the camera you can also reset its wireless connections (swipe down > Settings > Wireless Connection).")
    }

    // MARK: Link

    var frameMark: Int { frameIndex }

    /// Opens (or reuses) the link for `purpose`. A link open for the other purpose is closed first.
    func open(for newPurpose: Purpose) async throws {
        if let current = purpose, isConnected, peripheral?.state == .connected {
            if current == newPurpose { return }
            bleLog("Closing the \(current.rawValue) link before opening one for \(newPurpose.rawValue) (DJI's two protocols are never mixed on one connection)")
            close(reason: "the link was needed for \(newPurpose.rawValue)")
            try await Task.sleep(nanoseconds: 500_000_000)
        }
        do {
            try await waitUntilPoweredOn()
            let target = try await resolvePeripheral()
            peripheral = target
            stage = .connecting
            bleLog("Connecting to \(target.name ?? rememberedName ?? "camera") (\(target.identifier.uuidString)) for \(newPurpose.rawValue)")
            try await connect(target, timeout: 12)
            stage = .discovering
            try await discover(target)
            try await subscribe(target, purpose: newPurpose)
            purpose = newPurpose
            pushCounts = [:]
            let noRsp = target.maximumWriteValueLength(for: .withoutResponse)
            let rsp = target.maximumWriteValueLength(for: .withResponse)
            bleLog("Ready for \(newPurpose.rawValue). Max write: \(noRsp) bytes without response, \(rsp) with response (iOS picks the MTU; the app cannot set it)")
            stage = .ready(newPurpose.rawValue)
        } catch {
            let message = CameraError.userMessage(for: error, baseURL: nil)
            bleLog("Open failed: \(message)")
            stage = .failed(message)
            if let peripheral, peripheral.state != .disconnected {
                central?.cancelPeripheralConnection(peripheral)
            }
            throw error
        }
    }

    /// Closes the link (best effort).
    func close(reason: String) {
        guard let peripheral else { return }
        if peripheral.state != .disconnected {
            bleLog("Closing the Bluetooth link: \(reason)")
            closingOnPurpose = true
            central?.cancelPeripheralConnection(peripheral)
        }
        linkWentDown(reason: reason)
    }

    /// Writes one frame to FFF5, split into chunks of the maximum write length, paced.
    func send(_ bytes: [UInt8], description: String) async throws {
        guard let peripheral, peripheral.state == .connected, let characteristic = writeCharacteristic else {
            throw DJIBLEError.notConnected
        }
        if let last = lastWriteAt {
            let wait = DJIBLE.writeWait(gap: ProcessInfo.processInfo.systemUptime - last)
            if wait > 0 {
                try await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
            }
        }
        let type: CBCharacteristicWriteType = characteristic.properties.contains(.writeWithoutResponse) ? .withoutResponse : .withResponse
        let maxLength = max(20, peripheral.maximumWriteValueLength(for: type))
        let chunks = (bytes.count + maxLength - 1) / maxLength
        bleLog("TX \(description) [\(bytes.count) B\(chunks > 1 ? " in \(chunks) writes of <= \(maxLength)" : "")] \(DJIBytes.hex(bytes, limit: 80))")
        var offset = 0
        while offset < bytes.count {
            guard peripheral.state == .connected else { throw DJIBLEError.disconnected }
            let end = min(bytes.count, offset + maxLength)
            let chunk = Data(bytes[offset..<end])
            if type == .withoutResponse {
                var waited = 0
                while !peripheral.canSendWriteWithoutResponse && waited < 100 {
                    try await Task.sleep(nanoseconds: 10_000_000)
                    waited += 1
                }
                peripheral.writeValue(chunk, for: characteristic, type: .withoutResponse)
            } else {
                try await writeWithResponse(chunk, to: characteristic, timeout: 5)
            }
            offset = end
        }
        lastWriteAt = ProcessInfo.processInfo.systemUptime
    }

    /// The pause before the next write, `gap` seconds after the last one: never negative, never
    /// longer than the write gap itself.
    static func writeWait(gap: TimeInterval) -> TimeInterval {
        min(max(0, writeGap - gap), writeGap)
    }

    func send(_ frame: DUMLFrame, description: String) async throws {
        try await send(frame.encode(), description: "DUML \(frame.command) seq \(String(format: "%04X", frame.seq)) flags \(String(format: "%02X", frame.flags)) \(description)")
    }

    func send(_ frame: RSDKFrame, description: String) async throws {
        try await send(frame.encode(), description: "R-SDK \(frame.command) seq \(frame.seq) type \(String(format: "%02X", frame.cmdType)) \(description)")
    }

    /// Waits for a frame received after `mark` that matches; nil on timeout or when the link drops.
    func waitForFrame(after mark: Int, timeout: TimeInterval, where match: @escaping (DJIIncomingFrame) -> Bool) async -> DJIIncomingFrame? {
        if let hit = recentFrames.first(where: { $0.index > mark && match($0.frame) }) {
            return hit.frame
        }
        guard isConnected else { return nil }
        let id = UUID()
        // A cancelled caller (Disconnect, a new connection) stops waiting now, not after `timeout`
        // (up to 90 s for the approval on the camera's screen).
        return await withTaskCancellationHandler {
            await withCheckedContinuation { (continuation: CheckedContinuation<DJIIncomingFrame?, Never>) in
                guard !Task.isCancelled else {
                    continuation.resume(returning: nil)
                    return
                }
                frameWaiters[id] = FrameWaiter(after: mark, match: match, continuation: continuation)
                Task { @MainActor [weak self] in
                    try? await Task.sleep(nanoseconds: UInt64(max(0, timeout) * 1_000_000_000))
                    if let waiter = self?.frameWaiters.removeValue(forKey: id) {
                        waiter.continuation.resume(returning: nil)
                    }
                }
            }
        } onCancel: {
            Task { @MainActor [weak self] in
                if let waiter = self?.frameWaiters.removeValue(forKey: id) {
                    waiter.continuation.resume(returning: nil)
                }
            }
        }
    }

    // MARK: Steps

    private func makeToken() -> Int {
        nextToken += 1
        return nextToken
    }

    private func activate() {
        guard central == nil else { return }
        let proxy = DJIBLEDelegateProxy(owner: self)
        self.proxy = proxy
        central = CBCentralManager(delegate: proxy, queue: nil, options: [CBCentralManagerOptionShowPowerAlertKey: true])
    }

    private func waitUntilPoweredOn() async throws {
        activate()
        guard let central else { throw DJIBLEError.unsupported }
        switch central.state {
        case .poweredOn: return
        case .poweredOff: throw DJIBLEError.bluetoothOff
        case .unauthorized: throw DJIBLEError.unauthorized
        case .unsupported: throw DJIBLEError.unsupported
        default: break
        }
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 10_000_000_000)
            guard let self, !self.poweredOnWaiters.isEmpty else { return }
            let waiters = self.poweredOnWaiters
            self.poweredOnWaiters = []
            waiters.forEach { $0.resume(throwing: DJIBLEError.timeout("starting Bluetooth")) }
        }
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            poweredOnWaiters.append(continuation)
        }
    }

    private func remember(id: UUID, name: String) {
        rememberedID = id
        rememberedName = name
        UserDefaults.standard.set(id.uuidString, forKey: DJIBLE.rememberedIDKey)
        UserDefaults.standard.set(name, forKey: DJIBLE.rememberedNameKey)
    }

    private func beginScan() {
        guard let central else { return }
        discovered = []
        stage = .scanning
        central.scanForPeripherals(withServices: nil, options: [CBCentralManagerScanOptionAllowDuplicatesKey: false])
        bleLog("Scanning for DJI cameras (service FFF0, DJI manufacturer data AA 08 .. .. FA, or a name starting with Osmo)")
    }

    private func resolvePeripheral() async throws -> CBPeripheral {
        guard let central else { throw DJIBLEError.unsupported }
        if let id = rememberedID {
            if let known = peripheralsByID[id] { return known }
            if let retrieved = central.retrievePeripherals(withIdentifiers: [id]).first {
                peripheralsByID[id] = retrieved
                return retrieved
            }
            bleLog("Remembered camera not known to iOS any more; scanning")
        }
        if let connected = central.retrieveConnectedPeripherals(withServices: [DJIBLEUUID.service]).first {
            bleLog("Using a DJI camera that is already connected to this \(DeviceWords.word): \(connected.name ?? connected.identifier.uuidString)")
            peripheralsByID[connected.identifier] = connected
            remember(id: connected.identifier, name: connected.name ?? "DJI camera")
            return connected
        }
        if let candidate = discovered.first(where: { $0.isDJI }), let known = peripheralsByID[candidate.id] {
            remember(id: candidate.id, name: candidate.name)
            return known
        }
        beginScan()
        let token = makeToken()
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 15_000_000_000)
            guard let self, let waiter = self.scanWaiter, waiter.token == token else { return }
            self.scanWaiter = nil
            self.stopScan()
            waiter.continuation.resume(throwing: DJIBLEError.noCameraFound)
        }
        let found = try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<CBPeripheral, Error>) in
            RicohWaiterSlot.store((token, continuation), in: &scanWaiter) { $0.continuation.resume(throwing: DJIBLEError.noCameraFound) }
        }
        stopScan()
        remember(id: found.identifier, name: found.name ?? "DJI camera")
        return found
    }

    // A second open while one is under way used to overwrite these single waiter slots: the first
    // caller was never resumed and hung. Each slot now fails the waiter it displaces (RicohWaiterSlot).
    private func connect(_ target: CBPeripheral, timeout: Double) async throws {
        guard let central else { throw DJIBLEError.unsupported }
        target.delegate = proxy
        peripheralsByID[target.identifier] = target
        if target.state == .connected {
            setConnected(true)
            return
        }
        let token = makeToken()
        let targetID = target.identifier
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(timeout * 1_000_000_000))
            guard let self, let waiter = self.connectWaiter, waiter.token == token else { return }
            self.connectWaiter = nil
            if let pending = self.peripheralsByID[targetID] {
                self.central?.cancelPeripheralConnection(pending)
            }
            waiter.continuation.resume(throwing: DJIBLEError.timeout("connecting"))
        }
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            RicohWaiterSlot.store((token, continuation), in: &connectWaiter) { $0.continuation.resume(throwing: DJIBLEError.timeout("connecting")) }
            central.connect(target, options: nil)
        }
    }

    private func discover(_ target: CBPeripheral) async throws {
        writeCharacteristic = nil
        notifyCharacteristic = nil
        let servicesToken = makeToken()
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 10_000_000_000)
            guard let self, let waiter = self.servicesWaiter, waiter.token == servicesToken else { return }
            self.servicesWaiter = nil
            waiter.continuation.resume(throwing: DJIBLEError.timeout("discovering services"))
        }
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            RicohWaiterSlot.store((servicesToken, continuation), in: &servicesWaiter) { $0.continuation.resume(throwing: DJIBLEError.timeout("discovering services")) }
            target.discoverServices(nil)
        }
        let services = target.services ?? []
        guard services.contains(where: { $0.uuid == DJIBLEUUID.service }) else {
            bleLog("Services: \(services.map(\.uuid.uuidString).joined(separator: ", "))")
            throw DJIBLEError.serviceMissing
        }
        let characteristicsToken = makeToken()
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 10_000_000_000)
            guard let self, let waiter = self.characteristicsWaiter, waiter.token == characteristicsToken else { return }
            self.characteristicsWaiter = nil
            waiter.continuation.resume(throwing: DJIBLEError.timeout("discovering characteristics"))
        }
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            RicohWaiterSlot.store((characteristicsToken, continuation), in: &characteristicsWaiter) { $0.continuation.resume(throwing: DJIBLEError.timeout("discovering characteristics")) }
            servicesLeft = services.count
            for service in services {
                target.discoverCharacteristics(nil, for: service)
            }
        }
        for service in services {
            bleLog("Service \(service.uuid.uuidString)")
            for characteristic in service.characteristics ?? [] {
                bleLog("  char \(characteristic.uuid.uuidString): \(RicohBLEDecoding.describe(characteristic.properties))")
                if service.uuid == DJIBLEUUID.service {
                    if characteristic.uuid == DJIBLEUUID.write { writeCharacteristic = characteristic }
                    if characteristic.uuid == DJIBLEUUID.notify { notifyCharacteristic = characteristic }
                }
            }
        }
        guard writeCharacteristic != nil else { throw DJIBLEError.characteristicMissing("FFF5 (write)") }
        guard notifyCharacteristic != nil else { throw DJIBLEError.characteristicMissing("FFF4 (notify)") }
    }

    private func subscribe(_ target: CBPeripheral, purpose: Purpose) async throws {
        guard let notify = notifyCharacteristic, let write = writeCharacteristic else { throw DJIBLEError.notConnected }
        streams = [:]
        try await setNotify(notify, on: target)
        if purpose == .media {
            // The media path also listens on FFF5 and "arms" the link by writing 01 00 to the FFF4
            // value (not its CCCD), then waits ~200 ms (Osmosis; osmo-sync section 2.2).
            if write.properties.contains(.notify) || write.properties.contains(.indicate) {
                do {
                    try await setNotify(write, on: target)
                } catch {
                    bleLog("Subscribing to FFF5 failed (continuing): \(RicohBLEDecoding.errorSummary(error))")
                }
            }
            let arm = Data([0x01, 0x00])
            if notify.properties.contains(.write) {
                bleLog("TX arm: 01 00 to the FFF4 value (with response)")
                do {
                    try await writeWithResponse(arm, to: notify, timeout: 5)
                } catch {
                    bleLog("Arm write failed (continuing): \(RicohBLEDecoding.errorSummary(error))")
                }
            } else if notify.properties.contains(.writeWithoutResponse) {
                bleLog("TX arm: 01 00 to the FFF4 value (without response; FFF4 has no write-with-response)")
                target.writeValue(arm, for: notify, type: .withoutResponse)
            } else {
                bleLog("FFF4 is not writable; the arm write is skipped")
            }
            try await Task.sleep(nanoseconds: 250_000_000)
        }
    }

    private func setNotify(_ characteristic: CBCharacteristic, on target: CBPeripheral) async throws {
        let token = makeToken()
        let uuid = characteristic.uuid
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 5_000_000_000)
            guard let self, let waiter = self.notifyStateWaiters[uuid], waiter.token == token else { return }
            self.notifyStateWaiters[uuid] = nil
            waiter.continuation.resume(throwing: DJIBLEError.timeout("subscribing to \(uuid.uuidString)"))
        }
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            DJIWaiterSlot.store((token, continuation), for: uuid, in: &notifyStateWaiters) {
                $0.continuation.resume(throwing: DJIBLEError.timeout("subscribing to \(uuid.uuidString)"))
            }
            target.setNotifyValue(true, for: characteristic)
        }
    }

    private func writeWithResponse(_ data: Data, to characteristic: CBCharacteristic, timeout: Double) async throws {
        guard let peripheral, peripheral.state == .connected else { throw DJIBLEError.disconnected }
        let token = makeToken()
        let uuid = characteristic.uuid
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(timeout * 1_000_000_000))
            guard let self, let waiter = self.writeWaiters[uuid], waiter.token == token else { return }
            self.writeWaiters[uuid] = nil
            waiter.continuation.resume(throwing: DJIBLEError.timeout("writing \(uuid.uuidString)"))
        }
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            DJIWaiterSlot.store((token, continuation), for: uuid, in: &writeWaiters) {
                $0.continuation.resume(throwing: DJIBLEError.timeout("writing \(uuid.uuidString)"))
            }
            peripheral.writeValue(data, for: characteristic, type: .withResponse)
        }
    }

    private func failPending(_ error: Error) {
        if let waiter = connectWaiter { connectWaiter = nil; waiter.continuation.resume(throwing: error) }
        if let waiter = servicesWaiter { servicesWaiter = nil; waiter.continuation.resume(throwing: error) }
        if let waiter = characteristicsWaiter { characteristicsWaiter = nil; waiter.continuation.resume(throwing: error) }
        let notifyWaiters = notifyStateWaiters
        notifyStateWaiters = [:]
        notifyWaiters.values.forEach { $0.continuation.resume(throwing: error) }
        let writes = writeWaiters
        writeWaiters = [:]
        writes.values.forEach { $0.continuation.resume(throwing: error) }
        let frames = frameWaiters
        frameWaiters = [:]
        frames.values.forEach { $0.continuation.resume(returning: nil) }
    }

    private func linkWentDown(reason: String) {
        setConnected(false)
        let hadPurpose = purpose != nil
        purpose = nil
        writeCharacteristic = nil
        notifyCharacteristic = nil
        streams = [:]
        recentFrames = []
        failPending(DJIBLEError.disconnected)
        if case .ready = stage { stage = .idle }
        let callback = onLinkClosed
        onLinkClosed = nil
        onFrame = nil
        if hadPurpose { callback?(reason) }
    }

    // MARK: Frame logging

    private func describe(_ frame: DJIIncomingFrame) -> (text: String, isPush: Bool, key: String) {
        switch frame {
        case .rsdk(let f):
            let isPush = !f.isResponse && f.cmdSet == RSDK.setCamera && (f.cmdID == RSDK.idStatusPush || f.cmdID == RSDK.idStatusText)
            return ("R-SDK \(f.command) seq \(f.seq) type \(String(format: "%02X", f.cmdType)) [\(f.payload.count) B] \(DJIBytes.hex(f.encode(), limit: 80))",
                    isPush, "rsdk \(f.command)")
        case .duml(let f):
            let header = "DUML \(f.command) \(String(format: "%02X->%02X", f.sender, f.receiver)) seq \(String(format: "%04X", f.seq)) flags \(String(format: "%02X", f.flags))"
            if f.cmdSet == 0x07 && f.cmdID == 0x0E && f.isReply {
                let masked = DJIMediaBLE.parseStatusString(f.payload).map(DJIBytes.mask) ?? "(none)"
                return ("\(header) [\(f.payload.count) B] payload hidden (Wi-Fi password, masked: \(masked))", false, "")
            }
            return ("\(header) [\(f.payload.count) B] \(DJIBytes.hex(f.encode(), limit: 80))", f.flags == DUMLFrame.flagPush, "duml \(f.command)")
        }
    }

    private func logIncoming(_ frame: DJIIncomingFrame, from characteristic: CBUUID) {
        let (text, isPush, key) = describe(frame)
        if isPush {
            let count = (pushCounts[key] ?? 0) + 1
            pushCounts[key] = count
            // Status pushes repeat several times a second: log the first three, then every 25th.
            guard count <= 3 || count % 25 == 0 else { return }
            bleLog("RX[\(characteristic.uuidString)] \(text)\(count > 3 ? " (push #\(count), sampled)" : "")")
        } else {
            bleLog("RX[\(characteristic.uuidString)] \(text)")
        }
    }

    // MARK: Delegate events (main queue)

    fileprivate func handleStateUpdate(_ state: CBManagerState) {
        switch state {
        case .poweredOn:
            bleLog("Bluetooth on")
            let waiters = poweredOnWaiters
            poweredOnWaiters = []
            waiters.forEach { $0.resume() }
        case .poweredOff, .unauthorized, .unsupported:
            let error: DJIBLEError = state == .poweredOff ? .bluetoothOff : (state == .unauthorized ? .unauthorized : .unsupported)
            bleLog("Bluetooth unavailable: \(error.errorDescription ?? "")")
            let waiters = poweredOnWaiters
            poweredOnWaiters = []
            waiters.forEach { $0.resume(throwing: error) }
            linkWentDown(reason: error.errorDescription ?? "Bluetooth unavailable")
            stage = .failed(error.errorDescription ?? "Bluetooth unavailable")
        default:
            break
        }
    }

    fileprivate func handleDiscover(_ found: CBPeripheral, advertisedName: String?, rssi: Int,
                                    manufacturerData: [UInt8]?, services: [CBUUID], advertisement: String) {
        let name = found.name ?? advertisedName
        let isDJI = DJIBLEDecoding.looksLikeCamera(name: name, manufacturerData: manufacturerData, services: services)
        guard isDJI else { return }   // other devices' names are never logged or listed
        if !loggedAdvertisements.contains(found.identifier) {
            loggedAdvertisements.insert(found.identifier)
            bleLog("Advertisement from \(found.identifier.uuidString): \(advertisement)")
        }
        peripheralsByID[found.identifier] = found
        let modelID = manufacturerData.flatMap(DJIBLEDecoding.modelID)
        let entry = DJIDiscoveredCamera(id: found.identifier, name: name ?? "DJI camera", rssi: rssi, modelID: modelID, isDJI: true)
        if let index = discovered.firstIndex(where: { $0.id == entry.id }) {
            discovered[index] = entry
        } else {
            discovered.append(entry)
            bleLog("Found \(entry.name)\(entry.modelName.map { " (\($0))" } ?? "") RSSI \(rssi)")
        }
        discovered.sort { $0.rssi > $1.rssi }
        if let waiter = scanWaiter {
            scanWaiter = nil
            waiter.continuation.resume(returning: found)
        }
    }

    fileprivate func handleConnect(_ connected: CBPeripheral) {
        setConnected(true)
        closingOnPurpose = false
        bleLog("Link up with \(connected.name ?? connected.identifier.uuidString)")
        if let waiter = connectWaiter {
            connectWaiter = nil
            waiter.continuation.resume()
        }
    }

    fileprivate func handleFailToConnect(_ failed: CBPeripheral, error: Error?) {
        bleLog("Failed to connect: \(error.map(RicohBLEDecoding.errorSummary) ?? "no error")")
        if let waiter = connectWaiter {
            connectWaiter = nil
            waiter.continuation.resume(throwing: error ?? DJIBLEError.disconnected)
        }
    }

    fileprivate func handleDisconnect(_ lost: CBPeripheral, error: Error?) {
        let expected = closingOnPurpose
        closingOnPurpose = false
        bleLog("Disconnected\(error.map { ": \(RicohBLEDecoding.errorSummary($0))" } ?? "")\(expected ? " (as requested)" : "")")
        guard lost.identifier == peripheral?.identifier else { return }
        let reason = error.map { CameraError.userMessage(for: $0, baseURL: nil) } ?? "The camera ended the Bluetooth connection."
        linkWentDown(reason: expected ? "closed" : reason)
    }

    fileprivate func handleServicesDiscovered(error: Error?) {
        guard let waiter = servicesWaiter else { return }
        servicesWaiter = nil
        if let error {
            waiter.continuation.resume(throwing: error)
        } else {
            waiter.continuation.resume()
        }
    }

    fileprivate func handleCharacteristicsDiscovered(for service: CBService, error: Error?) {
        if let error {
            bleLog("Characteristics of \(service.uuid.uuidString) failed: \(RicohBLEDecoding.errorSummary(error))")
        }
        servicesLeft -= 1
        if servicesLeft <= 0, let waiter = characteristicsWaiter {
            characteristicsWaiter = nil
            waiter.continuation.resume()
        }
    }

    fileprivate func handleValueUpdate(_ characteristic: CBCharacteristic, error: Error?) {
        if let error {
            bleLog("Notification error on \(characteristic.uuid.uuidString): \(RicohBLEDecoding.errorSummary(error))")
            return
        }
        let bytes = [UInt8](characteristic.value ?? Data())
        guard !bytes.isEmpty else { return }
        var stream = streams[characteristic.uuid] ?? DJIFrameStream()
        let skippedBefore = stream.skippedBytes
        let frames = stream.append(bytes)
        if frames.isEmpty && stream.skippedBytes > skippedBefore && rawLogged < 40 {
            rawLogged += 1
            bleLog("RX[\(characteristic.uuid.uuidString)] bytes that are not a frame start: \(DJIBytes.hex(bytes, limit: 48))")
        }
        streams[characteristic.uuid] = stream
        for frame in frames {
            frameIndex += 1
            recentFrames.append((frameIndex, frame))
            if recentFrames.count > 200 { recentFrames.removeFirst(recentFrames.count - 200) }
            logIncoming(frame, from: characteristic.uuid)
            let index = frameIndex
            for (id, waiter) in frameWaiters where index > waiter.after && waiter.match(frame) {
                frameWaiters[id] = nil
                waiter.continuation.resume(returning: frame)
            }
            onFrame?(frame)
        }
    }

    fileprivate func handleWrite(_ characteristic: CBCharacteristic, error: Error?) {
        if let error {
            bleLog("Write to \(characteristic.uuid.uuidString) failed: \(RicohBLEDecoding.errorSummary(error))")
        }
        guard let waiter = writeWaiters.removeValue(forKey: characteristic.uuid) else { return }
        if let error {
            waiter.continuation.resume(throwing: error)
        } else {
            waiter.continuation.resume()
        }
    }

    fileprivate func handleNotificationState(_ characteristic: CBCharacteristic, error: Error?) {
        if let error {
            bleLog("Subscribe to \(characteristic.uuid.uuidString) failed: \(RicohBLEDecoding.errorSummary(error))")
        } else {
            bleLog("Subscribed to \(characteristic.uuid.uuidString)")
        }
        guard let waiter = notifyStateWaiters.removeValue(forKey: characteristic.uuid) else { return }
        if let error {
            waiter.continuation.resume(throwing: error)
        } else {
            waiter.continuation.resume()
        }
    }
}

/// Receives CoreBluetooth callbacks (main queue) and forwards them to the main-actor `DJIBLE`.
final class DJIBLEDelegateProxy: NSObject, CBCentralManagerDelegate, CBPeripheralDelegate {
    weak var owner: DJIBLE?

    init(owner: DJIBLE) {
        self.owner = owner
        super.init()
    }

    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        guard let owner else { return }
        let state = central.state
        MainActor.assumeIsolated { owner.handleStateUpdate(state) }
    }

    func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
                        advertisementData: [String: Any], rssi RSSI: NSNumber) {
        guard let owner else { return }
        let name = advertisementData[CBAdvertisementDataLocalNameKey] as? String
        let manufacturer = (advertisementData[CBAdvertisementDataManufacturerDataKey] as? Data).map { [UInt8]($0) }
        let services = advertisementData[CBAdvertisementDataServiceUUIDsKey] as? [CBUUID] ?? []
        let rssi = RSSI.intValue
        let description = RicohBLEDecoding.describeAdvertisement(advertisementData)
        MainActor.assumeIsolated {
            owner.handleDiscover(peripheral, advertisedName: name, rssi: rssi, manufacturerData: manufacturer,
                                 services: services, advertisement: description)
        }
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        guard let owner else { return }
        MainActor.assumeIsolated { owner.handleConnect(peripheral) }
    }

    func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        guard let owner else { return }
        MainActor.assumeIsolated { owner.handleFailToConnect(peripheral, error: error) }
    }

    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        guard let owner else { return }
        MainActor.assumeIsolated { owner.handleDisconnect(peripheral, error: error) }
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        guard let owner else { return }
        MainActor.assumeIsolated { owner.handleServicesDiscovered(error: error) }
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        guard let owner else { return }
        MainActor.assumeIsolated { owner.handleCharacteristicsDiscovered(for: service, error: error) }
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        guard let owner else { return }
        MainActor.assumeIsolated { owner.handleValueUpdate(characteristic, error: error) }
    }

    func peripheral(_ peripheral: CBPeripheral, didWriteValueFor characteristic: CBCharacteristic, error: Error?) {
        guard let owner else { return }
        MainActor.assumeIsolated { owner.handleWrite(characteristic, error: error) }
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic, error: Error?) {
        guard let owner else { return }
        MainActor.assumeIsolated { owner.handleNotificationState(characteristic, error: error) }
    }
}
