import Foundation

/// Writes the first index pass month by month and saves a checkpoint inside a month every
/// `checkpointItems` records or `checkpointSeconds` seconds, whichever comes first, so a kill or
/// suspension in the middle of a big month loses at most a few seconds of work. Records must arrive in
/// creation-date order. Records already held (same identifier) are skipped, so a resumed pass that
/// re-reads items with the same creation date as the cursor neither doubles nor drops any.
/// Order of writes: the month file first, then the manifest (a kill between them only leaves the
/// manifest one checkpoint behind; the identifier check absorbs the difference).
struct LTMonthWriter {
    static let checkpointItems = 500
    static let checkpointSeconds: TimeInterval = 5

    private(set) var manifest: LTIndexStore.Manifest
    private let store: LTIndexStore
    private let now: () -> Date
    private var month: String?
    private var buffer: [LTAsset] = []
    private var known: Set<String> = []
    private var unsaved = 0
    private var lastSave: Date
    private var newest: (created: Int64, id: String)?

    init(store: LTIndexStore, manifest start: LTIndexStore.Manifest, now: @escaping () -> Date = Date.init) {
        self.store = store
        self.now = now
        self.manifest = start
        self.lastSave = now()
        if let cursor = start.cursor {
            let saved = store.assets(cursor.month)
            let expected = start.counts[cursor.month] ?? 0
            let after = start.lastMonthDone.map { cursor.month > $0 } ?? true
            if after, !saved.isEmpty, saved.count >= expected {
                month = cursor.month
                buffer = saved
                known = Set(saved.map(\.id))
                if let last = saved.max(by: { ($0.created ?? 0) < ($1.created ?? 0) }), let created = last.created {
                    newest = (created, last.id)
                }
            } else {
                // The partial month is gone or stale: start again after the last complete month.
                manifest.cursor = nil
                manifest.counts[cursor.month] = nil
            }
        }
    }

    /// Lower bound (whole seconds since 1970) for the next fetch; nil reads from the start.
    var resumeFrom: Int64? {
        if let cursor = manifest.cursor, month == cursor.month { return cursor.created }
        if let last = manifest.lastMonthDone { return LTShardKey.startOfNextMonth(after: last) }
        return nil
    }

    /// Records held for the month in progress.
    var pendingCount: Int { buffer.count }

    mutating func add(_ record: LTAsset) {
        guard let created = record.created else { return }
        if known.contains(record.id) { return }
        let key = LTShardKey.key(for: created)
        if let current = month, key != current { completeMonth(current) }
        month = key
        buffer.append(record)
        known.insert(record.id)
        unsaved += 1
        if newest == nil || created >= newest!.created { newest = (created, record.id) }
        if unsaved >= LTMonthWriter.checkpointItems || now().timeIntervalSince(lastSave) >= LTMonthWriter.checkpointSeconds {
            checkpoint()
        }
    }

    /// Saves the month in progress and the cursor.
    mutating func checkpoint() {
        guard let current = month, let newest, unsaved > 0 else { return }
        store.saveAssets(buffer, month: current)
        manifest.counts[current] = buffer.isEmpty ? nil : buffer.count
        manifest.cursor = LTResumeCursor(month: current, created: newest.created, id: newest.id)
        store.saveManifest(manifest)
        unsaved = 0
        lastSave = now()
    }

    private mutating func completeMonth(_ current: String) {
        store.saveAssets(buffer, month: current)
        manifest.counts[current] = buffer.isEmpty ? nil : buffer.count
        manifest.lastMonthDone = current
        manifest.cursor = nil
        store.saveManifest(manifest)
        buffer = []
        known = []
        unsaved = 0
        newest = nil
        lastSave = now()
    }

    /// The dated part of the pass is over: the last month is complete.
    mutating func finish() {
        if let current = month { completeMonth(current) }
        month = nil
    }
}
