import Foundation
import Observation

/// The camera actions a remote offers. Kept small and UI-free so that a future Apple Watch target
/// (through WatchConnectivity) can drive the same controller.
@MainActor
protocol DJIRemoteControlling: AnyObject {
    var isRemoteReady: Bool { get }
    var remoteStatus: DJIRemoteStatus? { get }
    var remoteStatusText: DJIRemoteStatusText? { get }
    func connectRemote()
    func disconnectRemote()
    /// Presses the camera's shutter/record button once (photo in photo mode, start/stop otherwise).
    func pressShutter() async throws
    func startRecording() async throws
    func stopRecording() async throws
    func switchMode(_ mode: DJICameraMode) async throws
    /// Puts the camera to sleep. It wakes from its own buttons only (see `DJIRemoteController`).
    func sleepCamera() async throws
}

enum DJIRemoteError: LocalizedError {
    case notConnected
    case rejected
    case approvalTimedOut
    case noReply(String)
    case cameraRefused(String)
    case asleep

    var errorDescription: String? {
        switch self {
        case .notConnected:
            return "Connect the remote first."
        case .rejected:
            return "The camera refused the remote connection. On the camera, check that its wireless connection is on (swipe down > Settings > Wireless Connection), then connect again and confirm on the camera's screen."
        case .approvalTimedOut:
            return "The connection was not confirmed on the camera in time. Tap Connect remote again and confirm the prompt on the camera's screen."
        case .noReply(let what):
            return "The camera did not answer \(what)."
        case .cameraRefused(let detail):
            return "The camera did not do it: \(detail)."
        case .asleep:
            return "The camera is asleep. Wake it with one of its buttons (an iPhone cannot send DJI's wake-up broadcast), then connect again."
        }
    }
}

/// DJI's official R SDK remote protocol over Bluetooth: connection with on-camera confirmation,
/// status, shutter, record, mode, sleep. Written from DJI's protocol documentation
/// (Osmo-GPS-Controller-Demo, docs/protocol*.md); behaviour notes from osmo-sync and Osmosis.
///
/// Known iOS limits: there is no way to wake a sleeping camera from an iPhone (DJI's wake is a BLE
/// advertisement with custom manufacturer data, which CoreBluetooth cannot send), and the phone's
/// own Bluetooth MAC is not available, so the connection request carries a random MAC made once
/// per install (`DJIIdentityStore`).
@MainActor
@Observable
final class DJIRemoteController: DJIRemoteControlling {
    static let shared = DJIRemoteController()

    enum Phase: Equatable {
        case idle
        case connecting(String)
        /// The camera shows a prompt; `code` is the verify code we sent (it may show it).
        case awaitingApproval(code: UInt16)
        case connected
        case failed(String)
    }

    private(set) var phase: Phase = .idle
    private(set) var remoteStatus: DJIRemoteStatus?
    private(set) var remoteStatusText: DJIRemoteStatusText?
    /// Camera battery from a DUML 0x0D/0x02 push seen on the remote link, if any.
    private(set) var pushedBatteryPercent: Int?
    private(set) var version: String?
    private(set) var lastStatusAt: Date?
    private(set) var busyAction: String?
    private(set) var lastMessage: String?
    private(set) var sleepRequested = false

    @ObservationIgnored private let ble: DJIBLE
    @ObservationIgnored private var seq: UInt16 = 0
    @ObservationIgnored private var connectTask: Task<Void, Never>?
    @ObservationIgnored private var watchdog: Task<Void, Never>?
    @ObservationIgnored private var identity: DJIRemoteIdentity?

    init() {
        self.ble = DJIBLE.shared
    }

    var isRemoteReady: Bool { phase == .connected && !sleepRequested }

    var isBusy: Bool {
        switch phase {
        case .connecting, .awaitingApproval: return true
        default: return false
        }
    }

    /// Best known camera battery level from the remote link.
    var batteryPercent: Int? {
        remoteStatus?.batteryPercent.map(Int.init) ?? pushedBatteryPercent
    }

    private func log(_ text: String) {
        ble.appendLog("Remote: \(text)")
    }

    private func nextSeq() -> UInt16 {
        seq = seq == UInt16.max ? 1 : seq + 1
        return seq
    }

    // MARK: Connection

    func connectRemote() {
        guard connectTask == nil, phase != .connected else { return }
        sleepRequested = false
        lastMessage = nil
        connectTask = Task {
            do {
                try await self.performConnect()
            } catch {
                let message = (error is CancellationError) ? "Cancelled." : CameraError.userMessage(for: error, baseURL: nil)
                self.log("Connection failed: \(message)")
                self.phase = .failed(message)
                if self.ble.purpose == .remote {
                    self.ble.close(reason: "remote connection failed")
                }
            }
            self.connectTask = nil
        }
    }

    func disconnectRemote() {
        connectTask?.cancel()
        connectTask = nil
        stopWatchdog()
        if ble.purpose == .remote {
            ble.close(reason: "remote disconnected by the user")
        }
        phase = .idle
        remoteStatus = nil
        remoteStatusText = nil
    }

    private func performConnect() async throws {
        let identity = DJIIdentityStore.remoteIdentity()
        self.identity = identity
        phase = .connecting("Connecting over Bluetooth…")
        try await ble.open(for: .remote)
        ble.onFrame = { [weak self] frame in self?.handle(frame) }
        ble.onLinkClosed = { [weak self] reason in self?.linkClosed(reason) }
        seq = 0
        log("Remote identity: device id \(String(format: "0x%08X", identity.deviceID)), MAC \(identity.macText) (made up once per install: iOS does not expose the phone's Bluetooth MAC)")

        let known = DJIIdentityStore.isRemoteKnown()
        var accepted = try await requestConnection(identity: identity, mode: known ? .reconnect : .pair)
        if !accepted && known {
            log("Reconnection refused; the camera may have forgotten this remote. Asking to pair again (verify mode 1).")
            accepted = try await requestConnection(identity: identity, mode: .pair)
        }
        guard accepted else { throw DJIRemoteError.rejected }
        DJIIdentityStore.setRemoteKnown(true)
        phase = .connected
        log("Connected as a remote")

        await queryVersion()
        try await subscribe()
        startWatchdog()
    }

    /// Sends the 0x00/0x19 request and runs DJI's handshake. Returns false when the camera refuses.
    private func requestConnection(identity: DJIRemoteIdentity, mode: RSDK.VerifyMode) async throws -> Bool {
        let code = UInt16.random(in: 1000...RSDK.maxVerifyData)
        let requestSeq = nextSeq()
        let frame = RSDKFrame(cmdType: RSDKFrame.waitResult, seq: requestSeq, cmdSet: RSDK.setGeneral, cmdID: RSDK.idConnection,
                              payload: RSDK.connectionRequest(deviceID: identity.deviceID, mac: identity.mac, verifyMode: mode, verifyData: code))
        let mark = ble.frameMark
        phase = .connecting(mode == .pair ? "Asking the camera to accept this \(DeviceWords.word)…" : "Reconnecting to the camera…")
        try await ble.send(frame, description: "connection request (verify mode \(mode.rawValue), code \(code))")

        // 1. The camera answers at once (response frame) - or, on some bodies, goes straight to step 3.
        let first = await ble.waitForFrame(after: mark, timeout: 5) { incoming in
            guard case .rsdk(let f) = incoming else { return false }
            return f.cmdSet == RSDK.setGeneral && f.cmdID == RSDK.idConnection
        }
        guard case .rsdk(let firstFrame)? = first else {
            throw DJIRemoteError.noReply("the connection request (no R SDK frame within 5 s)")
        }
        if firstFrame.isResponse, let response = RSDK.parseConnectionResponse(firstFrame.payload) {
            log(String(format: "Camera answered: device id 0x%08X, return code %d", response.deviceID, response.returnCode))
            if response.returnCode != 0 { return false }
        }

        // 2./3. The camera sends its own 0x00/0x19 request with verify mode 2 once it decides
        // (after the user confirms, when pairing).
        if mode == .pair {
            phase = .awaitingApproval(code: code)
            log("Waiting up to 60 s for the camera's verdict: confirm the connection on the camera's screen (code \(code))")
        }
        let verdictFrame: RSDKFrame
        if !firstFrame.isResponse, let request = RSDK.parseConnectionRequest(firstFrame.payload), request.verifyMode == RSDK.VerifyMode.verdict.rawValue {
            verdictFrame = firstFrame
        } else {
            let verdict = await ble.waitForFrame(after: mark, timeout: mode == .pair ? 60 : 10) { incoming in
                guard case .rsdk(let f) = incoming, !f.isResponse, f.cmdSet == RSDK.setGeneral, f.cmdID == RSDK.idConnection,
                      let request = RSDK.parseConnectionRequest(f.payload) else { return false }
                return request.verifyMode == RSDK.VerifyMode.verdict.rawValue
            }
            guard case .rsdk(let found)? = verdict else {
                if mode == .pair { throw DJIRemoteError.approvalTimedOut }
                return false
            }
            verdictFrame = found
        }
        guard let request = RSDK.parseConnectionRequest(verdictFrame.payload) else { return false }
        log(String(format: "Camera verdict: device id 0x%08X%@, verify data %d (%@)", request.deviceID,
                   request.deviceID == RSDK.action6DeviceID ? " (Osmo Action 6)" : "", request.verifyData,
                   request.approved ? "accepted" : "refused"))
        guard request.approved else { return false }

        // 4. Acknowledge with the camera's sequence number.
        let ack = RSDKFrame(cmdType: RSDKFrame.ackNoResponse, seq: verdictFrame.seq, cmdSet: RSDK.setGeneral,
                            cmdID: RSDK.idConnection, payload: RSDK.connectionAck(deviceID: identity.deviceID))
        try await ble.send(ack, description: "connection acknowledgement")
        return true
    }

    private func queryVersion() async {
        let requestSeq = nextSeq()
        let mark = ble.frameMark
        do {
            try await ble.send(RSDKFrame(cmdType: RSDKFrame.waitResult, seq: requestSeq, cmdSet: RSDK.setGeneral, cmdID: RSDK.idVersion),
                               description: "version query")
        } catch {
            log("Version query failed: \(RicohBLEDecoding.errorSummary(error))")
            return
        }
        if case .rsdk(let reply)? = await ble.waitForFrame(after: mark, timeout: 3, where: { Self.isResponse($0, seq: requestSeq) }) {
            version = RSDK.parseVersion(reply.payload)
            log("Version: \(version ?? "unreadable")")
        } else {
            log("No answer to the version query (not needed)")
        }
    }

    private func subscribe() async throws {
        let frame = RSDKFrame(cmdType: RSDKFrame.noResponse, seq: nextSeq(), cmdSet: RSDK.setCamera, cmdID: RSDK.idSubscribe,
                              payload: RSDK.subscribePayload)
        try await ble.send(frame, description: "status subscription (periodic + on change, 2 Hz)")
    }

    /// Some bodies answer the subscription once and then go quiet (an Action 6 reportedly sends a
    /// single 0x1D/0x06): re-subscribe whenever no status arrived for 2 s (Osmosis, osmo-sync).
    private func startWatchdog() {
        stopWatchdog()
        watchdog = Task { [weak self] in
            var announced = false
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 1_500_000_000)
                guard let self else { break }
                guard self.phase == .connected, !self.sleepRequested else { continue }
                let quiet = self.lastStatusAt.map { Date().timeIntervalSince($0) > 2 } ?? true
                if quiet {
                    if !announced {
                        announced = true
                        self.log("Status went quiet; re-subscribing every 1.5 s while it stays quiet")
                    }
                    try? await self.subscribe()
                }
            }
        }
    }

    private func stopWatchdog() {
        watchdog?.cancel()
        watchdog = nil
    }

    private func linkClosed(_ reason: String) {
        stopWatchdog()
        if phase == .connected || isBusy {
            log("Link closed: \(reason)")
            phase = sleepRequested ? .idle : .failed("Disconnected: \(reason)")
        }
    }

    private func handle(_ frame: DJIIncomingFrame) {
        switch frame {
        case .rsdk(let f):
            guard !f.isResponse, f.cmdSet == RSDK.setCamera else { return }
            if f.cmdID == RSDK.idStatusPush {
                if let status = DJIRemoteStatus.parse(f.payload) {
                    remoteStatus = status
                    lastStatusAt = Date()
                    // Optional on the Action 6: recorded only when the push carries it.
                    DJIBatteryReporter.remoteStatus(batteryByte: status.batteryByte)
                } else {
                    log("Status push of \(f.payload.count) bytes could not be decoded")
                }
            } else if f.cmdID == RSDK.idStatusText {
                if let text = DJIRemoteStatusText.parse(f.payload) {
                    remoteStatusText = text
                    lastStatusAt = Date()
                } else {
                    log("Text status push of \(f.payload.count) bytes is not in the documented shape")
                }
            }
        case .duml(let f):
            // Some bodies also send DUML frames on FFF4 during an R SDK session (DJI's Q&A); only the
            // battery push is used.
            if f.cmdSet == 0x0D, f.cmdID == 0x02, let battery = DJIBatteryPush.parse(f.payload) {
                pushedBatteryPercent = battery.percent
                DJIBatteryReporter.batteryPush(battery, path: "Bluetooth (remote link)")
            }
        }
    }

    nonisolated private static func isResponse(_ frame: DJIIncomingFrame, seq: UInt16) -> Bool {
        guard case .rsdk(let f) = frame else { return false }
        return f.isResponse && f.seq == seq
    }

    // MARK: Commands

    private func ready() throws -> DJIRemoteIdentity {
        guard phase == .connected, ble.purpose == .remote, let identity else { throw DJIRemoteError.notConnected }
        if sleepRequested || remoteStatus?.isAsleep == true { throw DJIRemoteError.asleep }
        return identity
    }

    /// Sends a command that wants an answer; returns the answer's payload, or nil if none came.
    private func command(_ set: UInt8, _ id: UInt8, payload: [UInt8], what: String, timeout: TimeInterval) async throws -> [UInt8]? {
        let requestSeq = nextSeq()
        let mark = ble.frameMark
        try await ble.send(RSDKFrame(cmdType: RSDKFrame.waitResult, seq: requestSeq, cmdSet: set, cmdID: id, payload: payload),
                           description: what)
        if case .rsdk(let reply)? = await ble.waitForFrame(after: mark, timeout: timeout, where: { Self.isResponse($0, seq: requestSeq) }) {
            log("\(what): answer \(DJIBytes.hex(reply.payload, limit: 16))")
            return reply.payload
        }
        log("\(what): no answer within \(Int(timeout)) s")
        return nil
    }

    private func run(_ name: String, _ body: () async throws -> String) async throws {
        busyAction = name
        defer { busyAction = nil }
        do {
            lastMessage = try await body()
        } catch {
            lastMessage = CameraError.userMessage(for: error, baseURL: nil)
            throw error
        }
    }

    private func expectOK(_ payload: [UInt8]?, what: String) throws -> String {
        guard let payload else { return "\(what): sent (no answer from the camera)" }
        guard let code = RSDK.returnCode(payload) else { return "\(what): sent" }
        if code != 0 { throw DJIRemoteError.cameraRefused(RSDK.describeReturnCode(code)) }
        return "\(what): done"
    }

    func pressShutter() async throws {
        try await run("Shutter") {
            _ = try ready()
            let answer = try await command(RSDK.setGeneral, RSDK.idKeyReport, payload: RSDK.keyShortPress(.record),
                                           what: "shutter key (short press)", timeout: 3)
            return try expectOK(answer, what: "Shutter")
        }
    }

    func startRecording() async throws {
        try await run("Start recording") {
            let identity = try ready()
            let answer = try await command(RSDK.setCamera, RSDK.idRecord, payload: RSDK.recordControl(deviceID: identity.deviceID, start: true),
                                           what: "record start", timeout: 5)
            return try expectOK(answer, what: "Start recording")
        }
    }

    func stopRecording() async throws {
        try await run("Stop recording") {
            let identity = try ready()
            let answer = try await command(RSDK.setCamera, RSDK.idRecord, payload: RSDK.recordControl(deviceID: identity.deviceID, start: false),
                                           what: "record stop", timeout: 5)
            return try expectOK(answer, what: "Stop recording")
        }
    }

    func switchMode(_ mode: DJICameraMode) async throws {
        try await run("Switch to \(mode.name)") {
            let identity = try ready()
            let answer = try await command(RSDK.setCamera, RSDK.idModeSwitch, payload: RSDK.modeSwitch(deviceID: identity.deviceID, mode: mode.rawValue),
                                           what: "mode switch to \(mode.name)", timeout: 3)
            if let answer, let code = RSDK.returnCode(answer), code != 0 {
                throw DJIRemoteError.cameraRefused(RSDK.describeReturnCode(code))
            }
            // An Action 5 Pro switches without answering (osmo-sync): the status decides.
            for _ in 0..<16 {
                if remoteStatus?.mode == mode.rawValue { return "Switched to \(mode.name)" }
                if remoteStatusText.map({ $0.modeName.uppercased().contains(mode.name.uppercased()) }) == true {
                    return "Switched to \(mode.name)"
                }
                try await Task.sleep(nanoseconds: 500_000_000)
            }
            return answer == nil ? "Mode switch sent; the camera neither answered nor reported the new mode" : "Mode switch accepted"
        }
    }

    func sleepCamera() async throws {
        try await run("Sleep") {
            _ = try ready()
            let answer = try await command(RSDK.setGeneral, RSDK.idPowerMode, payload: RSDK.sleepPayload, what: "sleep", timeout: 3)
            let text = try expectOK(answer, what: "Sleep")
            // DJI: send nothing more once the camera sleeps; it may still push a few frames.
            sleepRequested = true
            stopWatchdog()
            log("Sleep requested; nothing more is sent. Wake the camera with one of its buttons, then connect again.")
            return text
        }
    }
}
