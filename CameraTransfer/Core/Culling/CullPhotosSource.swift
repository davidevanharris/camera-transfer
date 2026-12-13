import Foundation
import Photos
import UIKit

/// What to cull in Apple Photos. Fetches are lazy (`PHFetchResult`): nothing is materialised until a
/// session starts, and then only the chosen scope.
enum CullPhotosScope: Hashable, Sendable {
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
        case .recent(let count): return "Latest \(count) photos"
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
    private let fetchResult: PHFetchResult<PHAsset>
    private let allowNetwork: Bool
    private let lock = NSLock()
    private var indexByIdentifier: [String: Int] = [:]

    init(scope: CullPhotosScope, excludeFavorites: Bool, allowNetwork: Bool = CullPreferences.allowICloudDownload()) {
        self.scope = scope
        self.title = scope.title
        self.fetchResult = CullPhotosLibrary.fetch(scope, excludeFavorites: excludeFavorites)
        self.allowNetwork = allowNetwork
    }

    var count: Int { fetchResult.count }
    var canDelete: Bool { true }

    func loadItems(progress: @escaping @Sendable (Int) -> Void) async throws -> [CullItem] {
        let fetch = fetchResult
        let built = try await Task.detached(priority: .userInitiated) { () throws -> ([CullItem], [String: Int]) in
            var items: [CullItem] = []
            var index: [String: Int] = [:]
            items.reserveCapacity(fetch.count)
            for position in 0..<fetch.count {
                if position % 200 == 0 {
                    try Task.checkCancellation()
                    progress(position)
                }
                autoreleasepool {
                    let asset = fetch.object(at: position)
                    guard asset.mediaType == .image else { return }
                    let resources = PHAssetResource.assetResources(for: asset)
                    let main = resources.first { $0.type == .photo } ?? resources.first
                    let filename = main?.originalFilename ?? asset.localIdentifier
                    let hasRAW = resources.contains { $0.type == .alternatePhoto }
                    let modified = asset.modificationDate.map { String(Int64($0.timeIntervalSince1970 * 1000)) } ?? "-"
                    let name = RawPairing.stem(of: filename) + (hasRAW ? " (RAW+JPEG)" : "")
                    index[asset.localIdentifier] = position
                    items.append(CullItem(id: .photosAsset(asset.localIdentifier),
                                          analysisKey: "P|\(asset.localIdentifier)|\(modified)",
                                          name: name,
                                          assetIdentifier: asset.localIdentifier,
                                          captureDate: asset.creationDate,
                                          hasSubsecond: true,
                                          cameraKey: "Photos",
                                          frameNumber: CullMetadataReader.frameNumber(fromFilename: filename),
                                          totalSize: 0))
                }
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
        let best = await PhotosImageRequest.request(asset, targetSize: size, deliveryMode: .highQuality, network: allowNetwork)
        if let image = best.image {
            return CullLoadedImage(image: image)
        }
        // Not on the device: use the best local rendition if it is large enough for a focus judgement.
        let local = await PhotosImageRequest.request(asset, targetSize: size, deliveryMode: .fast, network: false)
        if let image = local.image, max(image.width, image.height) >= CullImageDecoder.goodPreview {
            return CullLoadedImage(image: image, lowConfidence: true, note: "Local preview \(max(image.width, image.height)) px (original in iCloud)")
        }
        throw CullImageError.notOnDevice(item.name)
    }

    /// One delete request for all items; iOS asks the user to confirm and keeps them in Recently Deleted.
    func delete(_ items: [CullItem]) async -> CullDeleteOutcome {
        let identifiers = items.compactMap(\.assetIdentifier)
        var outcome = CullDeleteOutcome()
        guard !identifiers.isEmpty else { return outcome }
        do {
            try await PHPhotoLibrary.shared().performChanges {
                let assets = PHAsset.fetchAssets(withLocalIdentifiers: identifiers, options: nil)
                PHAssetChangeRequest.deleteAssets(assets)
            }
            outcome.deletedItems = identifiers.count
            outcome.deletedIDs = items.filter { $0.assetIdentifier != nil }.map(\.id)
        } catch {
            outcome.failures.append("Photos did not delete them: \(error.localizedDescription)")
        }
        return outcome
    }

    func close() {}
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

    static func request(_ asset: PHAsset, targetSize: CGSize, deliveryMode mode: Mode, network: Bool) async -> Result {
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
        return await withCheckedContinuation { (continuation: CheckedContinuation<Result, Never>) in
            PHImageManager.default().requestImage(for: asset, targetSize: targetSize, contentMode: .aspectFit, options: options) { image, info in
                let degraded = (info?[PHImageResultIsDegradedKey] as? NSNumber)?.boolValue ?? false
                if degraded && mode != .fast { return }
                guard once.claim() else { return }
                let inCloud = (info?[PHImageResultIsInCloudKey] as? NSNumber)?.boolValue ?? false
                continuation.resume(returning: Result(image: image?.cgImage, inCloud: inCloud))
            }
        }
    }
}

/// Non-destructive and destructive actions on Photos assets.
enum CullPhotosActions {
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

    static func markFavorite(_ identifiers: [String]) async throws {
        guard !identifiers.isEmpty else { return }
        try await PHPhotoLibrary.shared().performChanges {
            let assets = PHAsset.fetchAssets(withLocalIdentifiers: identifiers, options: nil)
            assets.enumerateObjects { asset, _, _ in
                PHAssetChangeRequest(for: asset).isFavorite = true
            }
        }
    }

    /// iOS 27+: keepers get 1 star when they have no rating yet (existing ratings are left alone).
    @available(iOS 27, *)
    static func rateKeepers(_ identifiers: [String]) async throws {
        guard !identifiers.isEmpty else { return }
        try await PHPhotoLibrary.shared().performChanges {
            let assets = PHAsset.fetchAssets(withLocalIdentifiers: identifiers, options: nil)
            assets.enumerateObjects { asset, _, _ in
                if PhotoMetadataIO.stars(asset.rating) == 0 {
                    PHAssetChangeRequest(for: asset).rating = PhotoMetadataIO.rating(stars: 1)
                }
            }
        }
    }
}
