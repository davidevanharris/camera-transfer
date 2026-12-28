import Foundation
import Photos

// "Already in Photos": an on-device index of the whole Photos library (Full library access only),
// matched against import candidates. Nothing leaves the device.

/// What the index keeps per Photos asset.
struct LibraryAssetRecord: Codable, Hashable, Sendable {
    var id: String
    /// Original file names of the asset's resources (uppercased), primary first. A RAW+JPEG item has both.
    var filenames: [String]
    /// `PHAsset.creationDate` in whole seconds (a real instant).
    var created: Int64?
    var width: Int
    var height: Int
}

/// Matching (pure).
struct LibraryIndexProvider: ImportedItemProvider {
    private let byName: [String: [LibraryAssetRecord]]
    /// The whole-hour offsets (Photos' time minus the camera's clock) accepted for this card; nil:
    /// any whole hour up to 14 (`restricted(to:)` narrows it to the card's own offsets).
    private(set) var allowedHourOffsets: Set<Int64>?

    init(records: [LibraryAssetRecord]) {
        var map: [String: [LibraryAssetRecord]] = [:]
        for record in records {
            for name in Set(record.filenames) {
                map[name, default: []].append(record)
            }
        }
        byName = map
    }

    var isEmpty: Bool { byName.isEmpty }

    func importedReason(for item: ImportItem) -> ImportedReason? {
        let name = item.filename.uppercased()
        guard let candidates = byName[name] else { return nil }
        return candidates.contains { LibraryIndexProvider.matches($0, item: item, name: name, allowedHourOffsets: allowedHourOffsets) }
            ? .inPhotosLibrary : nil
    }

    /// This provider for the files of one card: a whole-hour difference between Photos' time and the
    /// camera's clock is accepted only when it is the card's own (the offset most name matches on
    /// the card share, or one at least a fifth of them share: a second trip in another zone). A
    /// different photo with the same name after the file counter wrapped matches at a random offset
    /// and is no longer taken for one in Photos (audit finding 2).
    func restricted(to items: [ImportItem]) -> LibraryIndexProvider {
        var counts: [Int64: Int] = [:]
        for item in items {
            let name = item.filename.uppercased()
            guard let candidates = byName[name], let second = LibraryIndexProvider.itemSecond(item) else { continue }
            var seen = Set<Int64>()
            for record in candidates where LibraryIndexProvider.matches(record, item: item, name: name) {
                if let created = record.created, let offset = LibraryIndexProvider.hourOffset(created - second) {
                    seen.insert(offset)
                }
            }
            for offset in seen { counts[offset, default: 0] += 1 }
        }
        var copy = self
        copy.allowedHourOffsets = LibraryIndexProvider.cardOffsets(counts)
        return copy
    }

    /// The offsets a card's name matches agree on: the most common one, and any shared by at least a
    /// fifth of the matches. With no match at all, only no offset.
    static func cardOffsets(_ counts: [Int64: Int]) -> Set<Int64> {
        let total = counts.values.reduce(0, +)
        guard let top = counts.values.max(), top > 0 else { return [0] }
        return Set(counts.filter { $0.value == top || $0.value * 5 >= total }.keys)
    }

    /// The whole number of hours `difference` seconds is within 2 s of, or nil.
    static func hourOffset(_ difference: Int64) -> Int64? {
        let hours = (Double(difference) / 3600).rounded()
        let rest = difference - Int64(hours) * 3600
        return abs(rest) <= 2 ? Int64(hours) : nil
    }

    static func itemSecond(_ item: ImportItem) -> Int64? {
        if let capture = item.captureDate { return Int64(capture.timeIntervalSince1970.rounded(.down)) }
        if let modified = item.modified { return Int64(modified.timeIntervalSince1970.rounded(.down)) }
        return nil
    }

    static func matches(_ record: LibraryAssetRecord, item: ImportItem, name: String,
                        allowedHourOffsets: Set<Int64>? = nil) -> Bool {
        guard let created = record.created else { return false }
        // Photos' creation date is a real instant; the camera's EXIF time is zone-less, so whole-hour
        // differences are accepted (`ContentIdentity.timesAgree`).
        let itemSecond: Int64
        if let capture = item.captureDate {
            itemSecond = Int64(capture.timeIntervalSince1970.rounded(.down))
        } else if let modified = item.modified {
            itemSecond = Int64(modified.timeIntervalSince1970.rounded(.down))
        } else {
            return false
        }
        guard ContentIdentity.timesAgree(created, itemSecond, tolerance: 2) else { return false }
        if let allowedHourOffsets, let offset = hourOffset(created - itemSecond), !allowedHourOffsets.contains(offset) {
            return false
        }
        // Pixel dimensions, when both are known and the file is the asset's primary (a RAW's size can
        // differ from the JPEG's).
        if let width = item.pixelWidth, let height = item.pixelHeight, width > 0, height > 0,
           record.width > 0, record.height > 0, item.kind != .raw, record.filenames.first == name {
            let same = (width == record.width && height == record.height) || (width == record.height && height == record.width)
            if !same { return false }
        }
        return true
    }
}

/// Builds and persists the index with PhotoKit, incrementally via persistent change tokens.
final class LibraryIndexStore: @unchecked Sendable {
    static let shared = LibraryIndexStore(directory: ImportPaths.root.appendingPathComponent("LibraryIndex", isDirectory: true))

    let directory: URL
    private let lock = NSLock()
    private var cache: [LibraryAssetRecord]?
    /// Whether `cache` is what records.json holds (false once a save could not write it, for example on a full
    /// device): only then may a save write the change token alone.
    private var cacheIsOnDisk = true

    init(directory: URL) {
        self.directory = directory
    }

    private var recordsURL: URL { directory.appendingPathComponent("records.json") }
    private var tokenURL: URL { directory.appendingPathComponent("token.data") }

    func records() -> [LibraryAssetRecord] {
        lock.lock()
        defer { lock.unlock() }
        if let cache { return cache }
        // Read a batch at a time (`LibraryIndexFile`): decoding the whole file at once held a tree of every
        // value of every record beside the records.
        let loaded = LibraryIndexFile.read(from: recordsURL) ?? []
        cache = loaded
        cacheIsOnDisk = true
        return loaded
    }

    var hasIndex: Bool { FileManager.default.fileExists(atPath: recordsURL.path) }

    func reset() {
        lock.lock()
        defer { lock.unlock() }
        cache = nil
        cacheIsOnDisk = true
        try? FileManager.default.removeItem(at: directory)
    }

    func save(_ records: [LibraryAssetRecord], token: PHPersistentChangeToken?) {
        lock.lock()
        defer { lock.unlock() }
        cache = records
        cacheIsOnDisk = false
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            // Written a batch at a time (`LibraryIndexFile`), the same bytes as encoding it whole: encoding a
            // library of hundreds of thousands of items at once failed to allocate (crash report, LibraryIndex).
            try LibraryIndexFile.write(records, to: recordsURL)
            cacheIsOnDisk = true
            if let token,
               let data = try? NSKeyedArchiver.archivedData(withRootObject: token, requiringSecureCoding: true) {
                try data.write(to: tokenURL, options: .atomic)
            }
        } catch {
            ImportLog.shared.append("Could not save the Photos index: \(error.localizedDescription)")
        }
    }

    /// The index after an incremental update, saved. Only the change token is written when nothing changed: the
    /// index is brought up to date every time the import screen starts, and writing every record of the library
    /// again then was megabytes per launch for nothing.
    func saveIncremental(existing: [LibraryAssetRecord], deleted: Set<String>, updated: [LibraryAssetRecord],
                         token: PHPersistentChangeToken?) -> [LibraryAssetRecord] {
        let result = LibraryIndexMerge.merge(existing: existing, deleted: deleted, updated: updated)
        lock.lock()
        // The records of an earlier save that could not be written are not on disk yet: a new token beside the
        // older file would skip the changes in between for good (photos imported then offered again).
        let onDisk = cacheIsOnDisk
        lock.unlock()
        guard result == existing, hasIndex, onDisk else {
            save(result, token: token)
            return result
        }
        lock.lock()
        defer { lock.unlock() }
        cache = result
        if let token, let data = try? NSKeyedArchiver.archivedData(withRootObject: token, requiringSecureCoding: true) {
            try? data.write(to: tokenURL, options: .atomic)
        }
        return result
    }

    private func loadToken() -> PHPersistentChangeToken? {
        guard let data = try? Data(contentsOf: tokenURL) else { return nil }
        return try? NSKeyedUnarchiver.unarchivedObject(ofClass: PHPersistentChangeToken.self, from: data)
    }

    static func record(for asset: PHAsset) -> LibraryAssetRecord {
        let resources = PHAssetResource.assetResources(for: asset)
        var names: [String] = []
        for resource in resources {
            switch resource.type {
            case .photo, .video, .alternatePhoto, .fullSizePhoto, .fullSizeVideo:
                let name = resource.originalFilename.uppercased()
                if !name.isEmpty && !names.contains(name) { names.append(name) }
            default:
                break
            }
        }
        return LibraryAssetRecord(id: asset.localIdentifier,
                                  filenames: names,
                                  created: asset.creationDate.map { Int64($0.timeIntervalSince1970.rounded(.down)) },
                                  width: asset.pixelWidth,
                                  height: asset.pixelHeight)
    }

    /// Brings the index up to date. Incremental when a saved change token is still valid; otherwise a
    /// full pass in pages. Runs off the main thread; `progress(done, total)`; cancellable. Between
    /// pages it waits while `shouldPause()` (an import adding to Photos), then goes on where it was.
    func update(progress: @escaping (Int, Int) -> Void, isCancelled: @escaping () -> Bool,
                shouldPause: @escaping () -> Bool = { PhotosImportActivity.shared.isBusy },
                onPause: @escaping (Bool) -> Void = { _ in }) async throws -> [LibraryAssetRecord] {
        guard PhotoAccess.hasFullLibrary() else { return [] }
        let existing = records()
        let token = loadToken()
        return try await Task.detached(priority: .utility) { [self] () async throws -> [LibraryAssetRecord] in
            let library = PHPhotoLibrary.shared()
            let newToken = library.currentChangeToken
            if let token, !existing.isEmpty {
                do {
                    let changes = try library.fetchPersistentChanges(since: token)
                    var deleted: Set<String> = []
                    var touched: Set<String> = []
                    for change in changes {
                        // Each change's details are autoreleased objects: freed change by change.
                        try autoreleasepool {
                            let details = try change.changeDetails(for: .asset)
                            deleted.formUnion(details.deletedLocalIdentifiers)
                            touched.formUnion(details.insertedLocalIdentifiers)
                            touched.formUnion(details.updatedLocalIdentifiers)
                        }
                    }
                    let ids = Array(touched.subtracting(deleted))
                    var fresh: [LibraryAssetRecord] = []
                    fresh.reserveCapacity(ids.count)
                    // A page of assets at a time, each page in its own autorelease pool: reading the
                    // resources of thousands of changed assets with none ever freed ran out of memory
                    // (audit, LibraryIndex).
                    try await LibraryIndexPaging.walk(total: ids.count, pageSize: 500, shouldPause: shouldPause,
                                                      isCancelled: isCancelled, onPause: onPause) { range in
                        autoreleasepool {
                            let assets = PHAsset.fetchAssets(withLocalIdentifiers: Array(ids[range]), options: nil)
                            assets.enumerateObjects { asset, _, _ in
                                fresh.append(LibraryIndexStore.record(for: asset))
                            }
                        }
                        progress(range.upperBound, ids.count)
                    }
                    return self.saveIncremental(existing: existing, deleted: deleted, updated: fresh, token: newToken)
                } catch is CancellationError {
                    throw CancellationError()
                } catch {
                    // Token expired or unreadable: rebuild below.
                    ImportLog.shared.append("Photos index: rebuilding (\(error.localizedDescription))")
                }
            }
            let options = PHFetchOptions()
            options.includeAssetSourceTypes = [.typeUserLibrary, .typeCloudShared, .typeiTunesSynced]
            let assets = PHAsset.fetchAssets(with: options)
            let total = assets.count
            var result: [LibraryAssetRecord] = []
            result.reserveCapacity(total)
            try await LibraryIndexPaging.walk(total: total, pageSize: 500, shouldPause: shouldPause,
                                              isCancelled: isCancelled, onPause: onPause) { range in
                autoreleasepool {
                    for position in range {
                        result.append(LibraryIndexStore.record(for: assets.object(at: position)))
                    }
                }
                progress(range.upperBound, total)
            }
            self.save(result, token: newToken)
            return result
        }.value
    }
}

/// Applies an incremental update to the index without a second copy of every record keyed by id:
/// only the ids of the changed records are indexed. Records of `updated` replace those with the same
/// id (or are added); `deleted` ids go. Pure.
enum LibraryIndexMerge {
    static func merge(existing: [LibraryAssetRecord], deleted: Set<String>, updated: [LibraryAssetRecord]) -> [LibraryAssetRecord] {
        var replacement: [String: LibraryAssetRecord] = [:]
        replacement.reserveCapacity(updated.count)
        for record in updated { replacement[record.id] = record }
        var result: [LibraryAssetRecord] = []
        result.reserveCapacity(existing.count + updated.count)
        // Ids only (not records), so each record is listed once.
        var seen = Set<String>()
        seen.reserveCapacity(existing.count + updated.count)
        for record in existing where !deleted.contains(record.id) && seen.insert(record.id).inserted {
            result.append(replacement[record.id] ?? record)
        }
        for record in updated where !deleted.contains(record.id) && seen.insert(record.id).inserted {
            result.append(record)
        }
        return result
    }
}

/// Whether an import is adding to Photos (the whole-library index walk yields to it).
final class PhotosImportActivity: @unchecked Sendable {
    static let shared = PhotosImportActivity()
    private let lock = NSLock()
    private var count = 0

    var isBusy: Bool {
        lock.lock()
        defer { lock.unlock() }
        return count > 0
    }

    func begin() {
        lock.lock()
        count += 1
        lock.unlock()
    }

    func end() {
        lock.lock()
        count = max(0, count - 1)
        lock.unlock()
    }
}

/// Walks a long list in pages, cooperatively: between pages it waits while `shouldPause()` (checked
/// every `pauseCheck` seconds), and stops when cancelled. A page is never interrupted.
enum LibraryIndexPaging {
    static func walk(total: Int, pageSize: Int,
                     shouldPause: () -> Bool,
                     isCancelled: () -> Bool,
                     pauseCheck: TimeInterval = 0.5,
                     sleep: PhotosVerifier.Sleeper = PhotosVerifier.realSleep,
                     onPause: (Bool) -> Void = { _ in },
                     page: (Range<Int>) throws -> Void) async throws {
        var index = 0
        while index < total {
            if isCancelled() { throw CancellationError() }
            if shouldPause() {
                onPause(true)
                while shouldPause() {
                    if isCancelled() { throw CancellationError() }
                    await sleep(pauseCheck)
                }
                onPause(false)
            }
            let end = min(index + max(1, pageSize), total)
            try page(index..<end)
            index = end
        }
    }
}

/// The "already in Photos" check of one card: only the Photos items whose capture dates fall on
/// the card's days (plus a day on each side, for time zones), read with one date-bounded fetch, and
/// of those only the ones whose time can match an item have their file names read. Never a walk of
/// the whole library.
enum CardLibraryLookup {
    /// PhotoKit reads of the card check run here (they block).
    static let queue = DispatchQueue(label: "card-library-lookup", qos: .userInitiated)

    static func dates(of items: [ImportItem]) -> [Date] {
        items.compactMap { $0.captureDate ?? $0.modified }
    }

    /// The card's days as few ranges: days less than three apart are joined; each range is a day
    /// wider on each side. A card with photos from two trips months apart gives two short ranges,
    /// not the months between them.
    static func ranges(for items: [ImportItem], maxRanges: Int = 40) -> [ClosedRange<Date>] {
        let days = Set(dates(of: items).map { Int64(($0.timeIntervalSince1970 / 86_400).rounded(.down)) }).sorted()
        guard !days.isEmpty else { return [] }
        var gap: Int64 = 3
        var spans: [(Int64, Int64)] = []
        while true {
            spans = []
            for day in days {
                if let last = spans.last, day - last.1 < gap {
                    spans[spans.count - 1].1 = day
                } else {
                    spans.append((day, day))
                }
            }
            if spans.count <= maxRanges { break }
            gap *= 2
        }
        return spans.map { span in
            Date(timeIntervalSince1970: Double(span.0 - 1) * 86_400)...Date(timeIntervalSince1970: Double(span.1 + 2) * 86_400)
        }
    }

    /// Items with no date at all cannot be matched against the library.
    static func undated(_ items: [ImportItem]) -> Int {
        items.filter { $0.captureDate == nil && $0.modified == nil }.count
    }

    /// Whether a Photos creation date can match one of the items (the same second, or whole hours
    /// apart up to 14, as `ContentIdentity.timesAgree` accepts): only those are read further.
    static func timeFilter(for items: [ImportItem]) -> (Date?) -> Bool {
        let seconds = Set(dates(of: items).map { Int64($0.timeIntervalSince1970.rounded(.down)) })
        return { created in
            guard let created else { return false }
            let second = Int64(created.timeIntervalSince1970.rounded(.down))
            for hours in -14...14 {
                for drift in -2...2 where seconds.contains(second + Int64(hours) * 3600 + Int64(drift)) {
                    return true
                }
            }
            return false
        }
    }

    /// The provider for `items`, from `fetch(ranges, keep)` (PhotoKit in the app, a fake in tests).
    static func provider(for items: [ImportItem],
                         fetch: ([ClosedRange<Date>], (Date?) -> Bool) -> [LibraryAssetRecord]) -> LibraryIndexProvider {
        let ranges = ranges(for: items)
        guard !ranges.isEmpty else { return LibraryIndexProvider(records: []) }
        return LibraryIndexProvider(records: fetch(ranges, timeFilter(for: items)))
    }

    static func live(_ ranges: [ClosedRange<Date>], keep: @escaping (Date?) -> Bool,
                     isCancelled: () -> Bool = { false }) -> [LibraryAssetRecord] {
        PhotosDateRangeReader.live(ranges, keep: keep, isCancelled: isCancelled).map(\.record)
    }
}
