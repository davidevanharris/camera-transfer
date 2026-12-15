import Foundation
import Photos

/// Photos items in a range of capture times, read with one fetch (`creationDate` between two
/// dates); only these candidates have their resources' file names listed. Used where a whole
/// library walk would be far too slow: an import's second line of defence against adding an item
/// twice, and the "already in Photos" check of one card.
enum PhotosDateRangeReader {
    /// One candidate asset.
    struct Candidate: Equatable, Sendable {
        var record: LibraryAssetRecord
        /// When the asset was last changed in the library (for a new asset: when it was added).
        var modified: Date?
    }

    /// The live reader: `creationDate` in any of `ranges` (or, with `createdSince`, after it), one
    /// fetch; `keep` (when given) skips candidates before their resources are listed (the slow part).
    /// `isCancelled` is asked between pages of 200 assets.
    static func live(_ ranges: [ClosedRange<Date>], createdSince: Date? = nil,
                     keep: ((Date?) -> Bool)? = nil, isCancelled: () -> Bool = { false }) -> [Candidate] {
        guard PhotoAccess.canReadOwnAssets, !ranges.isEmpty || createdSince != nil else { return [] }
        var parts: [NSPredicate] = ranges.map {
            NSPredicate(format: "creationDate >= %@ AND creationDate <= %@", $0.lowerBound as NSDate, $0.upperBound as NSDate)
        }
        if let createdSince { parts.append(NSPredicate(format: "creationDate >= %@", createdSince as NSDate)) }
        let options = PHFetchOptions()
        options.predicate = parts.count == 1 ? parts[0] : NSCompoundPredicate(orPredicateWithSubpredicates: parts)
        options.includeHiddenAssets = true
        options.wantsIncrementalChangeDetails = false
        // Never Shared Album items: they are reduced copies, not the originals this import added
        // (or that a card holds).
        options.includeAssetSourceTypes = [.typeUserLibrary, .typeiTunesSynced]
        let assets = PHAsset.fetchAssets(with: options)
        var result: [Candidate] = []
        var index = 0
        while index < assets.count {
            if isCancelled() { break }
            let end = min(index + 200, assets.count)
            autoreleasepool {
                for position in index..<end {
                    let asset = assets.object(at: position)
                    if let keep, !keep(asset.creationDate) { continue }
                    result.append(Candidate(record: LibraryIndexStore.record(for: asset), modified: asset.modificationDate))
                }
            }
            index = end
        }
        return result
    }

    /// The capture-time range of `dates`, widened by `margin` on both sides (nil: no dates).
    static func range(of dates: [Date], margin: TimeInterval) -> ClosedRange<Date>? {
        guard let low = dates.min(), let high = dates.max() else { return nil }
        return low.addingTimeInterval(-margin)...high.addingTimeInterval(margin)
    }
}

/// Second line of defence on resume: finds the items a change the app ended in did add, by file
/// name and capture time, when their journaled identifiers were not found.
enum PhotosAddedFinder {
    struct Wanted: Equatable, Sendable {
        var unitID: String
        /// Original file names Photos keeps (uppercased): the primary, and the RAW of a pair.
        var names: [String]
        /// Capture time in whole seconds (EXIF, zone-less: whole-hour differences are accepted).
        var captureSecond: Int64?
        var captureDate: Date?
        /// Every time known for the unit's files (capture and file dates), any of which Photos may
        /// have used as the item's creation date.
        var otherSeconds: [Int64] = []

        init(_ unit: ImportUnit) {
            unitID = unit.id
            names = unit.items.map { LibraryStore.sanitize($0.filename, fallback: "file").uppercased() }
            let date = unit.primary.captureDate ?? unit.primary.modified
            captureDate = date
            captureSecond = date.map { Int64($0.timeIntervalSince1970.rounded(.down)) }
            otherSeconds = unit.items.flatMap { [$0.captureDate, $0.modified].compactMap { $0 } }
                .map { Int64($0.timeIntervalSince1970.rounded(.down)) }
        }

        init(unitID: String, names: [String], captureDate: Date?) {
            self.unitID = unitID
            self.names = names.map { $0.uppercased() }
            self.captureDate = captureDate
            captureSecond = captureDate.map { Int64($0.timeIntervalSince1970.rounded(.down)) }
        }
    }

    static func liveCandidates(_ range: ClosedRange<Date>, since: Date) -> [PhotosDateRangeReader.Candidate] {
        PhotosDateRangeReader.live([range], createdSince: since)
    }

    static func stem(_ name: String) -> String {
        (name as NSString).deletingPathExtension.uppercased()
    }

    /// What one search saw (for the import log).
    struct Stats: Equatable, Sendable {
        var candidates = 0
        var sameName = 0
        var matched = 0
        var matchedOlder = 0
        /// A few same-name candidates that did not match, with their times (diagnostics).
        var samples: [String] = []
    }

    /// Unit id -> asset, with ONE read of candidates (`candidates(range, since)`: creation date in
    /// the units' capture span or after `since`): an asset whose original file names include every
    /// name of the unit (a pair's RAW too) and whose creation date agrees with the capture time or
    /// falls inside this import (`since` to now: Photos dates an item it cannot read a date from
    /// when it is added). Assets changed since `since` (the session) are taken first;
    /// an older one with the same names and capture time is the same photo already in Photos, so it
    /// is taken too rather than adding a second copy. Each asset matches one unit at most.
    static func find(_ wanted: [Wanted], since: Date, excluding: Set<String> = [],
                     candidates: (ClosedRange<Date>, Date) -> [PhotosDateRangeReader.Candidate]) -> [String: String] {
        find(wanted, since: since, excluding: excluding, candidates: candidates, stats: nil)
    }

    static func find(_ wanted: [Wanted], since: Date, excluding: Set<String>,
                     candidates: (ClosedRange<Date>, Date) -> [PhotosDateRangeReader.Candidate],
                     stats: UnsafeMutablePointer<Stats>?) -> [String: String] {
        let dated = wanted.filter { $0.captureSecond != nil && !$0.names.isEmpty }
        var times: [Date] = []
        for unit in dated {
            if let date = unit.captureDate { times.append(date) }
            for second in unit.otherSeconds { times.append(Date(timeIntervalSince1970: TimeInterval(second))) }
        }
        guard let range = PhotosDateRangeReader.range(of: times, margin: 15 * 3600) else { return [:] }
        // Newest first: the session's own items before any older copy.
        let found = candidates(range, since).sorted { ($0.modified ?? .distantPast) > ($1.modified ?? .distantPast) }
        stats?.pointee.candidates = found.count
        var byName: [String: [PhotosDateRangeReader.Candidate]] = [:]
        for candidate in found {
            for name in Set(candidate.record.filenames) { byName[name, default: []].append(candidate) }
        }
        var used: Set<String> = excluding
        var result: [String: String] = [:]
        let sinceSecond = Int64(since.timeIntervalSince1970.rounded(.down))
        let nowSecond = Int64(Date().timeIntervalSince1970.rounded(.up)) + 60
        for unit in dated {
            guard let second = unit.captureSecond, let first = unit.names.first else { continue }
            let named = byName[first] ?? []
            if !named.isEmpty { stats?.pointee.sameName += 1 }
            func describe(_ candidate: PhotosDateRangeReader.Candidate) -> String {
                "\(first): asset created \(candidate.record.created.map(String.init) ?? "none"), capture \(second), "
                    + "since \(sinceSecond), names \(candidate.record.filenames.joined(separator: "+")), used \(used.contains(candidate.record.id))"
            }
            let match = named.first { candidate in
                let record = candidate.record
                guard !used.contains(record.id), let created = record.created else { return false }
                // The capture time, or, where Photos dated the item when it was added (no date it
                // could read in the file), a creation date inside this import's own time.
                let sameTime = ContentIdentity.timesAgree(created, second, tolerance: 2)
                    || unit.otherSeconds.contains { ContentIdentity.timesAgree(created, $0, tolerance: 2) }
                let addedNow = created >= sinceSecond && created <= nowSecond
                guard sameTime || addedNow else { return false }
                // The primary's name exactly; the RAW's by its name without extension too (Photos
                // can report an alternate RAW resource under another extension: a DNG as .TIF in
                // the simulator).
                return unit.names.enumerated().allSatisfy { index, name in
                    record.filenames.contains(name)
                        || (index > 0 && record.filenames.contains { other in
                            other != first && PhotosAddedFinder.stem(other) == PhotosAddedFinder.stem(name)
                        })
                }
            }
            if match == nil, let sample = named.first, (stats?.pointee.samples.count ?? 3) < 3 {
                stats?.pointee.samples.append(describe(sample))
            }
            if let match {
                used.insert(match.record.id)
                result[unit.unitID] = match.record.id
                stats?.pointee.matched += 1
                if let modified = match.modified, modified < since { stats?.pointee.matchedOlder += 1 }
            }
        }
        return result
    }
}
