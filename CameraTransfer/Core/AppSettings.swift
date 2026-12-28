import Foundation
#if canImport(UIKit)
import UIKit
#endif

/// UserDefaults keys shared by @AppStorage in views and by non-view code.
enum SettingsKey {
    static let ricohBaseURL = "ricohBaseURL"
    /// OM-3 (kept from the single-Olympus layout so existing settings carry over).
    static let olympusBaseURL = "olympusBaseURL"
    static let om5BaseURL = "om5BaseURL"
    /// DJI Osmo Action 6 camera address on its own Wi-Fi (HTTP and the UDP datalink).
    static let djiBaseURL = "djiBaseURL"
    /// The camera whose screen was open last (reopened on launch).
    static let lastOpenedCamera = "lastOpenedCamera"
    static let ftpPort = "ftpPort"
    static let ftpUsername = "ftpUsername"
    static let ftpPassword = "ftpPassword"
    static let exportAfterDownload = "exportAfterDownload"
    /// RAW catch-up: replace field JPEGs in Photos with RAW+JPEG pairs (needs read-write Photos access).
    static let rawPairingEnabled = "rawPairingEnabled"
    /// RAW catch-up: also add RAWs that have no field JPEG as new items.
    static let rawPairingImportUnmatched = "rawPairingImportUnmatched"
    /// RAW catch-up: bookmark of the last folder / card that was scanned.
    static let rawPairingFolderBookmark = "rawPairingFolderBookmark"
    /// iOS 27+: keep the field JPEG if its caption, keywords or rating can't be carried over (default on).
    static let rawPairingRequireMetadata = "rawPairingRequireMetadata"
    /// iOS 27+: make the RAW (instead of the JPEG) the original of new RAW+JPEG items (default off).
    static let rawPairingUseRAWAsOriginal = "rawPairingUseRAWAsOriginal"
    /// "Add only" (default) or "Full library (offline)"; see PhotoAccess.
    static let photoAccessMode = "photoAccessMode"
    /// Let Photos download iCloud originals when a feature needs full-resolution data (default off).
    static let allowICloudOriginals = "allowICloudOriginals"
    /// Album for new Photos items (Full library access only).
    static let importAlbumEnabled = "importAlbumEnabled"
    static let importAlbumIdentifier = "importAlbumIdentifier"
    static let importAlbumTitle = "importAlbumTitle"
    /// Bookmark of the folder last picked as an import source.
    static let importFolderBookmark = "importFolderBookmark"
}

enum AppDefaults {
    static let ricohBaseURL = RicohClient.defaultBaseURL
    static let olympusBaseURL = OlympusClient.defaultBaseURL
    static let om5BaseURL = OlympusClient.defaultBaseURL
    static let djiBaseURL = DJIPaths.defaultBaseURL
    static let ftpPort = 2121
    static let ftpUsername = "camera"

    /// Whether the app's stored settings can be read now. Before the phone is first unlocked after it starts (a
    /// launch in the background), UserDefaults reads come back empty: an FTP password that "is not there" then is
    /// not missing, and writing a new one would replace the one the camera has.
    nonisolated(unsafe) static var protectedDataAvailable: () -> Bool = {
        #if canImport(UIKit)
        if Thread.isMainThread {
            return MainActor.assumeIsolated { UIApplication.shared.isProtectedDataAvailable }
        }
        #endif
        return true
    }

    /// Registers defaults and generates a random FTP password on first run.
    static func registerAndPrepare(_ defaults: UserDefaults = .standard) {
        defaults.register(defaults: [
            SettingsKey.ricohBaseURL: ricohBaseURL,
            SettingsKey.olympusBaseURL: olympusBaseURL,
            SettingsKey.om5BaseURL: om5BaseURL,
            SettingsKey.djiBaseURL: djiBaseURL,
            SettingsKey.ftpPort: ftpPort,
            SettingsKey.ftpUsername: ftpUsername,
            SettingsKey.exportAfterDownload: false,
            SettingsKey.rawPairingEnabled: false,
            SettingsKey.rawPairingImportUnmatched: true,
            SettingsKey.rawPairingRequireMetadata: true,
            SettingsKey.rawPairingUseRAWAsOriginal: false,
            SettingsKey.photoAccessMode: PhotoAccessMode.addOnly.rawValue,
            SettingsKey.allowICloudOriginals: false,
            SettingsKey.importAlbumEnabled: true
        ])
        prepareFTPPassword(defaults)
    }

    /// A new FTP password only when there is truly none (never while the stored settings cannot be read).
    static func prepareFTPPassword(_ defaults: UserDefaults = .standard) {
        let existing = defaults.string(forKey: SettingsKey.ftpPassword) ?? ""
        if existing.isEmpty, protectedDataAvailable() {
            defaults.set(randomPassword(), forKey: SettingsKey.ftpPassword)
        }
    }

    /// Easy-to-type random password (no look-alike characters).
    static func randomPassword(length: Int = 10) -> String {
        let alphabet = Array("abcdefghjkmnpqrstuvwxyz23456789")
        var generator = SystemRandomNumberGenerator()
        var result = ""
        for _ in 0..<max(6, length) {
            if let character = alphabet.randomElement(using: &generator) {
                result.append(character)
            }
        }
        return result
    }

    /// UserDefaults key of a Wi-Fi camera's base URL (nil for cameras without one).
    static func baseURLKey(for camera: CameraModel) -> String? {
        switch camera {
        case .ricoh: return SettingsKey.ricohBaseURL
        case .olympus: return SettingsKey.olympusBaseURL
        case .om5: return SettingsKey.om5BaseURL
        case .djiAction6: return SettingsKey.djiBaseURL
        case .sony: return nil
        }
    }

    static func defaultBaseURL(for camera: CameraModel) -> String? {
        switch camera {
        case .ricoh: return ricohBaseURL
        case .olympus: return olympusBaseURL
        case .om5: return om5BaseURL
        case .djiAction6: return djiBaseURL
        case .sony: return nil
        }
    }

    static func baseURL(for camera: CameraModel, defaults: UserDefaults = .standard) -> URL? {
        switch camera {
        case .ricoh:
            return CameraHTTP.parseBaseURL(defaults.string(forKey: SettingsKey.ricohBaseURL) ?? ricohBaseURL)
        case .olympus:
            return CameraHTTP.parseBaseURL(defaults.string(forKey: SettingsKey.olympusBaseURL) ?? olympusBaseURL)
        case .om5:
            return CameraHTTP.parseBaseURL(defaults.string(forKey: SettingsKey.om5BaseURL) ?? om5BaseURL)
        case .djiAction6:
            return CameraHTTP.parseBaseURL(defaults.string(forKey: SettingsKey.djiBaseURL) ?? djiBaseURL)
        case .sony:
            return nil
        }
    }

    static func ftpPortValue(_ defaults: UserDefaults = .standard) -> Int {
        let value = defaults.integer(forKey: SettingsKey.ftpPort)
        return value == 0 ? ftpPort : value
    }

    static func ftpUsernameValue(_ defaults: UserDefaults = .standard) -> String {
        let value = (defaults.string(forKey: SettingsKey.ftpUsername) ?? "").trimmingCharacters(in: .whitespaces)
        return value.isEmpty ? ftpUsername : value
    }

    static func ftpPasswordValue(_ defaults: UserDefaults = .standard) -> String {
        // Made now when the launch could not read the settings (see `protectedDataAvailable`).
        prepareFTPPassword(defaults)
        return defaults.string(forKey: SettingsKey.ftpPassword) ?? ""
    }
}
