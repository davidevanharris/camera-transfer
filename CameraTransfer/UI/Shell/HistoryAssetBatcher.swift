import Foundation
import Photos

/// Looks things up by identifier in batches, off the main thread: the requests that arrive within a short
/// window share one lookup. Import History's thumbnails use it for Photos assets, so a screen of rows makes
/// one `PHAsset.fetchAssets` call on this actor instead of one per cell on the main thread.
actor HistoryBatchFetcher<Value> {
    typealias Lookup = @Sendable ([String]) -> [String: Value]

    private let lookup: Lookup
    private let window: UInt64
    private let cacheLimit: Int
    private var cache: [String: Value] = [:]
    private var waiting: [String: [CheckedContinuation<Value?, Never>]] = [:]
    private var scheduled = false

    /// `windowNanoseconds`: how long requests gather before the lookup runs.
    init(windowNanoseconds: UInt64 = 30_000_000, cacheLimit: Int = 600, lookup: @escaping Lookup) {
        self.lookup = lookup
        self.window = windowNanoseconds
        self.cacheLimit = cacheLimit
    }

    func value(for identifier: String) async -> Value? {
        if let cached = cache[identifier] { return cached }
        return await withCheckedContinuation { continuation in
            waiting[identifier, default: []].append(continuation)
            guard !scheduled else { return }
            scheduled = true
            Task { await self.runBatch() }
        }
    }

    private func runBatch() async {
        if window > 0 { try? await Task.sleep(nanoseconds: window) }
        let batch = waiting
        waiting = [:]
        scheduled = false
        guard !batch.isEmpty else { return }
        let found = lookup(Array(batch.keys))
        if cache.count + found.count > cacheLimit { cache.removeAll(keepingCapacity: true) }
        cache.merge(found) { _, new in new }
        for (identifier, continuations) in batch {
            for continuation in continuations { continuation.resume(returning: found[identifier]) }
        }
    }
}

/// Photos assets by local identifier, for Import History's thumbnails.
enum HistoryPhotoAssets {
    static let fetcher = HistoryBatchFetcher<PHAsset> { identifiers in
        var out: [String: PHAsset] = [:]
        PHAsset.fetchAssets(withLocalIdentifiers: identifiers, options: nil).enumerateObjects { asset, _, _ in
            out[asset.localIdentifier] = asset
        }
        return out
    }
}
