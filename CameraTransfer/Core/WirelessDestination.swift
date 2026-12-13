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

    /// Pure, for tests: the line on the camera page.
    static func line(_ destination: WirelessDestination, albumTitle: String?, folder: String) -> String {
        switch destination {
        case .photos:
            // Wi-Fi downloads also stay in the app's folder (CameraBrowserViewModel never removes them).
            if let albumTitle { return "Saved to Photos, album \u{201C}\(albumTitle)\u{201D}, and kept in this app" }
            return "Saved to Photos and kept in this app"
        case .appOnly:
            return "Saved in this app only (\(folder)), not in Photos"
        }
    }

    /// Pure, for tests: what happened after a download, saying where the files went.
    /// `addedToPhotos` is nil when the destination is this app only; `notAdded` counts files that were
    /// meant for Photos but stayed in the app (videos left out by an option, or failures).
    static func resultLine(saved: Int, requested: Int, cancelled: Bool, addedToPhotos: Int?, notAdded: Int,
                           albumTitle: String?, folder: String) -> String {
        func files(_ n: Int) -> String { n == 1 ? "1 file" : "\(n) files" }
        var parts: [String] = []
        if cancelled { parts.append("Stopped after \(saved) of \(requested) files.") }
        if let added = addedToPhotos {
            let place = albumTitle.map { "Photos, album \u{201C}\($0)\u{201D}" } ?? "Photos"
            parts.append("Saved \(added == 1 ? "1 item" : "\(added) items") to \(place).")
            if notAdded > 0 { parts.append("\(files(notAdded)) stayed in this app only (\(folder)).") }
        } else {
            parts.append("Saved \(files(saved)) in this app only (\(folder)). They are not in Photos.")
        }
        return parts.joined(separator: " ")
    }
}
