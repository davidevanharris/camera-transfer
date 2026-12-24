import Foundation
import Photos

/// Apply in Photos, recording what each step changes (see CullFinishApplyRecord). The changes themselves
/// go through the existing `CullPhotosActions`; this file only reads Photos just before each step, and
/// for Undo puts star ratings back (the one write `CullPhotosActions` has no call for).
enum CullFinishApplyRecorder {
    /// Adds the assets to the album (as `CullPhotosActions.addToAlbum`) and returns what it changed.
    static func addToAlbum(titled title: String, identifiers: [String]) async throws -> CullFinishApplyRecord.AlbumChange? {
        guard !identifiers.isEmpty else { return nil }
        let album = CullFinishUndoPhotos.album(titled: title)
        let members = album.map { CullFinishUndoPhotos.members(of: $0, among: identifiers) } ?? []
        let found = CullFinishUndoPhotos.found(identifiers)
        var change = CullFinishApplyRecord.albumChange(title: title, requested: identifiers, albumExisted: album != nil,
                                                       members: members, found: found)
        try await CullPhotosActions.addToAlbum(titled: title, identifiers: identifiers)
        // The album `addToAlbum` used: the one found above, or the one it just made.
        change?.albumID = (album ?? CullFinishUndoPhotos.album(titled: title))?.localIdentifier
        return change
    }

    /// Applies ratings and Favorites (as `CullPhotosActions.applyMarks`) and returns what it changed.
    /// The Photos change is one transaction: when it throws, nothing changed and nothing is recorded.
    static func applyMarks(_ marks: [String: CullPhotoMark]) async throws
        -> (rated: Int, favorited: Int, changes: [CullFinishApplyRecord.MarkChange]) {
        let changes = CullFinishApplyRecord.markChanges(marks: marks, current: CullFinishUndoPhotos.state(Array(marks.keys)),
                                                        canRate: CullPhotosActions.ratingsAvailable)
        let result = try await CullPhotosActions.applyMarks(marks)
        return (result.rated, result.favorited, changes)
    }
}

/// Undo of a recorded Apply.
enum CullFinishUndoRunner {
    /// Reverses what the record says Apply changed, as far as Photos still shows it. Nil when the record
    /// has expired or nothing is left to undo.
    /// `keepFavorites`: assets with a heart in the app, whose Favorite always stays on.
    static func undo(_ record: CullFinishApplyRecord, keepFavorites: Set<String>, now: Date = Date())
        async -> (outcome: CullFinishUndoOutcome, plan: CullFinishUndoPlan)? {
        let current = CullFinishUndoPhotos.state(CullFinishUndoPlan.assetsToCheck(record))
        guard let plan = CullFinishUndoPlan.make(record: record, now: now, current: current,
                                                 keepFavorites: keepFavorites) else { return nil }
        var outcome = CullFinishUndoOutcome()
        for removal in plan.albumRemovals where !removal.assets.isEmpty {
            do {
                try await CullFinishUndoPhotos.removeFromAlbum(removal)
                outcome.removed[removal.title, default: 0] += removal.assets.count
            } catch {
                outcome.failedAlbums.insert(removal.title)
                outcome.errors.append(error.localizedDescription)
            }
        }
        if !plan.favoritesOff.isEmpty {
            do {
                try await CullPhotosUserState.setFavorite(false, identifiers: plan.favoritesOff)
                outcome.favoritesTurnedOff = plan.favoritesOff.count
            } catch {
                outcome.favoritesFailed = true
                outcome.errors.append(error.localizedDescription)
            }
        }
        if !plan.starRestores.isEmpty {
            do {
                try await CullFinishUndoPhotos.setStars(plan.starRestores)
                outcome.ratingsRestored = plan.starRestores.count
            } catch {
                outcome.ratingsFailed = true
                outcome.errors.append(error.localizedDescription)
            }
        }
        return (outcome, plan)
    }
}

/// The Photos reads (and the rating write) Undo needs.
enum CullFinishUndoPhotos {
    static func album(titled title: String) -> PHAssetCollection? {
        let options = PHFetchOptions()
        options.predicate = NSPredicate(format: "title == %@", title)
        return PHAssetCollection.fetchAssetCollections(with: .album, subtype: .albumRegular, options: options).firstObject
    }

    /// Takes Apply's photos back out of the album it added them to. Found by its identifier; by title only
    /// when the identifier was not recorded. An album that is gone has nothing to take out.
    static func removeFromAlbum(_ removal: CullFinishUndoPlan.AlbumRemoval) async throws {
        guard !removal.assets.isEmpty else { return }
        guard let albumID = removal.albumID else {
            try await CullPhotosActions.removeFromAlbum(titled: removal.title, identifiers: removal.assets)
            return
        }
        guard let album = PHAssetCollection.fetchAssetCollections(withLocalIdentifiers: [albumID], options: nil).firstObject else {
            return
        }
        try await PHPhotoLibrary.shared().performChanges {
            let assets = PHAsset.fetchAssets(withLocalIdentifiers: removal.assets, options: nil)
            PHAssetCollectionChangeRequest(for: album)?.removeAssets(assets)
        }
    }

    /// Which of these assets are in the album already.
    static func members(of album: PHAssetCollection, among identifiers: [String]) -> Set<String> {
        let wanted = Set(identifiers)
        var result = Set<String>()
        PHAsset.fetchAssets(in: album, options: nil).enumerateObjects { asset, _, _ in
            if wanted.contains(asset.localIdentifier) { result.insert(asset.localIdentifier) }
        }
        return result
    }

    /// Which of these assets Photos has.
    static func found(_ identifiers: [String]) -> Set<String> {
        var result = Set<String>()
        PHAsset.fetchAssets(withLocalIdentifiers: identifiers, options: nil).enumerateObjects { asset, _, _ in
            result.insert(asset.localIdentifier)
        }
        return result
    }

    /// Stars and Favorite of each asset Photos has.
    static func state(_ identifiers: [String]) -> [String: (stars: Int, favorite: Bool)] {
        CullPhotosUserState.fetch(identifiers).mapValues { (stars: $0.stars, favorite: $0.favorite) }
    }

    /// Puts ratings back (iOS 27; before that Apply sets no ratings, so there are none to put back).
    static func setStars(_ stars: [String: Int]) async throws {
        guard !stars.isEmpty else { return }
        guard #available(iOS 27, *) else { return }
        try await PHPhotoLibrary.shared().performChanges {
            PHAsset.fetchAssets(withLocalIdentifiers: Array(stars.keys), options: nil).enumerateObjects { asset, _, _ in
                guard let value = stars[asset.localIdentifier] else { return }
                PHAssetChangeRequest(for: asset).rating = PhotoMetadataIO.rating(stars: value)
            }
        }
    }
}
