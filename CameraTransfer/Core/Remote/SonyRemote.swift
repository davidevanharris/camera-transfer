import Foundation

/// Placeholder until the protocol research is in. Replaced in the next commit.
actor SonyRemote: CameraRemote {
    nonisolated let camera: RemoteCameraID = .sony
    init() {}

    var capabilities: RemoteCapabilities { [] }

    func connect(log: @escaping @Sendable (String) -> Void) async throws {
        throw RemoteError.unsupported("Remote control")
    }

    func disconnect() async {}

    func takePicture() async throws {
        throw RemoteError.unsupported("Shutter")
    }
}
