import Foundation
import Photos

/// What the user has already said about a Photos asset (read from PhotoKit on this device).
struct CullPhotosUserInfo: Equatable, Sendable {
    var favorite = false
    /// PHAssetMediaSubtype.photoScreenshot.
    var screenshot = false
    /// PHAsset.hasAdjustments: edited in Photos (or another editor).
    var edited = false
    /// Star rating (iOS 27, PHAsset.rating); 0 when unrated or unavailable.
    var stars = 0
}

enum CullPhotosUserState {
    /// User state for each asset the app can see. One fetch for all identifiers.
    static func fetch(_ identifiers: [String]) -> [String: CullPhotosUserInfo] {
        guard !identifiers.isEmpty else { return [:] }
        var result: [String: CullPhotosUserInfo] = [:]
        let assets = PHAsset.fetchAssets(withLocalIdentifiers: identifiers, options: nil)
        assets.enumerateObjects { asset, _, _ in
            var info = CullPhotosUserInfo()
            info.favorite = asset.isFavorite
            info.screenshot = asset.mediaSubtypes.contains(.photoScreenshot)
            info.edited = asset.hasAdjustments
            if #available(iOS 27, *) { info.stars = PhotoMetadataIO.stars(asset.rating) }
            result[asset.localIdentifier] = info
        }
        return result
    }

    /// Shots whose primary asset is a Favorite in Photos.
    static func favorites(of items: [CullItem]) -> Set<CullContentID> {
        let identifiers = items.compactMap(\.assetIdentifier)
        let info = fetch(identifiers)
        var result = Set<CullContentID>()
        for item in items {
            if let identifier = item.assetIdentifier, info[identifier]?.favorite == true { result.insert(item.id) }
        }
        return result
    }

    /// Whether the app may change assets at all (Limited or Full read-write access). With add-only access
    /// iOS does not let an app change an existing photo.
    static var canEditAssets: Bool {
        let status = PhotoAccess.readWriteStatus()
        return status == .authorized || status == .limited
    }

    /// Sets or clears the Favorite of these assets. Only ever called for a heart the user tapped (or the
    /// undo of one), or for pending hearts the user applies.
    static func setFavorite(_ value: Bool, identifiers: [String]) async throws {
        guard !identifiers.isEmpty else { return }
        guard canEditAssets else { throw CullFavoriteError.noAccess }
        try await PHPhotoLibrary.shared().performChanges {
            let assets = PHAsset.fetchAssets(withLocalIdentifiers: identifiers, options: nil)
            assets.enumerateObjects { asset, _, _ in
                guard asset.isFavorite != value else { return }
                PHAssetChangeRequest(for: asset).isFavorite = value
            }
        }
    }
}

enum CullFavoriteError: LocalizedError {
    case noAccess

    var errorDescription: String? {
        switch self {
        case .noAccess:
            return "The app may only add photos (add-only access), so iOS does not let it change a Favorite."
        }
    }
}
