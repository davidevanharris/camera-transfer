import Foundation
import Photos
import CoreLocation

enum RawPairingError: LocalizedError {
    case noPlaceholder
    case noOriginalResource
    case sourceUnavailable(String)
    case photosNotAllowed
    /// The photo in Photos or the file read now does not look like the shot that was planned.
    case notSameShot(String)

    var errorDescription: String? {
        switch self {
        case .noPlaceholder:
            return "Photos did not return the new item."
        case .noOriginalResource:
            return "Could not read the original JPEG from Photos."
        case .sourceUnavailable(let name):
            return "\(name) could not be read from its source."
        case .photosNotAllowed:
            return "Adding to Photos is not allowed (Settings > Privacy & Security > Photos)."
        case .notSameShot(let name):
            return "Not replaced: could not confirm that \(name) is the same shot. Nothing was changed."
        }
    }
}

// MARK: - File sources

/// Copies a RAW or JPEG from wherever it lives to a local file the app owns.
protocol RawFileProvider: Sendable {
    func copy(_ source: RawSourceRef, to destination: URL) async throws
}

/// Files on a card or in a folder from the system folder picker. The caller keeps the folder's
/// security-scoped access open while the provider is in use.
struct FolderFileProvider: RawFileProvider {
    func copy(_ source: RawSourceRef, to destination: URL) async throws {
        guard case .file(let url) = source else {
            throw RawPairingError.sourceUnavailable(source.filename)
        }
        let fileManager = FileManager.default
        try fileManager.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        if fileManager.fileExists(atPath: destination.path) {
            try fileManager.removeItem(at: destination)
        }
        try fileManager.copyItem(at: url, to: destination)
    }
}

/// Files on a camera reached over Wi-Fi (Ricoh GR IV, OM System OM-3), downloaded with its `CameraClient`.
struct CameraFileProvider: RawFileProvider {
    let client: CameraClient

    func copy(_ source: RawSourceRef, to destination: URL) async throws {
        switch source {
        case .camera(_, let photo):
            try await client.download(photo, to: destination, progress: { _ in })
        case .file:
            try await FolderFileProvider().copy(source, to: destination)
        }
    }
}

// MARK: - Results

struct RawPairingProgress: Equatable, Sendable {
    var done: Int
    var total: Int
    var currentName: String
}

enum RawDeletionOutcome: Equatable, Sendable {
    case nothingToDelete
    /// `count` replaced field JPEGs were deleted (they stay in Recently Deleted for about 30 days).
    case deleted(count: Int)
    /// The user declined iOS's confirmation, or Photos refused. Everything was kept.
    case notDeleted(count: Int, reason: String)
    /// Replacements could not be confirmed, so nothing was deleted.
    case blocked(String)
}

struct RawPairingRunResult: Equatable, Sendable {
    var paired: [String] = []
    var importedNew: [String] = []
    var storedInApp: [String] = []
    var skippedEdited: [String] = []
    /// RAWs left out because the user deleted the field JPEG from Photos.
    var skippedDeleted: [String] = []
    /// iOS 27+: per extra (caption / keywords / rating), the RAWs whose photo did not get it carried over.
    var extrasNotCopied: [MetadataExtra: [String]] = [:]
    /// iOS 27+: field JPEGs kept because an extra could not be carried over (setting on).
    var keptForMetadata: [String] = []
    var failures: [String] = []
    var cancelled = false
    var deletion: RawDeletionOutcome = .nothingToDelete
}

// MARK: - Executor

/// Carries out a `RawPairingPlan`: creates RAW+JPEG items in Photos, copies RAWs into the app, and
/// deletes replaced field JPEGs in one request. Processes one RAW at a time through temporary files,
/// so memory use does not grow with the number of files.
@MainActor
final class RawPairingExecutor {
    static let rawOriginalsFolderName = "RAW Originals"

    private let linkStore: PhotoLinkStore
    private let documentsURL: URL
    private let fileManager = FileManager.default

    init(linkStore: PhotoLinkStore = .shared, documentsURL: URL = LibraryStore.shared.documentsURL) {
        self.linkStore = linkStore
        self.documentsURL = documentsURL
    }

    // MARK: Asset status (before planning)

    /// Looks up the tracked assets with PhotoKit (Limited or Full access; never add-only); returns an
    /// empty map otherwise. What "not found" means is decided by the planner from
    /// `PhotoLink.createdWithReadWrite`.
    static func assetStatus(for links: [PhotoLink]) -> [String: TrackedAssetStatus] {
        guard PhotoAccess.canReadOwnAssets, !links.isEmpty else { return [:] }
        let identifiers = Array(Set(links.map(\.localIdentifier)))
        var edited: [String: Bool] = [:]
        var start = 0
        while start < identifiers.count {
            let chunk = Array(identifiers[start..<min(start + 400, identifiers.count)])
            let result = PHAsset.fetchAssets(withLocalIdentifiers: chunk, options: nil)
            for index in 0..<result.count {
                let asset = result.object(at: index)
                edited[asset.localIdentifier] = asset.hasAdjustments
            }
            start += 400
        }
        var status: [String: TrackedAssetStatus] = [:]
        for link in links {
            if let isEdited = edited[link.localIdentifier] {
                status[link.localIdentifier] = isEdited ? .edited : .available
            } else {
                status[link.localIdentifier] = .notFound
            }
        }
        return status
    }

    // MARK: Run

    func run(plan: RawPairingPlan,
             provider: RawFileProvider,
             progress: (RawPairingProgress) -> Void,
             isCancelled: () -> Bool) async -> RawPairingRunResult {
        var result = RawPairingRunResult()
        if plan.options.mode == .pairInPhotos && !PhotoAccess.canReadOwnAssets {
            result.failures.append("Photos access changed since the plan was made. Scan again.")
            return result
        }
        recordDeletedByUser(plan)
        result.skippedDeleted = plan.entries(of: .deletedByUser).map(\.raw.filename)

        let work = plan.entries.filter {
            switch $0.action.kind {
            case .swap, .skipEdited, .importNew, .storeInApp: return true
            case .alreadyPaired, .ambiguous, .notImported, .deletedByUser: return false
            }
        }

        let needsPhotos = work.contains { $0.action.kind == .swap || $0.action.kind == .importNew }
        var canAddToPhotos = PhotoAccess.canReadOwnAssets
        if needsPhotos && !canAddToPhotos {
            canAddToPhotos = await PhotoExporter.requestAddOnlyAccess()
        }

        let tempRoot = fileManager.temporaryDirectory
            .appendingPathComponent("RawPairing-\(UUID().uuidString)", isDirectory: true)
        defer { try? fileManager.removeItem(at: tempRoot) }

        entries: for (index, entry) in work.enumerated() {
            if isCancelled() {
                result.cancelled = true
                break
            }
            progress(RawPairingProgress(done: index, total: work.count, currentName: entry.raw.filename))
            let entryDirectory = tempRoot.appendingPathComponent("\(index)", isDirectory: true)
            do {
                switch entry.action {
                case .swap(let link):
                    guard canAddToPhotos else { throw RawPairingError.photosNotAllowed }
                    try await swapAsset(entry.raw, link: link, options: plan.options,
                                        provider: provider, work: entryDirectory, result: &result)
                case .skipEdited(let link):
                    try await storeInApp(entry.raw, link: link, newState: .skippedEdited, provider: provider)
                    result.skippedEdited.append(entry.raw.filename)
                case .importNew:
                    guard canAddToPhotos else { throw RawPairingError.photosNotAllowed }
                    try await importNew(entry.raw, useRAWAsOriginal: plan.options.useRAWAsOriginal,
                                        provider: provider, work: entryDirectory)
                    result.importedNew.append(entry.raw.filename)
                case .storeInApp(let link, _):
                    try await storeInApp(entry.raw, link: link, newState: .rawStoredSeparately, provider: provider)
                    result.storedInApp.append(entry.raw.filename)
                case .alreadyPaired, .unmatchedAmbiguous, .notImported, .skipDeletedByUser:
                    break
                }
            } catch {
                if error is CancellationError {
                    result.cancelled = true
                    try? fileManager.removeItem(at: entryDirectory)
                    break entries
                }
                result.failures.append("\(entry.raw.filename): \(CameraError.userMessage(for: error, baseURL: nil))")
            }
            try? fileManager.removeItem(at: entryDirectory)
            if index % 25 == 24 { linkStore.flush() }
        }
        linkStore.flush()
        progress(RawPairingProgress(done: work.count, total: work.count, currentName: ""))

        // One deletion request for everything replaced, in this or an earlier run. Skipped when
        // cancelled; the "Remove replaced JPEGs" button offers it again.
        if !result.cancelled && plan.options.mode == .pairInPhotos {
            result.deletion = await deleteReplacedAssets()
        }
        return result
    }

    private func swapAsset(_ raw: RawCandidate,
                      link: PhotoLink,
                      options: RawPairingOptions,
                      provider: RawFileProvider,
                      work: URL,
                      result: inout RawPairingRunResult) async throws {
        let identifier = link.localIdentifier
        guard let asset = await RawPairingExecutor.offMain({
            PHAsset.fetchAssets(withLocalIdentifiers: [identifier], options: nil).firstObject
        }) else {
            // Not visible since planning. That does not prove a deletion (finding 7): keep the RAW
            // safe in the app and decide nothing for good.
            try await storeInApp(raw, link: link, newState: .rawStoredSeparately, provider: provider)
            result.storedInApp.append(raw.filename)
            return
        }
        if asset.hasAdjustments {
            // Edited in Photos since planning: never replace an edited photo.
            try await storeInApp(raw, link: link, newState: .skippedEdited, provider: provider)
            result.skippedEdited.append(raw.filename)
            return
        }
        // Identity before replacing (finding 6): the photo in Photos was taken when the RAW was.
        guard RawSwapGuard.assetMatches(creationDate: asset.creationDate, raw: raw.captureTime, tolerance: options.tolerance) else {
            throw RawPairingError.notSameShot(link.originalFilename)
        }

        let rawURL = work.appendingPathComponent("raw", isDirectory: true).appendingPathComponent(raw.filename)
        try await provider.copy(raw.source, to: rawURL)
        // And the file read now is the one that was scanned (a swapped card at the same path, finding 16).
        guard RawSwapGuard.copiedFileMatches(rawURL, raw: raw, tolerance: options.tolerance) else {
            throw RawPairingError.notSameShot(raw.filename)
        }

        let jpegURL: URL
        let jpegName: String
        if let sibling = raw.sibling {
            jpegURL = work.appendingPathComponent("jpeg", isDirectory: true).appendingPathComponent(sibling.filename)
            try await provider.copy(sibling, to: jpegURL)
            jpegName = sibling.filename
        } else {
            let name = link.originalFilename.isEmpty ? raw.stem + ".JPG" : link.originalFilename
            jpegURL = work.appendingPathComponent("jpeg", isDirectory: true).appendingPathComponent(name)
            // Off the main thread: listing resources can take minutes when Photos is busy (audit L7).
            let resources = await RawPairingExecutor.offMain { PHAssetResource.assetResources(for: asset) }
            guard let resource = resources.first(where: { $0.type == .photo })
                    ?? resources.first(where: { $0.type == .fullSizePhoto }) else {
                throw RawPairingError.noOriginalResource
            }
            try await RawPairingExecutor.writeResource(resource, to: jpegURL)
            jpegName = resource.originalFilename.isEmpty ? name : resource.originalFilename
        }

        // iOS 27+: caption, keywords and rating travel too. Earlier systems: unchanged (no API).
        var extras: CarriedMetadata?
        if #available(iOS 27, *) {
            extras = PhotoMetadataIO.read(asset)
        }
        let copied = CopiedMetadata(isFavorite: asset.isFavorite, isHidden: asset.isHidden,
                                    location: asset.location, creationDate: asset.creationDate,
                                    extras: extras)
        let newIdentifier = try await RawPairingExecutor.createPair(jpeg: jpegURL, jpegName: jpegName,
                                                                    raw: rawURL, rawName: raw.filename,
                                                                    copying: copied,
                                                                    useRAWAsOriginal: options.useRAWAsOriginal)

        // Check what actually arrived on the new item; never lose a failure silently.
        var missing: Set<MetadataExtra> = []
        if #available(iOS 27, *), let extras, !extras.isEmpty {
            missing = MetadataCarryOver.missing(expected: extras, actual: PhotoMetadataIO.read(localIdentifier: newIdentifier))
        }
        for extra in missing {
            result.extrasNotCopied[extra, default: []].append(raw.filename)
        }
        if MetadataCarryOver.decision(missing: missing, keepWhenMissing: options.requireMetadata) == .keepFieldJPEG {
            // Treat like an edited photo: the field JPEG stays, the RAW goes to RAW Originals, and the
            // new copy is removed with the next (single) deletion request.
            try await storeInApp(raw, link: link, newState: .keptForMetadata, provider: provider, localCopy: rawURL)
            linkStore.update(id: link.id, save: false) { record in
                if !record.rollbackIdentifiers.contains(newIdentifier) {
                    record.rollbackIdentifiers.append(newIdentifier)
                }
            }
            linkStore.flush()
            result.keptForMetadata.append(raw.filename)
            return
        }

        let oldIdentifier = link.localIdentifier
        let readWrite = PhotoAccess.canReadOwnAssets
        linkStore.update(id: link.id, save: false) { record in
            if !record.replacedIdentifiers.contains(oldIdentifier) {
                record.replacedIdentifiers.append(oldIdentifier)
            }
            record.localIdentifier = newIdentifier
            record.state = .paired
            record.rawFilename = raw.filename
            record.createdWithReadWrite = readWrite
        }
        linkStore.flush()
        result.paired.append(raw.filename)
    }

    private func importNew(_ raw: RawCandidate, useRAWAsOriginal: Bool, provider: RawFileProvider, work: URL) async throws {
        let rawURL = work.appendingPathComponent("raw", isDirectory: true).appendingPathComponent(raw.filename)
        try await provider.copy(raw.source, to: rawURL)
        var jpegURL: URL?
        if let sibling = raw.sibling {
            let url = work.appendingPathComponent("jpeg", isDirectory: true).appendingPathComponent(sibling.filename)
            do {
                try await provider.copy(sibling, to: url)
                jpegURL = url
            } catch {
                if error is CancellationError { throw error }
                // Add the RAW on its own rather than failing.
                jpegURL = nil
            }
        }
        let newIdentifier = try await RawPairingExecutor.createPair(jpeg: jpegURL, jpegName: raw.sibling?.filename,
                                                                    raw: rawURL, rawName: raw.filename, copying: nil,
                                                                    useRAWAsOriginal: useRAWAsOriginal)
        linkStore.add(PhotoLink(localIdentifier: newIdentifier,
                                camera: raw.identifiedCamera,
                                originalFilename: jpegURL == nil ? raw.filename : (raw.sibling?.filename ?? raw.filename),
                                captureTime: raw.captureTime,
                                state: .paired,
                                createdWithReadWrite: PhotoAccess.canReadOwnAssets,
                                rawFilename: raw.filename,
                                cameraSerial: raw.serial), save: true)
    }

    private func markDeletedByUser(_ link: PhotoLink) {
        linkStore.update(id: link.id, save: false) { record in
            record.state = .deletedByUser
        }
    }

    /// Persists "the user deleted this field JPEG" for every such entry in `plan`, so later runs skip
    /// those shots without looking them up again.
    func recordDeletedByUser(_ plan: RawPairingPlan) {
        var changed = false
        for entry in plan.entries {
            if case .skipDeletedByUser(let link) = entry.action, link.state != .deletedByUser {
                markDeletedByUser(link)
                changed = true
            }
        }
        if changed { linkStore.flush() }
    }

    // MARK: Photos

    /// What is carried over from the replaced field JPEG.
    struct CopiedMetadata: @unchecked Sendable {
        var isFavorite: Bool
        var isHidden: Bool
        var location: CLLocation?
        var creationDate: Date?
        /// Caption, keywords, rating (iOS 27+; nil on earlier systems).
        var extras: CarriedMetadata?
    }

    /// Creates one asset holding the JPEG (`.photo`) and the RAW (`.alternatePhoto`), or the RAW alone
    /// as `.photo`, from file URLs (never loaded into memory). Copies `copying` onto the new asset.
    /// On iOS 27+ the original of a RAW+JPEG item is set explicitly: the JPEG, or the RAW if
    /// `useRAWAsOriginal`. Nonisolated: Photos runs the change block on its own queue.
    nonisolated static func createPair(jpeg: URL?, jpegName: String?, raw: URL, rawName: String,
                                       copying: CopiedMetadata?, useRAWAsOriginal: Bool) async throws -> String {
        let box = CreatedAssetBox()
        let album = try? await PhotoAlbums.resolveTarget()
        try await PHPhotoLibrary.shared().performChanges {
            let request = PHAssetCreationRequest.forAsset()
            let rawOptions = PHAssetResourceCreationOptions()
            rawOptions.shouldMoveFile = false
            rawOptions.originalFilename = rawName
            if let jpeg {
                let jpegOptions = PHAssetResourceCreationOptions()
                jpegOptions.shouldMoveFile = false
                jpegOptions.originalFilename = jpegName ?? jpeg.lastPathComponent
                request.addResource(with: .photo, fileURL: jpeg, options: jpegOptions)
                request.addResource(with: .alternatePhoto, fileURL: raw, options: rawOptions)
                if #available(iOS 27, *) {
                    // Only valid for RAW+JPEG items (an error on single-resource assets).
                    PhotoMetadataIO.setOriginal(of: request, useRAW: useRAWAsOriginal)
                }
            } else {
                request.addResource(with: .photo, fileURL: raw, options: rawOptions)
            }
            if let copying {
                request.isFavorite = copying.isFavorite
                request.isHidden = copying.isHidden
                request.location = copying.location
                if let creationDate = copying.creationDate {
                    request.creationDate = creationDate
                }
                if #available(iOS 27, *), let extras = copying.extras {
                    PhotoMetadataIO.apply(extras, to: request)
                }
                // Time zone: PHAssetChangeRequest.timeZone exists only from iOS 27.3, which the CI SDK
                // (Xcode 27.2) does not include yet. TODO: copy extendedMetadata.timeZone there.
            }
            box.localIdentifier = request.placeholderForCreatedAsset?.localIdentifier
            if let album, let placeholder = request.placeholderForCreatedAsset,
               let albumRequest = PHAssetCollectionChangeRequest(for: album) {
                albumRequest.addAssets([placeholder] as NSArray)
            }
        }
        guard let identifier = box.localIdentifier else { throw RawPairingError.noPlaceholder }
        // Read back (the shared check): the new item must exist with the photo and, for a pair, the
        // RAW. A field JPEG is never scheduled for deletion on the strength of an unconfirmed pair.
        let expectation = PhotosExpectation(kind: .photo, hasAlternateRAW: jpeg != nil, rawName: rawName)
        let check = PhotosVerifier.check(["pair": (asset: identifier, expect: expectation)], reader: LivePhotosReader())["pair"]
        if case .notKept(let reason)? = check { throw PhotosNotKeptError(reason: reason) }
        return identifier
    }

    /// Streams a Photos resource to `url` (may download it from iCloud first).
    nonisolated static func writeResource(_ resource: PHAssetResource, to url: URL) async throws {
        let fileManager = FileManager.default
        try fileManager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if fileManager.fileExists(atPath: url.path) {
            try fileManager.removeItem(at: url)
        }
        let options = PHAssetResourceRequestOptions()
        // Never make Photos download from iCloud unless the user allowed it in Settings.
        options.isNetworkAccessAllowed = PhotoAccess.allowsICloudDownloads()
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            PHAssetResourceManager.default().writeData(for: resource, toFile: url, options: options) { error in
                if let error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume()
                }
            }
        }
    }

    /// Adds each new item to the user albums its old item is in (albums the app may change; shared
    /// albums cannot be changed by apps).
    nonisolated static func copyAlbumMembership(_ pairs: [(String, String)]) async throws {
        try await PHPhotoLibrary.shared().performChanges {
            for (old, new) in pairs {
                guard let oldAsset = PHAsset.fetchAssets(withLocalIdentifiers: [old], options: nil).firstObject,
                      let newAsset = PHAsset.fetchAssets(withLocalIdentifiers: [new], options: nil).firstObject else { continue }
                let albums = PHAssetCollection.fetchAssetCollectionsContaining(oldAsset, with: .album, options: nil)
                albums.enumerateObjects { album, _, _ in
                    guard album.canPerform(.addContent), let request = PHAssetCollectionChangeRequest(for: album) else { return }
                    request.addAssets([newAsset] as NSArray)
                }
            }
        }
    }

    /// Edited / Favorite flags of the assets that exist, by local identifier.
    struct AssetFlags: Equatable, Sendable {
        var hasAdjustments: Bool
        var isFavorite: Bool
    }

    nonisolated static func assetFlags(_ identifiers: [String]) -> [String: AssetFlags] {
        guard !identifiers.isEmpty else { return [:] }
        var flags: [String: AssetFlags] = [:]
        PHAsset.fetchAssets(withLocalIdentifiers: identifiers, options: nil).enumerateObjects { asset, _, _ in
            flags[asset.localIdentifier] = AssetFlags(hasAdjustments: asset.hasAdjustments, isFavorite: asset.isFavorite)
        }
        return flags
    }

    /// Runs a PhotoKit read on a background queue, so a slow Photos library never freezes the UI
    /// (audit L7: resource listings have been seen to stall for minutes).
    nonisolated static func offMain<T>(_ body: @escaping () -> T) async -> T {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async { continuation.resume(returning: body()) }
        }
    }

    /// One delete request for all `identifiers` (iOS shows one confirmation).
    nonisolated static func deleteAssets(_ identifiers: [String]) async throws {
        try await PHPhotoLibrary.shared().performChanges {
            let assets = PHAsset.fetchAssets(withLocalIdentifiers: identifiers, options: nil)
            PHAssetChangeRequest.deleteAssets(assets)
        }
    }

    /// Deletes every field JPEG that has been replaced (in this or an earlier run) in a single request,
    /// so iOS asks once. Only identifiers recorded in `PhotoLinkStore` are used, and only when the
    /// replacing RAW+JPEG item can be found in Photos.
    func deleteReplacedAssets() async -> RawDeletionOutcome {
        let links = linkStore.linksWithPendingDeletion()
        guard !links.isEmpty else { return .nothingToDelete }
        guard PhotoAccess.canReadOwnAssets else {
            return .blocked("Turn on RAW pairing (with Limited or Full Photos access) to remove the replaced JPEGs.")
        }

        // PhotoKit reads off the main thread (audit L7).
        let replacementIDs = links.map(\.localIdentifier)
        let replacements = await RawPairingExecutor.offMain { RawPairingExecutor.assetFlags(replacementIDs) }
        let existingReplacements = Set(replacements.keys)
        var owner: [String: String] = [:]  // asset id to delete -> link id
        var replacementFor: [String: String] = [:]  // replaced JPEG -> the RAW+JPEG item that replaces it
        for link in links where link.state == .paired && existingReplacements.contains(link.localIdentifier) {
            for old in link.replacedIdentifiers {
                owner[old] = link.id
                replacementFor[old] = link.localIdentifier
            }
        }
        // Unwanted RAW+JPEG copies (the field JPEG was kept): created by the app, safe to remove.
        for link in links {
            for copy in link.rollbackIdentifiers {
                owner[copy] = link.id
            }
        }
        guard !owner.isEmpty else {
            return .blocked("The new RAW+JPEG items could not be found in Photos, so the old JPEGs were kept.")
        }

        let oldIDs = Array(owner.keys)
        let oldAssets = await RawPairingExecutor.offMain { RawPairingExecutor.assetFlags(oldIDs) }
        let favoriteReplacements = Set(replacements.filter { $0.value.isFavorite }.keys)
        // Re-checked now, also for JPEGs replaced in an earlier run (finding 15): one edited or
        // favourited since is never deleted; it stays beside its RAW+JPEG item.
        let split = RawReplacedCheck.split(found: oldAssets, replacementFor: replacementFor,
                                           favoriteReplacements: favoriteReplacements)
        let present = split.delete
        let changedSince = split.keep
        for old in changedSince {
            if let linkID = owner[old] { forget(old, in: linkID) }
        }
        // Already gone (deleted by the user): just forget them.
        for (old, linkID) in owner where !present.contains(old) {
            forget(old, in: linkID)
        }
        linkStore.flush()
        guard !present.isEmpty else { return .deleted(count: 0) }

        // The RAW+JPEG item joins every album the old JPEG is in before it goes (finding 15).
        let albumPairs = present.compactMap { old in replacementFor[old].map { (old, $0) } }
        if !albumPairs.isEmpty {
            do {
                try await RawPairingExecutor.copyAlbumMembership(albumPairs)
            } catch {
                return .notDeleted(count: present.count, reason: "Their albums could not be copied to the RAW+JPEG items, so nothing was deleted: \(error.localizedDescription)")
            }
        }

        do {
            try await RawPairingExecutor.deleteAssets(Array(present))
        } catch {
            return .notDeleted(count: present.count, reason: error.localizedDescription)
        }
        for old in present {
            if let linkID = owner[old] {
                forget(old, in: linkID)
            }
        }
        linkStore.flush()
        return .deleted(count: present.count)
    }

    private func forget(_ identifier: String, in linkID: String) {
        linkStore.update(id: linkID, save: false) { record in
            record.replacedIdentifiers.removeAll { $0 == identifier }
            record.rollbackIdentifiers.removeAll { $0 == identifier }
        }
    }

    // MARK: App folder

    /// Copies the RAW to `Documents/RAW Originals/<Camera>/` (visible in the Files app). A file with the
    /// same name and size already there is reused.
    /// `localCopy`: an already downloaded copy of the RAW, used instead of fetching it again.
    private func storeInApp(_ raw: RawCandidate, link: PhotoLink?, newState: PhotoLinkState,
                            provider: RawFileProvider, localCopy: URL? = nil) async throws {
        let cameraFolder = (link?.camera ?? raw.camera)?.folderName ?? "Other"
        let folder = documentsURL
            .appendingPathComponent(RawPairingExecutor.rawOriginalsFolderName, isDirectory: true)
            .appendingPathComponent(cameraFolder, isDirectory: true)
        try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
        // Copied first, then compared: a file of the same name and size already there is reused only
        // when it holds the same bytes (another body's or another year's shot is kept beside it).
        let incoming = folder.appendingPathComponent(".incoming-\(UUID().uuidString)")
        defer { try? fileManager.removeItem(at: incoming) }
        if let localCopy {
            try fileManager.copyItem(at: localCopy, to: incoming)
        } else {
            try await provider.copy(raw.source, to: incoming)
        }
        let destination = uniqueDestination(in: folder, filename: LibraryStore.sanitize(raw.filename, fallback: "raw"), sameAs: incoming)
        if !fileManager.fileExists(atPath: destination.path) {
            try fileManager.moveItem(at: incoming, to: destination)
        }
        let relative = RawPairingExecutor.rawOriginalsFolderName + "/" + cameraFolder + "/" + destination.lastPathComponent
        if let link {
            linkStore.update(id: link.id, save: false) { record in
                // Never downgrade a record that is already paired in Photos.
                if record.state != .paired {
                    record.state = newState
                }
                record.storedRAWPath = relative
                if record.rawFilename == nil {
                    record.rawFilename = raw.filename
                }
            }
        }
    }

    /// The existing file if it holds the same bytes as `incoming` (already stored), otherwise a free
    /// "name (n).ext".
    private func uniqueDestination(in folder: URL, filename: String, sameAs incoming: URL) -> URL {
        let base = (filename as NSString).deletingPathExtension
        let ext = (filename as NSString).pathExtension
        var candidate = folder.appendingPathComponent(filename)
        var counter = 2
        while fileManager.fileExists(atPath: candidate.path) {
            if FolderImportDestination.sameContents(candidate, incoming) {
                return candidate
            }
            candidate = folder.appendingPathComponent(ext.isEmpty ? "\(base) (\(counter))" : "\(base) (\(counter)).\(ext)")
            counter += 1
        }
        return candidate
    }
}

// MARK: - iOS 27 metadata (thin PhotoKit layer)

/// Reads and writes caption, keywords and star rating. Verified against Apple's documentation:
/// PHAsset.extendedMetadata (PHAssetExtendedMetadata.caption / .keywords), PHAsset.rating,
/// PHAssetChangeRequest.caption / addKeyword(_:) / rating, PHAssetCreationRequest.originalResourceChoice.
@available(iOS 27, *)
enum PhotoMetadataIO {
    static func read(_ asset: PHAsset) -> CarriedMetadata {
        let metadata = asset.extendedMetadata
        return CarriedMetadata(caption: metadata.caption, keywords: metadata.keywords, stars: stars(asset.rating))
    }

    /// nil when the asset cannot be fetched.
    static func read(localIdentifier: String) -> CarriedMetadata? {
        guard let asset = PHAsset.fetchAssets(withLocalIdentifiers: [localIdentifier], options: nil).firstObject else {
            return nil
        }
        return read(asset)
    }

    static func apply(_ metadata: CarriedMetadata, to request: PHAssetChangeRequest) {
        if let caption = metadata.normalizedCaption {
            request.caption = caption
        }
        for keyword in metadata.keywords {
            request.addKeyword(keyword)
        }
        if metadata.stars != 0 {
            request.rating = rating(stars: metadata.stars)
        }
    }

    static func setOriginal(of request: PHAssetCreationRequest, useRAW: Bool) {
        request.originalResourceChoice = useRAW ? .raw : .compressed
    }

    static func stars(_ rating: PHAsset.Rating) -> Int {
        switch rating {
        case .unset: return 0
        case .one: return 1
        case .two: return 2
        case .three: return 3
        case .four: return 4
        case .five: return 5
        @unknown default: return 0
        }
    }

    static func rating(stars: Int) -> PHAsset.Rating {
        switch stars {
        case 1: return .one
        case 2: return .two
        case 3: return .three
        case 4: return .four
        case 5: return .five
        default: return .unset
        }
    }
}

// MARK: - Identity checks before a swap

/// Pure checks made right before a field JPEG is replaced (finding 6 and 16).
enum RawSwapGuard {
    /// Whether the asset's creation date (a real instant) is the RAW's capture time (the camera's
    /// zone-less clock): equal within the tolerance once the time-zone offset (whole hours, or
    /// quarter hours for zones like +5:30) is taken out. Unknown on either side: no.
    static func assetMatches(creationDate: Date?, raw: CaptureTime?, tolerance: TimeInterval) -> Bool {
        guard let creationDate, let raw else { return false }
        let allowed = raw.isApproximate ? max(tolerance, RawPairing.approximateTolerance) : tolerance
        let difference = abs(creationDate.timeIntervalSince(raw.date))
        if difference <= allowed { return true }
        guard difference <= 14 * 3600 + allowed else { return false }
        let remainder = difference.truncatingRemainder(dividingBy: 900)
        return remainder <= allowed || 900 - remainder <= allowed
    }

    /// Whether a RAW just copied from its source is the scanned one: same size when the scan knew
    /// it, and the same capture time when the scan read a precise one.
    static func copiedFileMatches(_ url: URL, raw: RawCandidate, tolerance: TimeInterval,
                                  readTime: (URL) -> CaptureTime? = CaptureTimeReader.read) -> Bool {
        if let expected = raw.size, expected > 0 {
            guard let size = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.size] as? NSNumber,
                  size.int64Value == expected else { return false }
        }
        if let expected = raw.captureTime, !expected.isApproximate,
           let now = readTime(url), !now.isApproximate {
            return abs(now.date.timeIntervalSince(expected.date)) <= tolerance
        }
        return true
    }
}

/// Whether a replaced field JPEG may still be deleted (finding 15): not when it was edited since, or
/// made a favourite that its RAW+JPEG item is not.
enum RawReplacedCheck {
    static func mayDelete(edited: Bool, favorite: Bool, replacementFavorite: Bool) -> Bool {
        if edited { return false }
        if favorite && !replacementFavorite { return false }
        return true
    }

    /// Of the old items found in Photos now (`found`), the ones that may go and the ones kept for good.
    /// `replacementFor`: replaced field JPEG -> its RAW+JPEG item; any other id is a RAW+JPEG copy made
    /// when the field JPEG was kept (a rollback copy).
    static func split(found: [String: RawPairingExecutor.AssetFlags], replacementFor: [String: String],
                      favoriteReplacements: Set<String>) -> (delete: Set<String>, keep: Set<String>) {
        var delete: Set<String> = []
        var keep: Set<String> = []
        for (identifier, flags) in found {
            if let replacement = replacementFor[identifier] {
                if !mayDelete(edited: flags.hasAdjustments, favorite: flags.isFavorite,
                              replacementFavorite: favoriteReplacements.contains(replacement)) {
                    keep.insert(identifier)
                    continue
                }
            } else if flags.hasAdjustments {
                // A copy the app made, edited since by the person: their edit is never deleted. (Its
                // favourite flag was carried over from the field JPEG, so that alone says nothing.)
                keep.insert(identifier)
                continue
            }
            delete.insert(identifier)
        }
        return (delete, keep)
    }
}
