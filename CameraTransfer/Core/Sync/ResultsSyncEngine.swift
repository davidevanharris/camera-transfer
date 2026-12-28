import Foundation

// Results sync: this device's side. Builds this device's document from the stores Cull and Best Photos
// already keep, and applies documents from other devices to them. Applying adds marks (by the merge rules),
// saved analyses for photos that have none, finished Best Photos days and rows in Continue Reviewing, and
// takes back a mark where another device cleared it later. It never deletes a photo, a file or a result,
// and never starts anything: a Reject that arrives is a mark until the person finishes a cull on this device.
//
// Results for photos this device does not have (yet) wait in the inbox (Application Support/ResultsSync/
// inbox.photoresults) and are applied when the photos appear: when a cull opens (`applyPending(to:)`), or at
// the next import or sync.

/// What an import did, for the words after it.
struct ResultsImportSummary: Equatable, Sendable {
    /// Marks that were new or newer than this device's.
    var decisions = 0
    /// Marks on this device taken back because another device cleared them later.
    var cleared = 0
    /// Analyzed photos this device had no result for.
    var analyses = 0
    var bestDays = 0
    var sessions = 0
    /// Of the above, results kept for photos that are not on this device.
    var waitingForPhotos = 0
    /// Some of the marks were Rejects.
    var includesRejects = false
    /// Documents ignored because a newer version of the app wrote them.
    var newerIgnored = 0
    var unreadable = 0

    var addedNothing: Bool { decisions + cleared + analyses + bestDays + sessions == 0 }
}

protocol ResultsSyncEngine: AnyObject, Sendable {
    /// This device's install ID (the `device` of the documents it writes).
    var deviceID: String { get }
    /// This device's results (and the ones waiting for photos, so they travel on), as one document.
    func exportDocument(includeAnalyses: Bool) async -> ResultsDocument
    /// Merges documents from other devices into this device.
    func importDocuments(_ documents: [ResultsDocument]) async -> ResultsImportSummary
    /// Lets go of clears older than a year that every device whose documents were ever seen has seen
    /// (`documents`: every document read from the transport just now). Returns how many.
    @discardableResult
    func pruneOldClears(seen documents: [ResultsDocument]) async -> Int
    /// A number that changes whenever an analysis is stored on this device (nil: not known, so analyses are
    /// always written). Cheap: it never reads the analyses.
    func analysisRevision() -> Int?
}

extension ResultsSyncEngine {
    @discardableResult
    func pruneOldClears(seen documents: [ResultsDocument]) async -> Int { 0 }
    func analysisRevision() -> Int? { nil }
}

/// How long a clear is kept at least (see `ResultsLocalEngine.pruneNow`).
enum ResultsClearRetention {
    static let millis: Int64 = 365 * 24 * 3600 * 1000
}

/// Where a key of this device leads in a results document.
enum ResultsLocalKeys {
    /// A cache key ("F|…", "P2|<id>", either with "|D=<detector>") split into its base and detector ("" for
    /// Built-in). Nil for keys that are not shared: an edited Photos asset ("P2|<id>|<stamp>") and the
    /// older formats.
    static func analysisBase(_ key: String) -> (base: String, detector: String)? {
        var base = key
        var detector = ""
        if let range = key.range(of: CullAnalysisKey.detectorMarker) {
            base = String(key[..<range.lowerBound])
            detector = String(key[range.upperBound...])
        }
        if base.hasPrefix("F|") { return (base, detector) }
        if base.hasPrefix("P2|"), base.split(separator: "|", omittingEmptySubsequences: false).count == 2 { return (base, detector) }
        return nil
    }

    /// The Photos local identifier of a decision id "P|<id>" or a cache base "P2|<id>".
    static func photosIdentifier(_ raw: String) -> String? {
        if raw.hasPrefix("P2|") { return String(raw.dropFirst(3)) }
        if raw.hasPrefix("P|") { return String(raw.dropFirst(2)) }
        return nil
    }

    /// The cache base for a decision id (a file's id is its own base; "P|<id>" -> "P2|<id>").
    static func analysisBase(forDecision id: CullContentID) -> String? {
        if id.rawValue.hasPrefix("F|") { return id.rawValue }
        if let asset = photosIdentifier(id.rawValue), id.rawValue.hasPrefix("P|") { return "P2|" + asset }
        return nil
    }

    /// Photo keys for local raw keys (decision ids or cache bases). Photos assets need their shared
    /// identifier, looked up in one go.
    static func photoKeys(for raws: [String], photos: ResultsLocalPhotos) -> [String: String] {
        var result: [String: String] = [:]
        var assets: [String: [String]] = [:]
        for raw in raws {
            if raw.hasPrefix("F|") {
                result[raw] = ResultsPhotoKey.file(CullContentID(rawValue: raw))
            } else if let asset = photosIdentifier(raw), !asset.isEmpty {
                assets[asset, default: []].append(raw)
            }
        }
        if !assets.isEmpty {
            let shared = photos.sharedIdentifiers(forLocal: Array(assets.keys))
            for (asset, raws) in assets {
                guard let id = shared[asset], let key = ResultsPhotoKey.photos(sharedIdentifier: id) else { continue }
                for raw in raws { result[raw] = key }
            }
        }
        return result
    }
}

/// Results waiting for photos this device does not have, and who made the Best Photos days taken from
/// another device. One small file; safe from any thread.
final class ResultsInboxStore: @unchecked Sendable {
    struct Contents: Codable, Equatable {
        var document = ResultsDocument(device: "")
        /// Day -> install ID of the device whose run this device took.
        var bestDayOrigins: [String: String] = [:]
        /// Every other device whose documents results sync has read: a clear is let go only once each of
        /// them has it (see `ResultsLocalEngine.pruneNow`).
        var knownDevices: Set<String> = []
        /// Not saved: read while the inbox file was there but could not be read, so it holds none of what the file
        /// does. `save` never writes it over the file, also once the file can be read.
        var fromUnreadableFile = false

        private enum CodingKeys: String, CodingKey { case document, bestDayOrigins, knownDevices }

        init() {}

        /// Inbox files from earlier builds have no `knownDevices`.
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            document = try c.decodeIfPresent(ResultsDocument.self, forKey: .document) ?? ResultsDocument(device: "")
            bestDayOrigins = try c.decodeIfPresent([String: String].self, forKey: .bestDayOrigins) ?? [:]
            knownDevices = try c.decodeIfPresent(Set<String>.self, forKey: .knownDevices) ?? []
        }
    }

    let fileURL: URL
    private let lock = NSLock()
    /// Whether the inbox has nothing in it, known since the last read or write (nil: not looked at yet). The
    /// contents themselves are not kept: other devices' results for photos not on this device could stay in
    /// memory for as long as the app runs, also while it waits in the background.
    private var knownEmpty: Bool?
    /// The file was there but could not be read (a phone locked since it started): nothing is written over it.
    private var unreadable = false

    init(directory: URL? = nil) {
        fileURL = (directory ?? ResultsDecisionLedger.directory).appendingPathComponent("inbox.json")
    }

    func load() -> Contents {
        lock.lock()
        defer { lock.unlock() }
        return loadLocked()
    }

    private func loadLocked() -> Contents {
        var loaded = Contents()
        switch ChangeLog.readSnapshot(fileURL) {
        case .data(let data):
            unreadable = false
            let inflated = (try? (data as NSData).decompressed(using: .lzfse) as Data) ?? data
            if let decoded = try? JSONDecoder().decode(Contents.self, from: inflated) { loaded = decoded }
        case .unreadable:
            unreadable = true
            loaded.fromUnreadableFile = true
            return loaded
        case .missing:
            unreadable = false
        }
        knownEmpty = loaded.document.isEmpty
        return loaded
    }

    func save(_ contents: Contents) {
        lock.lock()
        defer { lock.unlock() }
        // Never what was built from a read that could not see the file (it may be readable by now: written, it would
        // replace what only the file holds; the next merge reads it again).
        guard !contents.fromUnreadableFile else { return }
        // Never over a file that could not be read: what is written would lack what only it holds.
        if unreadable {
            _ = loadLocked()
            if unreadable { return }
        }
        guard let json = try? JSONEncoder().encode(contents),
              let data = try? (json as NSData).compressed(using: .lzfse) as Data else { return }
        try? FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        guard (try? data.write(to: fileURL, options: .atomic)) != nil else { return }
        knownEmpty = contents.document.isEmpty
    }

    var isEmpty: Bool {
        lock.lock()
        defer { lock.unlock() }
        if let knownEmpty { return knownEmpty }
        return loadLocked().document.isEmpty
    }

    func clear() {
        lock.lock()
        defer { lock.unlock() }
        knownEmpty = true
        unreadable = false
        try? FileManager.default.removeItem(at: fileURL)
    }
}

/// The real engine over this device's stores.
final class ResultsLocalEngine: ResultsSyncEngine, @unchecked Sendable {
    static let shared = ResultsLocalEngine()

    /// Posted (on any thread) after marks from another device were saved in this device's decisions, so an
    /// open Cull or Best Photos screen can show them without being opened again. The object is the
    /// `CullDecisionStore` that changed (see `ResultsMarksArrivedObserver`).
    static let marksArrived = Notification.Name("ResultsLocalEngine.marksArrived")

    let device: String
    private let decisions: CullDecisionStore
    private let cache: CullAnalysisCache
    private let bestDays: BestDayStore
    private let sessions: CullSessionIndexStore
    private let ledger: ResultsDecisionLedger
    private let inbox: ResultsInboxStore
    private let photos: ResultsLocalPhotos
    private let history: ReviewHistoryStore?
    private let calendar: Calendar
    private let now: @Sendable () -> Date
    var deviceID: String { device }
    /// One export or import at a time.
    private let operation = NSLock()

    init(device: String = ResultsInstallID.current(),
         decisions: CullDecisionStore = .shared,
         cache: CullAnalysisCache = .shared,
         bestDays: BestDayStore = .shared,
         sessions: CullSessionIndexStore = .shared,
         ledger: ResultsDecisionLedger = .shared,
         inbox: ResultsInboxStore = ResultsInboxStore(),
         photos: ResultsLocalPhotos = PhotoKitResultsPhotos(),
         history: ReviewHistoryStore? = .shared,
         calendar: Calendar = .current,
         now: @escaping @Sendable () -> Date = { Date() }) {
        self.device = device
        self.decisions = decisions
        self.cache = cache
        self.bestDays = bestDays
        self.sessions = sessions
        self.ledger = ledger
        self.inbox = inbox
        self.photos = photos
        self.history = history
        self.calendar = calendar
        self.now = now
    }

    func analysisRevision() -> Int? { cache.revision }

    func exportDocument(includeAnalyses: Bool) async -> ResultsDocument {
        await Task.detached(priority: .utility) { [self] in exportNow(includeAnalyses: includeAnalyses) }.value
    }

    func importDocuments(_ documents: [ResultsDocument]) async -> ResultsImportSummary {
        await Task.detached(priority: .userInitiated) { [self] in importNow(documents) }.value
    }

    func pruneOldClears(seen documents: [ResultsDocument]) async -> Int {
        await Task.detached(priority: .utility) { [self] in pruneNow(seen: documents) }.value
    }

    /// Synchronous export (call off the main thread).
    func exportNow(includeAnalyses: Bool) -> ResultsDocument {
        operation.lock()
        defer { operation.unlock() }
        let local = localDocument(includeAnalyses: includeAnalyses)
        var waiting = inbox.load().document
        if !includeAnalyses { waiting.analyses = [:] }
        return ResultsMerge.merge(local, waiting, device: device)
    }

    /// Synchronous import (call off the main thread).
    func importNow(_ documents: [ResultsDocument]) -> ResultsImportSummary {
        operation.lock()
        defer { operation.unlock() }
        // This device's own documents (read back from iCloud) hold nothing new: skipped, saving a full pass.
        var incoming = ResultsMerge.merge(documents.filter { $0.device != device }, device: device)
        var contents = inbox.load()
        let loaded = contents
        let light = localDocument(includeAnalyses: false)
        let base = ResultsMerge.merge(light, contents.document, device: device)
        // A clear older than the retention may already have been let go here (`pruneNow`): taken in only
        // where it takes back an older mark this device still has, so it does not come back for ever.
        let horizon = ResultsTime.millis(now()) - ResultsClearRetention.millis
        incoming.decisions = incoming.decisions.filter { key, entry in
            guard entry.isClear, entry.at < horizon else { return true }
            guard let have = base.decisions[key], have.isExplicit else { return false }
            return ResultsMerge.decisionWins(entry, over: have)
        }
        let changes = ResultsMerge.changes(from: base, to: ResultsMerge.merge(base, incoming, device: device))
        let slotsBefore = Set(contents.document.analyses.keys)
        ledger.witness(incoming.decisions.values.map(\.at))
        // Only what changed goes to the inbox: an entry this device already has (or beats) is not kept.
        var arrived = incoming
        arrived.decisions = arrived.decisions.filter { changes.decisions.contains($0.key) }
        arrived.bestDays = arrived.bestDays.filter { changes.bestDays.contains($0.key) }
        arrived.sessions = arrived.sessions.filter { changes.sessions.contains($0.key) }
        contents.document = ResultsMerge.merge(contents.document, arrived, device: "")
        let index = fullIndex()
        let applied = apply(&contents, index: index, sessionsAndDays: true)
        // Written only when it changed: a merge runs every time the app comes back and whenever iCloud says
        // something changed, and rewrote the whole inbox (other devices' results waiting for their photos) each time.
        if contents != loaded { inbox.save(contents) }

        var summary = ResultsImportSummary()
        // A clear counts only where it took back a mark here (`cleared`); one for a photo never marked here
        // is just carried on.
        let explicitChanges = changes.decisions.filter { incoming.decisions[$0]?.isExplicit ?? true }
        summary.decisions = explicitChanges.count
        summary.cleared = applied.clearsApplied
        summary.bestDays = changes.bestDays.count
        summary.sessions = changes.sessions.count
        let newWaitingSlots = Set(contents.document.analyses.keys).subtracting(slotsBefore)
        summary.analyses = applied.analysesStored + newWaitingSlots.count
        let waitingDecisions = explicitChanges.filter { contents.document.decisions[$0] != nil }.count
        summary.waitingForPhotos = waitingDecisions + newWaitingSlots.count
            + changes.bestDays.filter { contents.document.bestDays[$0] != nil }.count
        summary.includesRejects = changes.decisions.contains { incoming.decisions[$0]?.known == .reject }
        return summary
    }

    /// Synchronous `pruneOldClears` (call off the main thread). A clear (a mark taken back) is kept so it
    /// beats the older mark on devices that have not seen it yet. Once it is older than a year and every
    /// device whose documents were ever read here has it (or a later entry, or nothing at all for that
    /// photo) in what it wrote, no device holds an older mark for it any more and it is let go: from the
    /// ledger (this device's photos) and the inbox (photos not here). A device that has not been read this
    /// time, or whose marks have never been read, keeps every clear. Nothing else changes: no mark is set or
    /// taken back here.
    func pruneNow(seen documents: [ResultsDocument]) -> Int {
        operation.lock()
        defer { operation.unlock() }
        var contents = inbox.load()
        // Nothing is let go while the inbox or this device's decisions could not be read whole: a mark missing then
        // is not a clear, and what the inbox holds is not known.
        guard !contents.fromUnreadableFile else { return 0 }
        let read = decisions.snapshotWithCleanliness()
        guard read.clean else { return 0 }
        let others = documents.filter { $0.device != device && !$0.device.isEmpty }
        let everyDevice = Set(others.map(\.device))
        // A device counts as read only when a document with its marks was (shards hold analyses only).
        let withMarks = Set(others.filter(\.carriesMarks).map(\.device))
        let known = contents.knownDevices.union(everyDevice)
        if known != contents.knownDevices {
            contents.knownDevices = known
            inbox.save(contents)
        }
        guard known.isSubset(of: withMarks) else { return 0 }
        let horizon = ResultsTime.millis(now()) - ResultsClearRetention.millis

        // This device's clears: shots with a time but no mark.
        let marks = read.decisions
        let oldLocal = ledger.allStamps().filter { marks[$0.key] == nil && $0.value.at < horizon }
        let localKeys = oldLocal.isEmpty ? [:] : ResultsLocalKeys.photoKeys(for: Array(oldLocal.keys), photos: photos)
        let oldInbox = contents.document.decisions.filter { $0.value.isClear && $0.value.at < horizon }
        guard !oldLocal.isEmpty || !oldInbox.isEmpty else { return 0 }

        // The latest entry each device wrote for these photos.
        let wanted = Set(localKeys.values).union(oldInbox.keys)
        var latest: [String: [String: Int64]] = [:]
        for document in others {
            for (key, entry) in document.decisions where wanted.contains(key) {
                latest[document.device, default: [:]][key] = max(latest[document.device]?[key] ?? Int64.min, entry.at)
            }
        }
        func seenEverywhere(_ key: String, _ at: Int64) -> Bool {
            known.allSatisfy { device in (latest[device]?[key]).map { $0 >= at } ?? true }
        }

        var dropped: [CullContentID] = []
        for (raw, stamp) in oldLocal {
            guard let key = localKeys[raw], seenEverywhere(key, stamp.at) else { continue }
            dropped.append(CullContentID(rawValue: raw))
        }
        ledger.drop(dropped)
        var pruned = dropped.count
        for (key, entry) in oldInbox where seenEverywhere(key, entry.at) {
            contents.document.decisions[key] = nil
            pruned += 1
        }
        if pruned > dropped.count { inbox.save(contents) }
        return pruned
    }

    /// Applies what waits in the inbox to these items (a cull opening). Quick when nothing waits.
    func applyPending(to items: [CullItem]) {
        guard !inbox.isEmpty, !items.isEmpty else { return }
        // Never waits behind an export or import: what is not applied now is applied next time.
        guard operation.try() else { return }
        defer { operation.unlock() }
        var contents = inbox.load()
        guard !contents.document.decisions.isEmpty || !contents.document.analyses.isEmpty else { return }
        var ids = items.flatMap(\.memberIDs)
        var keys = items.flatMap { [$0.analysisKey] + $0.builtInAnalysisKeys }
        // Photos assets need a lookup in Photos: only when something waits for a Photos asset.
        let waitsForPhotos = contents.document.decisions.keys.contains { $0.hasPrefix("C") }
            || contents.document.analyses.keys.contains { $0.hasPrefix("C") }
        if !waitsForPhotos {
            ids = ids.filter { $0.rawValue.hasPrefix("F|") }
            keys = keys.filter { $0.hasPrefix("F|") }
        }
        let index = makeIndex(decisionIDs: ids, analysisKeys: keys)
        let before = contents
        _ = apply(&contents, index: index, sessionsAndDays: false)
        if contents != before { inbox.save(contents) }
    }

    // MARK: Building this device's document

    func localDocument(includeAnalyses: Bool) -> ResultsDocument {
        var document = ResultsDocument(device: device)
        let read = decisions.snapshotWithCleanliness()
        let all = read.decisions
        if let history { ledger.seedIfNeeded(from: history, decisions: all) }
        let explicit = all.filter { $0.value != .undecided }
        let stamps = ledger.allStamps()
        // A shot with a time but no mark was cleared then: sent as a clear, so another device takes back
        // its older mark instead of sending it back here.
        // Not while the decisions file was not read whole (damaged and set aside, or not readable yet): a missing
        // mark then says nothing about a clear.
        let cleared = read.clean ? stamps.filter { all[$0.key] == nil } : [:]
        let keys = ResultsLocalKeys.photoKeys(for: Array(explicit.keys) + Array(cleared.keys), photos: photos)
        for (raw, decision) in explicit {
            guard let key = keys[raw] else { continue }
            let stamp = stamps[raw]
            let entry = ResultsDecisionEntry(decision, at: stamp?.at ?? 0, by: stamp?.by ?? device)
            document.decisions[key] = ResultsMerge.winner(document.decisions[key] ?? entry, entry, wins: ResultsMerge.decisionWins)
        }
        for (raw, stamp) in cleared {
            guard let key = keys[raw] else { continue }
            let entry = ResultsDecisionEntry(.undecided, at: stamp.at, by: stamp.by)
            document.decisions[key] = ResultsMerge.winner(document.decisions[key] ?? entry, entry, wins: ResultsMerge.decisionWins)
        }

        if includeAnalyses {
            let entries = cache.currentEntries()
            var parsed: [(key: String, base: String, detector: String)] = []
            for key in entries.keys {
                if let split = ResultsLocalKeys.analysisBase(key) { parsed.append((key, split.base, split.detector)) }
            }
            let photoKeys = ResultsLocalKeys.photoKeys(for: Array(Set(parsed.map(\.base))), photos: photos)
            for item in parsed {
                guard let photo = photoKeys[item.base], let analysis = entries[item.key],
                      let entry = ResultsAnalysisCodec.entry(analysis, by: device) else { continue }
                let slot = ResultsAnalysisEntry.slot(photo: photo, detector: item.detector)
                document.analyses[slot] = ResultsMerge.winner(document.analyses[slot] ?? entry, entry, wins: ResultsMerge.analysisWins)
            }
        }

        let contents = bestDays.load()
        let origins = inbox.load().bestDayOrigins
        let assetIDs = contents.records.flatMap { $0.assets.map(\.identifier) }
        let shared = assetIDs.isEmpty ? [:] : photos.sharedIdentifiers(forLocal: assetIDs)
        for record in contents.records {
            let picks: [String] = record.assets.compactMap { asset in
                guard let id = shared[asset.identifier], let key = ResultsPhotoKey.photos(sharedIdentifier: id) else { return nil }
                return (asset.isVideo ? "V:" : "P:") + key
            }
            document.bestDays[record.day.text] = ResultsBestDayEntry(
                ranAt: ResultsTime.millis(record.ranAt), analysisVersion: record.analysisVersion,
                photoCount: record.photoCount, picks: picks, by: origins[record.day.text] ?? device)
        }

        for record in sessions.records() {
            guard let entry = sessionEntry(record) else { continue }
            document.sessions[ResultsPhotoKey.session(record.id)] = entry
        }
        return document
    }

    /// A past cull of a Photos day or date range; nil for everything else (cards, albums, picked photos,
    /// this app's Library: their names and identities stay on this device).
    func sessionEntry(_ record: CullSessionRecord) -> ResultsSessionEntry? {
        guard record.kind == .photos, let scope = record.photosScope else { return nil }
        let kind: String
        let first: BestDayKey
        let last: BestDayKey
        switch scope {
        case .day(let date):
            kind = "day"
            first = BestDayKey(date, calendar: calendar)
            last = first
        case .dateRange(let start, let end):
            kind = "range"
            first = BestDayKey(start, calendar: calendar)
            last = BestDayKey(end.addingTimeInterval(-1), calendar: calendar)
        default:
            return nil
        }
        return ResultsSessionEntry(kind: kind, firstDay: first.text, lastDay: last.text, excludeFavorites: record.excludeFavorites,
                                   photoCount: record.photoCount, burstsToReview: record.burstsToReview,
                                   analysisComplete: record.analysisComplete, analysisVersion: record.analysisVersion,
                                   lastOpened: ResultsTime.millis(record.lastOpened), by: device)
    }

    // MARK: Applying

    /// Which of this device's keys each photo key leads to.
    struct LocalIndex {
        var decisionIDs: [String: [CullContentID]] = [:]
        var analysisBases: [String: Set<String>] = [:]
    }

    private func fullIndex() -> LocalIndex {
        let ids = decisions.snapshot().keys.map(CullContentID.init(rawValue:))
        return makeIndex(decisionIDs: Array(ids), analysisKeys: Array(cache.currentEntries().keys))
    }

    func makeIndex(decisionIDs: [CullContentID], analysisKeys: [String]) -> LocalIndex {
        var bases = Set(analysisKeys.compactMap { ResultsLocalKeys.analysisBase($0)?.base })
        bases.formUnion(decisionIDs.compactMap(ResultsLocalKeys.analysisBase(forDecision:)))
        // A photo this device analysed but did not decide can take a mark too (a file's base is its id;
        // "P2|<id>" is the asset "P|<id>").
        var ids = Set(decisionIDs)
        for base in bases {
            if base.hasPrefix("F|") {
                ids.insert(CullContentID(rawValue: base))
            } else if let asset = ResultsLocalKeys.photosIdentifier(base) {
                ids.insert(.photosAsset(asset))
            }
        }
        let raws = Array(Set(ids.map(\.rawValue)).union(bases))
        let keys = ResultsLocalKeys.photoKeys(for: raws, photos: photos)
        var index = LocalIndex()
        for id in ids {
            if let key = keys[id.rawValue] { index.decisionIDs[key, default: []].append(id) }
        }
        for base in bases {
            if let key = keys[base] { index.analysisBases[key, default: []].insert(base) }
        }
        return index
    }

    struct Applied {
        var decisionsSet = 0
        var clearsApplied = 0
        var analysesStored = 0
    }

    /// Applies the inbox to the photos in `index`, removing what was applied (or what this device already
    /// beats). What is left waits for its photos.
    private func apply(_ contents: inout ResultsInboxStore.Contents, index: LocalIndex, sessionsAndDays: Bool) -> Applied {
        var applied = Applied()
        var document = contents.document

        // Marks and clears: the later one wins (ResultsMerge). A clear takes back a mark; it never deletes.
        var changes: [CullContentID: CullDecision] = [:]
        var expected: [CullContentID: CullDecision] = [:]
        var stamps: [CullContentID: ResultsDecisionLedger.Stamp] = [:]
        let localIDs = document.decisions.keys.flatMap { index.decisionIDs[$0] ?? [] }
        let current = decisions.decisions(for: localIDs)
        let localStamps = ledger.stamps(for: localIDs.map(\.rawValue))
        for (key, remote) in document.decisions {
            guard let ids = index.decisionIDs[key] else { continue }
            guard let mark = remote.known else { continue }  // a later version's mark: kept, not applied
            for id in ids {
                let value = current[id] ?? .undecided
                let stamp = localStamps[id.rawValue]
                let local = ResultsDecisionEntry(value, at: stamp?.at ?? 0, by: stamp?.by ?? device)
                guard ResultsMerge.decisionWins(remote, over: local) else { continue }
                stamps[id] = .init(at: remote.at, by: remote.by)
                if value != mark {
                    changes[id] = mark
                    expected[id] = value
                }
            }
            document.decisions[key] = nil
        }
        // Only where the mark is still the one compared above: a mark the person makes meanwhile stays.
        let set = decisions.set(changes, ifStill: expected)
        let skipped = Set(changes.keys).subtracting(set.keys)
        let exact = stamps.filter { !skipped.contains($0.key) }
        if !exact.isEmpty { ledger.setExact(exact) }
        if !set.isEmpty {
            applied.decisionsSet = set.count
            applied.clearsApplied = set.values.filter { $0 == .undecided }.count
            NotificationCenter.default.post(name: ResultsLocalEngine.marksArrived, object: decisions)
        }

        // Analyses: stored only where this device has no current result (it never replaces one).
        for (slot, remote) in document.analyses {
            let photo = ResultsAnalysisEntry.photo(ofSlot: slot)
            guard let bases = index.analysisBases[photo] else { continue }
            let detector: SubjectDetectorChoice
            if remote.detector.isEmpty {
                detector = .builtIn
            } else if let known = SubjectDetectorChoice(rawValue: remote.detector) {
                detector = known
            } else {
                continue  // a detector this version does not have: kept
            }
            guard remote.version <= FrameAnalysis.currentVersion, let analysis = ResultsAnalysisCodec.decode(remote.json) else { continue }
            for base in bases {
                let key = CullAnalysisKey.scoped(base, detector: detector)
                guard cache.analysis(forKey: key) == nil else { continue }
                // An earlier version's result is stored only where there is none at all: it came back with every
                // merge, was stored again each time (another line in the file) and counted as new.
                if analysis.version < FrameAnalysis.currentVersion, cache.staleAnalyses(forKeys: [key])[key] != nil { continue }
                cache.store(analysis, forKey: key)
                applied.analysesStored += 1
            }
            document.analyses[slot] = nil
        }

        if sessionsAndDays {
            applyBestDays(&document, origins: &contents.bestDayOrigins)
            applySessions(&document)
        }
        contents.document = document
        return applied
    }

    private func applyBestDays(_ document: inout ResultsDocument, origins: inout [String: String]) {
        guard !document.bestDays.isEmpty else { return }
        var saved = bestDays.load()
        var changed = false
        for (dayText, remote) in document.bestDays {
            guard let day = BestDayKey(text: dayText) else { document.bestDays[dayText] = nil; continue }
            if let local = saved.records.first(where: { $0.day == day }) {
                let localEntry = ResultsBestDayEntry(ranAt: ResultsTime.millis(local.ranAt), analysisVersion: local.analysisVersion,
                                                     photoCount: local.photoCount, picks: remote.picks, by: origins[dayText] ?? device)
                if !ResultsMerge.bestDayWins(remote, over: localEntry) {
                    document.bestDays[dayText] = nil
                    continue
                }
            }
            let assets = photos.assets(on: day)
            let shared = photos.sharedIdentifiers(forLocal: assets.map(\.identifier))
            var byKey: [String: (identifier: String, isVideo: Bool)] = [:]
            for asset in assets {
                if let id = shared[asset.identifier], let key = ResultsPhotoKey.photos(sharedIdentifier: id) { byKey[key] = asset }
            }
            let picks: [CullContentID] = remote.picks.compactMap { pick in
                guard let asset = byKey[String(pick.dropFirst(2))] else { return nil }
                return CullContentID(rawValue: (asset.isVideo ? "V|" : "P|") + asset.identifier)
            }
            guard !picks.isEmpty else { continue }  // the photos are not here yet: waits
            let record = BestDayRecord(day: day, ranAt: ResultsTime.date(remote.ranAt), analysisVersion: remote.analysisVersion,
                                       photoCount: remote.photoCount, picks: BestDayRecord.photosPicks(picks))
            saved.records = BestDayStore.merged(saved.records, adding: record)
            origins[dayText] = remote.by
            document.bestDays[dayText] = nil
            changed = true
        }
        if changed { bestDays.save(saved) }
    }

    private func applySessions(_ document: inout ResultsDocument) {
        for (key, remote) in document.sessions {
            guard let first = BestDayKey(text: remote.firstDay), let last = BestDayKey(text: remote.lastDay), first <= last else {
                document.sessions[key] = nil
                continue
            }
            let start = first.date(calendar: calendar)
            guard let end = calendar.date(byAdding: .day, value: 1, to: last.date(calendar: calendar)) else { continue }
            let scope: CullPhotosScope = remote.kind == "day" ? .day(start) : .dateRange(start, end)
            let id = CullSessionIdentity.photos(scope, excludeFavorites: remote.excludeFavorites, calendar: calendar)
            if sessions.record(id: id) != nil || sessions.removedCount(id: id) != nil {
                document.sessions[key] = nil
                continue
            }
            let count = photos.photoCount(from: start, to: end, excludeFavorites: remote.excludeFavorites)
            guard count > 0 else { continue }  // the photos are not here (yet): waits
            let record = CullSessionRecord(id: id, kind: .photos, photosScope: scope, excludeFavorites: remote.excludeFavorites,
                                           folderBookmark: nil, title: scope.title, firstDate: start,
                                           lastDate: end.addingTimeInterval(-1), photoCount: count, burstsToReview: nil,
                                           analysisComplete: false, analysisVersion: remote.analysisVersion,
                                           lastOpened: ResultsTime.date(remote.lastOpened), thumbnailAssetID: nil,
                                           analysedOvernight: 0, addedOvernight: false)
            sessions.upsert(record)
            document.sessions[key] = nil
        }
    }
}

/// Runs `action` on the main actor whenever results sync saved another device's marks in `store`. Stops when
/// released.
final class ResultsMarksArrivedObserver {
    private let center: NotificationCenter
    private var token: NSObjectProtocol?

    init(store: CullDecisionStore, center: NotificationCenter = .default, _ action: @escaping @MainActor () -> Void) {
        self.center = center
        token = center.addObserver(forName: ResultsLocalEngine.marksArrived, object: store, queue: nil) { _ in
            if Thread.isMainThread {
                MainActor.assumeIsolated { action() }
            } else {
                Task { @MainActor in action() }
            }
        }
    }

    deinit {
        if let token { center.removeObserver(token) }
    }
}
