import Foundation
import Photos
import UIKit
import ImageIO

/// What to cull in Apple Photos. Fetches are lazy (`PHFetchResult`): nothing is materialised until a
/// session starts, and then only the chosen scope.
enum CullPhotosScope: Hashable, Sendable, Codable {
    /// The most recent `count` photos.
    case recent(count: Int)
    /// One calendar day (local time zone), start of day.
    case day(Date)
    /// [start, end).
    case dateRange(Date, Date)
    /// A user album.
    case album(localIdentifier: String, title: String)
    /// Specific assets (the limited-library selection, or one import session of this app).
    case assets([String], title: String)
    /// Everything the app can see (all of it with Limited access).
    case allVisible

    var title: String {
        switch self {
        case .recent(let count): return count == 1 ? "Latest photo" : "Latest \(count.formatted()) photos"
        case .day(let date): return date.formatted(date: .abbreviated, time: .omitted)
        case .dateRange(let start, let end):
            let last = end.addingTimeInterval(-1)
            return "\(start.formatted(date: .abbreviated, time: .omitted)) – \(last.formatted(date: .abbreviated, time: .omitted))"
        case .album(_, let title): return title
        case .assets(_, let title): return title
        case .allVisible: return "All visible photos"
        }
    }
}

/// Builds fetch results for scopes. Images only; RAW+JPEG pairs are one asset.
enum CullPhotosLibrary {
    /// The album the app's importer adds photos to (the importer's album choice), if it exists.
    static var importsAlbumTitle: String { PhotoAlbums.chosenTitle() }
    static let rejectsAlbumTitle = "Cull – Rejects"
    static let keepersAlbumTitle = "Cull – Keepers"

    static func fetch(_ scope: CullPhotosScope, excludeFavorites: Bool) -> PHFetchResult<PHAsset> {
        let options = PHFetchOptions()
        var predicates: [NSPredicate] = [NSPredicate(format: "mediaType == %d", PHAssetMediaType.image.rawValue)]
        if excludeFavorites {
            predicates.append(NSPredicate(format: "favorite == NO"))
        }
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: true)]
        switch scope {
        case .recent(let count):
            options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
            options.fetchLimit = max(1, count)
        case .day(let start):
            let end = Calendar.current.date(byAdding: .day, value: 1, to: start) ?? start.addingTimeInterval(86400)
            predicates.append(NSPredicate(format: "creationDate >= %@ AND creationDate < %@", start as NSDate, end as NSDate))
        case .dateRange(let start, let end):
            predicates.append(NSPredicate(format: "creationDate >= %@ AND creationDate < %@", start as NSDate, end as NSDate))
        case .album(let identifier, _):
            options.predicate = NSCompoundPredicate(andPredicateWithSubpredicates: predicates)
            guard let collection = PHAssetCollection.fetchAssetCollections(withLocalIdentifiers: [identifier], options: nil).firstObject else {
                return PHAsset.fetchAssets(withLocalIdentifiers: [], options: nil)
            }
            return PHAsset.fetchAssets(in: collection, options: options)
        case .assets(let identifiers, _):
            options.predicate = NSCompoundPredicate(andPredicateWithSubpredicates: predicates)
            return PHAsset.fetchAssets(withLocalIdentifiers: identifiers, options: options)
        case .allVisible:
            break
        }
        options.predicate = NSCompoundPredicate(andPredicateWithSubpredicates: predicates)
        return PHAsset.fetchAssets(with: options)
    }

    static func count(_ scope: CullPhotosScope, excludeFavorites: Bool) -> Int {
        fetch(scope, excludeFavorites: excludeFavorites).count
    }

    struct AlbumInfo: Identifiable, Hashable, Sendable {
        let id: String
        let title: String
    }

    /// User albums, the importer's album first when present.
    static func userAlbums() -> [AlbumInfo] {
        let collections = PHAssetCollection.fetchAssetCollections(with: .album, subtype: .albumRegular, options: nil)
        var albums: [AlbumInfo] = []
        collections.enumerateObjects { collection, _, _ in
            albums.append(AlbumInfo(id: collection.localIdentifier, title: collection.localizedTitle ?? "Untitled"))
        }
        let imports = importsAlbumTitle
        albums.sort { lhs, rhs in
            if (lhs.title == imports) != (rhs.title == imports) { return lhs.title == imports }
            return lhs.title.localizedStandardCompare(rhs.title) == .orderedAscending
        }
        return albums
    }

    /// Start of each of the last `days` days (today first).
    static func recentDays(_ days: Int, now: Date = Date()) -> [Date] {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: now)
        return (0..<max(0, days)).compactMap { calendar.date(byAdding: .day, value: -$0, to: today) }
    }

    /// The app's own import sessions (photos it added, grouped by the day they were added), newest first.
    struct ImportSession: Hashable, Sendable {
        let day: Date
        let identifiers: [String]
    }

    static func appImportSessions(linkStore: PhotoLinkStore = .shared) -> [ImportSession] {
        let calendar = Calendar.current
        var byDay: [Date: [String]] = [:]
        for link in linkStore.allLinks() {
            byDay[calendar.startOfDay(for: link.addedAt), default: []].append(link.localIdentifier)
        }
        return byDay.keys.sorted(by: >).map { ImportSession(day: $0, identifiers: byDay[$0] ?? []) }
    }
}

/// Apple Photos as a cull source. Images are requested at working size from PhotoKit, never downloaded
/// from iCloud unless the user allowed it (then Apple's Photos does the download, not this app).
final class PhotosCullSource: CullSource, @unchecked Sendable {
    let kind: CullSourceKind = .photos
    let title: String
    let scope: CullPhotosScope
    let excludeFavorites: Bool
    private let fetchResult: PHFetchResult<PHAsset>
    private let allowNetwork: Bool
    /// The offline review copy of a photo, when one is kept (replaceable in tests).
    var offlineCopy: @Sendable (String) -> (url: URL, longEdge: Int)? = { OfflineReviewStore.shared.copy(for: $0) }
    private let lock = NSLock()
    private var indexByIdentifier: [String: Int] = [:]

    init(scope: CullPhotosScope, excludeFavorites: Bool, allowNetwork: Bool = CullPreferences.allowICloudDownload()) {
        self.scope = scope
        self.excludeFavorites = excludeFavorites
        self.title = scope.title
        self.fetchResult = CullPhotosLibrary.fetch(scope, excludeFavorites: excludeFavorites)
        self.allowNetwork = allowNetwork
    }

    /// Resource reads per batch, batches in flight, and the time one batch gets before it is skipped.
    static let resourceBatchSize = 20
    static let resourceConcurrency = 3
    static let resourceBatchSeconds: TimeInterval = 20

    var count: Int { fetchResult.count }
    var canDelete: Bool { true }

    func loadItems(progress: @escaping @Sendable (Int) -> Void) async throws -> [CullItem] {
        let fetch = fetchResult
        // Cameras of the photos this app added (its own records; nothing is read from the files).
        var linkedCameras: [String: CameraModel] = [:]
        for link in PhotoLinkStore.shared.allLinks() {
            if let camera = link.camera { linkedCameras[link.localIdentifier] = camera }
        }
        let cameras = linkedCameras
        let resourceCache = CullPhotosResourceCache.shared
        let built = try await Task.detached(priority: .userInitiated) { () async throws -> ([CullItem], [String: Int]) in
            var infos: [CullPhotosAssetInfo] = []
            var positions: [Int] = []
            var modifiedDates: [Date?] = []
            var adjusted: [Bool] = []
            // Saved when the listing ends, however it ends (a cancelled listing keeps what it learned).
            defer { resourceCache.flush() }
            infos.reserveCapacity(fetch.count)
            // Pass 1 (fast): the asset's own fields, and which assets the saved cache does not know yet.
            var rows: [(identifier: String, created: Date?)] = []
            var missing: [PhotosAssetBox] = []
            var missingPositions: [Int] = []
            let total = fetch.count
            let counter = CullReadCounter()
            for position in 0..<total {
                if position % 500 == 0 {
                    try Task.checkCancellation()
                    progress(counter.add(0))
                }
                autoreleasepool {
                    let asset = fetch.object(at: position)
                    guard asset.mediaType == .image else { return }
                    rows.append((asset.localIdentifier, asset.creationDate))
                    positions.append(position)
                    modifiedDates.append(asset.modificationDate)
                    adjusted.append(asset.hasAdjustments)
                    if resourceCache.entry(for: asset.localIdentifier) != nil {
                        _ = counter.add(1)
                    } else {
                        missing.append(PhotosAssetBox(asset))
                        missingPositions.append(missing.count - 1)
                    }
                }
            }
            progress(counter.add(0))
            // Pass 2 (slow on a first listing): the file names, a few batches at a time, each under 20 s.
            // A batch Photos does not answer is skipped, tried once more after the others, and otherwise
            // listed under its identifier this time (not remembered, so the next listing asks again).
            let toRead = missing
            let work: @Sendable ([Int]) -> Void = { batch in
                var learned = false
                for index in batch {
                    autoreleasepool {
                        let asset = toRead[index].asset
                        if resourceCache.entry(for: asset.localIdentifier) != nil { return }
                        let resources = PHAssetResource.assetResources(for: asset)
                        let main = resources.first { $0.type == .photo } ?? resources.first
                        let alternate = resources.first { $0.type == .alternatePhoto }
                        // An asset without resources yet is not remembered.
                        if let main {
                            resourceCache.store(CullPhotosResourceCache.Entry(filename: main.originalFilename,
                                                                              hasAlternateRAW: alternate != nil,
                                                                              alternateFilename: alternate?.originalFilename),
                                                for: asset.localIdentifier)
                            learned = true
                        }
                    }
                }
                if learned { resourceCache.flush() }
            }
            let finished: @Sendable ([Int]) -> Void = { batch in progress(counter.add(batch.count)) }
            // A batch is named by its photos, not its positions: another listing running at the same time
            // numbers its own photos from 0, and must not be taken for this one's stuck read (or the reverse).
            let identifiers = toRead.map(\.asset.localIdentifier)
            let key: @Sendable ([Int]) -> String = { batch in CullBatchKey.photos(batch, identifiers: identifiers) }
            var pending = CullBoundedBatchRunner.batches(of: missingPositions, size: PhotosCullSource.resourceBatchSize)
            for _ in 0..<2 where !pending.isEmpty {
                pending = try await CullBoundedBatchRunner.run(batches: pending, concurrency: PhotosCullSource.resourceConcurrency,
                                                               seconds: PhotosCullSource.resourceBatchSeconds, key: key,
                                                               work: work, finished: finished)
            }
            for index in rows.indices {
                let known = resourceCache.entry(for: rows[index].identifier)
                    ?? CullPhotosResourceCache.Entry(filename: rows[index].identifier, hasAlternateRAW: false, alternateFilename: nil)
                infos.append(CullPhotosAssetInfo(identifier: rows[index].identifier,
                                                 filename: known.filename,
                                                 creationDate: rows[index].created,
                                                 hasAlternateRAW: known.hasAlternateRAW,
                                                 alternateFilename: known.alternateFilename))
            }
            // A RAW and a JPEG of one shot added as two assets become one frame.
            var items: [CullItem] = []
            var index: [String: Int] = [:]
            for group in CullPhotosPairing.groups(infos) {
                let primary = infos[group[0]]
                let paired = group.dropFirst().map { infos[$0].identifier }
                for member in group { index[infos[member].identifier] = positions[member] }
                let rawAndJPEG = primary.hasAlternateRAW || !paired.isEmpty
                let name = RawPairing.stem(of: primary.filename)
                var extensions: [String] = []
                for member in group {
                    extensions.append((infos[member].filename as NSString).pathExtension)
                    if let alternate = infos[member].alternateFilename {
                        extensions.append((alternate as NSString).pathExtension)
                    }
                }
                let linked = group.lazy.compactMap { cameras[infos[$0].identifier] }.first
                items.append(CullItem(id: .photosAsset(primary.identifier),
                                      analysisKey: CullAnalysisKey.photos(identifier: primary.identifier,
                                                                          modified: modifiedDates[group[0]],
                                                                          hasAdjustments: adjusted[group[0]]),
                                      name: name,
                                      assetIdentifier: primary.identifier,
                                      captureDate: primary.creationDate,
                                      hasSubsecond: CullPhotosPairing.hasSubsecond(primary.creationDate),
                                      cameraKey: "Photos",
                                      frameNumber: CullMetadataReader.frameNumber(fromFilename: primary.filename),
                                      totalSize: 0,
                                      pairedAssetIdentifiers: Array(paired),
                                      photosHasRAWAndJPEG: rawAndJPEG,
                                      cameraName: CullCameraNaming.photosCamera(linked: linked, extensions: extensions),
                                      photosExtensions: extensions,
                                      legacyAnalysisKeys: [CullAnalysisKey.photosLegacy(identifier: primary.identifier,
                                                                                         modified: modifiedDates[group[0]])]))
            }
            progress(fetch.count)
            return (items, index)
        }.value
        lock.lock()
        indexByIdentifier = built.1
        lock.unlock()
        return built.0
    }

    private func asset(for item: CullItem) -> PHAsset? {
        guard let identifier = item.assetIdentifier else { return nil }
        lock.lock()
        let position = indexByIdentifier[identifier]
        lock.unlock()
        if let position, position < fetchResult.count {
            let asset = fetchResult.object(at: position)
            if asset.localIdentifier == identifier { return asset }
        }
        return PHAsset.fetchAssets(withLocalIdentifiers: [identifier], options: nil).firstObject
    }

    func image(for item: CullItem, maxPixelSize: Int, purpose: CullImagePurpose) async throws -> CullLoadedImage {
        guard let asset = asset(for: item) else { throw CullImageError.gone(item.name) }
        let size = CGSize(width: maxPixelSize, height: maxPixelSize)
        if purpose == .thumbnail {
            let result = await PhotosImageRequest.request(asset, targetSize: size, deliveryMode: .opportunisticSingle, network: false)
            if let image = result.image { return CullLoadedImage(image: image) }
            throw CullImageError.notOnDevice(item.name)
        }
        // A copy kept for offline review: used when Photos has only a small picture on this device (the original is
        // in iCloud), never in place of a full-size local original, and without asking iCloud first.
        if let copy = offlineCopy(asset.localIdentifier) {
            let localEdge: Int?
            do {
                let local = await PhotosImageRequest.request(asset, targetSize: size, deliveryMode: .highQuality, network: false)
                if let image = local.image {
                    let edge = max(image.width, image.height)
                    if !OfflineReviewLoader.prefersCopy(localLongEdge: edge, wanted: maxPixelSize,
                                                        photoLongEdge: max(asset.pixelWidth, asset.pixelHeight),
                                                        copyLongEdge: copy.longEdge) {
                        return CullLoadedImage(image: image)
                    }
                }
                localEdge = local.image.map { max($0.width, $0.height) }
            }
            try Task.checkCancellation()
            let decoded: CGImage? = autoreleasepool { PhotosResourceImage.thumbnail(atFile: copy.url, maxPixelSize: maxPixelSize) }
            if let decoded, max(decoded.width, decoded.height) > (localEdge ?? 0) {
                return CullLoadedImage(image: decoded)
            }
        }
        let best = await PhotosImageRequest.request(asset, targetSize: size, deliveryMode: .highQuality, network: allowNetwork)
        if let image = best.image {
            return CullLoadedImage(image: image)
        }
        try Task.checkCancellation()
        // The rendered version did not come (original in iCloud with downloads off, or a RAW original
        // Photos could not render): read the JPEG resource that is on this device, never the network.
        if let image = await PhotosResourceImage.localJPEG(of: asset, maxPixelSize: maxPixelSize) {
            return CullLoadedImage(image: image, lowConfidence: false, note: nil)
        }
        // Then the best local rendition: large enough for a focus judgement, or at least to look at.
        let local = await PhotosImageRequest.request(asset, targetSize: size, deliveryMode: .fast, network: false)
        if let image = local.image, max(image.width, image.height) >= CullImageDecoder.goodPreview {
            return CullLoadedImage(image: image, lowConfidence: true, note: "Local preview \(max(image.width, image.height)) px (original in iCloud)")
        }
        if purpose == .display, let image = local.image {
            return CullLoadedImage(image: image, lowConfidence: true,
                                   note: "Only a small preview is on this device (\(max(image.width, image.height)) px); the original is in iCloud")
        }
        throw CullImageError.notOnDevice(item.name)
    }

    /// One delete request for all items; iOS asks the user to confirm and keeps them in Recently Deleted.
    /// Deletes every asset of each shot (both assets of a separately added RAW + JPEG pair).
    func delete(_ items: [CullItem]) async -> CullDeleteOutcome {
        let identifiers = items.flatMap(\.allAssetIdentifiers)
        var outcome = CullDeleteOutcome()
        guard !identifiers.isEmpty else { return outcome }
        let found = CullFoundIdentifiers()
        do {
            try await PHPhotoLibrary.shared().performChanges {
                let assets = PHAsset.fetchAssets(withLocalIdentifiers: identifiers, options: nil)
                var present = Set<String>()
                assets.enumerateObjects { asset, _, _ in present.insert(asset.localIdentifier) }
                found.set(present)
                PHAssetChangeRequest.deleteAssets(assets)
            }
            // Count only shots that still had an asset to delete (audit L1); every listed shot is gone now.
            outcome.deletedItems = PhotosCullSource.deletedShotCount(items, existing: found.value)
            outcome.deletedIDs = items.filter { $0.assetIdentifier != nil }.map(\.id)
        } catch {
            outcome.failures.append(PlainError.line("Photos didn't delete them; they are still in Photos. Try again.", detail: error.localizedDescription))
        }
        return outcome
    }

    func close() {}

    /// Shots with at least one asset that still existed when the delete ran (pure, for tests).
    static func deletedShotCount(_ items: [CullItem], existing: Set<String>) -> Int {
        items.filter { item in item.allAssetIdentifiers.contains { existing.contains($0) } }.count
    }
}

/// A PHAsset carried into batch reads (PhotoKit objects are safe to read from several threads).
struct PhotosAssetBox: @unchecked Sendable {
    let asset: PHAsset
    init(_ asset: PHAsset) { self.asset = asset }
}

/// The identifiers a Photos change block found (written inside the block, read after it).
final class CullFoundIdentifiers: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: Set<String> = []
    func set(_ value: Set<String>) { lock.lock(); storage = value; lock.unlock() }
    var value: Set<String> { lock.lock(); defer { lock.unlock() }; return storage }
}

/// Reads the JPEG (or HEIF) resource of an asset straight from this device, downsampled with ImageIO.
/// For a RAW + JPEG asset this is the JPEG half, whichever resource Photos treats as the original.
/// The resource is streamed to a temporary file and decoded from there, so the original is never held
/// in memory (growing one `Data` with it crashed the app when an allocation failed under load).
enum PhotosResourceImage {
    /// A preview source larger than this is not read (no JPEG or HEIF original comes near it).
    static let maxSourceBytes = 256 * 1024 * 1024
    /// A local read that gets no data for this long ends as unreadable and the Photos request is cancelled
    /// (the same 20 s as PhotosImageRequest), so a request Photos never answers cannot hold an analysis permit.
    /// It counts from the last chunk, so a large original that keeps arriving on a slow device is not cut off.
    static let readTimeout: TimeInterval = 20

    static func localJPEG(of asset: PHAsset, maxPixelSize: Int) async -> CGImage? {
        guard let resource = PhotosPreviewResource.resource(of: asset) else { return nil }
        return await localJPEG(from: PhotosResourceStream(resource: resource),
                               extension: (resource.originalFilename as NSString).pathExtension,
                               maxPixelSize: maxPixelSize)
    }

    /// The downsampled image of a streamed resource, or nil when it is not complete, too large, cancelled,
    /// timed out or not an image (the caller then treats the frame as unreadable).
    static func localJPEG(from stream: PhotosResourceStreaming, extension ext: String, maxPixelSize: Int,
                          cap: Int = maxSourceBytes, timeout: TimeInterval = readTimeout) async -> CGImage? {
        let url = PhotosResourceBytes.temporaryFile(extension: ext)
        let outcome = await PhotosResourceBytes.read(stream, into: .file(url, cap: cap), timeout: timeout)
        guard case .file(let file, _, true) = outcome else { return nil }
        defer { try? FileManager.default.removeItem(at: file) }
        return thumbnail(atFile: file, maxPixelSize: maxPixelSize)
    }

    static func thumbnail(atFile file: URL, maxPixelSize: Int) -> CGImage? {
        let sourceOptions = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithURL(file as CFURL, sourceOptions) else { return nil }
        let thumbOptions: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, thumbOptions as CFDictionary)
    }
}

/// Thin async wrapper around PHImageManager.requestImage.
enum PhotosImageRequest {
    enum Mode {
        case highQuality          // .highQualityFormat, .exact
        case fast                 // .fastFormat, .fast: whatever is on the device
        case opportunisticSingle  // .highQualityFormat with .fast resize (thumbnails)
    }

    struct Result: @unchecked Sendable {
        var image: CGImage?
        var inCloud: Bool
    }

    private final class Once: @unchecked Sendable {
        private let lock = NSLock()
        private var done = false
        func claim() -> Bool {
            lock.lock()
            defer { lock.unlock() }
            if done { return false }
            done = true
            return true
        }
    }

    /// `timeout`: a request Photos does not answer by then ends as "no image" (longer for a download of a whole
    /// original for offline review).
    static func request(_ asset: PHAsset, targetSize: CGSize, deliveryMode mode: Mode, network: Bool,
                        timeout: TimeInterval = 20) async -> Result {
        let options = PHImageRequestOptions()
        options.isNetworkAccessAllowed = network
        options.isSynchronous = false
        options.version = .current
        switch mode {
        case .highQuality:
            options.deliveryMode = .highQualityFormat
            options.resizeMode = .exact
        case .fast:
            options.deliveryMode = .fastFormat
            options.resizeMode = .fast
        case .opportunisticSingle:
            options.deliveryMode = .highQualityFormat
            options.resizeMode = .fast
        }
        let once = Once()
        let ticket = Ticket()
        // A request whose task is cancelled (a tile scrolled away, Pause) is cancelled in Photos too and
        // answers "no image" at once, instead of finishing a decode nobody wants.
        return await withTaskCancellationHandler {
            await withCheckedContinuation { (continuation: CheckedContinuation<Result, Never>) in
                ticket.arm {
                    if once.claim() { continuation.resume(returning: Result(image: nil, inCloud: false)) }
                }
                // Never wait forever: a request Photos does not answer ends as "no image" after `timeout` (20 s by default).
                // The Photos request is cancelled too, so it does not go on decoding (or downloading) unseen.
                DispatchQueue.global().asyncAfter(deadline: .now() + timeout) {
                    ticket.cancel()
                }
                let requestID = PHImageManager.default().requestImage(for: asset, targetSize: targetSize, contentMode: .aspectFit, options: options) { image, info in
                    let degraded = (info?[PHImageResultIsDegradedKey] as? NSNumber)?.boolValue ?? false
                    if degraded && mode != .fast { return }
                    guard once.claim() else { return }
                    let inCloud = (info?[PHImageResultIsInCloudKey] as? NSNumber)?.boolValue ?? false
                    continuation.resume(returning: Result(image: image?.cgImage, inCloud: inCloud))
                }
                ticket.set(requestID)
            }
        } onCancel: {
            ticket.cancel()
        }
    }

    /// Knows the Photos request number, so a cancelled task can cancel the request.
    private final class Ticket: @unchecked Sendable {
        private let lock = NSLock()
        private var requestID: PHImageRequestID?
        private var cancelled = false
        private var finish: (@Sendable () -> Void)?

        func arm(_ finish: @escaping @Sendable () -> Void) {
            lock.lock()
            self.finish = finish
            let already = cancelled
            lock.unlock()
            if already { finish() }
        }

        func set(_ id: PHImageRequestID) {
            lock.lock()
            requestID = id
            let already = cancelled
            lock.unlock()
            if already { PHImageManager.default().cancelImageRequest(id) }
        }

        func cancel() {
            lock.lock()
            cancelled = true
            let id = requestID
            let finish = self.finish
            lock.unlock()
            if let id { PHImageManager.default().cancelImageRequest(id) }
            finish?()
        }
    }
}

/// Non-destructive and destructive actions on Photos assets.
enum CullPhotosActions {
    /// Album for "Show in Photos": the frame is added here so it is one tap away in the Photos app.
    static let lookAtThisAlbumTitle = "Cull – Look at this"

    /// Star ratings can be written (iOS 27: PHAssetChangeRequest.rating).
    static var ratingsAvailable: Bool {
        if #available(iOS 27, *) { return true }
        return false
    }

    /// Adds the assets to an album with this title, creating it if needed (needs Full access).
    static func addToAlbum(titled title: String, identifiers: [String]) async throws {
        guard !identifiers.isEmpty else { return }
        let options = PHFetchOptions()
        options.predicate = NSPredicate(format: "title == %@", title)
        let existing = PHAssetCollection.fetchAssetCollections(with: .album, subtype: .albumRegular, options: options).firstObject
        try await PHPhotoLibrary.shared().performChanges {
            let assets = PHAsset.fetchAssets(withLocalIdentifiers: identifiers, options: nil)
            if let existing, let request = PHAssetCollectionChangeRequest(for: existing) {
                request.addAssets(assets)
            } else {
                let request = PHAssetCollectionChangeRequest.creationRequestForAssetCollection(withTitle: title)
                request.addAssets(assets)
            }
        }
    }

    /// Takes the assets out of the album with this title (the photos stay in the library).
    static func removeFromAlbum(titled title: String, identifiers: [String]) async throws {
        guard !identifiers.isEmpty else { return }
        let options = PHFetchOptions()
        options.predicate = NSPredicate(format: "title == %@", title)
        guard let existing = PHAssetCollection.fetchAssetCollections(with: .album, subtype: .albumRegular, options: options).firstObject else {
            return
        }
        try await PHPhotoLibrary.shared().performChanges {
            let assets = PHAsset.fetchAssets(withLocalIdentifiers: identifiers, options: nil)
            PHAssetCollectionChangeRequest(for: existing)?.removeAssets(assets)
        }
    }

    /// Applies star ratings and Favorites, never lowering a rating or clearing a Favorite. Ratings need
    /// iOS 27 (PHAssetChangeRequest.rating); before that only Favorites are set.
    /// Returns how many assets got a new rating and how many became Favorites.
    static func applyMarks(_ marks: [String: CullPhotoMark]) async throws -> (rated: Int, favorited: Int) {
        guard !marks.isEmpty else { return (0, 0) }
        var canRate = false
        if #available(iOS 27, *) { canRate = true }
        var changes: [String: CullRatingPlanner.Change] = [:]
        let assets = PHAsset.fetchAssets(withLocalIdentifiers: Array(marks.keys), options: nil)
        assets.enumerateObjects { asset, _, _ in
            guard let target = marks[asset.localIdentifier] else { return }
            var stars = 0
            if #available(iOS 27, *) { stars = PhotoMetadataIO.stars(asset.rating) }
            if let change = CullRatingPlanner.change(existingStars: stars, existingFavorite: asset.isFavorite, target: target, canRate: canRate) {
                changes[asset.localIdentifier] = change
            }
        }
        guard !changes.isEmpty else { return (0, 0) }
        let planned = changes
        try await PHPhotoLibrary.shared().performChanges {
            let assets = PHAsset.fetchAssets(withLocalIdentifiers: Array(planned.keys), options: nil)
            assets.enumerateObjects { asset, _, _ in
                guard let change = planned[asset.localIdentifier] else { return }
                let request = PHAssetChangeRequest(for: asset)
                if change.favorite { request.isFavorite = true }
                if let stars = change.stars {
                    if #available(iOS 27, *) { request.rating = PhotoMetadataIO.rating(stars: stars) }
                }
            }
        }
        return (planned.values.filter { $0.stars != nil }.count, planned.values.filter(\.favorite).count)
    }
}
