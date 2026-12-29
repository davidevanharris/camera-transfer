import Foundation

// "Decided earlier": every photo file the person judged in Cull (kept, rejected, or left undecided in a
// burst they finished), recorded by the same identity the import ledger uses, so Import, Cull and the
// Wi-Fi camera pages never present it as new again.
//
// Identity (see `ContentIdentity`): original file name + byte size + capture time to the second (any
// whole-hour time-zone offset allowed), else name + size + modification time. A card that was
// reformatted and reuses the file name holds a different shot: its capture time (or, without one, its
// modification time) differs, so it is new. A content hash is stored when one is known; when both sides
// have one they must agree.
//
// Decisions made on another device are not known here (the record is on this device only).

/// What the person did with one file earlier.
enum ReviewVerdict: String, Codable, Sendable {
    case kept
    case rejected
    /// Seen in a burst the person finished without deciding this frame.
    case reviewed
    /// The decision was taken back ("Undecided", Undo, Forget all decisions): new again.
    case cleared
}

/// One line of the record.
struct ReviewedFileRecord: Codable, Equatable, Sendable {
    var identity: ContentIdentity
    var verdict: ReviewVerdict
    var at: Date
    /// Photos-library shots are recorded by their asset (they have no file identity).
    var assetIdentifier: String? = nil
    /// SHA-256 of the file when it was known.
    var sha256: String? = nil
}

/// Application Support/Reviewed/review-history.jsonl: append-only, written before the decision is
/// shown as saved. Existing Cull decisions (Culling/decisions.json) are copied in once.
final class ReviewHistoryStore: @unchecked Sendable {
    static let shared = ReviewHistoryStore()
    /// Posted after every change (on the thread that made it).
    static let didChange = Notification.Name("ReviewHistoryStore.didChange")

    let fileURL: URL
    /// Cull's decisions file, copied in the first time the record is read.
    let legacyDecisionsURL: URL?
    private let lock = NSLock()
    /// Lines are written in order, off the caller's thread (a swipe in Cull never waits for storage).
    private let writeQueue = DispatchQueue(label: "ReviewHistoryStore.write", qos: .utility)
    private var cache: [ReviewedFileRecord]?
    private var indexCache: ReviewHistoryIndex?

    static var directory: URL {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return support.appendingPathComponent("Reviewed", isDirectory: true)
    }

    init(directory: URL? = nil, legacyDecisionsURL: URL? = nil) {
        let base = directory ?? ReviewHistoryStore.directory
        fileURL = base.appendingPathComponent("review-history.jsonl")
        if let legacyDecisionsURL {
            self.legacyDecisionsURL = legacyDecisionsURL
        } else {
            self.legacyDecisionsURL = directory == nil ? CullStorage.directory.appendingPathComponent("decisions.json") : nil
        }
    }

    private var migrationMarker: URL { fileURL.deletingLastPathComponent().appendingPathComponent("migrated-cull-decisions") }

    func records() -> [ReviewedFileRecord] {
        lock.lock()
        defer { lock.unlock() }
        return loadLocked()
    }

    /// The lookup over the whole record (cached until the next write).
    func index() -> ReviewHistoryIndex {
        lock.lock()
        defer { lock.unlock() }
        if let indexCache { return indexCache }
        let built = ReviewHistoryIndex(records: loadLocked())
        indexCache = built
        return built
    }

    func append(_ newRecords: [ReviewedFileRecord]) {
        guard !newRecords.isEmpty else { return }
        lock.lock()
        // Appended in place: copying the whole record for every decision made "Accept Suggestions" slow.
        _ = loadLocked()
        cache?.append(contentsOf: newRecords)
        indexCache = nil
        // Queued under the lock, so a Forget All on another thread is queued before or after this write, never between.
        let url = fileURL
        writeQueue.async { ReviewHistoryStore.write(newRecords, to: url) }
        lock.unlock()
        // Outside the lock: observers read the index at once.
        NotificationCenter.default.post(name: ReviewHistoryStore.didChange, object: self)
    }

    /// Waits for lines still being written (tests, the app going to the background).
    func flush() {
        writeQueue.sync {}
    }

    /// Records Cull decisions by their keys (`CullContentID`). `.undecided` records "cleared".
    func record(_ decision: CullDecision, for ids: [CullContentID], at date: Date = Date()) {
        append(ids.compactMap { ReviewHistoryStore.record(id: $0, verdict: ReviewVerdict(decision), at: date) })
    }

    /// Frames of a burst the person finished without deciding them.
    func recordReviewed(_ ids: [CullContentID], at date: Date = Date()) {
        append(ids.compactMap { ReviewHistoryStore.record(id: $0, verdict: .reviewed, at: date) })
    }

    /// "Forget all decisions": every recorded file is new again (kept for an undo by `restore`).
    func clearAll() {
        lock.lock()
        cache = []
        indexCache = nil
        // On the write queue after the lines already queued (they go with the file), never waited for on the caller's
        // (main) thread: Forget All after Accept Suggestions on big bursts waited for every queued line.
        let url = fileURL, marker = migrationMarker
        writeQueue.async {
            try? FileManager.default.removeItem(at: url)
            // Never copy the old decisions in again.
            try? FileManager.default.createDirectory(at: marker.deletingLastPathComponent(), withIntermediateDirectories: true)
            FileManager.default.createFile(atPath: marker.path, contents: Data())
        }
        lock.unlock()
        NotificationCenter.default.post(name: ReviewHistoryStore.didChange, object: self)
    }

    func reset() {
        writeQueue.sync {}
        lock.lock()
        defer { lock.unlock() }
        cache = nil
        indexCache = nil
        try? FileManager.default.removeItem(at: fileURL)
        try? FileManager.default.removeItem(at: migrationMarker)
    }

    /// The record line for a Cull key; nil for keys it cannot read.
    static func record(id: CullContentID, verdict: ReviewVerdict, at date: Date) -> ReviewedFileRecord? {
        let raw = id.rawValue
        if raw.hasPrefix("P|") {
            let asset = String(raw.dropFirst(2))
            guard !asset.isEmpty else { return nil }
            return ReviewedFileRecord(identity: ContentIdentity(filename: "", size: 0, captureDate: nil, path: nil, modified: nil),
                                      verdict: verdict, at: date, assetIdentifier: asset)
        }
        guard let identity = identity(fromCullKey: raw) else { return nil }
        return ReviewedFileRecord(identity: identity, verdict: verdict, at: date)
    }

    /// "F|NAME|<capture ms>|<size>" or "F|NAME|-|<size>[|m<modified s>]" (see `CullContentID.file`).
    static func identity(fromCullKey raw: String) -> ContentIdentity? {
        var parts = raw.components(separatedBy: "|")
        guard parts.count >= 4, parts[0] == "F" else { return nil }
        parts.removeFirst()
        var modified: Date?
        if let last = parts.last, last.hasPrefix("m"), let seconds = Double(last.dropFirst()), parts.count >= 4 {
            modified = Date(timeIntervalSince1970: seconds)
            parts.removeLast()
        }
        guard parts.count >= 3, let size = Int64(parts[parts.count - 1]) else { return nil }
        let capture = parts[parts.count - 2]
        // A file name may itself hold "|" (never on a camera card, but keep it whole).
        let name = parts[0..<(parts.count - 2)].joined(separator: "|")
        guard !name.isEmpty else { return nil }
        var captureDate: Date?
        if capture != "-" {
            guard let millis = Double(capture) else { return nil }
            captureDate = Date(timeIntervalSince1970: millis / 1000)
        }
        if captureDate == nil && modified == nil { return nil }  // name + size alone is never enough
        return ContentIdentity(filename: name, size: size, captureDate: captureDate, path: nil, modified: modified)
    }

    // MARK: Disk

    private static func write(_ records: [ReviewedFileRecord], to fileURL: URL) {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        var data = Data()
        for record in records {
            guard let line = try? encoder.encode(record) else { continue }
            data.append(line)
            data.append(0x0A)
        }
        // Kept in memory if the write fails; the decision itself is also in Cull's own file.
        try? JSONLines.append(data, to: fileURL)
    }

    private func loadLocked() -> [ReviewedFileRecord] {
        if let cache { return cache }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        // Not readable yet (a phone locked since it started): not kept as "nothing reviewed" for the rest of the run.
        guard let lines = ChangeLog.read(fileURL) else { return [] }
        var loaded: [ReviewedFileRecord] = lines.compactMap { try? decoder.decode(ReviewedFileRecord.self, from: $0) }
        if !FileManager.default.fileExists(atPath: migrationMarker.path) {
            let migrated = migrateLocked()
            loaded.insert(contentsOf: migrated, at: 0)
        }
        cache = loaded
        return loaded
    }

    /// Copies Cull's existing decisions in, once (first launch with this version).
    private func migrateLocked() -> [ReviewedFileRecord] {
        var records: [ReviewedFileRecord] = []
        if let legacyDecisionsURL, let data = try? Data(contentsOf: legacyDecisionsURL),
           let decisions = try? JSONDecoder().decode([String: CullDecision].self, from: data) {
            let date = (try? legacyDecisionsURL.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? Date()
            for (key, decision) in decisions.sorted(by: { $0.key < $1.key }) where decision != .undecided {
                if let record = ReviewHistoryStore.record(id: CullContentID(rawValue: key), verdict: ReviewVerdict(decision), at: date) {
                    records.append(record)
                }
            }
            ReviewHistoryStore.write(records, to: fileURL)
        } else if let legacyDecisionsURL, FileManager.default.fileExists(atPath: legacyDecisionsURL.path) {
            // Unreadable now: try again next launch rather than lose the decisions.
            return []
        }
        try? FileManager.default.createDirectory(at: migrationMarker.deletingLastPathComponent(), withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: migrationMarker.path, contents: Data())
        return records
    }
}

extension ReviewVerdict {
    init(_ decision: CullDecision) {
        switch decision {
        case .keep: self = .kept
        case .reject: self = .rejected
        case .undecided: self = .cleared
        }
    }
}

/// The record, indexed for lookups by file identity, by Photos asset, and by shot (stem + capture time).
struct ReviewHistoryIndex: Sendable {
    private struct Latest: Sendable {
        var identity: ContentIdentity
        var verdict: ReviewVerdict
        var sha256: String?
    }

    /// Latest line per exact identity, grouped by name + size.
    private var byBucket: [String: [Latest]] = [:]
    /// Latest line per file name (for sources that do not know the size).
    private var byName: [String: [Latest]] = [:]
    /// Latest line per stem (Photos shots: the asset's original name without extension).
    private var byStem: [String: [Latest]] = [:]
    private var byAsset: [String: ReviewVerdict] = [:]

    init(records: [ReviewedFileRecord]) {
        var latest: [ContentIdentity: Latest] = [:]
        var order: [ContentIdentity] = []
        for record in records {
            if let asset = record.assetIdentifier {
                byAsset[asset] = record.verdict
                continue
            }
            if latest[record.identity] == nil { order.append(record.identity) }
            let sha = record.sha256 ?? latest[record.identity]?.sha256
            latest[record.identity] = Latest(identity: record.identity, verdict: record.verdict, sha256: sha)
        }
        for identity in order {
            guard let entry = latest[identity], entry.verdict != .cleared else { continue }
            byBucket[identity.bucket, default: []].append(entry)
            byName[identity.filename, default: []].append(entry)
            byStem[RawPairing.stem(of: identity.filename).uppercased(), default: []].append(entry)
        }
        byAsset = byAsset.filter { $0.value != .cleared }
    }

    var isEmpty: Bool { byBucket.isEmpty && byAsset.isEmpty }

    /// The earlier verdict for a file, nil when it was never judged (or the decision was taken back).
    func verdict(for identity: ContentIdentity, sha256: String? = nil) -> ReviewVerdict? {
        guard let candidates = byBucket[identity.bucket] else { return nil }
        let matching = candidates.filter { ReviewHistoryIndex.sameFile($0.identity, identity) }
            .filter { entry in
                guard let lhs = entry.sha256, let rhs = sha256 else { return true }
                return lhs.caseInsensitiveCompare(rhs) == .orderedSame
            }
        return ReviewHistoryIndex.strongest(matching.map(\.verdict))
    }

    /// For sources that list a name and a capture time but maybe no size (camera Wi-Fi listings).
    /// Without a capture time nothing matches: name and size alone could be a reused name.
    func verdict(filename: String, size: Int64?, captureDate: Date?) -> ReviewVerdict? {
        guard let captureDate else { return nil }
        if let size {
            return verdict(for: ContentIdentity(filename: filename, size: size, captureDate: captureDate, path: nil, modified: nil))
        }
        let second = Int64(captureDate.timeIntervalSince1970.rounded(.down))
        let matching = (byName[filename.uppercased()] ?? []).filter { entry in
            guard let recorded = entry.identity.captureSecond else { return false }
            return ContentIdentity.timesAgree(recorded, second, tolerance: 2)
        }
        return ReviewHistoryIndex.strongest(matching.map(\.verdict))
    }

    /// A Photos shot: by its asset, else by the files it came from (stem + capture time).
    func verdict(assetIdentifier: String?, stem: String, captureDate: Date?) -> ReviewVerdict? {
        if let assetIdentifier, let verdict = byAsset[assetIdentifier] { return verdict }
        guard let captureDate else { return nil }
        let second = Int64(captureDate.timeIntervalSince1970.rounded(.down))
        let matching = (byStem[stem.uppercased()] ?? []).filter { entry in
            guard let recorded = entry.identity.captureSecond else { return false }
            return ContentIdentity.timesAgree(recorded, second, tolerance: 2)
        }
        return ReviewHistoryIndex.strongest(matching.map(\.verdict))
    }

    /// Same file: same name and size, and capture times that agree; without capture times, the same
    /// modification time (and path when both know it). A reformatted card reusing the name is a
    /// different file (its times differ).
    static func sameFile(_ recorded: ContentIdentity, _ listed: ContentIdentity) -> Bool {
        guard recorded.filename == listed.filename, recorded.size == listed.size else { return false }
        if let lhs = recorded.captureSecond, let rhs = listed.captureSecond {
            return ContentIdentity.timesAgree(lhs, rhs)
        }
        guard recorded.captureSecond == nil || listed.captureSecond == nil else { return false }
        guard let lhs = recorded.modifiedSecond, let rhs = listed.modifiedSecond else { return false }
        if let lhsPath = recorded.path, let rhsPath = listed.path, lhsPath != rhsPath { return false }
        return abs(lhs - rhs) <= 2
    }

    /// Several lines can match one file (e.g. kept on the card, rejected later in Photos): the
    /// strongest decision wins (rejected over kept over reviewed).
    static func strongest(_ verdicts: [ReviewVerdict]) -> ReviewVerdict? {
        if verdicts.contains(.rejected) { return .rejected }
        if verdicts.contains(.kept) { return .kept }
        if verdicts.contains(.reviewed) { return .reviewed }
        return nil
    }
}

/// One listed file, for the pair rule.
struct ReviewListedFile: Sendable {
    var key: String
    var filename: String
    /// Folder on the source ("DCIM/100OMSYS"), uppercased; pairs live in one folder.
    var folder: String
    var captureDate: Date?
    var verdict: ReviewVerdict?
}

enum ReviewPairRule {
    /// Keys of the listed files that were rejected earlier. A RAW + JPEG pair where only one file was
    /// judged: a rejection covers its partner (same folder, same name stem, capture times that agree)
    /// unless the partner was itself kept. A keep is never carried over: an unjudged partner of a kept
    /// file stays as it is.
    static func rejectedKeys(_ files: [ReviewListedFile]) -> Set<String> {
        var rejected = Set(files.filter { $0.verdict == .rejected }.map(\.key))
        let byShot = Dictionary(grouping: files) { $0.folder + "|" + RawPairing.stem(of: $0.filename).uppercased() }
        for (_, group) in byShot where group.count > 1 {
            let rejectedMembers = group.filter { $0.verdict == .rejected }
            guard !rejectedMembers.isEmpty else { continue }
            for member in group where member.verdict == nil {
                let agrees = rejectedMembers.contains { other in
                    guard let lhs = member.captureDate, let rhs = other.captureDate else { return false }
                    return ContentIdentity.timesAgree(Int64(lhs.timeIntervalSince1970.rounded(.down)),
                                                      Int64(rhs.timeIntervalSince1970.rounded(.down)), tolerance: 2)
                }
                if agrees { rejected.insert(member.key) }
            }
        }
        return rejected
    }
}

extension ReviewPairRule {
    /// Ids of camera files (Wi-Fi listing) rejected in Cull earlier. A listing without capture times
    /// matches nothing: a reused file name must stay new.
    static func rejectedCameraFiles(_ photos: [RemotePhoto], index: ReviewHistoryIndex) -> Set<String> {
        guard !index.isEmpty, !photos.isEmpty else { return [] }
        let listed = photos.map { photo in
            ReviewListedFile(key: photo.id, filename: photo.filename,
                             folder: ((photo.storage ?? "") + "/" + photo.folder).uppercased(),
                             captureDate: photo.date,
                             verdict: index.verdict(filename: photo.filename, size: photo.size, captureDate: photo.date))
        }
        return rejectedKeys(listed)
    }
}
