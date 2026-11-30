import Foundation

/// Placeholder until the protocol research is in. Replaced in the next commit.
actor OlympusRemote: CameraRemote {
    nonisolated let camera: RemoteCameraID = .olympus
    let baseURL: URL
    init(baseURL: URL) { self.baseURL = baseURL }

    var capabilities: RemoteCapabilities { [] }

    func connect(log: @escaping @Sendable (String) -> Void) async throws {
        throw RemoteError.unsupported("Remote control")
    }

    func disconnect() async {}

    func takePicture() async throws {
        throw RemoteError.unsupported("Shutter")
    }
}
