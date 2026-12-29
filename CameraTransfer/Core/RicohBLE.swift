import Foundation
import CoreBluetooth
import UIKit

/// GATT identifiers for the Ricoh GR IV, from public reverse engineering. Everything is discovered by
/// UUID, never by handle. Only Device Information (180A) is readable without an authenticated,
/// encrypted (paired) link; every custom characteristic needs pairing.
enum RicohBLEUUID {
    /// Wireless LAN control service.
    static let wlanService = CBUUID(string: "F37F568F-9071-445D-A938-5441F2E82399")
    /// Network type: write 0x01 (with response) = start the camera's access point, 0x00 = stop.
    static let networkType = CBUUID(string: "9111CDD0-9F01-45C4-A2D4-E09E8FB0424D")
    static let ssid = CBUUID(string: "90638E5A-E77D-409D-B550-78F7E1CA5AB4")
    static let passphrase = CBUUID(string: "0F38279C-FE9E-461B-8596-81287E8C9A81")
    /// Camera Information service (model, serial number, Bluetooth MAC).
    static let cameraInfoService = CBUUID(string: "9A5ED1C5-74CC-4C50-B5B6-66A48E7CCFF1")
    /// Serial number: the one protected read used to trigger pairing.
    static let serialNumber = CBUUID(string: "0D2FC4D5-5CB3-4CDE-B519-445E599957D8")
    /// Bluetooth control / client registration service.
    static let bluetoothControlService = CBUUID(string: "0F291746-0C80-4726-87A7-3C501FD3B4B6")
    /// The phone's display name, written once after pairing.
    static let clientName = CBUUID(string: "FE3A32F8-A189-42DE-A391-BC81AE4DAA76")
    /// Camera service (power, operation mode, battery).
    static let cameraService = CBUUID(string: "4B445988-CAA0-4DD3-941D-37B4F52ACA86")
    static let shootingService = CBUUID(string: "9F00F387-8345-4BBC-8B92-B87B52E3091A")
    static let gpsService = CBUUID(string: "84A0DD62-E8AA-4D0F-91DB-819B6724C69E")
    /// Operation Mode: only the first 8 hex digits are known; used only if a discovered
    /// characteristic starts with them.
    static let operationModePrefix = "1452335A"
    /// Camera power state (0x01 = on); needs pairing.
    static let powerState = CBUUID(string: "B58CE84C-0666-4DE9-BEC8-2D27B27B3211")
    /// Battery Level in the Camera service (read + notify; needs pairing). Byte 0 = level (sint8),
    /// byte 1 = power source in the 2-byte form. See CameraBatteryDecoding.ricohBatteryLevel.
    static let ricohBatteryLevel = CBUUID(string: "875FC41D-4980-434C-A653-FD4A4D4410C4")
    static let deviceInformationService = CBUUID(string: "180A")
    /// Standard Battery service. The GR IV (firmware 1.11) does not offer it; used only if present.
    static let batteryService = CBUUID(string: "180F")
    static let batteryLevel = CBUUID(string: "2A19")
}

/// Pure helpers (unit tested).
enum RicohBLEDecoding {
    /// Decodes a characteristic value as text. Returns nil for empty or non-printable data
    /// (for example when the camera returns the passphrase encrypted).
    static func text(from data: Data) -> String? {
        var bytes = [UInt8](data)
        while let last = bytes.last, last == 0 {
            bytes.removeLast()
        }
        guard !bytes.isEmpty, let string = String(bytes: bytes, encoding: .utf8) else { return nil }
        let printable = string.unicodeScalars.allSatisfy { scalar in
            scalar.value >= 0x20 && scalar.value != 0x7F && !(0x80...0x9F).contains(scalar.value)
        }
        return printable ? string : nil
    }

    static func hex(_ data: Data, limit: Int = 32) -> String {
        let shown = data.prefix(limit).map { String(format: "%02X", $0) }.joined(separator: " ")
        return data.count > limit ? shown + " ... (\(data.count) bytes)" : shown
    }

    /// True for advertised names that look like a Ricoh GR camera.
    static func looksLikeCamera(name: String?) -> Bool {
        guard let name, !name.isEmpty else { return false }
        let upper = name.uppercased()
        return upper.contains("RICOH") || name.contains("GR")
    }

    /// What the Network Type value says about the camera's access point: true = on (0x01, "AP mode"),
    /// false = off (0x00), nil = empty or a value this app does not know.
    static func accessPointIsOn(_ data: Data) -> Bool? {
        switch data.first {
        case 0x01?: return true
        case 0x00?: return false
        default: return nil
        }
    }

    /// Power state value: first byte 0x01 = on.
    static func powerIsOn(_ data: Data) -> Bool? {
        guard let first = data.first else { return nil }
        return first == 0x01
    }

    /// What a GR IV service is for (log labels).
    static func serviceRole(_ uuidString: String) -> String? {
        switch uuidString.uppercased() {
        case "180A": return "Device Information"
        case "180F": return "Battery"
        case "9A5ED1C5-74CC-4C50-B5B6-66A48E7CCFF1": return "Camera Information"
        case "4B445988-CAA0-4DD3-941D-37B4F52ACA86": return "Camera"
        case "9F00F387-8345-4BBC-8B92-B87B52E3091A": return "Shooting"
        case "84A0DD62-E8AA-4D0F-91DB-819B6724C69E": return "GPS"
        case "0F291746-0C80-4726-87A7-3C501FD3B4B6": return "Bluetooth control"
        case "F37F568F-9071-445D-A938-5441F2E82399": return "WLAN control"
        default: return nil
        }
    }

    static func describe(_ properties: CBCharacteristicProperties) -> String {
        var names: [String] = []
        if properties.contains(.read) { names.append("read") }
        if properties.contains(.write) { names.append("write") }
        if properties.contains(.writeWithoutResponse) { names.append("writeWithoutResponse") }
        if properties.contains(.notify) { names.append("notify") }
        if properties.contains(.indicate) { names.append("indicate") }
        if properties.contains(.authenticatedSignedWrites) { names.append("signedWrite") }
        return names.isEmpty ? "none" : names.joined(separator: ",")
    }

    /// The phone name written to the camera: printable, at most 32 bytes of UTF-8 (never cut inside a
    /// character).
    static func clientName(from deviceName: String, maxBytes: Int = 32) -> Data {
        var result = ""
        for character in deviceName {
            let printable = character.unicodeScalars.allSatisfy { $0.value >= 0x20 && $0.value != 0x7F && !(0x80...0x9F).contains($0.value) }
            guard printable else { continue }
            if (result + String(character)).utf8.count > maxBytes { break }
            result.append(character)
        }
        let trimmed = result.trimmingCharacters(in: .whitespaces)
        return Data((trimmed.isEmpty ? "iPhone" : trimmed).utf8)
    }

    /// Text plus the exact error domain and code ("... [CBATTErrorDomain 15]").
    static func errorSummary(_ error: Error) -> String {
        let ns = error as NSError
        return "\(ns.localizedDescription) [\(ns.domain) \(ns.code)]"
    }

    /// A characteristic whose UUID starts with `prefix` (8 hex digits), if one was discovered.
    static func uuid(withPrefix prefix: String, in uuids: [String]) -> String? {
        uuids.first { $0.uppercased().hasPrefix(prefix.uppercased()) }
    }

    /// Advertisement summary for the log.
    static func describeAdvertisement(_ data: [String: Any]) -> String {
        var parts: [String] = []
        if let name = data[CBAdvertisementDataLocalNameKey] as? String { parts.append("name \"\(name)\"") }
        if let services = data[CBAdvertisementDataServiceUUIDsKey] as? [CBUUID], !services.isEmpty {
            parts.append("services " + services.map(\.uuidString).joined(separator: ","))
        }
        if let manufacturer = data[CBAdvertisementDataManufacturerDataKey] as? Data {
            parts.append("manufacturer " + hex(manufacturer, limit: 64))
        }
        if let serviceData = data[CBAdvertisementDataServiceDataKey] as? [CBUUID: Data], !serviceData.isEmpty {
            parts.append("serviceData " + serviceData.map { "\($0.key.uuidString)=\(hex($0.value, limit: 64))" }.sorted().joined(separator: ";"))
        }
        if let connectable = data[CBAdvertisementDataIsConnectable] as? NSNumber {
            parts.append("connectable \(connectable.boolValue)")
        }
        if let power = data[CBAdvertisementDataTxPowerLevelKey] as? NSNumber {
            parts.append("txPower \(power.intValue)")
        }
        return parts.isEmpty ? "(no advertisement data)" : parts.joined(separator: ", ")
    }
}

/// Timing rules for pairing and reconnecting (pure, unit tested).
enum RicohBLETiming {
    /// Network Type read-backs after the Wi-Fi-on request, and the time between them.
    static let accessPointChecks = 10
    static let accessPointCheckInterval: TimeInterval = 1
    /// Minimum time between two pairing attempts (the camera locks out rapid repeats).
    static let pairCooldown: TimeInterval = 15
    /// How long to wait for the user to confirm pairing.
    static let pairingWait: TimeInterval = 90
    /// Reconnect delays: start ~3 s, grow to ~15 s, stop after ~2 minutes in total.
    static func reconnectDelays(first: TimeInterval = 3, maximum: TimeInterval = 15, total: TimeInterval = 120) -> [TimeInterval] {
        var delays: [TimeInterval] = []
        var delay = first
        var sum: TimeInterval = 0
        while sum + delay <= total {
            delays.append(delay)
            sum += delay
            delay = min(maximum, delay * 1.6)
        }
        return delays
    }

    static func cooldownRemaining(lastAttempt: Date?, now: Date = Date()) -> TimeInterval {
        guard let lastAttempt else { return 0 }
        return max(0, pairCooldown - now.timeIntervalSince(lastAttempt))
    }
}

enum RicohBLEError: LocalizedError {
    case bluetoothOff
    case unauthorized
    case unsupported
    case noCameraFound
    case disconnected
    case serviceNotFound
    case characteristicMissing(String)
    case ssidUnreadable(String)
    case timeout(String)
    case notPaired
    case pairingRefused
    case pairingTimedOut
    case pairingRemoved
    case cooldown(Int)
    case gaveUpReconnecting
    /// The camera accepted the Wi-Fi-on request but still reports its Wi-Fi as off.
    case wifiNotStarted

    var errorDescription: String? {
        switch self {
        case .bluetoothOff:
            return "Bluetooth is off. Turn it on in Control Center or Settings."
        case .unauthorized:
            return "Bluetooth is off for \(AppIdentity.displayName). Turn it on in \(AppIdentity.settingsPath("Bluetooth"))."
        case .unsupported:
            return "This device does not support Bluetooth LE."
        case .noCameraFound:
            return "No Ricoh camera was found nearby. Make sure the camera is on with Action Mode on, then try again."
        case .disconnected:
            return "The camera's Bluetooth connection dropped."
        case .serviceNotFound:
            return "The camera does not offer the expected Wi-Fi control service over Bluetooth (firmware may differ)."
        case .characteristicMissing(let name):
            return "The camera's Bluetooth service is missing the \(name) value."
        case .ssidUnreadable(let detail):
            return "The camera's Wi-Fi name came back in an unreadable (probably encrypted) form: \(detail)"
        case .timeout(let step):
            return "Timed out while \(step) over Bluetooth."
        case .notPaired:
            return "Pair camera first: open Bluetooth pairing above and follow the steps."
        case .pairingRefused:
            return "The camera ended the connection without pairing. The GR IV accepts pairing only while its screen shows \"Start pairing. Connect to the camera from GR WORLD.\" (Wireless Communication > Pairing > Execute Pairing, then OK past the GR WORLD download screens). Open that screen, wait for the countdown, then tap Pair again. If it keeps failing, share the debug log."
        case .pairingTimedOut:
            return "Pairing was not confirmed in time. Tap Pair again while the camera shows \"Start pairing…\", then accept the iOS Bluetooth Pairing Request whose 6-digit code matches the camera and press OK on the camera."
        case .pairingRemoved:
            return "The pairing was removed (on the camera or in iOS). In iOS Settings › Bluetooth, forget the GR_xxxxxx device, tap \"Clear pairing\" here, then pair again."
        case .cooldown(let seconds):
            return "Wait \(seconds) s before trying to pair again (the camera locks out rapid repeated attempts)."
        case .gaveUpReconnecting:
            return "Could not reach the camera over Bluetooth for 2 minutes. Check that it is on with Action Mode on, then tap Connect again."
        case .wifiNotStarted:
            return "The camera did not turn on its Wi-Fi. Wake the camera, check that Action Mode is on (setup menu › Wireless Communication), then try again."
        }
    }

    /// Errors that mean "this needs (or lost) pairing".
    static func isPairingError(_ error: Error) -> Bool {
        let ns = error as NSError
        if ns.domain == CBATTErrorDomain {
            return ns.code == CBATTError.Code.insufficientAuthentication.rawValue
                || ns.code == CBATTError.Code.insufficientEncryption.rawValue
                || ns.code == CBATTError.Code.insufficientAuthorization.rawValue
        }
        if ns.domain == CBErrorDomain {
            return ns.code == CBError.Code.peerRemovedPairingInformation.rawValue
                || ns.code == CBError.Code.encryptionTimedOut.rawValue
        }
        return false
    }
}

struct DiscoveredCamera: Identifiable, Equatable {
    let id: UUID
    let name: String
    let rssi: Int
    let looksLikeCamera: Bool
}

private struct Pending<T> {
    let token: Int
    let continuation: CheckedContinuation<T, Error>
}

/// A new waiter never silently replaces one still waiting (the automatic re-discovery after a connect can
/// overlap an explicit one, two reads of one characteristic can overlap): the displaced waiter is failed, so its
/// task ends instead of hanging forever. The same rule as `DJIWaiterSlot`.
enum RicohWaiterSlot {
    static func store<Waiter>(_ waiter: Waiter, in slot: inout Waiter?, failDisplaced: (Waiter) -> Void) {
        let displaced = slot
        slot = waiter
        if let displaced { failDisplaced(displaced) }
    }

    static func store<Key: Hashable, Waiter>(_ waiter: Waiter, for key: Key, in waiters: inout [Key: Waiter],
                                             failDisplaced: (Waiter) -> Void) {
        DJIWaiterSlot.store(waiter, for: key, in: &waiters, failDisplaced: failDisplaced)
    }

    /// Removes the waiter for `key` only if it is the one `matches` names (by token): a late cancel of an old
    /// read never takes a newer read of the same characteristic.
    static func take<Key: Hashable, Waiter>(_ key: Key, from waiters: inout [Key: Waiter],
                                            if matches: (Waiter) -> Bool) -> Waiter? {
        guard let waiter = waiters[key], matches(waiter) else { return nil }
        waiters[key] = nil
        return waiter
    }
}

/// One run at a time: a caller that comes while one runs waits for that run and gets its result
/// (the automatic re-discovery after a reconnect and a wake's own discovery share one counter of
/// services, so they must never overlap).
@MainActor
final class RicohSingleFlight {
    private var running: Task<Void, Error>?

    /// A joined run that failed belonged to its own attempt (another link, maybe dropped since): its error is not
    /// this caller's, so this caller then runs its own body once (still never overlapping another run).
    func run(_ body: @escaping @MainActor () async throws -> Void) async throws {
        if let joined = running {
            do { return try await joined.value } catch {}
            // Another caller may have started its own run meanwhile: wait for it (a success serves this one too).
            // Each run is waited for once (a finished one not yet cleared is never waited for again).
            var seen = [joined]
            while let other = running, !seen.contains(other) {
                seen.append(other)
                if (try? await other.value) != nil { return }
            }
        }
        let task = Task { try await body() }
        running = task
        defer { if running == task { running = nil } }
        try await task.value
    }
}

/// Pairs with the Ricoh GR IV and wakes its Wi-Fi over Bluetooth LE. All state lives on the main actor;
/// CoreBluetooth calls back on the main queue through `RicohBLEDelegateProxy`.
///
/// Pairing (from public reverse engineering): LE Secure Connections with Numeric Comparison. The camera
/// accepts a pairing request only while its screen shows "Start pairing. Connect to the camera from GR
/// WORLD."; at any other time it refuses, disconnects, and repeated attempts lock it out. So pairing is
/// an explicit user action that makes exactly one protected read, with no automatic retries.
@MainActor
@Observable
final class RicohBLE {
    static let shared = RicohBLE()
    static let restoreIdentifier = "CameraTransfer.RicohBLE"
    private static let rememberedIDKey = "ricohBLEPeripheralID"
    private static let rememberedNameKey = "ricohBLEPeripheralName"
    private static let pairedIDsKey = "ricohBLEPairedPeripheralIDs"
    private static let maxLogLines = 3000

    enum Stage: Equatable {
        case idle
        case scanning
        case connecting
        case discovering
        case waitingForPairing
        case paired
        case wakingWiFi
        case reconnecting(Int)
        case ready
        case failed(String)

        var label: String {
            switch self {
            case .idle: return "Idle"
            case .scanning: return "Looking for cameras…"
            case .connecting: return "Connecting over Bluetooth…"
            case .discovering: return "Reading the camera's Bluetooth services…"
            case .waitingForPairing: return "Waiting for pairing: accept the iOS Bluetooth Pairing Request if its 6-digit code matches the camera, then press OK on the camera"
            case .paired: return "Paired"
            case .wakingWiFi: return "Asking the camera to start Wi-Fi…"
            case .reconnecting(let seconds): return "Camera not reachable over Bluetooth; retrying in \(seconds) s…"
            case .ready: return "Camera asked to start its Wi-Fi"
            case .failed(let message): return message
            }
        }
    }

    private(set) var stage: Stage = .idle
    private(set) var discovered: [DiscoveredCamera] = []
    private(set) var rememberedID: UUID?
    private(set) var rememberedName: String?
    private(set) var pairedIDs: Set<UUID> = []
    private(set) var cameraPoweredOn: Bool?
    private(set) var isConnected = false
    private(set) var isPairing = false
    /// Earliest time the next pairing attempt is allowed.
    private(set) var nextPairAllowedAt: Date?
    /// The camera or iOS removed the pairing (shown with a "Clear pairing" button).
    private(set) var pairingRemoved = false
    private(set) var log: [String] = []

    @ObservationIgnored private var central: CBCentralManager?
    @ObservationIgnored private var proxy: RicohBLEDelegateProxy?
    @ObservationIgnored private var peripheral: CBPeripheral?
    @ObservationIgnored private var peripheralsByID: [UUID: CBPeripheral] = [:]
    @ObservationIgnored private var characteristics: [CBUUID: CBCharacteristic] = [:]
    @ObservationIgnored private var servicesByCharacteristic: [CBUUID: CBUUID] = [:]
    @ObservationIgnored private var poweredOnWaiters = BLEPoweredOnWaiters()
    @ObservationIgnored private var scanWaiter: Pending<CBPeripheral>?
    @ObservationIgnored private var connectWaiter: Pending<Void>?
    @ObservationIgnored private var servicesWaiter: Pending<Void>?
    @ObservationIgnored private var characteristicsWaiter: Pending<Void>?
    @ObservationIgnored private var servicesLeft = 0
    @ObservationIgnored private let discovery = RicohSingleFlight()
    @ObservationIgnored private var readWaiters: [CBUUID: Pending<Data>] = [:]
    @ObservationIgnored private var writeWaiters: [CBUUID: Pending<Void>] = [:]
    @ObservationIgnored private var powerContinuations: [UUID: AsyncStream<Bool>.Continuation] = [:]
    @ObservationIgnored private var loggedAdvertisements: Set<UUID> = []
    @ObservationIgnored private var nextToken = 0
    @ObservationIgnored private var pairTask: Task<Void, Never>?
    /// After a successful wake we stay connected (iOS reconnects) to receive power-on notifications.
    @ObservationIgnored private var keepConnected = false

    init() {
        let defaults = UserDefaults.standard
        if let text = defaults.string(forKey: RicohBLE.rememberedIDKey) {
            rememberedID = UUID(uuidString: text)
        }
        rememberedName = defaults.string(forKey: RicohBLE.rememberedNameKey)
        pairedIDs = Set((defaults.stringArray(forKey: RicohBLE.pairedIDsKey) ?? []).compactMap(UUID.init(uuidString:)))
    }

    /// The selected camera has been paired by this app.
    var isPaired: Bool {
        guard let rememberedID else { return false }
        return pairedIDs.contains(rememberedID)
    }

    // MARK: Public API

    /// Creates the central manager (this is what triggers the Bluetooth permission prompt).
    func activate() {
        guard central == nil else { return }
        let proxy = RicohBLEDelegateProxy(owner: self)
        self.proxy = proxy
        central = CBCentralManager(delegate: proxy, queue: nil, options: [
            CBCentralManagerOptionRestoreIdentifierKey: RicohBLE.restoreIdentifier,
            CBCentralManagerOptionShowPowerAlertKey: true
        ])
    }

    /// New stream of power-state changes (true = camera switched on).
    var powerStateStream: AsyncStream<Bool> {
        let (stream, continuation) = AsyncStream<Bool>.makeStream(bufferingPolicy: .bufferingNewest(4))
        let id = UUID()
        powerContinuations[id] = continuation
        continuation.onTermination = { [weak self] _ in
            Task { @MainActor in
                self?.powerContinuations.removeValue(forKey: id)
            }
        }
        return stream
    }

    func startScan() {
        Task {
            do {
                try await self.waitUntilPoweredOn()
                self.beginScan()
            } catch {
                self.stage = .failed(CameraError.userMessage(for: error, baseURL: nil))
            }
        }
    }

    func stopScan() {
        central?.stopScan()
        if stage == .scanning { stage = .idle }
    }

    func choose(_ camera: DiscoveredCamera) {
        stopScan()
        if let old = peripheral, old.identifier != camera.id {
            central?.cancelPeripheralConnection(old)
            peripheral = nil
        }
        remember(id: camera.id, name: camera.name)
        appendLog("Selected \(camera.name) (\(camera.id.uuidString))\(pairedIDs.contains(camera.id) ? ", paired" : ", not paired yet")")
    }

    func forget() {
        keepConnected = false
        if let peripheral {
            central?.cancelPeripheralConnection(peripheral)
        }
        if let rememberedID { setPaired(rememberedID, false) }
        peripheral = nil
        rememberedID = nil
        rememberedName = nil
        cameraPoweredOn = nil
        CameraBatteryStore.shared.setLink(.bluetooth, connected: false, camera: .ricoh)
        pairingRemoved = false
        UserDefaults.standard.removeObject(forKey: RicohBLE.rememberedIDKey)
        UserDefaults.standard.removeObject(forKey: RicohBLE.rememberedNameKey)
        stage = .idle
        appendLog("Forgot the camera. Also forget GR_xxxxxx in iOS Settings > Bluetooth and delete this phone under the camera's Paired Devices before pairing again.")
    }

    /// Clears the app's paired state for the selected camera (after the pairing was removed).
    func clearPairing() {
        keepConnected = false
        if let peripheral { central?.cancelPeripheralConnection(peripheral) }
        if let rememberedID { setPaired(rememberedID, false) }
        pairingRemoved = false
        stage = .idle
        appendLog("Cleared this app's pairing record. Forget GR_xxxxxx in iOS Settings > Bluetooth, then pair again.")
    }

    // MARK: Pairing (explicit user action)

    /// Starts pairing (no-op while one is running or during the cooldown).
    func pair() {
        guard pairTask == nil else { return }
        // Pairing again is the person asking: an earlier failed join no longer holds Auto-Transfer back.
        CameraWiFiJoinFailures.set(.ricoh, failed: false)
        pairTask = Task {
            do {
                try await self.performPairing()
            } catch {
                let message = (error is CancellationError) ? "Pairing cancelled." : CameraError.userMessage(for: error, baseURL: nil)
                self.stage = .failed(message)
                self.appendLog("Pairing failed: \(message)")
            }
            self.isPairing = false
            self.pairTask = nil
        }
    }

    func cancelPairing() {
        pairTask?.cancel()
        if let peripheral, !isPaired { central?.cancelPeripheralConnection(peripheral) }
    }

    private func performPairing() async throws {
        if let next = nextPairAllowedAt, next > Date() {
            throw RicohBLEError.cooldown(Int(saturating: next.timeIntervalSinceNow.rounded(.up)))
        }
        isPairing = true
        pairingRemoved = false
        nextPairAllowedAt = Date().addingTimeInterval(RicohBLETiming.pairCooldown)
        defer { nextPairAllowedAt = Date().addingTimeInterval(RicohBLETiming.pairCooldown) }

        try await waitUntilPoweredOn()
        let target = try await resolvePeripheral()
        peripheral = target
        appendLog("Pairing with \(target.name ?? rememberedName ?? "camera") (\(target.identifier.uuidString))")
        stage = .connecting
        try await connectOnce(target, timeout: 15)
        stage = .discovering
        try await discoverEverything(target)
        await readDeviceInformation()

        // Exactly one protected access; iOS asks for pairing (Numeric Comparison) when the camera
        // answers "insufficient authentication". Keep the link open and wait.
        stage = .waitingForPairing
        appendLog("Reading the serial number (protected) to start pairing; waiting up to \(Int(RicohBLETiming.pairingWait)) s")
        let serial: Data
        do {
            serial = try await readCancellable(RicohBLEUUID.serialNumber, timeout: RicohBLETiming.pairingWait)
        } catch {
            appendLog("Protected read failed: \(RicohBLEDecoding.errorSummary(error)); link \(target.state == .connected ? "still up" : "down")")
            if target.state == .connected {
                central?.cancelPeripheralConnection(target)
            }
            if error is CancellationError { throw error }
            if let bleError = error as? RicohBLEError {
                switch bleError {
                case .timeout: throw RicohBLEError.pairingTimedOut
                case .disconnected: throw RicohBLEError.pairingRefused
                default: break
                }
            }
            if RicohBLEError.isPairingError(error) { throw RicohBLEError.pairingRefused }
            throw error
        }
        let serialText = RicohBLEDecoding.text(from: serial) ?? RicohBLEDecoding.hex(serial)
        appendLog("Paired: serial number read (\(serial.count) bytes, ends \(String(serialText.suffix(4))))")
        setPaired(target.identifier, true)
        remember(id: target.identifier, name: target.name ?? rememberedName ?? "GR IV")

        // Register this phone's name with the camera; failure is tolerated.
        let name = RicohBLEDecoding.clientName(from: UIDevice.current.name)
        do {
            try await write(name, to: RicohBLEUUID.clientName)
            // The phone's name is personal data: only its length goes into the (shareable) log.
            appendLog("Wrote this phone's name as the client name (\(name.count) bytes)")
        } catch {
            appendLog("Writing the client name failed (ignored): \(RicohBLEDecoding.errorSummary(error))")
        }
        stage = .paired
    }

    // MARK: Wake (after pairing)

    /// Reconnects to the paired camera, asks it to start its access point, and returns the SSID and,
    /// if readable, the passphrase. Never touches protected characteristics of an unpaired camera.
    func wakeWiFi() async throws -> (ssid: String, passphrase: String?) {
        do {
            guard isPaired else { throw RicohBLEError.notPaired }
            try await waitUntilPoweredOn()
            let target = try await resolvePeripheral()
            peripheral = target
            try await connectWithBackoff(target)
            stage = .discovering
            try await discoverEverything(target)
            await readOperationModeIfKnown()

            stage = .wakingWiFi
            do {
                try await protected { try await self.write(Data([0x01]), to: RicohBLEUUID.networkType) }
            } catch RicohBLEError.disconnected {
                // The first link after a wake from sleep can drop after ~5.5 s: reconnect once.
                appendLog("Link dropped while waking; reconnecting once")
                try await connectWithBackoff(target)
                try await discoverEverything(target)
                stage = .wakingWiFi
                try await protected { try await self.write(Data([0x01]), to: RicohBLEUUID.networkType) }
            }
            appendLog("Wrote 0x01 to Network Type (start access point)")
            try await confirmAccessPointOn()

            let ssidData = try await protected { try await self.read(RicohBLEUUID.ssid) }
            var passphraseData: Data?
            do {
                passphraseData = try await protected { try await self.read(RicohBLEUUID.passphrase) }
            } catch RicohBLEError.pairingRemoved {
                throw RicohBLEError.pairingRemoved
            } catch {
                appendLog("Passphrase read failed: \(RicohBLEDecoding.errorSummary(error))")
            }

            guard let ssid = RicohBLEDecoding.text(from: ssidData) else {
                throw RicohBLEError.ssidUnreadable(RicohBLEDecoding.hex(ssidData))
            }
            var passphrase: String?
            if let passphraseData {
                passphrase = RicohBLEDecoding.text(from: passphraseData)
                if passphrase == nil {
                    // Its bytes are the camera's Wi-Fi password, possibly only obfuscated: never in the log.
                    appendLog("Passphrase is not plain text (\(passphraseData.count) bytes, probably encrypted).")
                }
            }
            appendLog("Camera Wi-Fi: SSID \(ssid), passphrase \(passphrase == nil ? "unreadable" : "read")")
            keepConnected = true
            await readBatteryAndSubscribePower()
            stage = .ready
            return (ssid: ssid, passphrase: passphrase)
        } catch {
            let message = CameraError.userMessage(for: error, baseURL: nil)
            stage = .failed(message)
            appendLog("Wake failed: \(message)")
            throw error
        }
    }

    /// Reads Network Type back until the camera reports its access point on (about 10 s). A camera that
    /// keeps answering "off" throws `wifiNotStarted`; an unreadable or unknown value is logged and
    /// accepted (the join that follows is checked on its own).
    private func confirmAccessPointOn() async throws {
        guard characteristics[RicohBLEUUID.networkType]?.properties.contains(.read) == true else {
            appendLog("Network Type is not readable; the Wi-Fi start is not confirmed")
            return
        }
        var lastValue: Data?
        for attempt in 1...RicohBLETiming.accessPointChecks {
            do {
                let data = try await protected { try await self.read(RicohBLEUUID.networkType, timeout: 4) }
                lastValue = data
                switch RicohBLEDecoding.accessPointIsOn(data) {
                case true?:
                    appendLog("Network Type reads \(RicohBLEDecoding.hex(data)): access point on (check \(attempt))")
                    return
                case nil:
                    appendLog("Network Type reads \(RicohBLEDecoding.hex(data)) (unknown value); continuing")
                    return
                case false?:
                    break
                }
            } catch RicohBLEError.pairingRemoved {
                throw RicohBLEError.pairingRemoved
            } catch {
                appendLog("Network Type read failed: \(RicohBLEDecoding.errorSummary(error)); continuing")
                return
            }
            if attempt < RicohBLETiming.accessPointChecks {
                try await Task.sleep(nanoseconds: UInt64(RicohBLETiming.accessPointCheckInterval * 1_000_000_000))
            }
        }
        appendLog("Network Type still reads \(lastValue.map { RicohBLEDecoding.hex($0) } ?? "nothing"): the camera did not start its access point")
        throw RicohBLEError.wifiNotStarted
    }

    /// Asks the camera to stop its access point (best effort).
    func stopWiFi() async {
        guard isPaired, let peripheral, peripheral.state == .connected, characteristics[RicohBLEUUID.networkType] != nil else {
            return
        }
        do {
            try await write(Data([0x00]), to: RicohBLEUUID.networkType)
            appendLog("Wrote 0x00 to Network Type (stop access point)")
        } catch {
            appendLog("Stop Wi-Fi failed: \(RicohBLEDecoding.errorSummary(error))")
        }
        if stage == .ready { stage = .idle }
    }

    func clearLog() {
        log = []
    }

    // MARK: Steps

    private func makeToken() -> Int {
        nextToken += 1
        return nextToken
    }

    private func appendLog(_ text: String) {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss"
        log.append("\(formatter.string(from: Date())) BLE: \(text)")
        if log.count > RicohBLE.maxLogLines {
            log.removeFirst(log.count - RicohBLE.maxLogLines)
        }
    }

    private func after(_ seconds: Double, _ action: @escaping @MainActor @Sendable () -> Void) {
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            action()
        }
    }

    private func remember(id: UUID, name: String) {
        rememberedID = id
        rememberedName = name
        UserDefaults.standard.set(id.uuidString, forKey: RicohBLE.rememberedIDKey)
        UserDefaults.standard.set(name, forKey: RicohBLE.rememberedNameKey)
    }

    private func setPaired(_ id: UUID, _ paired: Bool) {
        if paired { pairedIDs.insert(id) } else { pairedIDs.remove(id) }
        UserDefaults.standard.set(pairedIDs.map(\.uuidString).sorted(), forKey: RicohBLE.pairedIDsKey)
    }

    /// Runs a protected operation on the paired camera; pairing errors mean the pairing was removed.
    private func protected<T>(_ operation: () async throws -> T) async throws -> T {
        do {
            return try await operation()
        } catch {
            if RicohBLEError.isPairingError(error) {
                appendLog("Protected access refused: \(RicohBLEDecoding.errorSummary(error))")
                pairingRemoved = true
                throw RicohBLEError.pairingRemoved
            }
            throw error
        }
    }

    private func waitUntilPoweredOn() async throws {
        activate()
        guard let central else { throw RicohBLEError.unsupported }
        switch central.state {
        case .poweredOn:
            return
        case .poweredOff:
            throw RicohBLEError.bluetoothOff
        case .unauthorized:
            throw RicohBLEError.unauthorized
        case .unsupported:
            throw RicohBLEError.unsupported
        default:
            break
        }
        // Each waiter owns its timeout: an earlier caller's timer never fails a later caller.
        let token = poweredOnWaiters.makeToken()
        after(10) { [weak self] in
            _ = self?.poweredOnWaiters.timeOut(token, with: RicohBLEError.timeout("starting Bluetooth"))
        }
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            poweredOnWaiters.add(continuation, token: token)
        }
    }

    private func beginScan() {
        guard let central else { return }
        discovered = []
        stage = .scanning
        central.scanForPeripherals(withServices: nil, options: [CBCentralManagerScanOptionAllowDuplicatesKey: false])
        appendLog("Scanning for Bluetooth devices")
    }

    private func resolvePeripheral() async throws -> CBPeripheral {
        guard let central else { throw RicohBLEError.unsupported }
        if let id = rememberedID {
            if let known = peripheralsByID[id] { return known }
            if let retrieved = central.retrievePeripherals(withIdentifiers: [id]).first {
                peripheralsByID[id] = retrieved
                return retrieved
            }
            appendLog("Remembered camera not known to iOS any more; scanning")
        }
        if let candidate = discovered.first(where: { $0.looksLikeCamera }), let known = peripheralsByID[candidate.id] {
            remember(id: candidate.id, name: candidate.name)
            return known
        }
        beginScan()
        let token = makeToken()
        after(15) { [weak self] in
            guard let self, let waiter = self.scanWaiter, waiter.token == token else { return }
            self.scanWaiter = nil
            self.stopScan()
            waiter.continuation.resume(throwing: RicohBLEError.noCameraFound)
        }
        let found = try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<CBPeripheral, Error>) in
            RicohWaiterSlot.store(Pending(token: token, continuation: continuation), in: &scanWaiter) {
                $0.continuation.resume(throwing: RicohBLEError.noCameraFound)
            }
        }
        stopScan()
        remember(id: found.identifier, name: found.name ?? "Ricoh camera")
        return found
    }

    /// Connects, retrying only while the camera is actually not connected: 3 s growing to 15 s between
    /// attempts, giving up after about 2 minutes.
    private func connectWithBackoff(_ target: CBPeripheral) async throws {
        if target.state == .connected {
            isConnected = true
            return
        }
        stage = .connecting
        let delays = RicohBLETiming.reconnectDelays()
        var attempt = 0
        while true {
            attempt += 1
            do {
                try await connectOnce(target, timeout: 10)
                appendLog("Connected to \(target.name ?? "camera") (attempt \(attempt))")
                return
            } catch {
                appendLog("Connect attempt \(attempt) failed: \(RicohBLEDecoding.errorSummary(error))")
                try Task.checkCancellation()
                guard attempt <= delays.count else { throw RicohBLEError.gaveUpReconnecting }
                let delay = delays[attempt - 1]
                stage = .reconnecting(Int(saturating: delay.rounded()))
                try await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
                stage = .connecting
            }
        }
    }

    private func connectOnce(_ target: CBPeripheral, timeout: Double) async throws {
        guard let central else { throw RicohBLEError.unsupported }
        if target.state == .connected {
            isConnected = true
            return
        }
        target.delegate = proxy
        let token = makeToken()
        let targetID = target.identifier
        after(timeout) { [weak self] in
            guard let self, let waiter = self.connectWaiter, waiter.token == token else { return }
            self.connectWaiter = nil
            if let pending = self.peripheralsByID[targetID] {
                self.central?.cancelPeripheralConnection(pending)
            }
            waiter.continuation.resume(throwing: RicohBLEError.timeout("connecting"))
        }
        peripheralsByID[targetID] = target
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            RicohWaiterSlot.store(Pending(token: token, continuation: continuation), in: &connectWaiter) {
                $0.continuation.resume(throwing: RicohBLEError.timeout("connecting"))
            }
            central.connect(target, options: nil)
        }
    }

    /// Discovers all services and characteristics (unprotected) and logs them with their properties.
    /// One discovery at a time: a second caller waits for the running one.
    private func discoverEverything(_ target: CBPeripheral) async throws {
        try await discovery.run { try await self.discoverOnce(target) }
    }

    private func discoverOnce(_ target: CBPeripheral) async throws {
        characteristics = [:]
        servicesByCharacteristic = [:]
        let servicesToken = makeToken()
        after(10) { [weak self] in
            guard let self, let waiter = self.servicesWaiter, waiter.token == servicesToken else { return }
            self.servicesWaiter = nil
            waiter.continuation.resume(throwing: RicohBLEError.timeout("discovering services"))
        }
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            RicohWaiterSlot.store(Pending(token: servicesToken, continuation: continuation), in: &servicesWaiter) {
                $0.continuation.resume(throwing: RicohBLEError.timeout("discovering services"))
            }
            target.discoverServices(nil)
        }
        let services = target.services ?? []
        guard !services.isEmpty else { throw RicohBLEError.serviceNotFound }

        let characteristicsToken = makeToken()
        after(10) { [weak self] in
            guard let self, let waiter = self.characteristicsWaiter, waiter.token == characteristicsToken else { return }
            self.characteristicsWaiter = nil
            waiter.continuation.resume(throwing: RicohBLEError.timeout("discovering characteristics"))
        }
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            RicohWaiterSlot.store(Pending(token: characteristicsToken, continuation: continuation), in: &characteristicsWaiter) {
                $0.continuation.resume(throwing: RicohBLEError.timeout("discovering characteristics"))
            }
            servicesLeft = services.count
            for service in services {
                target.discoverCharacteristics(nil, for: service)
            }
        }
        for service in services {
            let role = RicohBLEDecoding.serviceRole(service.uuid.uuidString).map { " (\($0))" } ?? ""
            appendLog("Service \(service.uuid.uuidString)\(role)")
            for characteristic in service.characteristics ?? [] {
                appendLog("  char \(characteristic.uuid.uuidString): \(RicohBLEDecoding.describe(characteristic.properties))")
            }
        }
        guard services.contains(where: { $0.uuid == RicohBLEUUID.wlanService }) else {
            throw RicohBLEError.serviceNotFound
        }
    }

    /// Device Information (180A) is the only service readable without pairing: log every value.
    private func readDeviceInformation() async {
        for (uuid, service) in servicesByCharacteristic where service == RicohBLEUUID.deviceInformationService {
            guard let characteristic = characteristics[uuid], characteristic.properties.contains(.read) else { continue }
            do {
                let data = try await read(uuid, timeout: 5)
                let text = RicohBLEDecoding.text(from: data).map { " \"\($0)\"" } ?? ""
                appendLog("Device Information \(uuid.uuidString): \(RicohBLEDecoding.hex(data))\(text)")
            } catch {
                appendLog("Device Information \(uuid.uuidString): \(RicohBLEDecoding.errorSummary(error))")
            }
        }
    }

    /// Reads Operation Mode only if a characteristic with the known prefix was discovered.
    private func readOperationModeIfKnown() async {
        let discovered = characteristics.keys.map(\.uuidString)
        guard let full = RicohBLEDecoding.uuid(withPrefix: RicohBLEUUID.operationModePrefix, in: discovered) else {
            appendLog("Operation Mode characteristic (\(RicohBLEUUID.operationModePrefix)...) not found; skipped")
            return
        }
        let uuid = CBUUID(string: full)
        guard characteristics[uuid]?.properties.contains(.read) == true else { return }
        do {
            let data = try await read(uuid)
            appendLog("Operation Mode \(full): \(RicohBLEDecoding.hex(data))")
        } catch {
            appendLog("Operation Mode read failed: \(RicohBLEDecoding.errorSummary(error))")
        }
    }

    private func readBatteryAndSubscribePower() async {
        guard isPaired, let peripheral else { return }
        if let power = characteristics[RicohBLEUUID.powerState] {
            if power.properties.contains(.notify) || power.properties.contains(.indicate) {
                peripheral.setNotifyValue(true, for: power)
            }
            if power.properties.contains(.read), let data = try? await read(RicohBLEUUID.powerState) {
                cameraPoweredOn = RicohBLEDecoding.powerIsOn(data)
            }
        } else {
            appendLog("Power-state characteristic not found")
        }
        _ = await readBattery(subscribe: true)
    }

    /// Reads the camera battery over Bluetooth (no Wi-Fi needed) and records it in
    /// CameraBatteryStore. Paired, connected cameras only: the characteristic is protected, and an
    /// unpaired camera is never touched. Returns true when a usable value was read.
    func refreshBattery() async -> Bool {
        await readBattery(subscribe: false)
    }

    private func readBattery(subscribe: Bool) async -> Bool {
        guard isPaired, !isPairing, let peripheral, peripheral.state == .connected else { return false }
        var gotValue = false
        var found = false
        for uuid in [RicohBLEUUID.ricohBatteryLevel, RicohBLEUUID.batteryLevel] {
            guard let characteristic = characteristics[uuid] else { continue }
            found = true
            if characteristic.properties.contains(.read) {
                do {
                    let data = try await protected { try await self.read(uuid) }
                    if recordBattery(data, from: uuid, notified: false) { gotValue = true }
                } catch {
                    appendLog("Battery read \(uuid.uuidString) failed: \(RicohBLEDecoding.errorSummary(error))")
                    CameraBatteryStore.shared.note(camera: .ricoh, "Bluetooth read of \(uuid.uuidString) failed: \(RicohBLEDecoding.errorSummary(error))")
                }
            }
            if subscribe && (characteristic.properties.contains(.notify) || characteristic.properties.contains(.indicate)) {
                peripheral.setNotifyValue(true, for: characteristic)
            }
        }
        if !found && subscribe {
            appendLog("Battery Level characteristic (875FC41D) not found")
            CameraBatteryStore.shared.note(camera: .ricoh, "Bluetooth Battery Level characteristic 875FC41D not found")
        }
        return gotValue
    }

    /// Decodes a battery value, logs the raw bytes and records it. Returns true for a usable value.
    @discardableResult
    private func recordBattery(_ data: Data, from uuid: CBUUID, notified: Bool) -> Bool {
        let hex = data.isEmpty ? "(empty)" : RicohBLEDecoding.hex(data, limit: 8)
        let how = notified ? "notification" : "read"
        let reading: BatteryReading
        if uuid == RicohBLEUUID.ricohBatteryLevel {
            let decoded = CameraBatteryDecoding.ricohBatteryLevel(data)
            reading = BatteryReading(percent: decoded?.percent, externalPower: decoded?.externalPower,
                                     source: .bluetooth, raw: hex, detail: "Battery Level 875FC41D \(how)")
        } else {
            reading = BatteryReading(percent: CameraBatteryDecoding.standardBatteryLevel(data),
                                     source: .bluetooth, raw: hex, detail: "Battery Service 2A19 \(how)")
        }
        appendLog("Battery \(uuid.uuidString) \(how): raw \(hex) -> \(reading.hasValue ? reading.valueText : "no usable value")")
        CameraBatteryStore.shared.setLink(.bluetooth, connected: true, camera: .ricoh)
        CameraBatteryStore.shared.update(camera: .ricoh, reading: reading)
        return reading.hasValue
    }

    /// A read that the caller's task can cancel (the pairing wait).
    /// The cancel handler fails only this read's own waiter (by token), never a newer read of the same
    /// characteristic, and a read cancelled before it starts never reaches the camera.
    private func readCancellable(_ uuid: CBUUID, timeout: Double) async throws -> Data {
        let token = makeToken()
        return try await withTaskCancellationHandler {
            try Task.checkCancellation()
            return try await read(uuid, timeout: timeout, token: token)
        } onCancel: {
            Task { @MainActor [weak self] in
                guard let self,
                      let waiter = RicohWaiterSlot.take(uuid, from: &self.readWaiters, if: { $0.token == token })
                else { return }
                waiter.continuation.resume(throwing: CancellationError())
            }
        }
    }

    private func read(_ uuid: CBUUID, timeout: Double = 8, token givenToken: Int? = nil) async throws -> Data {
        guard let peripheral, peripheral.state == .connected else { throw RicohBLEError.disconnected }
        guard let characteristic = characteristics[uuid] else {
            throw RicohBLEError.characteristicMissing(uuid.uuidString)
        }
        let token = givenToken ?? makeToken()
        after(timeout) { [weak self] in
            guard let self, let waiter = self.readWaiters[uuid], waiter.token == token else { return }
            self.readWaiters[uuid] = nil
            waiter.continuation.resume(throwing: RicohBLEError.timeout("reading \(uuid.uuidString)"))
        }
        return try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Data, Error>) in
            if givenToken != nil, Task.isCancelled {
                continuation.resume(throwing: CancellationError())
                return
            }
            RicohWaiterSlot.store(Pending(token: token, continuation: continuation), for: uuid, in: &readWaiters) {
                $0.continuation.resume(throwing: RicohBLEError.timeout("reading \(uuid.uuidString)"))
            }
            peripheral.readValue(for: characteristic)
        }
    }

    private func write(_ data: Data, to uuid: CBUUID, timeout: Double = 8) async throws {
        guard let peripheral, peripheral.state == .connected else { throw RicohBLEError.disconnected }
        guard let characteristic = characteristics[uuid] else {
            throw RicohBLEError.characteristicMissing(uuid.uuidString)
        }
        let token = makeToken()
        after(timeout) { [weak self] in
            guard let self, let waiter = self.writeWaiters[uuid], waiter.token == token else { return }
            self.writeWaiters[uuid] = nil
            waiter.continuation.resume(throwing: RicohBLEError.timeout("writing \(uuid.uuidString)"))
        }
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            RicohWaiterSlot.store(Pending(token: token, continuation: continuation), for: uuid, in: &writeWaiters) {
                $0.continuation.resume(throwing: RicohBLEError.timeout("writing \(uuid.uuidString)"))
            }
            peripheral.writeValue(data, for: characteristic, type: .withResponse)
        }
    }

    private func failAllPending(_ error: Error) {
        if let waiter = connectWaiter { connectWaiter = nil; waiter.continuation.resume(throwing: error) }
        if let waiter = servicesWaiter { servicesWaiter = nil; waiter.continuation.resume(throwing: error) }
        if let waiter = characteristicsWaiter { characteristicsWaiter = nil; waiter.continuation.resume(throwing: error) }
        let reads = readWaiters
        readWaiters = [:]
        reads.values.forEach { $0.continuation.resume(throwing: error) }
        let writes = writeWaiters
        writeWaiters = [:]
        writes.values.forEach { $0.continuation.resume(throwing: error) }
    }

    private func publishPower(_ on: Bool) {
        let changed = cameraPoweredOn != on
        cameraPoweredOn = on
        if changed { appendLog("Camera power: \(on ? "on" : "off")") }
        for continuation in powerContinuations.values {
            continuation.yield(on)
        }
    }

    // MARK: Delegate events (called on the main queue by the proxy)

    fileprivate func handleStateUpdate(_ state: CBManagerState) {
        switch state {
        case .poweredOn:
            appendLog("Bluetooth on")
            poweredOnWaiters.resumeAll()
            if keepConnected, isPaired, let peripheral, peripheral.state != .connected {
                central?.connect(peripheral, options: nil)
            }
        case .poweredOff, .unauthorized, .unsupported:
            let error: RicohBLEError = state == .poweredOff ? .bluetoothOff : (state == .unauthorized ? .unauthorized : .unsupported)
            poweredOnWaiters.failAll(error)
            failAllPending(error)
            isConnected = false
            CameraBatteryStore.shared.setLink(.bluetooth, connected: false, camera: .ricoh)
            stage = .failed(error.errorDescription ?? "Bluetooth unavailable")
        default:
            break
        }
    }

    fileprivate func handleRestore(_ peripherals: [CBPeripheral]) {
        for restored in peripherals {
            restored.delegate = proxy
            peripheralsByID[restored.identifier] = restored
            if restored.identifier == rememberedID, pairedIDs.contains(restored.identifier) {
                peripheral = restored
                keepConnected = true
            }
        }
        appendLog("Restored \(peripherals.count) Bluetooth peripheral(s)")
    }

    fileprivate func handleDiscover(_ found: CBPeripheral, advertisedName: String?, rssi: Int, advertisement: String) {
        if !loggedAdvertisements.contains(found.identifier), RicohBLEDecoding.looksLikeCamera(name: found.name ?? advertisedName) {
            loggedAdvertisements.insert(found.identifier)
            appendLog("Advertisement from \(found.identifier.uuidString): \(advertisement)")
        }
        let name = found.name ?? advertisedName
        guard let name, !name.isEmpty else { return }
        peripheralsByID[found.identifier] = found
        let entry = DiscoveredCamera(id: found.identifier, name: name, rssi: rssi,
                                     looksLikeCamera: RicohBLEDecoding.looksLikeCamera(name: name))
        if let index = discovered.firstIndex(where: { $0.id == entry.id }) {
            discovered[index] = entry
        } else {
            discovered.append(entry)
            appendLog("Found \(name) (RSSI \(rssi))")
        }
        discovered.sort { lhs, rhs in
            if lhs.looksLikeCamera != rhs.looksLikeCamera { return lhs.looksLikeCamera }
            return lhs.rssi > rhs.rssi
        }
        if entry.looksLikeCamera, let waiter = scanWaiter {
            scanWaiter = nil
            waiter.continuation.resume(returning: found)
        }
    }

    fileprivate func handleConnect(_ connected: CBPeripheral) {
        isConnected = true
        appendLog("Link up with \(connected.name ?? connected.identifier.uuidString); ancsAuthorized \(connected.ancsAuthorized)")
        if let waiter = connectWaiter {
            connectWaiter = nil
            waiter.continuation.resume()
        } else if keepConnected && isPaired && connected.identifier == peripheral?.identifier {
            // Automatic reconnection (iOS-managed, not a timer): re-discover so power-on notifications keep coming.
            appendLog("Reconnected to camera")
            Task {
                do {
                    try await self.discoverEverything(connected)
                    await self.readBatteryAndSubscribePower()
                } catch {
                    self.appendLog("Re-discovery failed: \(RicohBLEDecoding.errorSummary(error))")
                }
            }
        }
    }

    fileprivate func handleFailToConnect(_ failed: CBPeripheral, error: Error?) {
        appendLog("Failed to connect: \(error.map(RicohBLEDecoding.errorSummary) ?? "no error")")
        if let error, RicohBLEError.isPairingError(error), pairedIDs.contains(failed.identifier) {
            pairingRemoved = true
        }
        if let waiter = connectWaiter {
            connectWaiter = nil
            waiter.continuation.resume(throwing: error ?? RicohBLEError.disconnected)
        }
    }

    fileprivate func handleDisconnect(_ lost: CBPeripheral, error: Error?) {
        isConnected = false
        CameraBatteryStore.shared.setLink(.bluetooth, connected: false, camera: .ricoh)
        appendLog("Disconnected\(error.map { ": \(RicohBLEDecoding.errorSummary($0))" } ?? "")")
        if let error, RicohBLEError.isPairingError(error), pairedIDs.contains(lost.identifier) {
            pairingRemoved = true
        }
        failAllPending(RicohBLEError.disconnected)
        characteristics = [:]
        servicesByCharacteristic = [:]
        if keepConnected, isPaired, !pairingRemoved, lost.identifier == rememberedID {
            // A pending connect has no timeout: iOS reconnects when the camera is back in range / switched on.
            central?.connect(lost, options: nil)
        }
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
            appendLog("Characteristics of \(service.uuid.uuidString) failed: \(RicohBLEDecoding.errorSummary(error))")
        }
        for characteristic in service.characteristics ?? [] {
            characteristics[characteristic.uuid] = characteristic
            servicesByCharacteristic[characteristic.uuid] = service.uuid
        }
        servicesLeft -= 1
        if servicesLeft <= 0, let waiter = characteristicsWaiter {
            characteristicsWaiter = nil
            waiter.continuation.resume()
        }
    }

    fileprivate func handleValueUpdate(_ characteristic: CBCharacteristic, error: Error?) {
        let value = characteristic.value ?? Data()
        if let waiter = readWaiters.removeValue(forKey: characteristic.uuid) {
            if let error {
                waiter.continuation.resume(throwing: error)
            } else {
                waiter.continuation.resume(returning: value)
            }
            return
        }
        guard error == nil else { return }
        // Notifications.
        if characteristic.uuid == RicohBLEUUID.powerState, let on = RicohBLEDecoding.powerIsOn(value) {
            publishPower(on)
        } else if characteristic.uuid == RicohBLEUUID.ricohBatteryLevel || characteristic.uuid == RicohBLEUUID.batteryLevel {
            recordBattery(value, from: characteristic.uuid, notified: true)
        }
    }

    fileprivate func handleWrite(_ characteristic: CBCharacteristic, error: Error?) {
        guard let waiter = writeWaiters.removeValue(forKey: characteristic.uuid) else { return }
        if let error {
            waiter.continuation.resume(throwing: error)
        } else {
            waiter.continuation.resume()
        }
    }

    fileprivate func handleNotificationState(_ characteristic: CBCharacteristic, error: Error?) {
        if let error {
            appendLog("Subscribe to \(characteristic.uuid.uuidString) failed: \(RicohBLEDecoding.errorSummary(error))")
        } else {
            appendLog("Subscribed to \(characteristic.uuid.uuidString)")
        }
    }
}

/// Receives CoreBluetooth callbacks (main queue) and forwards them synchronously to the main-actor `RicohBLE`.
final class RicohBLEDelegateProxy: NSObject, CBCentralManagerDelegate, CBPeripheralDelegate {
    weak var owner: RicohBLE?

    init(owner: RicohBLE) {
        self.owner = owner
        super.init()
    }

    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        guard let owner else { return }
        let state = central.state
        MainActor.assumeIsolated { owner.handleStateUpdate(state) }
    }

    func centralManager(_ central: CBCentralManager, willRestoreState dict: [String: Any]) {
        guard let owner else { return }
        let peripherals = dict[CBCentralManagerRestoredStatePeripheralsKey] as? [CBPeripheral] ?? []
        MainActor.assumeIsolated { owner.handleRestore(peripherals) }
    }

    func centralManager(_ central: CBCentralManager,
                        didDiscover peripheral: CBPeripheral,
                        advertisementData: [String: Any],
                        rssi RSSI: NSNumber) {
        guard let owner else { return }
        let name = advertisementData[CBAdvertisementDataLocalNameKey] as? String
        let rssi = RSSI.intValue
        let advertisement = RicohBLEDecoding.describeAdvertisement(advertisementData)
        MainActor.assumeIsolated { owner.handleDiscover(peripheral, advertisedName: name, rssi: rssi, advertisement: advertisement) }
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
