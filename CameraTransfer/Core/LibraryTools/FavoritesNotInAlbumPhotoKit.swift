import Foundation
import Photos

// Favorites Not in an Album: the PhotoKit side, behind `FavAlbumLibrary` so the screen's model can be
// tested with a fake. Everything is read on a background thread in chunks that check for Cancel; nothing
// is downloaded (only what PhotoKit already knows about each item is read: dates, sizes, file names).
//
// What PhotoKit allows with Shared Albums (checked in the iOS 27.2 SDK headers): apps can list them
// (PHAssetCollectionSubtype.albumCloudShared) and read their items, but nothing documents adding to one,
// and PHAssetCollectionChangeRequest raises an exception for a change the album does not allow. So a
// direct add is offered only when `canPerform(.addContent)` says yes on this device, and checked again
// right before the change.

/// An album to compare with.
struct FavAlbumAlbum: Equatable, Hashable, Identifiable, Sendable {
    var id: String
    var title: String
    /// An iCloud Shared Album.
    var shared: Bool
    /// Items in it, when Photos knows the number cheaply.
    var count: Int?

    /// Shared Albums first, then your own, each by title as Finder sorts names ("Trip 2" before "Trip 10").
    static func ordered(_ albums: [FavAlbumAlbum]) -> [FavAlbumAlbum] {
        albums.sorted {
            if $0.shared != $1.shared { return $0.shared }
            let order = $0.title.localizedStandardCompare($1.title)
            return order == .orderedSame ? $0.id < $1.id : order == .orderedAscending
        }
    }
}

protocol FavAlbumLibrary: Sendable {
    /// Shared albums first, then your own albums, each by title.
    func albums() async -> [FavAlbumAlbum]
    /// Every favorite in your library (hidden ones left out), newest first.
    func favorites(control: LTRunControl) async throws -> [FavAlbumItem]
    /// Every item in the album.
    func albumItems(_ albumID: String, control: LTRunControl) async throws -> [FavAlbumItem]
    /// Your library's other items taken in these seconds (hidden ones included: they could be what was
    /// shared), without `excluding`.
    func libraryItems(inSeconds seconds: [Int64], excluding: Set<String>, control: LTRunControl) async throws -> [FavAlbumItem]
    /// Whether Photos lets this app add to the album, and take out again.
    func permissions(for albumID: String) async -> (add: Bool, remove: Bool)
    /// Adds to the album; returns what was added.
    func add(_ ids: [String], to albumID: String) async throws -> [String]
    /// Takes out of the album (the photos stay in the library).
    func remove(_ ids: [String], from albumID: String) async throws
    /// The identifier of your album with this title, if there is one.
    func findAlbum(title: String) async -> String?
    func createAlbum(title: String) async throws -> String
    /// Identifiers of everything in the album.
    func members(of albumID: String) async -> [String]
}

struct FavAlbumPhotoLibrary: FavAlbumLibrary {
    func albums() async -> [FavAlbumAlbum] {
        guard PhotoAccess.hasFullLibrary() else { return [] }
        return await Task.detached(priority: .userInitiated) { () -> [FavAlbumAlbum] in
            func list(_ subtype: PHAssetCollectionSubtype, shared: Bool) -> [FavAlbumAlbum] {
                var result: [FavAlbumAlbum] = []
                PHAssetCollection.fetchAssetCollections(with: .album, subtype: subtype, options: nil).enumerateObjects { album, _, _ in
                    let count = album.estimatedAssetCount == NSNotFound ? nil : album.estimatedAssetCount
                    result.append(FavAlbumAlbum(id: album.localIdentifier, title: album.localizedTitle ?? "Album", shared: shared, count: count))
                }
                return result
            }
            return FavAlbumAlbum.ordered(list(.albumCloudShared, shared: true) + list(.albumRegular, shared: false))
        }.value
    }

    func favorites(control: LTRunControl) async throws -> [FavAlbumItem] {
        try await Self.offMain(control) {
            guard PhotoAccess.hasFullLibrary() else { throw LTError.noAccess }
            let options = Self.options(hidden: false)
            options.includeAssetSourceTypes = [.typeUserLibrary, .typeiTunesSynced]
            options.predicate = NSPredicate(format: "favorite == YES")
            options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
            return try Self.read(PHAsset.fetchAssets(with: options), title: "Reading", purpose: "your favorites", control: control)
        }
    }

    func albumItems(_ albumID: String, control: LTRunControl) async throws -> [FavAlbumItem] {
        try await Self.offMain(control) {
            guard PhotoAccess.hasFullLibrary() else { throw LTError.noAccess }
            guard let album = PHAssetCollection.fetchAssetCollections(withLocalIdentifiers: [albumID], options: nil).firstObject else {
                throw LTError.albumUnavailable
            }
            let options = Self.options(hidden: true)
            options.includeAssetSourceTypes = [.typeUserLibrary, .typeCloudShared, .typeiTunesSynced]
            return try Self.read(PHAsset.fetchAssets(in: album, options: options), title: "Reading", purpose: "the album", control: control)
        }
    }

    func libraryItems(inSeconds seconds: [Int64], excluding: Set<String>, control: LTRunControl) async throws -> [FavAlbumItem] {
        guard !seconds.isEmpty else { return [] }
        return try await Self.offMain(control) {
            let title = "Checking"
            control.begin(title, purpose: "photos taken at the same moment", total: seconds.count)
            var result: [FavAlbumItem] = []
            var index = 0
            while index < seconds.count {
                let size = try control.pace(base: 100, title: title, done: index, total: seconds.count)
                let chunk = seconds[index..<min(index + size, seconds.count)]
                autoreleasepool {
                    for second in chunk {
                        let options = Self.options(hidden: true)
                        options.includeAssetSourceTypes = [.typeUserLibrary, .typeiTunesSynced]
                        let start = Date(timeIntervalSince1970: TimeInterval(second))
                        options.predicate = NSPredicate(format: "creationDate >= %@ AND creationDate < %@",
                                                        start as NSDate, start.addingTimeInterval(1) as NSDate)
                        PHAsset.fetchAssets(with: options).enumerateObjects { asset, _, _ in
                            guard !excluding.contains(asset.localIdentifier) else { return }
                            var item = Self.item(asset)
                            item.isFavorite = false
                            result.append(item)
                        }
                    }
                }
                index += chunk.count
                control.progress(title, done: index, total: seconds.count)
            }
            return result
        }
    }

    func permissions(for albumID: String) async -> (add: Bool, remove: Bool) {
        guard PhotoAccess.hasFullLibrary(),
              let album = PHAssetCollection.fetchAssetCollections(withLocalIdentifiers: [albumID], options: nil).firstObject else {
            return (false, false)
        }
        return (album.canPerform(.addContent), album.canPerform(.removeContent))
    }

    func add(_ ids: [String], to albumID: String) async throws -> [String] {
        guard let album = PHAssetCollection.fetchAssetCollections(withLocalIdentifiers: [albumID], options: nil).firstObject,
              album.canPerform(.addContent) else {
            throw LTError.albumUnavailable
        }
        return try await LTLiveAlbumWriter().add(ids, toAlbum: albumID)
    }

    func remove(_ ids: [String], from albumID: String) async throws {
        guard let album = PHAssetCollection.fetchAssetCollections(withLocalIdentifiers: [albumID], options: nil).firstObject,
              album.canPerform(.removeContent) else {
            throw LTError.albumUnavailable
        }
        try await LTLiveAlbumWriter().remove(ids, fromAlbum: albumID)
    }

    func findAlbum(title: String) async -> String? {
        await LTLiveAlbumWriter().findAlbum(title: title, inFolder: nil)
    }

    func createAlbum(title: String) async throws -> String {
        try await LTLiveAlbumWriter().createAlbum(title: title, inFolder: nil)
    }

    func members(of albumID: String) async -> [String] {
        guard let album = PHAssetCollection.fetchAssetCollections(withLocalIdentifiers: [albumID], options: nil).firstObject else {
            return []
        }
        var ids: [String] = []
        let options = Self.options(hidden: true)
        PHAsset.fetchAssets(in: album, options: options).enumerateObjects { asset, _, _ in ids.append(asset.localIdentifier) }
        return ids
    }

    // MARK: Reading

    private static func options(hidden: Bool) -> PHFetchOptions {
        let options = PHFetchOptions()
        options.includeHiddenAssets = hidden
        options.wantsIncrementalChangeDetails = false
        if #available(iOS 27, *) { options.prefetchAssetExtendedMetadata = true }
        return options
    }

    /// Runs `work` on a background thread; Cancel (or the task being cancelled) stops it at the next chunk.
    private static func offMain<T: Sendable>(_ control: LTRunControl, _ work: @escaping @Sendable () throws -> T) async throws -> T {
        let task = Task.detached(priority: .userInitiated) { try work() }
        return try await withTaskCancellationHandler {
            try await task.value
        } onCancel: {
            control.cancel()
        }
    }

    private static func read(_ assets: PHFetchResult<PHAsset>, title: String, purpose: String, control: LTRunControl) throws -> [FavAlbumItem] {
        let total = assets.count
        control.begin(title, purpose: purpose, total: total)
        var result: [FavAlbumItem] = []
        result.reserveCapacity(total)
        var index = 0
        while index < total {
            let size = try control.pace(base: 200, title: title, done: index, total: total)
            let end = min(index + size, total)
            autoreleasepool {
                for position in index..<end { result.append(item(assets.object(at: position))) }
            }
            index = end
            control.progress(title, done: index, total: total)
        }
        return result
    }

    static func item(_ asset: PHAsset) -> FavAlbumItem {
        let kind: FavAlbumItem.Kind
        switch asset.mediaType {
        case .image: kind = .photo
        case .video: kind = .video
        default: kind = .other
        }
        return FavAlbumItem(id: asset.localIdentifier, kind: kind, created: asset.creationDate?.timeIntervalSince1970,
                            width: asset.pixelWidth, height: asset.pixelHeight,
                            duration: kind == .video ? asset.duration : 0,
                            filename: filename(asset), isFavorite: asset.isFavorite)
    }

    /// The original file name: from the extended metadata on iOS 27 (prefetched with the fetch), else from
    /// the item's main resource.
    static func filename(_ asset: PHAsset) -> String? {
        if #available(iOS 27, *), let name = asset.extendedMetadata.originalFilename, !name.isEmpty {
            return name
        }
        let resources = PHAssetResource.assetResources(for: asset)
        let main = resources.first { $0.type == .photo || $0.type == .video } ?? resources.first
        guard let name = main?.originalFilename, !name.isEmpty else { return nil }
        return name
    }
}
