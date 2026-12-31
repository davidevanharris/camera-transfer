import Foundation
import Photos

// Star ratings (1 to 5) in Cull and Best Photos, as in Apple Photos: tap a star, tap the same star again to clear;
// number keys 1 to 5 rate the photo on screen, 0 clears.
//
// Where a rating is kept:
// - Apple Photos source on iOS 27 or later with full Photos access: written to the Photos item (PHAssetChangeRequest
//   .rating), so it shows in Photos and syncs through iCloud Photos; a rating already in Photos is read and shown.
// - Otherwise (before iOS 27, limited or add-only access, Photos refused the change, or a card / folder / Library
//   shot): kept in this app (Application Support/Culling/ratings.json) and shown again in later culls. A card shot's
//   rating is written to its Photos item when the shot is imported (iOS 27, full access).
// Ratings are only ever written for the photo the person rated (or the undo of that); never in bulk.

enum CullStarRating {
    static let maximum = 5

    /// A tap on star `tapped` (1...5): that rating, or no rating when it is already the rating (as in Photos).
    static func afterTap(current: Int, tapped: Int) -> Int {
        let tapped = clamp(tapped)
        return tapped == current ? 0 : tapped
    }

    static func clamp(_ stars: Int) -> Int { min(maximum, max(0, stars)) }

    /// "3 stars", "1 star", "No rating".
    static func spoken(_ stars: Int) -> String {
        switch clamp(stars) {
        case 0: return "No rating"
        case 1: return "1 star"
        case let n: return "\(n) stars"
        }
    }

    /// The Undo message and toast after a rating change.
    static func doneMessage(_ stars: Int) -> String {
        stars == 0 ? "Rating cleared" : "Rated \(spoken(stars))"
    }

    /// Ratings key actions: 0 clears, 1...5 rate.
    static func stars(for action: CullKeyAction) -> Int? {
        switch action {
        case .rate0: return 0
        case .rate1: return 1
        case .rate2: return 2
        case .rate3: return 3
        case .rate4: return 4
        case .rate5: return 5
        default: return nil
        }
    }
}

/// Why a rating stays in the app instead of going to Photos.
enum CullRatingAppOnlyReason: Equatable, Sendable {
    /// Before iOS 27 Photos has no ratings an app can set.
    case olderIOS
    /// Limited or add-only Photos access.
    case noFullAccess
    /// Photos refused the change.
    case refused
}

enum CullRatingWording {
    /// Said once, the first time a rating stays in the app.
    static func appOnly(_ reason: CullRatingAppOnlyReason) -> String {
        switch reason {
        case .olderIOS: return "Star ratings are kept in this app. Photos takes ratings from iOS 27."
        case .noFullAccess: return "Star ratings are kept in this app: the app has limited Photos access, so it can't change ratings in Photos."
        case .refused: return "Photos did not take the rating. It is kept in this app."
        }
    }

    /// The footer where ratings are explained (the Keyboard Shortcuts sheet of Cull).
    static func sheetFooter(supported: Bool) -> String {
        let keys = "Stars: 1 to 5 rate the photo, 0 clears; tap the same star again to clear. "
        return keys + (supported ? "Ratings are saved in Photos when the app has full Photos access, and kept in this app otherwise."
                                 : "On this version of iOS ratings are kept in this app only; from iOS 27 they are saved in Photos.")
    }
}

/// Where a rating change goes (pure, for tests).
enum CullRatingRoute: Equatable, Sendable {
    case photos
    case app(CullRatingAppOnlyReason?)

    /// `inPhotos`: the shot is a Photos item. `supported`: iOS 27 or later. `fullAccess`: read-write access to the whole
    /// library (limited and add-only access keep ratings in the app).
    static func of(inPhotos: Bool, supported: Bool, fullAccess: Bool) -> CullRatingRoute {
        guard inPhotos else { return .app(supported ? nil : .olderIOS) }
        guard supported else { return .app(.olderIOS) }
        guard fullAccess else { return .app(.noFullAccess) }
        return .photos
    }
}

/// The Photos side of ratings, replaceable in tests (no PhotoKit there).
protocol CullRatingLibrary: Sendable {
    /// iOS 27 or later (PHAsset.rating).
    var supportsRatings: Bool { get }
    /// Full read-write access to the library.
    var hasFullAccess: Bool { get }
    /// Stars (1...5) of these assets; unrated and unreadable assets are left out.
    func stars(of identifiers: [String]) -> [String: Int]
    func setStars(_ stars: Int, identifiers: [String]) async throws
}

struct PhotosRatingLibrary: CullRatingLibrary {
    var supportsRatings: Bool {
        if #available(iOS 27, *) { return true }
        return false
    }

    var hasFullAccess: Bool { PhotoAccess.readWriteStatus() == .authorized }

    func stars(of identifiers: [String]) -> [String: Int] {
        guard supportsRatings, !identifiers.isEmpty else { return [:] }
        var result: [String: Int] = [:]
        for (identifier, info) in CullPhotosUserState.fetch(identifiers) where info.stars > 0 {
            result[identifier] = info.stars
        }
        return result
    }

    func setStars(_ stars: Int, identifiers: [String]) async throws {
        guard !identifiers.isEmpty else { return }
        guard hasFullAccess else { throw CullFavoriteError.noAccess }
        guard #available(iOS 27, *) else { return }
        let value = CullStarRating.clamp(stars)
        try await PHPhotoLibrary.shared().performChanges {
            let assets = PHAsset.fetchAssets(withLocalIdentifiers: identifiers, options: nil)
            assets.enumerateObjects { asset, _, _ in
                guard PhotoMetadataIO.stars(asset.rating) != value else { return }
                PHAssetChangeRequest(for: asset).rating = PhotoMetadataIO.rating(stars: value)
            }
        }
    }
}

/// Ratings kept in this app, per content identity, across launches (Application Support/Culling/ratings.json):
/// card / folder / Library shots, and Photos items whose rating could not be written to Photos.
final class CullRatingStore: @unchecked Sendable {
    static let shared = CullRatingStore()

    let fileURL: URL
    private let lock = NSLock()
    private var entries: [String: Int]?

    init(directory: URL? = nil) {
        let base = directory ?? CullStorage.directory
        fileURL = base.appendingPathComponent("ratings.json")
    }

    func values(for ids: [CullContentID]) -> [CullContentID: Int] {
        lock.lock()
        defer { lock.unlock() }
        let all = loadLocked()
        var result: [CullContentID: Int] = [:]
        for id in ids {
            if let value = all[id.rawValue] { result[id] = value }
        }
        return result
    }

    /// Sets the rating (0 is kept: "no rating", which wins over a rating in Photos) or removes the entry (nil).
    func set(_ stars: Int?, for ids: [CullContentID]) {
        guard !ids.isEmpty else { return }
        lock.lock()
        defer { lock.unlock() }
        var all = loadLocked()
        for id in ids {
            if let stars { all[id.rawValue] = CullStarRating.clamp(stars) } else { all.removeValue(forKey: id.rawValue) }
        }
        entries = all
        do {
            try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(all).write(to: fileURL, options: .atomic)
        } catch {
            // Kept in memory; written with the next change.
        }
    }

    private func loadLocked() -> [String: Int] {
        if let entries { return entries }
        let loaded = (try? Data(contentsOf: fileURL)).flatMap { try? JSONDecoder().decode([String: Int].self, from: $0) } ?? [:]
        entries = loaded
        return loaded
    }
}
