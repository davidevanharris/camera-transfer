import Foundation
import Observation

struct DJIWiFiCredentials: Equatable, Sendable {
    let ssid: String
    let password: String
}

enum DJIMediaWakeError: LocalizedError {
    case noPairingReply
    case approvalTimedOut
    case pairingRefused(String)
    case noCredentials

    var errorDescription: String? {
        switch self {
        case .noPairingReply:
            return "The camera did not answer the pairing request over Bluetooth. Make sure it is switched on and awake, its wireless connection is on, and the DJI Mimo app is not connected to it, then try again. Share the debug log if it keeps failing."
        case .approvalTimedOut:
            return "The pairing was not confirmed on the camera within 90 seconds. Tap Connect again and confirm the prompt on the camera's screen."
        case .pairingRefused(let detail):
            return "The camera refused pairing (\(detail))."
        case .noCredentials:
            return "The camera did not send its Wi-Fi name and password over Bluetooth. You can join its Wi-Fi in Settings > Wi-Fi (the camera shows its network in its connection settings) and use Connect without Bluetooth."
        }
    }
}

/// BLE part of the experimental media path (community reverse engineering, see DJIMediaProtocol):
/// session open, SetPairingPIN (the user confirms on the camera the first time), wake, then the
/// Wi-Fi SSID and password. Timings from osmo-sync's wake sequence (MIT License), which mirrors DJI Mimo:
///
///     t0       0x00/0x2B [04 00] -> 0xF0
///     +120 ms  0x07/0x45 SetPairingPIN, re-sent at +2.5 s and +5 s until answered
///     paired   +100 ms 0x53/0x10 wake, +900 ms 0x07/0x07 SSID, +1400 ms 0x07/0x0E password
///
/// Requests from the camera (flags 0x40) are answered at once; without answers it drops the link.
@MainActor
final class DJIMediaWake {
    private let ble: DJIBLE
    private var keepaliveTask: Task<Void, Never>?
    private var answered: Set<String> = []

    init() {
        self.ble = DJIBLE.shared
    }

    private func log(_ text: String) {
        ble.appendLog("Wake: \(text)")
    }

    /// Pairs if needed and returns the camera's Wi-Fi credentials. The link stays open with a
    /// keepalive until `finish()` (the access point should stay up until the datalink takes over).
    func run(identifier: String, onApprovalNeeded: @escaping () -> Void) async throws -> DJIWiFiCredentials {
        try await ble.open(for: .media)
        ble.onFrame = { [weak self] frame in self?.handle(frame) }
        ble.onLinkClosed = { [weak self] reason in
            self?.log("Link closed: \(reason)")
            self?.stopKeepalive()
        }
        log("Using \(identifier == DJIMediaBLE.sharedIdentifier ? "the shared identifier" : "this install's own identifier") (\(identifier.prefix(8))...)")

        let start = ble.frameMark
        try await ble.send(DJIMediaBLE.sessionOpen(), description: "session open")
        try await Task.sleep(nanoseconds: 120_000_000)
        let pairFrame = DJIMediaBLE.setPairingPIN(identifier: identifier)

        // Pairing, re-sent with the same identifier while unanswered.
        var reply: DJIMediaBLE.PairingReply?
        for wait in [2.38, 2.5, 3.0] {
            try await ble.send(pairFrame, description: "SetPairingPIN")
            if case .duml(let frame)? = await ble.waitForFrame(after: start, timeout: wait, where: { Self.isReply($0, set: 0x07, id: 0x45) }) {
                reply = DJIMediaBLE.parsePairingReply(frame.payload)
                break
            }
            log("No pairing reply yet; sending SetPairingPIN again with the same identifier")
        }
        guard let reply else { throw DJIMediaWakeError.noPairingReply }

        switch reply {
        case .alreadyPaired:
            log("Camera reports this \(DeviceWords.word) as already paired (00 01)")
        case .approvalRequired:
            log("Camera asks for approval (00 02): confirm on the camera's screen; waiting up to 90 s")
            onApprovalNeeded()
            let approval = await ble.waitForFrame(after: start, timeout: 90) { frame in
                guard case .duml(let f) = frame else { return false }
                return f.cmdSet == 0x07 && f.cmdID == 0x46 && f.isRequest
            }
            guard approval != nil else { throw DJIMediaWakeError.approvalTimedOut }
            log("Approved on the camera (0x07/0x46)")
        case .other(let bytes):
            throw DJIMediaWakeError.pairingRefused("reply \(DJIBytes.hex(bytes, limit: 8))")
        }
        DJIIdentityStore.setMediaPaired(true)
        startKeepalive()

        let paired = ble.frameMark
        try await Task.sleep(nanoseconds: 100_000_000)
        try await ble.send(DJIMediaBLE.wake(), description: "wake")
        try await Task.sleep(nanoseconds: 800_000_000)
        try await ble.send(DJIMediaBLE.getSSID(), description: "get Wi-Fi SSID")
        try await Task.sleep(nanoseconds: 500_000_000)
        try await ble.send(DJIMediaBLE.getPassword(), description: "get Wi-Fi password")

        var ssid = await waitForString(after: paired, id: 0x07, timeout: 3.5)
        var password = await waitForString(after: paired, id: 0x0E, timeout: 1.0)
        if ssid == nil || password == nil {
            log("Credentials incomplete; asking once more")
            let retry = ble.frameMark
            if ssid == nil { try await ble.send(DJIMediaBLE.getSSID(), description: "get Wi-Fi SSID (retry)") }
            if password == nil { try await ble.send(DJIMediaBLE.getPassword(), description: "get Wi-Fi password (retry)") }
            if ssid == nil { ssid = await waitForString(after: retry, id: 0x07, timeout: 3) }
            if password == nil { password = await waitForString(after: retry, id: 0x0E, timeout: 3) }
        }
        guard let ssid, let password else { throw DJIMediaWakeError.noCredentials }
        log("Camera Wi-Fi: SSID \"\(ssid)\", password \(DJIBytes.mask(password)) (\(password.count) characters)")
        return DJIWiFiCredentials(ssid: ssid, password: password)
    }

    /// Stops the keepalive and closes the Bluetooth link (the datalink holds the camera from here).
    func finish(reason: String) {
        stopKeepalive()
        if ble.purpose == .media {
            ble.close(reason: reason)
        }
    }

    private func waitForString(after mark: Int, id: UInt8, timeout: TimeInterval) async -> String? {
        guard case .duml(let frame)? = await ble.waitForFrame(after: mark, timeout: timeout, where: { Self.isReply($0, set: 0x07, id: id) }) else {
            return nil
        }
        return DJIMediaBLE.parseStatusString(frame.payload)
    }

    nonisolated private static func isReply(_ frame: DJIIncomingFrame, set: UInt8, id: UInt8) -> Bool {
        guard case .duml(let f) = frame else { return false }
        return f.isReply && f.cmdSet == set && f.cmdID == id
    }

    private func startKeepalive() {
        stopKeepalive()
        keepaliveTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                guard let self, self.ble.purpose == .media else { break }
                try? await self.ble.send(DJIMediaBLE.keepalive(), description: "keepalive")
            }
        }
    }

    private func stopKeepalive() {
        keepaliveTask?.cancel()
        keepaliveTask = nil
    }

    private func handle(_ frame: DJIIncomingFrame) {
        guard case .duml(let f) = frame else { return }
        if f.isRequest {
            let answer = DJIMediaBLE.answer(to: f)
            let key = f.command
            if !answered.contains(key) {
                answered.insert(key)
                log("Camera request \(f.command); answering (later ones answered silently)")
            }
            Task { [weak self] in
                try? await self?.ble.send(answer, description: "answer to camera request \(f.command)")
            }
            return
        }
        if f.cmdSet == 0x00, f.cmdID == 0x32, f.payload.count > 20, f.payload[0] == 0x33 {
            // Activation state push of a camera that was never activated in DJI Mimo (Osmosis).
            log("Camera reports an activation state (\(f.payload[20])): a camera that was never activated in DJI Mimo keeps its Wi-Fi off")
        }
        if f.cmdSet == 0x0D, f.cmdID == 0x02, let battery = DJIBatteryPush.parse(f.payload) {
            DJIMediaStatus.shared.update(battery, path: "Bluetooth")
        }
    }
}

/// Last camera battery level seen on the media path (BLE before pairing, or the datalink). Every
/// value is also recorded in CameraBatteryStore (via DJIBatteryReporter), which is what the UI and
/// the auto-transfer gate read.
@MainActor
@Observable
final class DJIMediaStatus {
    static let shared = DJIMediaStatus()
    private(set) var batteryPercent: Int?
    private(set) var batteryAt: Date?

    func update(_ push: DJIBatteryPush, path: String) {
        batteryPercent = push.percent
        batteryAt = Date()
        DJIBatteryReporter.batteryPush(push, path: path)
    }

    nonisolated static func updateFromAnywhere(_ push: DJIBatteryPush, path: String) {
        Task { @MainActor in
            DJIMediaStatus.shared.update(push, path: path)
        }
    }
}
