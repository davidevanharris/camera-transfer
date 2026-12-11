import Foundation
import Photos
import CoreLocation

enum RawPairingError: LocalizedError {
    case noPlaceholder
    case noOriginalResource
    case sourceUnavailable(String)
    case photosNotAllowed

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
    var markedMissing: [String] = []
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

    /// Looks up the tracked assets with PhotoKit. Needs read-write access; returns an empty map (all
    /// "not fetchable") without it.
    static func assetStatus(for links: [PhotoLink]) -> [String: TrackedAssetStatus] {
        guard PhotoLibraryAccess.hasReadWriteAccess, !links.isEmpty else { return [:] }
        let fullAccess = PhotoLibraryAccess.readWriteStatus() == .authorized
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
            } else if fullAccess || link.createdWithReadWrite {
                // ASSUMPTION (device-only): an asset the app created with read-write access stays in its
                // limited selection, so not finding it means the user deleted it.
                status[link.localIdentifier] = .missing
            } else {
                status[link.localIdentifier] = .notFetchable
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
        let work = plan.entries.filter {
            switch $0.action.kind {
            case .swap, .skipEdited, .importNew, .storeInApp: return true
            case .alreadyPaired, .ambiguous, .notImported: return false
            }
        }

        let needsPhotos = work.contains { $0.action.kind == .swap || $0.action.kind == .importNew }
        var canAddToPhotos = PhotoLibraryAccess.hasReadWriteAccess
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
                    try await swapAsset(entry.raw, link: link, importUnmatched: plan.options.importUnmatched,
                                   provider: provider, work: entryDirectory, result: &result)
                case .skipEdited(let link):
                    try await storeInApp(entry.raw, link: link, newState: .skippedEdited, provider: provider)
                    result.skippedEdited.append(entry.raw.filename)
                case .importNew(let missing):
                    if let missing {
                        markMissing(missing)
                        result.markedMissing.append(missing.originalFilename)
                    }
                    guard canAddToPhotos else { throw RawPairingError.photosNotAllowed }
                    try await importNew(entry.raw, provider: provider, work: entryDirectory)
                    result.importedNew.append(entry.raw.filename)
                case .storeInApp(let link, _):
                    try await storeInApp(entry.raw, link: link, newState: .rawStoredSeparately, provider: provider)
                    result.storedInApp.append(entry.raw.filename)
                case .alreadyPaired, .unmatchedAmbiguous, .notImported:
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
                      importUnmatched: Bool,
                      provider: RawFileProvider,
                      work: URL,
                      result: inout RawPairingRunResult) async throws {
        guard let asset = PHAsset.fetchAssets(withLocalIdentifiers: [link.localIdentifier], options: nil).firstObject else {
            // Deleted from Photos since planning.
            markMissing(link)
            result.markedMissing.append(link.originalFilename)
            if importUnmatched {
                try await importNew(raw, provider: provider, work: work)
                result.importedNew.append(raw.filename)
            }
            return
        }
        if asset.hasAdjustments {
            // Edited in Photos since planning: never replace an edited photo.
            try await storeInApp(raw, link: link, newState: .skippedEdited, provider: provider)
            result.skippedEdited.append(raw.filename)
            return
        }

        let rawURL = work.appendingPathComponent("raw", isDirectory: true).appendingPathComponent(raw.filename)
        try await provider.copy(raw.source, to: rawURL)

        let jpegURL: URL
        let jpegName: String
        if let sibling = raw.sibling {
            jpegURL = work.appendingPathComponent("jpeg", isDirectory: true).appendingPathComponent(sibling.filename)
            try await provider.copy(sibling, to: jpegURL)
            jpegName = sibling.filename
        } else {
            let name = link.originalFilename.isEmpty ? raw.stem + ".JPG" : link.originalFilename
            jpegURL = work.appendingPathComponent("jpeg", isDirectory: true).appendingPathComponent(name)
            let resources = PHAssetResource.assetResources(for: asset)
            guard let resource = resources.first(where: { $0.type == .photo })
                    ?? resources.first(where: { $0.type == .fullSizePhoto }) else {
                throw RawPairingError.noOriginalResource
            }
            try await RawPairingExecutor.writeResource(resource, to: jpegURL)
            jpegName = resource.originalFilename.isEmpty ? name : resource.originalFilename
        }

        let copied = CopiedMetadata(isFavorite: asset.isFavorite, isHidden: asset.isHidden,
                                    location: asset.location, creationDate: asset.creationDate)
        let newIdentifier = try await RawPairingExecutor.createPair(jpeg: jpegURL, jpegName: jpegName,
                                                                    raw: rawURL, rawName: raw.filename,
                                                                    copying: copied)
        let oldIdentifier = link.localIdentifier
        let readWrite = PhotoLibraryAccess.hasReadWriteAccess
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

    private func importNew(_ raw: RawCandidate, provider: RawFileProvider, work: URL) async throws {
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
                                                                    raw: rawURL, rawName: raw.filename, copying: nil)
        linkStore.add(PhotoLink(localIdentifier: newIdentifier,
                                camera: raw.camera,
                                originalFilename: jpegURL == nil ? raw.filename : (raw.sibling?.filename ?? raw.filename),
                                captureTime: raw.captureTime,
                                state: .paired,
                                createdWithReadWrite: PhotoLibraryAccess.hasReadWriteAccess,
                                rawFilename: raw.filename), save: true)
    }

    private func markMissing(_ link: PhotoLink) {
        linkStore.update(id: link.id, save: false) { record in
            // A record that replaced other assets keeps them listed; only its own asset is gone.
            record.state = .missing
        }
    }

    // MARK: Photos

    /// What is carried over from the replaced field JPEG.
    struct CopiedMetadata: @unchecked Sendable {
        var isFavorite: Bool
        var isHidden: Bool
        var location: CLLocation?
        var creationDate: Date?
    }

    /// Creates one asset holding the JPEG (`.photo`) and the RAW (`.alternatePhoto`), or the RAW alone
    /// as `.photo`, from file URLs (never loaded into memory). Copies `copying` onto the new asset.
    /// Nonisolated: Photos runs the change block on its own queue.
    nonisolated static func createPair(jpeg: URL?, jpegName: String?, raw: URL, rawName: String,
                                       copying: CopiedMetadata?) async throws -> String {
        let box = CreatedAssetBox()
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
                // TODO(iOS 27): copy the caption, keywords and rating here once the app builds with the
                // iOS 27 SDK (PhotoKit adds access to them there). Not written now because CI compiles
                // with the iOS 26 SDK.
            }
            box.localIdentifier = request.placeholderForCreatedAsset?.localIdentifier
        }
        guard let identifier = box.localIdentifier else { throw RawPairingError.noPlaceholder }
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
        options.isNetworkAccessAllowed = true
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
        guard PhotoLibraryAccess.hasReadWriteAccess else {
            return .blocked("Turn on RAW pairing (with Photos access) to remove the replaced JPEGs.")
        }

        let replacements = PHAsset.fetchAssets(withLocalIdentifiers: links.map(\.localIdentifier), options: nil)
        var existingReplacements: Set<String> = []
        for index in 0..<replacements.count {
            existingReplacements.insert(replacements.object(at: index).localIdentifier)
        }
        var owner: [String: String] = [:]  // old asset id -> link id
        for link in links where existingReplacements.contains(link.localIdentifier) {
            for old in link.replacedIdentifiers {
                owner[old] = link.id
            }
        }
        guard !owner.isEmpty else {
            return .blocked("The new RAW+JPEG items could not be found in Photos, so the old JPEGs were kept.")
        }

        let oldAssets = PHAsset.fetchAssets(withLocalIdentifiers: Array(owner.keys), options: nil)
        var present: Set<String> = []
        for index in 0..<oldAssets.count {
            present.insert(oldAssets.object(at: index).localIdentifier)
        }
        // Already gone (deleted by the user): just forget them.
        for (old, linkID) in owner where !present.contains(old) {
            linkStore.update(id: linkID, save: false) { $0.replacedIdentifiers.removeAll { $0 == old } }
        }
        linkStore.flush()
        guard oldAssets.count > 0 else { return .deleted(count: 0) }

        do {
            try await RawPairingExecutor.deleteAssets(Array(present))
        } catch {
            return .notDeleted(count: present.count, reason: error.localizedDescription)
        }
        for old in present {
            if let linkID = owner[old] {
                linkStore.update(id: linkID, save: false) { $0.replacedIdentifiers.removeAll { $0 == old } }
            }
        }
        linkStore.flush()
        return .deleted(count: present.count)
    }

    // MARK: App folder

    /// Copies the RAW to `Documents/RAW Originals/<Camera>/` (visible in the Files app). A file with the
    /// same name and size already there is reused.
    private func storeInApp(_ raw: RawCandidate, link: PhotoLink?, newState: PhotoLinkState,
                            provider: RawFileProvider) async throws {
        let cameraFolder = (link?.camera ?? raw.camera)?.folderName ?? "Other"
        let folder = documentsURL
            .appendingPathComponent(RawPairingExecutor.rawOriginalsFolderName, isDirectory: true)
            .appendingPathComponent(cameraFolder, isDirectory: true)
        try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
        let destination = uniqueDestination(in: folder, filename: LibraryStore.sanitize(raw.filename, fallback: "raw"), size: raw.size)
        if !fileManager.fileExists(atPath: destination.path) {
            try await provider.copy(raw.source, to: destination)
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

    /// The existing file if it has the same size (already stored), otherwise a free "name (n).ext".
    private func uniqueDestination(in folder: URL, filename: String, size: Int64?) -> URL {
        let base = (filename as NSString).deletingPathExtension
        let ext = (filename as NSString).pathExtension
        var candidate = folder.appendingPathComponent(filename)
        var counter = 2
        while fileManager.fileExists(atPath: candidate.path) {
            if let size,
               let existing = (try? fileManager.attributesOfItem(atPath: candidate.path))?[.size] as? NSNumber,
               existing.int64Value == size {
                return candidate
            }
            candidate = folder.appendingPathComponent(ext.isEmpty ? "\(base) (\(counter))" : "\(base) (\(counter)).\(ext)")
            counter += 1
        }
        return candidate
    }
}
