import Foundation

/// The OM-3 and OM-5 speak the same Wi-Fi protocol at the same default address, so the app checks
/// which body answered before it saves anything under a camera's identity. This keeps the two
/// cameras' folders, download indexes, auto-transfer baselines and Photos records apart.
enum CameraIdentity {
    static let lastOlympusFamilyKey = "lastConnectedOlympusFamilyCamera"

    /// Which Olympus-family camera a reported model name ("OM-5", "OM-3", ...) is, if recognisable.
    static func recognized(reportedModel: String) -> CameraModel? {
        let normalized = reportedModel.uppercased().replacingOccurrences(of: " ", with: "")
        if normalized.contains("OM-5") || normalized.contains("OM5") { return .om5 }
        if normalized.contains("OM-3") || normalized.contains("OM3") { return .olympus }
        return nil
    }

    /// Whether files from a camera reporting `reportedModel` may be stored as `camera`.
    /// Recognised names must match. Unrecognised names are accepted only for the Olympus-family camera
    /// the user connected to last by hand (the OM-3 when there is none, as before the OM-5 existed).
    static func accepts(_ camera: CameraModel, reportedModel: String, lastConnected: CameraModel?) -> Bool {
        guard camera.route == .olympusWiFi else { return true }
        if let recognized = recognized(reportedModel: reportedModel) {
            return recognized == camera
        }
        return (lastConnected ?? .olympus) == camera
    }

    static func lastConnected(_ defaults: UserDefaults = .standard) -> CameraModel? {
        defaults.string(forKey: lastOlympusFamilyKey).flatMap(CameraModel.init(rawValue:))
    }

    static func setLastConnected(_ camera: CameraModel, _ defaults: UserDefaults = .standard) {
        guard camera.route == .olympusWiFi else { return }
        defaults.set(camera.rawValue, forKey: lastOlympusFamilyKey)
    }

    static func mismatchMessage(expected camera: CameraModel, reportedModel: String) -> String {
        if let other = recognized(reportedModel: reportedModel), other != camera {
            return "This camera reports itself as \(reportedModel), not the \(camera.shortName). Open \(other.shortName) in the Cameras tab instead, so the two cameras' files stay apart."
        }
        return "Could not confirm that the camera answering (\(reportedModel)) is the \(camera.shortName). Connect to it once from its own screen with Connect."
    }
}
