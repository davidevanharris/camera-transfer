import Foundation

/// Payload builders and parsers for DJI's official R SDK remote protocol (Osmo-GPS-Controller-Demo,
/// docs/protocol_data_segment.md). Written from that documentation; field notes from osmo-sync
/// (docs/PROTOCOL.md section 10) and Osmosis (both MIT License) where they report how a real camera
/// behaves. Pure: no CoreBluetooth.
enum RSDK {
    // Command sets and ids.
    static let setGeneral: UInt8 = 0x00
    static let setCamera: UInt8 = 0x1D
    static let idVersion: UInt8 = 0x00
    static let idKeyReport: UInt8 = 0x11
    static let idConnection: UInt8 = 0x19
    static let idPowerMode: UInt8 = 0x1A
    static let idStatusPush: UInt8 = 0x02
    static let idRecord: UInt8 = 0x03
    static let idModeSwitch: UInt8 = 0x04
    static let idSubscribe: UInt8 = 0x05
    static let idStatusText: UInt8 = 0x06

    /// device_id of an Osmo Action 6 in the camera's own connection request (DJI's table).
    static let action6DeviceID: UInt32 = 0xFF55

    enum VerifyMode: UInt8 {
        /// The camera decides from its saved history (known remote: no prompt).
        case reconnect = 0
        /// First pairing: the camera shows a confirmation prompt with the verify code.
        case pair = 1
        /// The camera's verdict, in its own request.
        case verdict = 2
    }

    /// Highest verify code; the camera shows it on screen (osmo-sync keeps it at 4 digits).
    static let maxVerifyData: UInt16 = 9999

    /// 0x00/0x19 connection request, 33 bytes: device id, MAC length + MAC padded to 16 bytes,
    /// firmware 0 (no upgrade prompts), connection index 0, verify mode, verify data, 4 reserved.
    static func connectionRequest(deviceID: UInt32, mac: [UInt8], verifyMode: VerifyMode, verifyData: UInt16) -> [UInt8] {
        var payload = DJIBytes.le32(deviceID)
        let macBytes = Array(mac.prefix(16))
        payload.append(UInt8(macBytes.count))
        payload.append(contentsOf: macBytes + [UInt8](repeating: 0, count: 16 - macBytes.count))
        payload.append(contentsOf: [0, 0, 0, 0])          // fw_version
        payload.append(0)                                 // conidx
        payload.append(verifyMode.rawValue)
        payload.append(contentsOf: DJIBytes.le16(min(verifyData, maxVerifyData)))
        payload.append(contentsOf: [0, 0, 0, 0])          // reserved
        return payload
    }

    /// A connection request as the camera sends it (verify mode 2 carries its verdict).
    struct ConnectionRequest: Equatable, Sendable {
        let deviceID: UInt32
        let verifyMode: UInt8
        let verifyData: UInt16

        /// verify_data 0 means the camera allows the connection.
        var approved: Bool { verifyMode == VerifyMode.verdict.rawValue && verifyData == 0 }
    }

    static func parseConnectionRequest(_ payload: [UInt8]) -> ConnectionRequest? {
        guard payload.count >= 29, let deviceID = DJIBytes.u32(payload, 0), let data = DJIBytes.u16(payload, 27) else {
            return nil
        }
        return ConnectionRequest(deviceID: deviceID, verifyMode: payload[26], verifyData: data)
    }

    /// The camera's response to our request: its device id and a return code (0 = OK).
    static func parseConnectionResponse(_ payload: [UInt8]) -> (deviceID: UInt32, returnCode: UInt8)? {
        guard payload.count >= 5, let deviceID = DJIBytes.u32(payload, 0) else { return nil }
        return (deviceID, payload[4])
    }

    /// Our answer to the camera's verdict request (sent as cmd_type 0x20 with the camera's sequence):
    /// our device id, return code 0, camera number 0 in the reserved bytes.
    static func connectionAck(deviceID: UInt32) -> [UInt8] {
        DJIBytes.le32(deviceID) + [0, 0, 0, 0, 0]
    }

    enum Key: UInt8 {
        /// Shutter / record button: capture or record while awake.
        case record = 0x01
        /// Quick-switch button.
        case quickSwitch = 0x02
        /// Snapshot button (meant for a sleeping camera, after DJI's wake broadcast).
        case snapshot = 0x03
    }

    /// 0x00/0x11 key report: a single short-press event.
    static func keyShortPress(_ key: Key) -> [UInt8] {
        [key.rawValue, 0x01, 0x00, 0x00]
    }

    /// 0x1D/0x03 record control: device id, 0 = start / 1 = stop, 4 reserved bytes.
    /// ASSUMPTION (from osmo-sync, verified on an Action 5 Pro): our own remote device id is accepted here.
    static func recordControl(deviceID: UInt32, start: Bool) -> [UInt8] {
        DJIBytes.le32(deviceID) + [start ? 0x00 : 0x01, 0, 0, 0, 0]
    }

    /// 0x1D/0x04 mode switch: device id, mode, and the reserved bytes DJI's example uses (01 47 39 36).
    static func modeSwitch(deviceID: UInt32, mode: UInt8) -> [UInt8] {
        DJIBytes.le32(deviceID) + [mode, 0x01, 0x47, 0x39, 0x36]
    }

    /// 0x00/0x1A power mode: 3 = sleep.
    static let sleepPayload: [UInt8] = [0x03]

    /// 0x1D/0x05 status subscription: periodic + on change (3), 2 Hz (20), 4 reserved bytes.
    static let subscribePayload: [UInt8] = [0x03, 0x14, 0, 0, 0, 0]

    /// Return code byte of a command response (0 = success).
    static func returnCode(_ payload: [UInt8]) -> UInt8? {
        payload.first
    }

    /// 0x00/0x00 version response: ack (u16), product id (16 bytes), then NUL-separated strings.
    static func parseVersion(_ payload: [UInt8]) -> String? {
        guard payload.count >= 18 else { return nil }
        let product = DJIBytes.ascii(Array(payload[2..<18])) ?? ""
        let rest = payload.dropFirst(18)
            .split(separator: 0)
            .compactMap { DJIBytes.ascii(Array($0)) }
            .filter { !$0.isEmpty }
        return ([product] + rest).filter { !$0.isEmpty }.joined(separator: " / ")
    }

    static func describeReturnCode(_ code: UInt8) -> String {
        switch code {
        case 0x00: return "OK"
        case 0x01: return "it didn\u{2019}t understand the command. Updating the camera may help"
        case 0x02: return "it can\u{2019}t do that right now. Try again in a moment"
        default: return String(format: "the camera answered with code 0x%02X", code)
        }
    }
}

/// Shooting modes as DJI's status push and mode switch number them.
enum DJICameraMode: UInt8, CaseIterable, Identifiable, Sendable {
    case slowMotion = 0x00
    case video = 0x01
    case timelapse = 0x02
    case photo = 0x05
    case hyperlapse = 0x0A
    case live = 0x1A
    case uvc = 0x23
    case superNight = 0x28
    case subjectTracking = 0x34

    var id: UInt8 { rawValue }

    /// Modes a remote may switch to (the ones osmo-sync allows; live streaming, webcam and
    /// subject tracking are left out).
    static let selectable: [DJICameraMode] = [.video, .photo, .slowMotion, .timelapse, .hyperlapse, .superNight]

    var name: String {
        switch self {
        case .slowMotion: return "Slow motion"
        case .video: return "Video"
        case .timelapse: return "Timelapse"
        case .photo: return "Photo"
        case .hyperlapse: return "Hyperlapse"
        case .live: return "Live streaming"
        case .uvc: return "Webcam (UVC)"
        case .superNight: return "SuperNight"
        case .subjectTracking: return "Subject tracking"
        }
    }

    static func name(of code: UInt8) -> String {
        DJICameraMode(rawValue: code)?.name ?? String(format: "mode 0x%02X", code)
    }
}

/// 0x1D/0x02 camera status push (38 bytes, DJI's table). An Osmo Action 6 reportedly never sends
/// this one and answers the subscription with a single 0x1D/0x06 instead (Osmosis, verified on an
/// Action 6), so every field here is optional in the UI.
struct DJIRemoteStatus: Equatable, Sendable {
    var mode: UInt8
    var state: UInt8
    var resolution: UInt8
    var fpsIndex: UInt8
    var stabilization: UInt8
    var recordSeconds: UInt16
    var remainingMB: UInt32
    var remainingPhotos: UInt32
    var remainingSeconds: UInt32
    var powerMode: UInt8
    var overheat: UInt8
    /// 0...100, or nil when the push has no battery byte or the byte is not a percentage (never
    /// clamped to 100).
    var batteryPercent: UInt8?
    /// The battery byte exactly as received (offset 37), nil when the push is too short to carry it.
    var batteryByte: UInt8?

    static let minimumLength = 37

    static func parse(_ payload: [UInt8]) -> DJIRemoteStatus? {
        guard payload.count >= minimumLength,
              let record = DJIBytes.u16(payload, 5),
              let capacity = DJIBytes.u32(payload, 15),
              let photos = DJIBytes.u32(payload, 19),
              let time = DJIBytes.u32(payload, 23) else { return nil }
        return DJIRemoteStatus(mode: payload[0], state: payload[1], resolution: payload[2], fpsIndex: payload[3],
                               stabilization: payload[4], recordSeconds: record, remainingMB: capacity,
                               remainingPhotos: photos, remainingSeconds: time, powerMode: payload[28],
                               overheat: payload[30],
                               batteryPercent: payload.count > 37 && payload[37] <= 100 ? payload[37] : nil,
                               batteryByte: payload.count > 37 ? payload[37] : nil)
    }

    var modeName: String { DJICameraMode.name(of: mode) }
    var isPhotoMode: Bool { mode == DJICameraMode.photo.rawValue }
    /// State 3 is "taking a photo or recording", 5 pre-recording.
    var isCapturing: Bool { state == 0x03 || state == 0x05 }
    var isRecording: Bool { isCapturing && !isPhotoMode }
    var isAsleep: Bool { powerMode == 0x03 }

    var stateName: String {
        switch state {
        case 0x00: return "screen off"
        case 0x01: return "live view"
        case 0x02: return "playback"
        case 0x03: return isPhotoMode ? "taking a photo" : "recording"
        case 0x05: return "pre-recording"
        default: return String(format: "state 0x%02X", state)
        }
    }

    var resolutionLabel: String? {
        if isPhotoMode {
            switch resolution {
            case 4: return "Photo L"
            case 3: return "Photo M"
            default: return nil
            }
        }
        switch resolution {
        case 10: return "1080p"
        case 16: return "4K 16:9"
        case 45: return "2.7K 16:9"
        case 66: return "1080p 9:16"
        case 67: return "2.7K 9:16"
        case 95: return "2.7K 4:3"
        case 103: return "4K 4:3"
        case 109: return "4K 9:16"
        default: return resolution == 0 ? nil : "resolution code \(resolution)"
        }
    }

    var frameRateLabel: String? {
        if isPhotoMode {
            return fpsIndex > 1 ? "burst of \(fpsIndex)" : nil
        }
        let fps: Int?
        switch fpsIndex {
        case 1: fps = 24
        case 2: fps = 25
        case 3: fps = 30
        case 4: fps = 48
        case 5: fps = 50
        case 6: fps = 60
        case 7: fps = 120
        case 8: fps = 240
        case 10: fps = 100
        case 19: fps = 200
        default: fps = nil
        }
        if mode == DJICameraMode.slowMotion.rawValue {
            // In slow motion the index is the slow-motion factor (DJI's note).
            return fpsIndex > 0 ? "\(fpsIndex)x slow motion" : nil
        }
        return fps.map { "\($0) fps" } ?? (fpsIndex == 0 ? nil : "fps code \(fpsIndex)")
    }

    var overheatText: String? {
        switch overheat {
        case 1: return "Warm: can still record"
        case 2: return "Too hot to record"
        case 3: return "Overheating: shutting down"
        default: return nil
        }
    }

    /// "1:05" or "1:02:03".
    static func clock(_ seconds: UInt32) -> String {
        let hours = Int(seconds / 3600)
        let minutes = Int((seconds % 3600) / 60)
        let secs = Int(seconds % 60)
        func two(_ value: Int) -> String { value < 10 ? "0\(value)" : "\(value)" }
        return hours > 0 ? "\(hours):\(two(minutes)):\(two(secs))" : "\(minutes):\(two(secs))"
    }
}

/// 0x1D/0x06 "new" status push: mode name and parameter line as the camera shows them (46 bytes:
/// `01 len name[21] 02 len param[21]`).
struct DJIRemoteStatusText: Equatable, Sendable {
    let modeName: String
    let parameters: String

    static func parse(_ payload: [UInt8]) -> DJIRemoteStatusText? {
        guard payload.count >= 25, payload[0] == 0x01, payload[23] == 0x02 else { return nil }
        let nameLength = min(Int(payload[1]), 21)
        let name = DJIBytes.ascii(Array(payload[2..<(2 + nameLength)])) ?? ""
        var parameters = ""
        if payload.count > 25 {
            let paramLength = min(Int(payload[24]), 21, payload.count - 25)
            parameters = DJIBytes.ascii(Array(payload[25..<(25 + paramLength)])) ?? ""
        }
        return DJIRemoteStatusText(modeName: name, parameters: parameters)
    }

    var label: String { parameters.isEmpty ? modeName : "\(modeName) - \(parameters)" }
}
