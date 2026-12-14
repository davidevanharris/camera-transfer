import Foundation
import Photos

// Every Photos change the app makes is read back before anything says "in Photos": the new asset
// must exist and hold the resources that were added (the photo; the RAW for a RAW+JPEG pair; the
// video for a video). With add-only access nothing can be read back, so such items are "sent to
// Photos", never "imported". One function (`PhotosVerifier.check`) decides this for every path, and
// `PhotoExporter.addBatch` (the only place that creates assets from files) always calls it.

/// What a new Photos item must contain.
struct PhotosExpectation: Equatable, Sendable {
    enum Kind: String, Codable, Sendable { case photo, video }
    var kind: Kind
    /// A RAW added as the alternate resource of a JPEG.
    var hasAlternateRAW: Bool = false
    /// For messages ("DJI_0001.DNG").
    var rawName: String? = nil
}

/// Resource kinds as far as the check cares.
enum PhotosResourceKind: Hashable, Sendable {
    case photo
    case alternatePhoto
    case video
    case other

    init(_ type: PHAssetResourceType) {
        switch type {
        case .photo, .fullSizePhoto: self = .photo
        case .alternatePhoto: self = .alternatePhoto
        case .video, .fullSizeVideo: self = .video
        default: self = .other
        }
    }
}

/// Reads back what Photos kept (a fake in tests).
protocol PhotosAssetReading {
    /// False with add-only access: the app cannot see its own new items.
    var canRead: Bool { get }
    /// One fetch for all identifiers: the resource kinds of each asset found. Missing assets are absent.
    func resources(of identifiers: [String]) -> [String: Set<PhotosResourceKind>]
    /// Of `identifiers`, the ones that are in the album (one fetch).
    func members(ofAlbum albumID: String, among identifiers: [String]) -> Set<String>
}

/// PhotoKit.
struct LivePhotosReader: PhotosAssetReading {
    var canRead: Bool { PhotoAccess.canReadOwnAssets }

    func resources(of identifiers: [String]) -> [String: Set<PhotosResourceKind>] {
        guard canRead, !identifiers.isEmpty else { return [:] }
        var result: [String: Set<PhotosResourceKind>] = [:]
        let assets = PHAsset.fetchAssets(withLocalIdentifiers: identifiers, options: nil)
        assets.enumerateObjects { asset, _, _ in
            let kinds = Set(PHAssetResource.assetResources(for: asset).map { PhotosResourceKind($0.type) })
            result[asset.localIdentifier] = kinds
        }
        return result
    }

    func members(ofAlbum albumID: String, among identifiers: [String]) -> Set<String> {
        guard canRead, !identifiers.isEmpty,
              let album = PHAssetCollection.fetchAssetCollections(withLocalIdentifiers: [albumID], options: nil).firstObject else {
            return []
        }
        let options = PHFetchOptions()
        options.predicate = NSPredicate(format: "localIdentifier IN %@", argumentArray: [identifiers])
        var found: Set<String> = []
        PHAsset.fetchAssets(in: album, options: options).enumerateObjects { asset, _, _ in
            found.insert(asset.localIdentifier)
        }
        return found
    }
}

/// The read-back verdict for one item.
enum PhotosCheck: Codable, Equatable, Sendable {
    /// Read back: the asset exists with every resource that was added.
    case confirmed
    /// Sent with add-only access: the app cannot read it back.
    case unconfirmed
    /// Photos did not keep it (or not all of it). Retryable.
    case notKept(String)

    /// It is in Photos as far as the app can know (confirmed, or sent and not readable).
    var reachedPhotos: Bool {
        switch self {
        case .confirmed, .unconfirmed: return true
        case .notKept: return false
        }
    }

    var failureReason: String? {
        if case .notKept(let reason) = self { return reason }
        return nil
    }
}

/// Thrown where a path needs an error for an item Photos did not keep.
struct PhotosNotKeptError: LocalizedError, Sendable {
    var reason: String
    var errorDescription: String? { reason }
}

enum PhotosVerifier {
    static let notKeptReason = "Photos did not keep this item."
    static let noPlaceholderReason = "Photos did not keep this item (it was not created)."
    static let videoMissingReason = "Photos did not keep this video."
    static let photoMissingReason = "Photos did not keep this item's photo."

    static func rawMissingReason(_ name: String?) -> String {
        "Photos kept the JPEG but not its RAW file\(name.map { " (\($0))" } ?? ""). Trying again adds a second item with the RAW; delete the first one in Photos."
    }

    /// Checks a batch with ONE read: `items` maps the caller's id to the new asset identifier (nil
    /// when Photos gave no placeholder) and what the item must hold.
    static func check(_ items: [String: (asset: String?, expect: PhotosExpectation)],
                      reader: PhotosAssetReading) -> [String: PhotosCheck] {
        var result: [String: PhotosCheck] = [:]
        let identifiers = Array(Set(items.values.compactMap(\.asset)))
        guard reader.canRead else {
            for (id, item) in items {
                result[id] = item.asset == nil ? .notKept(noPlaceholderReason) : .unconfirmed
            }
            return result
        }
        let found = reader.resources(of: identifiers)
        for (id, item) in items {
            guard let asset = item.asset else {
                result[id] = .notKept(noPlaceholderReason)
                continue
            }
            guard let kinds = found[asset] else {
                result[id] = .notKept(notKeptReason)
                continue
            }
            result[id] = verdict(kinds: kinds, expect: item.expect)
        }
        return result
    }

    /// Pure: the verdict for an asset that exists with `kinds`.
    static func verdict(kinds: Set<PhotosResourceKind>, expect: PhotosExpectation) -> PhotosCheck {
        // An existing asset whose resources cannot be listed is taken as kept: calling it missing
        // would make a retry add it a second time.
        if kinds.isEmpty { return .confirmed }
        switch expect.kind {
        case .video:
            return kinds.contains(.video) ? .confirmed : .notKept(videoMissingReason)
        case .photo:
            guard kinds.contains(.photo) else { return .notKept(photoMissingReason) }
            if expect.hasAlternateRAW && !kinds.contains(.alternatePhoto) {
                return .notKept(rawMissingReason(expect.rawName))
            }
            return .confirmed
        }
    }
}

/// Plain words for results, shared by every screen that reports adding to Photos.
enum PhotosWording {
    static let addOnlyNote = "sent to Photos (cannot confirm with add-only access)"

    static func items(_ n: Int) -> String { n == 1 ? "1 item" : "\(n) items" }
    static func photos(_ n: Int) -> String { n == 1 ? "1 photo" : "\(n) photos" }
    static func videos(_ n: Int) -> String { n == 1 ? "1 video" : "\(n) videos" }
    static func files(_ n: Int) -> String { n == 1 ? "1 file" : "\(n) files" }

    /// "Photos library, album “X”" or "Photos library".
    static func place(album: String?) -> String {
        album.map { "Photos library, album \u{201C}\($0)\u{201D}" } ?? "Photos library"
    }

    /// One sentence per outcome: "18 items added to Photos (album “X”). 2 sent to Photos (cannot
    /// confirm with add-only access). 1 not added: Photos did not keep it."
    static func result(confirmed: Int, unconfirmed: Int, failed: Int, album: String?,
                       albumProblem: String? = nil, noun: (Int) -> String = PhotosWording.items) -> String {
        var parts: [String] = []
        if confirmed > 0 {
            parts.append("\(noun(confirmed)) added to Photos\(album.map { " (album \u{201C}\($0)\u{201D})" } ?? "").")
        }
        if unconfirmed > 0 {
            parts.append("\(noun(unconfirmed)) \(addOnlyNote).")
        }
        if failed > 0 {
            parts.append("\(noun(failed)) not added to Photos.")
        }
        if parts.isEmpty { parts.append("Nothing was added to Photos.") }
        if let albumProblem { parts.append(albumProblem) }
        return parts.joined(separator: " ")
    }

    /// "Added to Photos, but not to album “X”: <reason>"
    static func albumProblem(album: String, count: Int, reason: String) -> String {
        "\(items(count)) added to Photos, but not to album \u{201C}\(album)\u{201D}: \(reason)"
    }
}
