import Foundation
import Photos
import UniformTypeIdentifiers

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

/// What one read-back saw of one asset.
struct PhotosAssetSnapshot: Equatable, Sendable {
    /// From `PHAsset.mediaType` (a property of the fetched asset: free). nil for other media types.
    var kind: PhotosExpectation.Kind?
    /// The asset's resource kinds, listed only when asked for (`PHAssetResource.assetResources` is
    /// the slow part of a read-back, so it is done only for RAW+JPEG pairs). nil: not listed.
    var resources: Set<PhotosResourceKind>?
    /// Original file names of the listed resources (empty when not listed).
    var resourceNames: [String] = []
    /// A listed resource whose type is a camera RAW format (by its type identifier).
    var hasRAWResource: Bool = false
    /// A listed resource that is an image but not a RAW (the JPEG).
    var hasNonRAWImageResource: Bool = false
}

/// Reads back what Photos kept (a fake in tests).
protocol PhotosAssetReading {
    /// False with add-only access: the app cannot see its own new items.
    var canRead: Bool { get }
    /// ONE fetch for all identifiers (by local identifier, minimal options). Missing assets are
    /// absent. Resources are listed only for the assets in `listResourcesOf`.
    func read(_ identifiers: [String], listResourcesOf: Set<String>) -> [String: PhotosAssetSnapshot]
    /// Of `identifiers`, the ones that are in the album (one fetch).
    func members(ofAlbum albumID: String, among identifiers: [String]) -> Set<String>
}

extension PhotosAssetReading {
    /// One fetch: the resource kinds of each asset found (lists every asset's resources: slow; for
    /// existence alone use `existing`).
    func resources(of identifiers: [String]) -> [String: Set<PhotosResourceKind>] {
        read(identifiers, listResourcesOf: Set(identifiers)).mapValues { $0.resources ?? [] }
    }

    /// One fetch: which of `identifiers` exist (no resource listing).
    func existing(_ identifiers: [String]) -> Set<String> {
        Set(read(identifiers, listResourcesOf: []).keys)
    }
}

/// PhotoKit.
struct LivePhotosReader: PhotosAssetReading {
    var canRead: Bool { PhotoAccess.canReadOwnAssets }

    /// Minimal fetch options: no sorting, no change details, hidden items included (an item the
    /// person hid is still in Photos), only the user's library.
    static func minimalOptions() -> PHFetchOptions {
        let options = PHFetchOptions()
        options.includeHiddenAssets = true
        options.wantsIncrementalChangeDetails = false
        options.includeAssetSourceTypes = [.typeUserLibrary]
        return options
    }

    func read(_ identifiers: [String], listResourcesOf: Set<String>) -> [String: PhotosAssetSnapshot] {
        guard canRead, !identifiers.isEmpty else { return [:] }
        var result: [String: PhotosAssetSnapshot] = [:]
        let assets = PHAsset.fetchAssets(withLocalIdentifiers: identifiers, options: LivePhotosReader.minimalOptions())
        assets.enumerateObjects { asset, _, _ in
            let kind: PhotosExpectation.Kind?
            switch asset.mediaType {
            case .image: kind = .photo
            case .video: kind = .video
            default: kind = nil
            }
            var snapshot = PhotosAssetSnapshot(kind: kind, resources: nil)
            if listResourcesOf.contains(asset.localIdentifier) {
                let listed = PHAssetResource.assetResources(for: asset)
                snapshot.resources = Set(listed.map { PhotosResourceKind($0.type) })
                snapshot.resourceNames = listed.map(\.originalFilename)
                for resource in listed {
                    guard let type = UTType(resource.uniformTypeIdentifier), type.conforms(to: .image) else { continue }
                    if type.conforms(to: .rawImage) { snapshot.hasRAWResource = true } else { snapshot.hasNonRAWImageResource = true }
                }
            }
            result[asset.localIdentifier] = snapshot
        }
        return result
    }

    func members(ofAlbum albumID: String, among identifiers: [String]) -> Set<String> {
        guard canRead, !identifiers.isEmpty,
              let album = PHAssetCollection.fetchAssetCollections(withLocalIdentifiers: [albumID], options: nil).firstObject else {
            return []
        }
        let options = LivePhotosReader.minimalOptions()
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
    ///
    /// What is verified: the asset exists under the placeholder's identifier and is of the expected
    /// media type (photo or video; `PHAsset.mediaType`, no extra cost). For a RAW+JPEG pair the
    /// asset's resources are listed (the only `PHAssetResource` calls) and must hold the photo and
    /// the RAW as alternate resource. A single photo's or a video's resources are not listed: an
    /// image or video asset that Photos created from the one file is that file.
    static func check(_ items: [String: (asset: String?, expect: PhotosExpectation)],
                      reader: PhotosAssetReading, listResources: Bool = true) -> [String: PhotosCheck] {
        var result: [String: PhotosCheck] = [:]
        let identifiers = Array(Set(items.values.compactMap(\.asset))).sorted()
        guard reader.canRead else {
            for (id, item) in items {
                result[id] = item.asset == nil ? .notKept(noPlaceholderReason) : .unconfirmed
            }
            return result
        }
        let pairs = listResources
            ? Set(items.values.filter { $0.expect.kind == .photo && $0.expect.hasAlternateRAW }.compactMap(\.asset))
            : []
        let found = identifiers.isEmpty ? [:] : reader.read(identifiers, listResourcesOf: pairs)
        for (id, item) in items {
            guard let asset = item.asset else {
                result[id] = .notKept(noPlaceholderReason)
                continue
            }
            guard let snapshot = found[asset] else {
                result[id] = .notKept(notKeptReason)
                continue
            }
            result[id] = verdict(snapshot: snapshot, expect: item.expect)
        }
        return result
    }

    /// Sleeps between re-checks (real time in the app, recorded in tests).
    typealias Sleeper = @Sendable (TimeInterval) async -> Void
    static let realSleep: Sleeper = { seconds in
        try? await Task.sleep(nanoseconds: UInt64(max(0, seconds) * 1_000_000_000))
    }
    /// After a change that succeeded, an item not visible yet is looked for again after these
    /// pauses (about 3 s in all), with one read for all of them each time, never one wait per item.
    static let recheckDelays: [TimeInterval] = [0.25, 0.75, 2]

    /// `check`, then items Photos gave a placeholder for but that were not found are read again
    /// (together) after each of `delays`. What is still missing after the last one is "not kept".
    /// `listResources: false`: existence and media type only (a pair's RAW is then checked later,
    /// with `check`, once Photos has settled; see `PhotoExporter.confirmResources`).
    static func confirm(_ items: [String: (asset: String?, expect: PhotosExpectation)],
                        reader: PhotosAssetReading,
                        delays: [TimeInterval] = recheckDelays,
                        listResources: Bool = true,
                        sleep: Sleeper = realSleep) async -> [String: PhotosCheck] {
        var result = check(items, reader: reader, listResources: listResources)
        for delay in delays {
            let missing = items.filter { id, item in item.asset != nil && result[id] == .notKept(notKeptReason) }
            if missing.isEmpty { break }
            await sleep(delay)
            let again = check(missing, reader: reader, listResources: listResources)
            for (id, verdict) in again { result[id] = verdict }
        }
        return result
    }

    /// Pure: the verdict for an asset that exists.
    static func verdict(snapshot: PhotosAssetSnapshot, expect: PhotosExpectation) -> PhotosCheck {
        if let kinds = snapshot.resources {
            let byKind = verdict(kinds: kinds, expect: expect)
            guard case .notKept = byKind, expect.kind == .photo, expect.hasAlternateRAW else { return byKind }
            // Photos does not always label a RAW the way it was added (as the alternate photo): it may list it
            // as the photo, or under another resource type. The evidence that counts is a resource that is a
            // RAW by its file type, or one carrying the RAW's file name (any letter case), together with
            // a second, non-RAW image (the JPEG). Anything less stays "not kept".
            let rawName = expect.rawName?.lowercased()
            let hasNamedRAW = rawName.map { name in snapshot.resourceNames.contains { $0.lowercased() == name } } ?? false
            if (snapshot.hasRAWResource || hasNamedRAW), snapshot.hasNonRAWImageResource { return .confirmed }
            return byKind
        }
        switch expect.kind {
        case .video:
            return snapshot.kind == .photo ? .notKept(videoMissingReason) : .confirmed
        case .photo:
            // A RAW+JPEG pair always has its resources listed (see `check`); here a single file.
            return snapshot.kind == .video ? .notKept(photoMissingReason) : .confirmed
        }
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
    static let addOnlyNote = "sent to Photos (can\u{2019}t check: this app can only add to Photos)"

    static func items(_ n: Int) -> String { n == 1 ? "1 item" : "\(n.formatted()) items" }
    static func photos(_ n: Int) -> String { n == 1 ? "1 photo" : "\(n.formatted()) photos" }
    static func videos(_ n: Int) -> String { n == 1 ? "1 video" : "\(n.formatted()) videos" }
    static func files(_ n: Int) -> String { n == 1 ? "1 file" : "\(n.formatted()) files" }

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

/// Runs a Photos read with a time limit: nil when it has not answered in `seconds` (it may still be
/// stuck inside Photos; its result is then ignored). The caller goes on either way.
enum PhotosWatchdog {
    private final class Once<T>: @unchecked Sendable {
        private let lock = NSLock()
        private var continuation: CheckedContinuation<T?, Never>?
        init(_ continuation: CheckedContinuation<T?, Never>) { self.continuation = continuation }
        func resume(_ value: T?) {
            lock.lock()
            let pending = continuation
            continuation = nil
            lock.unlock()
            pending?.resume(returning: value)
        }
    }

    static func run<T>(seconds: TimeInterval, _ body: @escaping @Sendable () async -> T) async -> T? {
        await withCheckedContinuation { (continuation: CheckedContinuation<T?, Never>) in
            let once = Once(continuation)
            Task.detached { once.resume(await body()) }
            Task.detached {
                try? await Task.sleep(nanoseconds: UInt64(max(0, seconds) * 1_000_000_000))
                once.resume(nil)
            }
        }
    }
}
