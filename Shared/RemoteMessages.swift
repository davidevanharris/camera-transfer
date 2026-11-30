import Foundation

// Types shared by the iPhone app and the Apple Watch app.
// This folder is compiled into both targets, so it must only use Foundation.

/// The cameras the remote can drive. Raw values match `CameraModel` in the iPhone app.
enum RemoteCameraID: String, Codable, CaseIterable, Identifiable, Sendable {
    case sony
    case olympus
    case ricoh

    var id: String { rawValue }

    var shortName: String {
        switch self {
        case .sony: return "A7CR"
        case .olympus: return "OM-3"
        case .ricoh: return "GR IV"
        }
    }
}

/// A camera setting the remote can show and, when the camera allows it, change.
enum RemoteSettingKind: String, Codable, CaseIterable, Identifiable, Sendable {
    case shootingMode
    case aperture
    case shutterSpeed
    case iso
    case exposureCompensation
    case whiteBalance
    case focusMode
    case driveMode

    var id: String { rawValue }

    var title: String {
        switch self {
        case .shootingMode: return "Mode"
        case .aperture: return "Aperture"
        case .shutterSpeed: return "Shutter"
        case .iso: return "ISO"
        case .exposureCompensation: return "Exp. comp."
        case .whiteBalance: return "White balance"
        case .focusMode: return "Focus"
        case .driveMode: return "Drive"
        }
    }

    /// Short label for the Watch.
    var watchTitle: String {
        switch self {
        case .shootingMode: return "Mode"
        case .aperture: return "f"
        case .shutterSpeed: return "Tv"
        case .iso: return "ISO"
        case .exposureCompensation: return "EV"
        case .whiteBalance: return "WB"
        case .focusMode: return "AF"
        case .driveMode: return "Drive"
        }
    }
}

struct RemoteSetting: Codable, Equatable, Identifiable, Sendable {
    var kind: RemoteSettingKind
    /// The value as the camera reports it, ready to display ("F2.8", "1/250", "ISO 400", "+0.3").
    var value: String
    /// Values the camera says it accepts right now, in display order. Empty when unknown.
    var options: [String]
    /// False when the camera reports the setting as read-only in its current mode (or always).
    var isWritable: Bool

    var id: RemoteSettingKind { kind }

    init(kind: RemoteSettingKind, value: String, options: [String] = [], isWritable: Bool = true) {
        self.kind = kind
        self.value = value
        self.options = options
        self.isWritable = isWritable
    }

    /// The option `steps` places away from the current value, or nil at either end or when options are unknown.
    func stepped(by steps: Int) -> String? {
        guard let index = options.firstIndex(of: value) else { return nil }
        let target = index + steps
        guard options.indices.contains(target) else { return nil }
        return options[target]
    }
}

/// What a given camera driver can do. Shown to the user so missing features are explained, not hidden.
struct RemoteCapabilities: OptionSet, Codable, Hashable, Sendable {
    let rawValue: Int

    init(rawValue: Int) {
        self.rawValue = rawValue
    }

    static let shutter = RemoteCapabilities(rawValue: 1 << 0)
    static let halfPress = RemoteCapabilities(rawValue: 1 << 1)
    static let video = RemoteCapabilities(rawValue: 1 << 2)
    static let liveView = RemoteCapabilities(rawValue: 1 << 3)
    static let settings = RemoteCapabilities(rawValue: 1 << 4)
    static let touchFocus = RemoteCapabilities(rawValue: 1 << 5)
}

enum RemoteConnectionState: String, Codable, Sendable {
    case disconnected
    case connecting
    case connected
    case failed
}

/// Everything the Watch needs to draw its screen. The iPhone sends a fresh one after every change.
struct RemoteSnapshot: Codable, Equatable, Sendable {
    var camera: RemoteCameraID
    var connection: RemoteConnectionState
    /// One line for the user ("Connected over Bluetooth", "Could not reach 192.168.0.10").
    var statusText: String
    var capabilities: RemoteCapabilities
    var isRecording: Bool
    var isBusy: Bool
    var settings: [RemoteSetting]
    var batteryPercent: Int?
    var shotCount: Int

    init(camera: RemoteCameraID,
         connection: RemoteConnectionState = .disconnected,
         statusText: String = "Not connected",
         capabilities: RemoteCapabilities = [],
         isRecording: Bool = false,
         isBusy: Bool = false,
         settings: [RemoteSetting] = [],
         batteryPercent: Int? = nil,
         shotCount: Int = 0) {
        self.camera = camera
        self.connection = connection
        self.statusText = statusText
        self.capabilities = capabilities
        self.isRecording = isRecording
        self.isBusy = isBusy
        self.settings = settings
        self.batteryPercent = batteryPercent
        self.shotCount = shotCount
    }

    func setting(_ kind: RemoteSettingKind) -> RemoteSetting? {
        settings.first { $0.kind == kind }
    }
}

/// A request from the Watch (or the iPhone's own UI) to the remote session.
enum RemoteCommand: Codable, Equatable, Sendable {
    case selectCamera(RemoteCameraID)
    case connect
    case disconnect
    case takePicture
    case halfPress(Bool)
    case toggleRecording
    case setSetting(RemoteSettingKind, String)
    /// Move a setting up or down its option list (Watch Digital Crown and +/- buttons).
    case stepSetting(RemoteSettingKind, Int)
    case refreshSettings
    case requestSnapshot
    /// The Watch asks for (or stops) small preview frames.
    case setWatchPreview(Bool)
}

/// Dictionary keys and encoding for WatchConnectivity messages. Payloads are JSON so both sides can evolve.
enum RemoteWire {
    static let commandKey = "cmd"
    static let snapshotKey = "snapshot"
    static let previewKey = "preview"
    static let errorKey = "error"

    static func encode<T: Encodable>(_ value: T) -> Data? {
        try? JSONEncoder().encode(value)
    }

    static func decode<T: Decodable>(_ type: T.Type, from data: Data?) -> T? {
        guard let data else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }

    static func message(for command: RemoteCommand) -> [String: Any] {
        guard let data = encode(command) else { return [:] }
        return [commandKey: data]
    }

    static func command(from message: [String: Any]) -> RemoteCommand? {
        decode(RemoteCommand.self, from: message[commandKey] as? Data)
    }

    static func snapshot(from message: [String: Any]) -> RemoteSnapshot? {
        decode(RemoteSnapshot.self, from: message[snapshotKey] as? Data)
    }
}
