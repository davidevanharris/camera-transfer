import Foundation

/// Where photos downloaded from a Wi-Fi camera go: to Photos (the default for new users) or only into
/// the app's own folder. An existing user's earlier setting is never changed silently: they are asked
/// once, and until they answer the earlier behaviour stays.
enum WirelessDestination: String, Sendable {
    case photos
    case appOnly

    /// Set once the person (or a fresh install) has decided.
    static let chosenKey = "wirelessDestinationChosen"

    struct Resolution: Equatable, Sendable {
        var destination: WirelessDestination
        /// Ask once before the next download.
        var needsAsk: Bool
    }

    /// Pure, for tests.
    /// - Parameters:
    ///   - chosen: the person (or first launch) already decided.
    ///   - storedAddToPhotos: the saved "add to Photos" switch, nil when never saved.
    ///   - isExistingUser: the app was used before this choice existed (downloads or settings on record).
    static func resolve(chosen: Bool, storedAddToPhotos: Bool?, isExistingUser: Bool) -> Resolution {
        if chosen { return Resolution(destination: (storedAddToPhotos ?? true) ? .photos : .appOnly, needsAsk: false) }
        if isExistingUser {
            // Keep what they had until they answer.
            return Resolution(destination: (storedAddToPhotos ?? false) ? .photos : .appOnly,
                              needsAsk: storedAddToPhotos != true)
        }
        return Resolution(destination: .photos, needsAsk: false)
    }

    /// Whether this device has used the app before (a stored switch, downloads or an opened camera).
    static func isExistingUser(_ defaults: UserDefaults = .standard, library: LibraryStore = .shared) -> Bool {
        if defaults.persistentDomain(forName: Bundle.main.bundleIdentifier ?? "")?[SettingsKey.exportAfterDownload] != nil { return true }
        if defaults.string(forKey: SettingsKey.lastOpenedCamera)?.isEmpty == false { return true }
        return CameraModel.allCases.contains { !library.downloadedIDs(for: $0).isEmpty }
    }

    static func storedAddToPhotos(_ defaults: UserDefaults = .standard) -> Bool? {
        defaults.persistentDomain(forName: Bundle.main.bundleIdentifier ?? "")?[SettingsKey.exportAfterDownload] as? Bool
    }

    /// The current choice. A new install is settled to Photos on the first call.
    static func current(_ defaults: UserDefaults = .standard) -> Resolution {
        let chosen = defaults.bool(forKey: chosenKey)
        let resolution = resolve(chosen: chosen, storedAddToPhotos: storedAddToPhotos(defaults),
                                 isExistingUser: chosen ? true : isExistingUser(defaults))
        if !chosen && !resolution.needsAsk {
            choose(resolution.destination, defaults)
        }
        return resolution
    }

    /// The person's choice (from the camera page or Settings).
    static func choose(_ destination: WirelessDestination, _ defaults: UserDefaults = .standard) {
        defaults.set(destination == .photos, forKey: SettingsKey.exportAfterDownload)
        defaults.set(true, forKey: chosenKey)
    }

    // MARK: Videos (DJI Osmo Action 6)

    static func videosKey(_ camera: CameraModel) -> String { "wirelessVideosToPhotos.\(camera.rawValue)" }

    /// Pure: whether videos from a camera go to Photos; nil when the person has not been asked yet.
    /// Only the DJI asks (its videos are large); the other cameras' videos follow the destination.
    static func videosChoice(camera: CameraModel, stored: Bool?, legacyOption: Bool) -> Bool? {
        guard camera == .djiAction6 else { return true }
        if let stored { return stored }
        return legacyOption ? true : nil
    }

    static func videosChoice(_ camera: CameraModel, _ defaults: UserDefaults = .standard) -> Bool? {
        videosChoice(camera: camera, stored: defaults.object(forKey: videosKey(camera)) as? Bool,
                     legacyOption: ImportOptions.load(defaults).addWiFiVideosToPhotos)
    }

    static func videosToPhotos(_ camera: CameraModel, _ defaults: UserDefaults = .standard) -> Bool {
        videosChoice(camera, defaults) ?? false
    }

    static func setVideosToPhotos(_ on: Bool, camera: CameraModel, _ defaults: UserDefaults = .standard) {
        defaults.set(on, forKey: videosKey(camera))
    }

    /// The plan for a download from `camera` now.
    static func plan(for camera: CameraModel, _ defaults: UserDefaults = .standard) -> WirelessPlan {
        WirelessPlan(destination: current(defaults).destination, videosToPhotos: videosToPhotos(camera, defaults))
    }

    // MARK: Wording

    /// Pure, for tests: the short line on the camera page ("Goes to Photos. A copy stays in this
    /// app."). The menu behind it has the details; add-only access does not change where files go
    /// (a copy stays in this app either way), so it is not repeated here.
    static func line(_ destination: WirelessDestination, camera: CameraModel, videosToPhotos: Bool,
                     albumTitle: String?, addOnly: Bool) -> String {
        switch destination {
        case .appOnly:
            return "Kept in this app only, not in Photos."
        case .photos:
            let album = albumTitle.map { ", album \u{201C}\($0)\u{201D}" } ?? ""
            if videosToPhotos || camera != .djiAction6 {
                return "Goes to Photos\(album). A copy stays in this app."
            }
            return "Photos go to Photos\(album). Videos stay in this app."
        }
    }

    /// What the progress row says for the file being downloaded.
    static func progressVerb(destination: WirelessDestination, goesToPhotos: Bool) -> String {
        destination == .photos && goesToPhotos ? "Downloading and adding to Photos" : "Downloading"
    }
}
