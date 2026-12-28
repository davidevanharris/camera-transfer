import SwiftUI
import Photos
import UIKit

/// The full-size picture for the viewer, or why there is none.
struct NearbyFullImage {
    var image: UIImage?
    /// Shown under the photo: a small preview only, or the original is in iCloud.
    var note: String?
}

/// Where Photos Near This One reads from and writes Favorites to: the Photos library, or sample data in
/// screenshot mode. Everything stays on this device.
@MainActor
protocol NearbyPhotosLibrary: AnyObject {
    /// The items around `identifier`, oldest first, or nil when it is not in the library or has no date.
    func identifiers(around identifier: String) async -> [String]?
    func info(for identifiers: [String]) -> [String: NearbyItemInfo]
    func thumbnail(_ identifier: String, side: CGFloat) async -> UIImage?
    func fullImage(_ identifier: String, maxPixelSize: Int) async -> NearbyFullImage
    func setFavorite(_ value: Bool, identifier: String) async throws
    var favoriteAccess: NearbyFavoriteAccess { get }
    /// Whether Edit and Crop open the photo editor on the item.
    var opensEditor: Bool { get }
    /// Calls `handler` after any change in the library (a Favorite or an edit made here or elsewhere).
    func observeChanges(_ handler: @escaping @MainActor () -> Void)
}

/// The Photos library (read; Favorites changed only when the user taps the heart).
@MainActor
final class PhotoKitNearbyLibrary: NearbyPhotosLibrary {
    private var observer: NearbyLibraryObserver?

    func identifiers(around identifier: String) async -> [String]? {
        await Task.detached(priority: .userInitiated) { NearbyPhotos.identifiers(around: identifier) }.value
    }

    func info(for identifiers: [String]) -> [String: NearbyItemInfo] {
        guard !identifiers.isEmpty else { return [:] }
        var result: [String: NearbyItemInfo] = [:]
        PHAsset.fetchAssets(withLocalIdentifiers: identifiers, options: nil).enumerateObjects { asset, _, _ in
            result[asset.localIdentifier] = NearbyItemInfo(isFavorite: asset.isFavorite,
                                                           isVideo: asset.mediaType == .video,
                                                           duration: asset.duration,
                                                           isBurst: asset.representsBurst || asset.burstIdentifier != nil,
                                                           date: asset.creationDate,
                                                           modified: asset.modificationDate)
        }
        return result
    }

    private func asset(_ identifier: String) -> PHAsset? {
        PHAsset.fetchAssets(withLocalIdentifiers: [identifier], options: nil).firstObject
    }

    func thumbnail(_ identifier: String, side: CGFloat) async -> UIImage? {
        guard let asset = asset(identifier) else { return nil }
        let result = await PhotosImageRequest.request(asset, targetSize: CGSize(width: side, height: side),
                                                      deliveryMode: .opportunisticSingle, network: false)
        return result.image.map { UIImage(cgImage: $0) }
    }

    /// The same steps as Cull's viewer: the rendered photo (from iCloud only when Cull Settings allows it),
    /// then the original JPEG on this device, then the best local preview with a note.
    func fullImage(_ identifier: String, maxPixelSize: Int) async -> NearbyFullImage {
        guard let asset = asset(identifier) else { return NearbyFullImage(image: nil, note: NearbyImageNote.unreadable) }
        let size = CGSize(width: maxPixelSize, height: maxPixelSize)
        let best = await PhotosImageRequest.request(asset, targetSize: size, deliveryMode: .highQuality,
                                                    network: CullPreferences.allowICloudDownload())
        if let image = best.image { return NearbyFullImage(image: UIImage(cgImage: image)) }
        if Task.isCancelled { return NearbyFullImage() }
        if asset.mediaType == .image, let image = await PhotosResourceImage.localJPEG(of: asset, maxPixelSize: maxPixelSize) {
            return NearbyFullImage(image: UIImage(cgImage: image))
        }
        let local = await PhotosImageRequest.request(asset, targetSize: size, deliveryMode: .fast, network: false)
        if let image = local.image {
            let small = max(image.width, image.height) < CullImageDecoder.goodPreview
            return NearbyFullImage(image: UIImage(cgImage: image), note: small ? NearbyImageNote.smallPreview : nil)
        }
        return NearbyFullImage(image: nil, note: best.inCloud || local.inCloud ? NearbyImageNote.iCloudOnly : NearbyImageNote.unreadable)
    }

    func setFavorite(_ value: Bool, identifier: String) async throws {
        try await CullPhotosUserState.setFavorite(value, identifiers: [identifier])
    }

    var favoriteAccess: NearbyFavoriteAccess {
        NearbyFavoriteAccess(readWrite: PhotoAccess.readWriteStatus(),
                             addOnly: PHPhotoLibrary.authorizationStatus(for: .addOnly))
    }

    var opensEditor: Bool { true }

    func observeChanges(_ handler: @escaping @MainActor () -> Void) {
        observer = NearbyLibraryObserver(handler: handler)
    }
}

/// Tells the screen when anything in the Photos library changed (registered only while the screen is open).
private final class NearbyLibraryObserver: NSObject, PHPhotoLibraryChangeObserver {
    private let handler: @MainActor () -> Void

    init(handler: @escaping @MainActor () -> Void) {
        self.handler = handler
        super.init()
        PHPhotoLibrary.shared().register(self)
    }

    deinit {
        PHPhotoLibrary.shared().unregisterChangeObserver(self)
    }

    func photoLibraryDidChange(_ changeInstance: PHChange) {
        let handler = self.handler
        Task { @MainActor in handler() }
    }
}

/// The grid and viewer's shared state: the items in time order, what each one is, and the hearts.
@MainActor
@Observable
final class NearbyPhotosModel {
    enum LoadState { case loading, ready, missing }

    let library: NearbyPhotosLibrary
    let target: String
    private(set) var ids: [String] = []
    private(set) var info: [String: NearbyItemInfo] = [:]
    private(set) var state: LoadState = .loading
    private(set) var favorites = NearbyFavoriteState()
    /// A plain message after Photos refused a change (shown as an alert).
    var message: String?

    init(library: NearbyPhotosLibrary, target: String) {
        self.library = library
        self.target = target
        // Was unbounded and never emptied: a long scroll through the day held every thumbnail it showed.
        thumbnails.countLimit = 400
        thumbnails.totalCostLimit = ThumbnailCacheLimits.bytes
        ThumbnailCacheLimits.clearOnMemoryWarning(thumbnails, name: "nearby thumbnails")
    }

    var access: NearbyFavoriteAccess { library.favoriteAccess }

    func load() async {
        guard state == .loading else { return }
        guard let found = await library.identifiers(around: target) else {
            state = .missing
            return
        }
        ids = found
        refresh()
        state = .ready
        library.observeChanges { [weak self] in self?.refresh() }
    }

    /// Re-reads every item (after a change in the library: a Favorite, an edit, a deletion elsewhere).
    func refresh() {
        let fresh = library.info(for: ids)
        info = fresh
        favorites.refresh(fresh.mapValues(\.isFavorite))
    }

    func isFavorite(_ id: String) -> Bool { favorites.isFavorite(id) }

    // MARK: Thumbnails (shared by the grid, the viewer's stand-in and its filmstrip)

    @ObservationIgnored private let thumbnails = NSCache<NSString, UIImage>()
    static let thumbnailSide: CGFloat = 360

    /// The key changes when the photo is edited, so an edited photo's thumbnail is read again.
    private func thumbnailKey(_ id: String) -> NSString {
        "\(id)|\(info[id]?.modified?.timeIntervalSince1970 ?? 0)" as NSString
    }

    func cachedThumbnail(_ id: String) -> UIImage? { thumbnails.object(forKey: thumbnailKey(id)) }

    func thumbnail(_ id: String) async -> UIImage? {
        let key = thumbnailKey(id)
        if let cached = thumbnails.object(forKey: key) { return cached }
        guard let image = await library.thumbnail(id, side: Self.thumbnailSide) else { return nil }
        thumbnails.setObject(image, forKey: key, cost: ThumbnailCacheLimits.cost(image))
        return image
    }

    /// The heart: changes at once, then asks Photos; goes back with a plain message if Photos refuses.
    func toggleFavorite(_ id: String) async {
        let access = self.access
        guard access.canChange else {
            message = access.reason
            return
        }
        guard let value = favorites.begin(id, access: access) else { return }
        // A light tap, as for the heart in Photos (nothing plays when System Haptics is off).
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        do {
            try await library.setFavorite(value, identifier: id)
            favorites.finish(id, succeeded: true)
            if var item = info[id] {
                item.isFavorite = value
                info[id] = item
            }
        } catch {
            favorites.finish(id, succeeded: false)
            message = NearbyFavoriteWording.failure(adding: value, detail: error.localizedDescription)
        }
    }
}
