import Foundation

/// Creates the remote-control driver for a camera.
enum RemoteFactory {
    static func make(_ camera: RemoteCameraID) -> any CameraRemote {
        switch camera {
        case .sony:
            return SonyRemote()
        case .olympus:
            return OlympusRemote(baseURL: AppDefaults.baseURL(for: .olympus) ?? URL(string: OlympusClient.defaultBaseURL)!)
        case .ricoh:
            return RicohRemote(baseURL: AppDefaults.baseURL(for: .ricoh) ?? URL(string: RicohClient.defaultBaseURL)!)
        }
    }
}
