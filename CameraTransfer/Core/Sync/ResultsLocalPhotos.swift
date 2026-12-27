import Foundation
import Photos

/// What results sync needs from Apple Photos on this device. Injected so tests use a fake.
protocol ResultsLocalPhotos: Sendable {
    /// For Photos local identifiers, the identifier Photos keeps the same on all of a person's devices (an
    /// iCloud Photos library). Assets without one are left out.
    func sharedIdentifiers(forLocal identifiers: [String]) -> [String: String]
    /// Every photo and video of a calendar day.
    func assets(on day: BestDayKey) -> [(identifier: String, isVideo: Bool)]
    /// Photos a cull of [start, end) would show.
    func photoCount(from start: Date, to end: Date, excludeFavorites: Bool) -> Int
}

/// No Photos library (tests, or no access): Photos assets are simply not part of the results.
struct NoResultsPhotos: ResultsLocalPhotos {
    func sharedIdentifiers(forLocal identifiers: [String]) -> [String: String] { [:] }
    func assets(on day: BestDayKey) -> [(identifier: String, isVideo: Bool)] { [] }
    func photoCount(from start: Date, to end: Date, excludeFavorites: Bool) -> Int { 0 }
}

/// Apple Photos on this device. Reads only; works with full or limited access, finds nothing without access.
struct PhotoKitResultsPhotos: ResultsLocalPhotos {
    private var canRead: Bool {
        let status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        return status == .authorized || status == .limited
    }

    func sharedIdentifiers(forLocal identifiers: [String]) -> [String: String] {
        guard canRead, !identifiers.isEmpty else { return [:] }
        var result: [String: String] = [:]
        var start = 0
        while start < identifiers.count {
            let chunk = Array(identifiers[start..<min(identifiers.count, start + 500)])
            start += chunk.count
            let mappings = PHPhotoLibrary.shared().cloudIdentifierMappings(forLocalIdentifiers: chunk)
            for (local, mapping) in mappings {
                if case .success(let shared) = mapping { result[local] = shared.stringValue }
            }
        }
        return result
    }

    func assets(on day: BestDayKey) -> [(identifier: String, isVideo: Bool)] {
        guard canRead else { return [] }
        let start = day.date()
        guard let end = Calendar.current.date(byAdding: .day, value: 1, to: start) else { return [] }
        let options = PHFetchOptions()
        options.predicate = NSPredicate(format: "creationDate >= %@ AND creationDate < %@", start as NSDate, end as NSDate)
        let fetched = PHAsset.fetchAssets(with: options)
        var result: [(identifier: String, isVideo: Bool)] = []
        fetched.enumerateObjects { asset, _, _ in
            guard asset.mediaType == .image || asset.mediaType == .video else { return }
            result.append((asset.localIdentifier, asset.mediaType == .video))
        }
        return result
    }

    func photoCount(from start: Date, to end: Date, excludeFavorites: Bool) -> Int {
        guard canRead else { return 0 }
        return CullPhotosLibrary.fetch(.dateRange(start, end), excludeFavorites: excludeFavorites).count
    }
}
