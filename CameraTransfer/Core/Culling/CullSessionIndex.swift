import Foundation

// Continue Reviewing: the culls that were opened (or analysed overnight) and not finished, so the Cull
// screen can list them and reopen one from its saved analysis and saved decisions. This file is the pure
// part (identity, the list's rules, the words) and the small store; all of it is unit-tested
// (CullSessionIndexTests). Only counts, dates, titles and local identifiers are kept: no picture, no place.

/// One unfinished cull.
struct CullSessionRecord: Codable, Equatable, Identifiable, Sendable {
    enum Kind: String, Codable, Sendable {
        case photos     // Apple Photos, with `photosScope`
        case folder     // a card or folder, with `folderBookmark`
        case library    // the photos kept in this app
    }

    /// The scope's identity (`CullSessionIdentity`): the same scope opened again is the same record.
    var id: String
    var kind: Kind
    var photosScope: CullPhotosScope?
    var excludeFavorites = false
    /// Security-scoped bookmark of a card or folder (stays on this device).
    var folderBookmark: Data?
    /// The name the app already gives the source ("Dec 20, 2026", an album's name, a card's name).
    var title: String
    /// Capture dates of the first and last photo.
    var firstDate: Date?
    var lastDate: Date?
    /// Photos in the scope when it was last open (the chosen cameras only).
    var photoCount: Int
    /// Bursts that still need review when it was last open; nil when not known yet (analysed overnight,
    /// never opened).
    var burstsToReview: Int?
    /// The analysis of the shown photos was complete when it was last open.
    var analysisComplete = false
    /// `FrameAnalysis.currentVersion` of the saved analysis.
    var analysisVersion: Int
    /// When it was last open (or added by the overnight analysis).
    var lastOpened: Date
    /// A photo to show as the row's picture (Photos local identifier).
    var thumbnailAssetID: String?
    /// Photos analysed overnight since it was last open.
    var analysedOvernight = 0
    /// Added by the overnight analysis, not opened since.
    var addedOvernight = false
}

/// Stable identities for scopes. A day or a date range is named by its calendar days ("2026-12-20"), so a
/// change of time zone does not make a new record; a set of picked photos by their count and a hash.
enum CullSessionIdentity {
    static let library = "library"

    static func photos(_ scope: CullPhotosScope, excludeFavorites: Bool, calendar: Calendar = .current) -> String {
        let base: String
        switch scope {
        case .recent(let count): base = "recent|\(count)"
        case .day(let date): base = "day|" + dayText(date, calendar: calendar)
        case .dateRange(let start, let end): base = "range|" + dayText(start, calendar: calendar) + "|" + dayText(end, calendar: calendar)
        case .album(let identifier, _): base = "album|" + identifier
        case .assets(let identifiers, _): base = "assets|\(identifiers.count)|" + stableHash(identifiers.sorted().joined(separator: ","))
        case .allVisible: base = "all"
        }
        return "photos|" + base + (excludeFavorites ? "|nofav" : "")
    }

    /// A card or folder: the volume's identity and the folder's path on it (the mount path of a card
    /// changes between connections), else the path.
    static func folder(volumeID: String?, pathOnVolume: String) -> String {
        "folder|" + (volumeID ?? "-") + "|" + pathOnVolume
    }

    /// "2026-12-20" in `calendar`.
    static func dayText(_ date: Date, calendar: Calendar = .current) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 1970, c.month ?? 1, c.day ?? 1)
    }

    /// FNV-1a, 64 bit, as hex: the same text gives the same value on every launch (Swift's `hashValue` does not).
    static func stableHash(_ text: String) -> String {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in text.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x0000_0100_0000_01b3
        }
        return String(hash, radix: 16)
    }
}

/// The list's rules. Pure.
enum CullSessionIndex {
    /// The most culls listed; the ones opened longest ago go first beyond this.
    static let cap = 30

    /// Most recently opened first.
    static func sorted(_ records: [CullSessionRecord]) -> [CullSessionRecord] {
        records.sorted { lhs, rhs in
            lhs.lastOpened != rhs.lastOpened ? lhs.lastOpened > rhs.lastOpened : lhs.id < rhs.id
        }
    }

    /// Adds or replaces (by id), newest first, at most `cap`.
    static func upsert(_ records: [CullSessionRecord], _ record: CullSessionRecord, cap: Int = cap) -> [CullSessionRecord] {
        var list = records.filter { $0.id != record.id }
        list.append(record)
        return Array(sorted(list).prefix(max(0, cap)))
    }

    static func remove(_ records: [CullSessionRecord], id: String) -> [CullSessionRecord] {
        records.filter { $0.id != id }
    }

    /// Culls whose photos are all gone are dropped quietly. `counts` holds the photos found now, by id; a
    /// record that was not counted (a card that is not connected) stays.
    static func droppingGone(_ records: [CullSessionRecord], counts: [String: Int]) -> [CullSessionRecord] {
        records.filter { record in
            guard let count = counts[record.id] else { return true }
            return count > 0
        }
    }

    /// The saved analysis was made by an older version of the analysis: opening it analyses the photos again.
    static func isStale(_ record: CullSessionRecord, currentVersion: Int = FrameAnalysis.currentVersion) -> Bool {
        record.analysisVersion != currentVersion
    }

    /// A cull leaves the list when Finish was applied and nothing is left to review. Finish applied with
    /// bursts still to review keeps it listed: the point of the list is what is not reviewed yet.
    static func leavesList(finishApplied: Bool, burstsToReview: Int?, analysisComplete: Bool) -> Bool {
        finishApplied && analysisComplete && burstsToReview == 0
    }

    /// New photos in a scope since it was last open (0 when photos were removed).
    static func newPhotos(now: Int, before: Int) -> Int {
        max(0, now - before)
    }
}

/// What the rows say.
enum CullContinueWording {
    static let sectionTitle = "Continue Reviewing"
    static let remove = "Remove from List"
    static let footer = "Opens with the saved analysis and your Keep and Reject marks. Removing one from this list deletes no photos."

    /// "Removed “Dec 20, 2026” from the list. No photos were deleted and your marks are kept."
    static func removed(_ title: String) -> String {
        "Removed \u{201C}\(title)\u{201D} from the list. No photos were deleted and your marks are kept."
    }

    /// "412 photos · 31 bursts to review", "412 photos · all reviewed, Finish to apply", "412 photos · analysis not finished".
    static func detail(_ record: CullSessionRecord, locale: Locale = .current) -> String {
        let photos = count(record.photoCount, "photo", locale)
        if record.addedOvernight || record.burstsToReview == nil {
            return photos + " \u{00B7} ready to review"
        }
        if !record.analysisComplete {
            return photos + " \u{00B7} analysis not finished"
        }
        let left = record.burstsToReview ?? 0
        if left == 0 { return photos + " \u{00B7} all reviewed, Finish to apply your marks" }
        return photos + " \u{00B7} " + count(left, "burst", locale) + " to review"
    }

    /// The third line: an older analysis, or photos analysed overnight.
    static func note(_ record: CullSessionRecord, currentVersion: Int = FrameAnalysis.currentVersion, locale: Locale = .current) -> String? {
        if CullSessionIndex.isStale(record, currentVersion: currentVersion) {
            return "Updating after an app update. Your marks stay, and the earlier results show until then."
        }
        if record.analysedOvernight > 0 {
            return count(record.analysedOvernight, "photo", locale) + " analyzed overnight"
        }
        return nil
    }

    /// "Dec 18 – 20, 2026", "Dec 20, 2026", nil without dates.
    static func dateRange(first: Date?, last: Date?, calendar: Calendar = .current, locale: Locale = .current) -> String? {
        guard let first else { return nil }
        let style = Date.FormatStyle(date: .abbreviated, time: .omitted, locale: locale, calendar: calendar, timeZone: calendar.timeZone)
        guard let last, !calendar.isDate(first, inSameDayAs: last) else { return first.formatted(style) }
        let interval = Date.IntervalFormatStyle(date: .abbreviated, time: .omitted, locale: locale, calendar: calendar,
                                                timeZone: calendar.timeZone)
        return (min(first, last)..<max(first, last)).formatted(interval)
    }

    /// "12 new photos added" when a cull opens with photos it did not have before.
    static func newPhotos(_ count: Int, locale: Locale = .current) -> String? {
        guard count > 0 else { return nil }
        return Self.count(count, "new photo", locale) + " added since you last opened this. Only they are analyzed."
    }

    /// The quiet line while photos shown with an earlier analysis are analysed again: "Updating analysis: 120 of
    /// 400"; when the analysis is not running: "Earlier analysis shown for 280 photos. It updates when you continue,
    /// or overnight."
    static func updating(stale: Int, total: Int, running: Bool, locale: Locale = .current) -> String? {
        guard stale > 0 else { return nil }
        if running, total > 0 {
            let done = max(0, total - stale)
            return "Updating analysis: \(done.formatted(.number.locale(locale))) of \(total.formatted(.number.locale(locale)))"
        }
        return "Earlier analysis shown for " + count(stale, "photo", locale) + ". It updates when you continue, or overnight."
    }

    /// Spoken for a row.
    static func accessibility(_ record: CullSessionRecord, dates: String?) -> String {
        [record.title, dates, detail(record), note(record)].compactMap { $0 }.joined(separator: ", ")
    }

    static func count(_ value: Int, _ noun: String, _ locale: Locale) -> String {
        let number = value.formatted(.number.locale(locale))
        return value == 1 ? "\(number) \(noun)" : "\(number) \(noun)s"
    }
}

/// Application Support/Culling/sessions.json. Safe from any thread (one lock).
final class CullSessionIndexStore: @unchecked Sendable {
    static let shared = CullSessionIndexStore()

    struct Contents: Codable, Equatable {
        static let currentVersion = 1
        var version = Contents.currentVersion
        var records: [CullSessionRecord] = []
        /// Removed with "Remove from List": the overnight analysis does not add them back unless photos are
        /// added to them (id -> photos when removed).
        var removed: [String: Int] = [:]
    }

    /// The most removed ids remembered.
    static let removedCap = 200

    let fileURL: URL
    private let lock = NSLock()
    private var cached: Contents?

    init(directory: URL? = nil) {
        let base = directory ?? CullStorage.directory
        fileURL = base.appendingPathComponent("sessions.json")
    }

    /// Newest first.
    func records() -> [CullSessionRecord] {
        lock.lock()
        defer { lock.unlock() }
        return CullSessionIndex.sorted(loadLocked().records)
    }

    func record(id: String) -> CullSessionRecord? {
        lock.lock()
        defer { lock.unlock() }
        return loadLocked().records.first { $0.id == id }
    }

    func upsert(_ record: CullSessionRecord) {
        mutate { contents in
            contents.records = CullSessionIndex.upsert(contents.records, record)
            contents.removed[record.id] = nil
        }
    }

    /// "Remove from List": only this list changes; no photo and no decision.
    func remove(id: String) {
        mutate { contents in
            if let record = contents.records.first(where: { $0.id == id }) {
                contents.removed[id] = record.photoCount
                // Over the cap: another one goes, never the one just removed (a dictionary's first entry is any).
                if contents.removed.count > CullSessionIndexStore.removedCap,
                   let other = contents.removed.keys.first(where: { $0 != id }) {
                    contents.removed[other] = nil
                }
            }
            contents.records = CullSessionIndex.remove(contents.records, id: id)
        }
    }

    /// Finished (Finish applied, nothing left to review): leaves the list without being remembered as removed.
    func finish(id: String) {
        mutate { $0.records = CullSessionIndex.remove($0.records, id: id) }
    }

    /// Photos the cull had when it was removed from the list, or nil when it was not removed.
    func removedCount(id: String) -> Int? {
        lock.lock()
        defer { lock.unlock() }
        return loadLocked().removed[id]
    }

    func dropGone(counts: [String: Int]) {
        mutate { $0.records = CullSessionIndex.droppingGone($0.records, counts: counts) }
    }

    func mutate(_ change: (inout Contents) -> Void) {
        lock.lock()
        defer { lock.unlock() }
        var contents = loadLocked()
        let before = contents
        change(&contents)
        guard contents != before else { return }
        // Never over a file this run could not read (nothing is kept: it is read again next time) or that a newer
        // version wrote (kept in memory only).
        guard !fileUnreadable else { return }
        cached = contents
        guard !keepFile else { return }
        do {
            try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(contents).write(to: fileURL, options: .atomic)
        } catch {
            // Kept in memory; written with the next change.
        }
    }

    func clear() {
        lock.lock()
        defer { lock.unlock() }
        cached = Contents()
        keepFile = false
        try? FileManager.default.removeItem(at: fileURL)
    }

    /// The file is there but is not written over: it could not be read (then it is read again next time) or a
    /// newer version of the app wrote it.
    private var keepFile = false
    private var fileUnreadable = false

    /// A missing, unreadable or newer-format file reads as empty, never as an error. A damaged file is set aside.
    private func loadLocked() -> Contents {
        if let cached { return cached }
        var loaded = Contents()
        keepFile = false
        fileUnreadable = false
        switch ChangeLog.readSnapshot(fileURL) {
        case .missing:
            break
        case .unreadable:
            // Not kept: read again on the next look.
            keepFile = true
            fileUnreadable = true
            return loaded
        case .data(let data):
            if let decoded = try? JSONDecoder().decode(Contents.self, from: data) {
                if decoded.version <= Contents.currentVersion { loaded = decoded } else { keepFile = true }
            } else {
                let aside = fileURL.deletingLastPathComponent()
                    .appendingPathComponent("sessions.unreadable-\(Int(Date().timeIntervalSince1970)).json")
                try? FileManager.default.moveItem(at: fileURL, to: aside)
            }
        }
        cached = loaded
        return loaded
    }
}
