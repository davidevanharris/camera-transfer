import Foundation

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
    /// The last QR code scanned for a camera (it holds the camera's Wi-Fi password: kept in the Keychain).
    static func cameraQRPayload(_ camera: CameraModel) -> String { "lastCameraQRPayload.\(camera.rawValue)" }
}

enum AppDefaults {
    static let ricohBaseURL = RicohClient.defaultBaseURL
    static let olympusBaseURL = OlympusClient.defaultBaseURL
    static let om5BaseURL = OlympusClient.defaultBaseURL
    static let djiBaseURL = DJIPaths.defaultBaseURL
    static let ftpPort = 2121
    static let ftpUsername = "camera"

    /// Registers defaults, moves secrets from UserDefaults to the Keychain, and generates a random FTP
    /// password on first run.
    static func registerAndPrepare(_ defaults: UserDefaults = .standard, store: SecretStore = .shared) {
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
        // Screenshot mode uses an in-memory store: it must not take the real values out of UserDefaults.
        if !SampleMode.isActive {
            for secret in secrets {
                secret.migrate(defaults: defaults, store: store)
            }
        }
        // A new password only when there is certainly none: a Keychain that cannot be read yet (before the
        // first unlock) must not lose the camera's saved password.
        let ftp = MigratingSecret(key: SettingsKey.ftpPassword)
        let unreadable: Bool
        if case .failed = store.read(SettingsKey.ftpPassword) { unreadable = true } else { unreadable = false }
        if (ftp.value(defaults: defaults, store: store) ?? "").isEmpty, !unreadable {
            ftp.set(randomPassword(), defaults: defaults, store: store)
        }
    }

    /// Secrets earlier versions kept in UserDefaults.
    static var secrets: [MigratingSecret] {
        [MigratingSecret(key: SettingsKey.ftpPassword)]
            + CameraModel.allCases.map { MigratingSecret(key: SettingsKey.cameraQRPayload($0)) }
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

    static func ftpPasswordValue(_ defaults: UserDefaults = .standard, store: SecretStore = .shared) -> String {
        MigratingSecret(key: SettingsKey.ftpPassword).value(defaults: defaults, store: store) ?? ""
    }

    static func setFTPPassword(_ value: String, defaults: UserDefaults = .standard, store: SecretStore = .shared) {
        MigratingSecret(key: SettingsKey.ftpPassword).set(value, defaults: defaults, store: store)
    }
}
