import Foundation
import ImageIO
import CoreGraphics

/// A file found by a scan, before pairing.
struct CullScannedFile: Hashable, Sendable {
    let url: URL
    let relativePath: String
    let role: CullFileRole
    let size: Int64
    let modified: Date

    var filename: String { url.lastPathComponent }
    var directory: String { (relativePath as NSString).deletingLastPathComponent }
}

/// Turns scanned files into shots: RAW and JPEG/HEIF siblings (same folder, same name) become one item
/// (OM System ORF+ORI+JPG too), analysed and shown through the JPEG when there is one.
enum CullItemBuilder {
    static func items(from files: [CullScannedFile],
                      metadata: (CullScannedFile) -> CullCaptureMetadata) -> [CullItem] {
        var groups: [String: [CullScannedFile]] = [:]
        var order: [String] = []
        for file in files {
            let key = file.directory.uppercased() + "|" + RawPairing.stem(of: file.filename)
            if groups[key] == nil { order.append(key) }
            groups[key, default: []].append(file)
        }
        var items: [CullItem] = []
        items.reserveCapacity(order.count)
        for key in order {
            guard let group = groups[key] else { continue }
            let jpegs = group.filter { $0.role == .jpeg }
                .sorted { RawPairing.siblingPriority($0.filename) < RawPairing.siblingPriority($1.filename) }
            let raws = group.filter { $0.role == .raw }
                .sorted { RawPairing.rawPriority($0.filename) < RawPairing.rawPriority($1.filename) }
            // Two JPEG renditions of one name (JPG + HEIF): the first is primary, the others are members.
            let ordered = jpegs + raws
            guard let primary = ordered.first else { continue }
            let meta = metadata(primary)
            let refs = ordered.map { file in
                CullFileRef(url: file.url,
                            relativePath: file.relativePath,
                            role: file.role,
                            size: file.size,
                            modified: file.modified,
                            id: .file(filename: file.filename, captureDate: meta.date, size: file.size, modified: file.modified))
            }
            let cameraKey = meta.cameraModel
                ?? raws.first.flatMap { RawPairing.camera(forRAWFilename: $0.filename)?.rawValue }
                ?? "unknown"
            items.append(CullItem(id: refs[0].id,
                                  name: RawPairing.stem(of: primary.filename),
                                  files: refs,
                                  captureDate: meta.date,
                                  hasSubsecond: meta.hasSubsecond,
                                  cameraKey: cameraKey,
                                  frameNumber: CullMetadataReader.frameNumber(fromFilename: primary.filename),
                                  totalSize: group.reduce(0) { $0 + $1.size },
                                  shot: meta.shot,
                                  cameraName: CullCameraNaming.displayName(make: meta.cameraMake, model: meta.cameraModel)
                                      ?? raws.first.flatMap { RawPairing.camera(forRAWFilename: $0.filename)?.displayName }))
        }
        return items
    }
}

/// Decodes images of files with ImageIO, never demosaicing a RAW when its embedded preview will do.
enum CullImageDecoder {
    /// RAW previews at least this large are used for analysis as they are.
    static let goodPreview = 1000
    /// RAW previews at least this large are used for analysis, marked lower confidence.
    static let usablePreview = 640

    /// One RAW demosaic at a time (each needs buffers of the full sensor size).
    static let demosaicGate = DispatchSemaphore(value: 1)

    /// The smallest embedded RAW preview a review image of `maxPixelSize` is shown from instead of demosaicing:
    /// 2400 px for the full review image; for the reduced neighbour copies (2048 px or less) a 1600 px preview
    /// will do, so swiping never demosaics the frames beside the current one (Sony previews are 1616 px).
    static func displayPreviewEdge(for maxPixelSize: Int) -> Int {
        maxPixelSize <= CullImageSizing.neighbourLongEdge ? min(maxPixelSize, 1600) : min(maxPixelSize, 2400)
    }

    static func load(url: URL, role: CullFileRole, maxPixelSize: Int, purpose: CullImagePurpose) throws -> CullLoadedImage {
        // Noted in the analysis trail (Core/Diagnostics/AnalysisTrail) for analysis decodes only: the size the file
        // says it has and what the decoded copy may take.
        guard purpose == .analysis else { return try decode(url: url, role: role, maxPixelSize: maxPixelSize, purpose: purpose) }
        return try AnalysisTrail.shared.run { try decode(url: url, role: role, maxPixelSize: maxPixelSize, purpose: purpose) }
    }

    private static func decode(url: URL, role: CullFileRole, maxPixelSize: Int, purpose: CullImagePurpose) throws -> CullLoadedImage {
        try autoreleasepool {
            let sourceOptions = [kCGImageSourceShouldCache: false] as CFDictionary
            guard let source = CGImageSourceCreateWithURL(url as CFURL, sourceOptions),
                  CGImageSourceGetCount(source) > 0 else {
                throw CullImageError.unreadable(url.lastPathComponent)
            }
            if purpose == .analysis {
                let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
                let side = max(0, min(maxPixelSize, 1 << 16))
                AnalysisTrail.shared.note(.decode, width: properties?[kCGImagePropertyPixelWidth] as? Int ?? 0,
                                          height: properties?[kCGImagePropertyPixelHeight] as? Int ?? 0, bytes: side * side * 4)
            }
            if role == .jpeg {
                guard let image = thumbnail(source, maxPixelSize: maxPixelSize, fromFullImage: true) else {
                    throw CullImageError.unreadable(url.lastPathComponent)
                }
                return CullLoadedImage(image: image)
            }
            // RAW: embedded preview first.
            let embedded = thumbnail(source, maxPixelSize: maxPixelSize, fromFullImage: false)
            let embeddedEdge = embedded.map { max($0.width, $0.height) } ?? 0
            switch purpose {
            case .thumbnail:
                if let embedded { return CullLoadedImage(image: embedded) }
            case .analysis:
                if let embedded, embeddedEdge >= min(goodPreview, maxPixelSize) {
                    return CullLoadedImage(image: embedded)
                }
                if let embedded, embeddedEdge >= usablePreview {
                    return CullLoadedImage(image: embedded, lowConfidence: true, note: "RAW preview \(embeddedEdge) px")
                }
            case .display:
                if let embedded, embeddedEdge >= displayPreviewEdge(for: maxPixelSize) {
                    return CullLoadedImage(image: embedded)
                }
            }
            // Demosaic (slow, and hundreds of MB for a large sensor): only when the preview is missing or too
            // small, and one RAW at a time in the whole app.
            demosaicGate.wait()
            let demosaiced = thumbnail(source, maxPixelSize: maxPixelSize, fromFullImage: true)
            demosaicGate.signal()
            guard let full = demosaiced else {
                if let embedded { return CullLoadedImage(image: embedded, lowConfidence: true, note: "RAW preview \(embeddedEdge) px") }
                throw CullImageError.unreadable(url.lastPathComponent)
            }
            return CullLoadedImage(image: full)
        }
    }

    private static func thumbnail(_ source: CGImageSource, maxPixelSize: Int, fromFullImage: Bool) -> CGImage? {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: fromFullImage,
            kCGImageSourceCreateThumbnailFromImageIfAbsent: fromFullImage,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }
}

/// A card, USB drive or folder chosen in the Files picker (security-scoped), or the app's own Library
/// (Documents). Scanned recursively with the card importer's scanner.
final class FileCullSource: CullSource, @unchecked Sendable {
    let kind: CullSourceKind
    let title: String
    let root: URL
    private let library: LibraryStore
    private let metadataCache: CullMetadataCache
    private var accessing = false
    private let lock = NSLock()
    private var closed = false
    private var makerNoteKeys: Set<String> = []

    init(folder: URL, metadataCache: CullMetadataCache = .shared) {
        kind = .folder
        title = folder.lastPathComponent
        root = folder
        library = .shared
        self.metadataCache = metadataCache
        accessing = folder.startAccessingSecurityScopedResource()
    }

    init(library: LibraryStore = .shared, metadataCache: CullMetadataCache = .shared) {
        kind = .library
        title = "App Library"
        root = library.documentsURL
        self.library = library
        self.metadataCache = metadataCache
    }

    var canDelete: Bool { kind == .library }

    func loadItems(progress: @escaping @Sendable (Int) -> Void) async throws -> [CullItem] {
        let root = self.root
        let cache = metadataCache
        let loaded = try await Task.detached(priority: .userInitiated) { () throws -> ([CullItem], Set<String>) in
            let scan = try CardScanner.scan(root: root, isCancelled: { Task.isCancelled }, progress: progress)
            let files: [CullScannedFile] = scan.files.compactMap { file in
                if CullRejectMover.isInsideRejected(relativePath: file.relativePath) { return nil }
                let role: CullFileRole
                switch file.kind {
                case .photo: role = .jpeg
                case .raw: role = .raw
                default: return nil
                }
                return CullScannedFile(url: file.url, relativePath: file.relativePath, role: role, size: file.size, modified: file.modified)
            }
            var read = 0
            var keys: Set<String> = []
            let volume = root.lastPathComponent
            let items = CullItemBuilder.items(from: files) { file in
                // By where the file sits below the chosen folder, not by its absolute path: the path of a
                // card changes on every connection. The old absolute-path key is still read once.
                let key = CullMetadataCache.key(volume: volume, relativePath: file.relativePath, size: file.size, modified: file.modified)
                if let cached = cache.metadata(forKey: key), cached.isCurrent {
                    keys.formUnion(cached.makerNoteKeys ?? [])
                    return cached
                }
                let oldKey = CullMetadataCache.key(path: file.url.path, size: file.size, modified: file.modified)
                if let cached = cache.metadata(forKey: oldKey), cached.isCurrent {
                    keys.formUnion(cached.makerNoteKeys ?? [])
                    cache.store(cached, forKey: key)
                    return cached
                }
                let metadata = CullMetadataReader.read(file.url)
                keys.formUnion(metadata.makerNoteKeys ?? [])
                cache.store(metadata, forKey: key)
                read += 1
                if read % 100 == 0 { progress(scan.files.count + read) }
                // Saved as it goes: a scan the system ends early keeps what it read.
                if read % 500 == 0 { cache.flush() }
                return metadata
            }
            cache.flush()
            try Task.checkCancellation()
            return (items, keys)
        }.value
        lock.lock()
        makerNoteKeys = loaded.1
        lock.unlock()
        return loaded.0
    }

    /// Olympus / OM System maker-note keys ImageIO exposed in the last scan (for the log).
    var makerNoteKeysSeen: [String] {
        lock.lock()
        defer { lock.unlock() }
        return makerNoteKeys.sorted()
    }

    func image(for item: CullItem, maxPixelSize: Int, purpose: CullImagePurpose) async throws -> CullLoadedImage {
        guard let primary = item.primaryFile else { throw CullImageError.unreadable(item.name) }
        // Closed (the folder's access has ended): not a lasting failure, so not remembered as unreadable.
        if isClosed { throw CullImageError.gone(primary.filename) }
        guard FileManager.default.fileExists(atPath: primary.url.path) else { throw CullImageError.gone(primary.filename) }
        // Decoded off the cooperative thread pool (see `CullBlockingWork`).
        let url = primary.url
        let role = primary.role
        do {
            return try await CullBlockingWork.run(CullBlockingWork.lane(for: purpose)) {
                var loaded = try CullImageDecoder.load(url: url, role: role, maxPixelSize: maxPixelSize, purpose: purpose)
                // The camera's subject boxes, from the file's metadata bytes only (see CameraSubjectBoxProvider).
                if purpose == .analysis { loaded.cameraSubject = CameraSubjectBoxProvider.box(for: url) }
                return loaded
            }
        } catch CullImageError.unreadable(let name) {
            // The card was taken out (or the folder closed) during the decode: gone for now, not a file that cannot
            // be read, which would be remembered and skipped when the card is back.
            throw Self.decodeFailure(name: name, closed: isClosed, exists: FileManager.default.fileExists(atPath: url.path))
        }
    }

    /// What an unreadable decode means, looked at again after it. Pure.
    static func decodeFailure(name: String, closed: Bool, exists: Bool) -> CullImageError {
        closed || !exists ? .gone(name) : .unreadable(name)
    }

    /// Cull never deletes from a card or folder (design rules §10): only the app's Library. The screen
    /// offers Delete for the Library alone; this refuses a card too, whoever asks.
    func delete(_ items: [CullItem]) async -> CullDeleteOutcome {
        await delete(items, allowingCardFiles: false)
    }

    static let cardDeleteRefused = "Cull does not delete from a card or folder; the files are still there."

    /// Deletes every file of the given shots. Only inside the source folder (or Documents for the Library).
    /// `allowingCardFiles`: a card or folder source too (only for a caller that has its own confirmation
    /// naming the card and the count; no screen does today).
    func delete(_ items: [CullItem], allowingCardFiles: Bool) async -> CullDeleteOutcome {
        guard kind == .library || allowingCardFiles else {
            return CullDeleteOutcome(failures: items.isEmpty ? [] : [FileCullSource.cardDeleteRefused])
        }
        let root = self.root
        let kind = self.kind
        let library = self.library
        return await Task.detached(priority: .userInitiated) { () -> CullDeleteOutcome in
            var outcome = CullDeleteOutcome()
            let rootPath = root.standardizedFileURL.resolvingSymlinksInPath().path
            for item in items {
                var removedAll = true
                for file in item.files {
                    let path = file.url.standardizedFileURL.resolvingSymlinksInPath().path
                    guard path.hasPrefix(rootPath + "/") else {
                        outcome.failures.append("\(file.filename): outside the chosen folder, not deleted")
                        removedAll = false
                        continue
                    }
                    // The file at that path right now is the one that was scanned (finding 16): a
                    // card swapped and mounted at the same path is never deleted from.
                    guard ImportDeleteIdentity.fileStillMatches(file.url, size: file.size, modified: file.modified) else {
                        outcome.failures.append("\(file.filename): not deleted: could not confirm it is the same file")
                        removedAll = false
                        continue
                    }
                    do {
                        if kind == .library {
                            try library.deleteFile(at: file.url)
                        } else {
                            try FileManager.default.removeItem(at: file.url)
                        }
                        outcome.deletedFiles += 1
                        outcome.freedBytes += file.size
                    } catch {
                        removedAll = false
                        outcome.failures.append("\(file.filename): \(CullFileErrors.describe(error))")
                    }
                }
                if removedAll {
                    outcome.deletedItems += 1
                    outcome.deletedIDs.append(item.id)
                }
            }
            return outcome
        }.value
    }

    /// Card or folder only: moves the files of these rejects to `_Rejected/<same path>` (nothing is deleted).
    func moveToRejected(_ items: [CullItem]) async -> CullRejectMover.Outcome {
        guard kind == .folder else { return CullRejectMover.Outcome(failures: ["Only files on a card or folder can be moved."]) }
        let root = self.root
        return await Task.detached(priority: .userInitiated) { () -> CullRejectMover.Outcome in
            var total = CullRejectMover.Outcome()
            for item in items {
                let moves = CullRejectMover.plan(items: [item], root: root) { FileManager.default.fileExists(atPath: $0.path) }
                let outcome = CullRejectMover.perform(moves, root: root)
                total.moved += outcome.moved
                total.failures += outcome.failures
                if outcome.failures.isEmpty && outcome.moved > 0 { total.movedIDs.append(item.id) }
            }
            return total
        }.value
    }

    /// Card or folder only: moves everything in `_Rejected` back to where it was.
    func restoreRejected() async -> CullRejectMover.Outcome {
        guard kind == .folder else { return CullRejectMover.Outcome() }
        let root = self.root
        return await Task.detached(priority: .userInitiated) { () -> CullRejectMover.Outcome in
            let moves = CullRejectMover.restorePlan(relativePaths: CullRejectMover.rejectedFiles(root: root), root: root)
            return CullRejectMover.perform(moves, root: root)
        }.value
    }

    /// Number of files waiting in `_Rejected` (card or folder only).
    func rejectedFileCount() -> Int {
        kind == .folder ? CullRejectMover.rejectedFiles(root: root).count : 0
    }

    private var isClosed: Bool {
        lock.lock()
        defer { lock.unlock() }
        return closed
    }

    func close() {
        lock.lock()
        defer { lock.unlock() }
        guard !closed else { return }
        closed = true
        if accessing {
            root.stopAccessingSecurityScopedResource()
            accessing = false
        }
    }

    deinit {
        if accessing { root.stopAccessingSecurityScopedResource() }
    }
}

enum CullFileErrors {
    static func describe(_ error: Error) -> String {
        let nsError = error as NSError
        if nsError.domain == NSCocoaErrorDomain {
            switch nsError.code {
            case NSFileWriteVolumeReadOnlyError:
                return "the card or drive is read-only (check the card's lock switch)"
            case NSFileWriteNoPermissionError:
                return "no permission to delete (read-only card or folder?)"
            case NSFileNoSuchFileError:
                return "already gone"
            default:
                break
            }
        }
        if nsError.domain == NSPOSIXErrorDomain && (nsError.code == Int(EROFS) || nsError.code == Int(EACCES) || nsError.code == Int(EPERM)) {
            return "the card or drive is read-only (check the card's lock switch)"
        }
        return error.localizedDescription
    }
}
