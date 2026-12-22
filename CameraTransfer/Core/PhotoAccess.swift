import Foundation
import Photos

/// The user's chosen level of Photos access for the whole app.
enum PhotoAccessMode: String, CaseIterable, Identifiable, Sendable {
    /// Default: the app only adds. Nothing reads the library (RAW pairing aside, if turned on).
    case addOnly
    /// The user granted the whole library: albums and "already in Photos" detection work.
    case fullLibrary

    var id: String { rawValue }

    var label: String {
        switch self {
        case .addOnly: return "Add to Photos only"
        case .fullLibrary: return "Full access to Photos"
        }
    }
}

/// The one place every feature asks "what may I do with the Photos library?".
///
/// - Add only: add new items (PhotoKit add-only authorization). No reading, no albums.
/// - Limited (read-write, Limited Access): additionally read and change the items this app created
///   (PhotoKit adds an app's own creations to its limited selection). User albums can be neither
///   created nor fetched with Limited access (Apple: "Delivering an Enhanced Privacy Experience in
///   Your Photos App"), so albums and whole-library duplicate detection are unavailable.
/// - Full (read-write, Full Access, mode "Full library"): albums and the whole-library index.
enum PhotoAccess {
    static func readWriteStatus() -> PHAuthorizationStatus {
        PHPhotoLibrary.authorizationStatus(for: .readWrite)
    }

    static func mode(_ defaults: UserDefaults = .standard) -> PhotoAccessMode {
        PhotoAccessMode(rawValue: defaults.string(forKey: SettingsKey.photoAccessMode) ?? "") ?? .addOnly
    }

    static func setMode(_ mode: PhotoAccessMode, _ defaults: UserDefaults = .standard) {
        defaults.set(mode.rawValue, forKey: SettingsKey.photoAccessMode)
    }

    /// The app may read (at least its own) assets: Limited or Full read-write access.
    static var canReadOwnAssets: Bool {
        let status = readWriteStatus()
        return status == .limited || status == .authorized
    }

    /// Full library features are on: the user chose "Full library" and iOS granted Full Access.
    static func hasFullLibrary(_ defaults: UserDefaults = .standard) -> Bool {
        capabilities(mode: mode(defaults), status: readWriteStatus()).fullLibrary
    }

    struct Capabilities: Equatable, Sendable {
        var add: Bool
        var readOwnAssets: Bool
        var albums: Bool
        var libraryIndex: Bool
        var fullLibrary: Bool { albums && libraryIndex }
    }

    /// Pure: what a mode and an authorization status allow.
    static func capabilities(mode: PhotoAccessMode, status: PHAuthorizationStatus, addOnlyStatus: PHAuthorizationStatus? = nil) -> Capabilities {
        let readWrite = status == .authorized || status == .limited
        let full = mode == .fullLibrary && status == .authorized
        let addOnly = addOnlyStatus.map { $0 == .authorized || $0 == .limited } ?? true
        return Capabilities(add: readWrite || addOnly, readOwnAssets: readWrite, albums: full, libraryIndex: full)
    }

    /// Whether imports can go into an album, and if not, what would make it possible.
    enum AlbumAvailability: Equatable, Sendable {
        /// Full library mode and iOS Full Access: albums work.
        case available
        /// iOS already granted Full Access, but the app is set to Add only: one tap (the user's
        /// choice) switches the app to Full library.
        case needsFullLibraryMode
        /// iOS has not been asked yet: switching needs the iOS permission request.
        case needsPermission
        /// iOS granted Limited Access, which cannot list or create albums.
        case limitedByIOS
        /// iOS access was refused or is restricted: only iOS Settings can change it.
        case deniedByIOS
    }

    /// Pure: album availability for a mode and a read-write authorization status.
    static func albumAvailability(mode: PhotoAccessMode, status: PHAuthorizationStatus) -> AlbumAvailability {
        if capabilities(mode: mode, status: status).albums { return .available }
        switch status {
        case .authorized: return .needsFullLibraryMode
        case .notDetermined: return .needsPermission
        case .limited: return .limitedByIOS
        default: return .deniedByIOS
        }
    }

    static func albumAvailability(_ defaults: UserDefaults = .standard) -> AlbumAvailability {
        albumAvailability(mode: mode(defaults), status: readWriteStatus())
    }

    /// Features that do not work in the current state, in plain words (empty when all work).
    static func unavailableFeatures(mode: PhotoAccessMode, status: PHAuthorizationStatus) -> [String] {
        guard mode == .fullLibrary else { return [] }
        switch status {
        case .authorized: return []
        case .limited:
            return ["Import albums (iOS does not let apps with Limited Access create or list albums)",
                    "\"Already in Photos\" detection across your whole library"]
        default:
            return ["Import albums", "\"Already in Photos\" detection", "RAW pairing"]
        }
    }

    static func statusText(_ status: PHAuthorizationStatus) -> String {
        switch status {
        case .authorized: return "Full Access"
        case .limited: return "Limited Access"
        case .denied: return "Not allowed (add-only may still be allowed)"
        case .restricted: return "Restricted"
        case .notDetermined: return "Not asked yet"
        @unknown default: return "Unknown"
        }
    }

    static func addOnlyStatusText() -> String {
        switch PHPhotoLibrary.authorizationStatus(for: .addOnly) {
        case .authorized, .limited: return "Allowed"
        case .denied: return "Not allowed"
        case .restricted: return "Restricted"
        case .notDetermined: return "Not asked yet"
        @unknown default: return "Unknown"
        }
    }

    static func requestReadWrite() async -> PHAuthorizationStatus {
        await PHPhotoLibrary.requestAuthorization(for: .readWrite)
    }

    /// Only for features that need full-resolution data that may be in iCloud only. Off by default:
    /// the app never makes Photos download from iCloud on its own.
    static func allowsICloudDownloads(_ defaults: UserDefaults = .standard) -> Bool {
        defaults.bool(forKey: SettingsKey.allowICloudOriginals)
    }

    /// Pair in Photos when the setting is on and the app can read its own assets (Limited or Full).
    static func rawPairingMode(_ defaults: UserDefaults = .standard) -> RawPairingMode {
        defaults.bool(forKey: SettingsKey.rawPairingEnabled) && canReadOwnAssets ? .pairInPhotos : .storeInApp
    }
}

// MARK: - Albums (Full library only)

struct PhotoAlbumInfo: Identifiable, Hashable, Sendable {
    let id: String
    let title: String
    /// Folder path ("Trips / 2026"), empty at the top level.
    let folderPath: String
}

enum PhotoAlbums {
    /// The default album of earlier builds. Kept when it already exists on the device, so imports don't
    /// start a second album; otherwise the default is named after the app ("Photo Super App Imports").
    static let legacyDefaultTitle = "Multi-Camera Transfer Imports"

    /// Pure, for tests: the default album title.
    static func defaultAlbumTitle(legacyAlbumExists: Bool, displayName: String) -> String {
        legacyAlbumExists ? legacyDefaultTitle : "\(displayName) Imports"
    }

    /// The default album title on this device (looks for the earlier album only with Full library access;
    /// without it no album is used at all).
    static var defaultTitle: String {
        defaultAlbumTitle(legacyAlbumExists: legacyAlbumExists(), displayName: AppIdentity.displayName)
    }

    /// Whether a user album with the earlier default title exists (needs Full library access).
    static func legacyAlbumExists() -> Bool {
        guard PhotoAccess.hasFullLibrary() else { return false }
        var found = false
        PHAssetCollection.fetchAssetCollections(with: .album, subtype: .albumRegular, options: nil).enumerateObjects { album, _, stop in
            if album.localizedTitle == legacyDefaultTitle {
                found = true
                stop.pointee = true
            }
        }
        return found
    }

    /// Add new items to an album (default on; only effective with Full library access).
    static func isEnabled(_ defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: SettingsKey.importAlbumEnabled) as? Bool ?? true
    }

    static func chosenTitle(_ defaults: UserDefaults = .standard) -> String {
        let title = (defaults.string(forKey: SettingsKey.importAlbumTitle) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return title.isEmpty ? defaultTitle : title
    }

    static func choose(id: String?, title: String, _ defaults: UserDefaults = .standard) {
        defaults.set(id, forKey: SettingsKey.importAlbumIdentifier)
        defaults.set(title, forKey: SettingsKey.importAlbumTitle)
    }

    /// User albums, with their folder path; walks the folder hierarchy from the top level.
    static func list() -> [PhotoAlbumInfo] {
        guard PhotoAccess.hasFullLibrary() else { return [] }
        var result: [PhotoAlbumInfo] = []
        func walk(_ collections: PHFetchResult<PHCollection>, path: [String]) {
            collections.enumerateObjects { collection, _, _ in
                if let album = collection as? PHAssetCollection {
                    if album.assetCollectionType == .album && album.canPerform(.addContent) {
                        result.append(PhotoAlbumInfo(id: album.localIdentifier,
                                                     title: album.localizedTitle ?? "Untitled",
                                                     folderPath: path.joined(separator: " / ")))
                    }
                } else if let folder = collection as? PHCollectionList {
                    walk(PHCollection.fetchCollections(in: folder, options: nil), path: path + [folder.localizedTitle ?? "Folder"])
                }
            }
        }
        walk(PHCollectionList.fetchTopLevelUserCollections(with: nil), path: [])
        return result.sorted { ($0.folderPath, $0.title) < ($1.folderPath, $1.title) }
    }

    /// The album new items go into, or nil (album off, or no Full library access). Looks it up by the
    /// stored identifier first, then by exact title, and creates it only if neither finds it.
    static func resolveTarget(_ defaults: UserDefaults = .standard) async throws -> PHAssetCollection? {
        guard isEnabled(defaults), PhotoAccess.hasFullLibrary(defaults) else { return nil }
        if let identifier = defaults.string(forKey: SettingsKey.importAlbumIdentifier),
           let album = PHAssetCollection.fetchAssetCollections(withLocalIdentifiers: [identifier], options: nil).firstObject {
            return album
        }
        let title = chosenTitle(defaults)
        let albums = PHAssetCollection.fetchAssetCollections(with: .album, subtype: .albumRegular, options: nil)
        var found: PHAssetCollection?
        albums.enumerateObjects { album, _, stop in
            if album.localizedTitle == title {
                found = album
                stop.pointee = true
            }
        }
        if let found {
            choose(id: found.localIdentifier, title: title, defaults)
            return found
        }
        let box = CreatedAssetBox()
        try await PHPhotoLibrary.shared().performChanges {
            let request = PHAssetCollectionChangeRequest.creationRequestForAssetCollection(withTitle: title)
            box.localIdentifier = request.placeholderForCreatedAssetCollection.localIdentifier
        }
        guard let identifier = box.localIdentifier,
              let created = PHAssetCollection.fetchAssetCollections(withLocalIdentifiers: [identifier], options: nil).firstObject else {
            return nil
        }
        choose(id: identifier, title: title, defaults)
        return created
    }

    /// The album an import should use, with the reason when the wanted album could not be used
    /// (never silently: the summary says "Added to Photos, but not to album X").
    struct Target: @unchecked Sendable {
        var album: PHAssetCollection?
        /// The album title wanted by the settings (nil: albums off or not available with this access).
        var wantedTitle: String?
        var problem: String?
        /// The title actually used.
        var usedTitle: String? { album == nil ? nil : (album?.localizedTitle ?? wantedTitle) }
    }

    static func resolveForImport(_ defaults: UserDefaults = .standard) async -> Target {
        guard isEnabled(defaults), PhotoAccess.hasFullLibrary(defaults) else { return Target() }
        let wanted = chosenTitle(defaults)
        do {
            if let album = try await resolveTarget(defaults) {
                if !album.canPerform(.addContent) {
                    return Target(album: nil, wantedTitle: wanted, problem: "Photos does not allow adding to that album.")
                }
                return Target(album: album, wantedTitle: wanted, problem: nil)
            }
            return Target(album: nil, wantedTitle: wanted, problem: "the album could not be found or created.")
        } catch {
            ImportLog.shared.append("Album \u{201C}\(wanted)\u{201D} could not be used: \(error.localizedDescription)")
            return Target(album: nil, wantedTitle: wanted, problem: error.localizedDescription)
        }
    }

    /// Adds items already in Photos to an album (the retry after "not added to album X").
    static func addExisting(_ identifiers: [String], toAlbumID albumID: String) async throws -> Int {
        guard !identifiers.isEmpty,
              let album = PHAssetCollection.fetchAssetCollections(withLocalIdentifiers: [albumID], options: nil).firstObject else {
            throw PhotoExportError.albumUnavailable
        }
        let assets = PHAsset.fetchAssets(withLocalIdentifiers: identifiers, options: nil)
        guard assets.count > 0 else { return 0 }
        try await PHPhotoLibrary.shared().performChanges {
            PHAssetCollectionChangeRequest(for: album)?.addAssets(assets)
        }
        return LivePhotosReader().members(ofAlbum: albumID, among: identifiers).count
    }

    /// The album identifier for a title the settings use (for retries).
    static func storedAlbumID(_ defaults: UserDefaults = .standard) -> String? {
        defaults.string(forKey: SettingsKey.importAlbumIdentifier)
    }

    /// Creates a new album by name (from the picker) and makes it the choice.
    static func create(title: String) async throws -> PhotoAlbumInfo? {
        guard PhotoAccess.hasFullLibrary() else { return nil }
        let box = CreatedAssetBox()
        try await PHPhotoLibrary.shared().performChanges {
            let request = PHAssetCollectionChangeRequest.creationRequestForAssetCollection(withTitle: title)
            box.localIdentifier = request.placeholderForCreatedAssetCollection.localIdentifier
        }
        guard let identifier = box.localIdentifier else { return nil }
        choose(id: identifier, title: title)
        return PhotoAlbumInfo(id: identifier, title: title, folderPath: "")
    }
}
