import Foundation
import CoreGraphics

/// One camera's remote-control driver. Each camera speaks a different protocol (Sony: Bluetooth
/// remote + PTP/IP, OM System: HTTP + RTP live view, Ricoh: HTTP + MJPEG live view), but the UI and the
/// Watch only ever talk to this protocol. Drivers are actors, so calls are serialised per camera.
protocol CameraRemote: Sendable {
    var camera: RemoteCameraID { get }
    /// What this driver can do once connected. May grow after `connect` (e.g. live view found).
    var capabilities: RemoteCapabilities { get async }

    func connect(log: @escaping @Sendable (String) -> Void) async throws
    /// Best effort. Never throws. Should leave the camera ready for file transfer again.
    func disconnect() async

    func takePicture() async throws
    /// Focus half-press (true) and release (false).
    func halfPress(_ pressed: Bool) async throws
    func startRecording() async throws
    func stopRecording() async throws
    func readSettings() async throws -> [RemoteSetting]
    func setSetting(_ kind: RemoteSettingKind, to value: String) async throws
    /// Focus at a point in the live view, x and y from 0 to 1 (top-left origin).
    func focus(at point: CGPoint) async throws
    /// JPEG frames for live view. The stream ends when live view stops or the camera disconnects.
    func liveViewFrames() async throws -> AsyncThrowingStream<Data, Error>
    func batteryPercent() async -> Int?
}

extension CameraRemote {
    func halfPress(_ pressed: Bool) async throws { throw RemoteError.unsupported("Half-press focus") }
    func startRecording() async throws { throw RemoteError.unsupported("Video recording") }
    func stopRecording() async throws { throw RemoteError.unsupported("Video recording") }
    func readSettings() async throws -> [RemoteSetting] { [] }
    func setSetting(_ kind: RemoteSettingKind, to value: String) async throws {
        throw RemoteError.unsupported("Changing \(kind.title)")
    }
    func focus(at point: CGPoint) async throws { throw RemoteError.unsupported("Touch focus") }
    func liveViewFrames() async throws -> AsyncThrowingStream<Data, Error> {
        throw RemoteError.unsupported("Live view")
    }
    func batteryPercent() async -> Int? { nil }
}

enum RemoteError: LocalizedError, Equatable {
    case unsupported(String)
    case notConnected
    case rejected(String)
    case protocolError(String)
    case timeout(String)

    var errorDescription: String? {
        switch self {
        case .unsupported(let feature):
            return "\(feature) is not available for this camera yet."
        case .notConnected:
            return "Not connected to the camera. Tap Connect first."
        case .rejected(let detail):
            return "The camera refused: \(detail)"
        case .protocolError(let detail):
            return "Unexpected reply from the camera: \(detail)"
        case .timeout(let step):
            return "The camera did not answer in time (\(step))."
        }
    }
}

extension RemoteCameraID {
    var cameraModel: CameraModel {
        switch self {
        case .sony: return .sony
        case .olympus: return .olympus
        case .ricoh: return .ricoh
        }
    }

    var displayName: String { cameraModel.displayName }
}
