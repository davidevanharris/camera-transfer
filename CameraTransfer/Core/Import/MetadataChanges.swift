import Foundation

// What Adjust Capture Time and Match Locations changed in Photos, kept in this app's own storage
// (Application Support, next to Import History) so History can offer "Undo This Change" later. Nothing
// here touches Photos; the screens do that, after a confirmation that names the count. Pure rules, tested.

/// One change made to the photos of one import, with exactly what is needed to take it back.
struct MetadataChangeRecord: Codable, Identifiable, Equatable, Sendable {
    enum Kind: String, Codable, Sendable {
        case captureTime
        case location
    }

    /// A photo's capture time before and after the change.
    struct DateChange: Codable, Equatable, Sendable {
        var assetID: String
        var previous: Date
        var applied: Date
    }

    /// A location this change added to a photo that had none.
    struct LocationChange: Codable, Equatable, Sendable {
        var assetID: String
        var latitude: Double
        var longitude: Double
    }

    var id: String
    /// The import (History entry id) whose photos were changed.
    var sessionID: String
    var kind: Kind
    var appliedAt: Date
    /// The shift, for the title (capture time only).
    var shiftMinutes: Int?
    var dateChanges: [DateChange]
    var locationChanges: [LocationChange]
    /// Set once the change was undone (from the Undo banner or from History).
    var undoneAt: Date?
    /// What the undo did, in words that are true ("Restored 44 photos. 2 changed since.").
    var undoSummary: String?
    /// The Fix Times run that made this change (it is kept there too), so undoing it here updates that run.
    var travelRunID: String?

    init(id: String = UUID().uuidString, sessionID: String, kind: Kind, appliedAt: Date = Date(), shiftMinutes: Int? = nil,
         dateChanges: [DateChange] = [], locationChanges: [LocationChange] = []) {
        self.id = id
        self.sessionID = sessionID
        self.kind = kind
        self.appliedAt = appliedAt
        self.shiftMinutes = shiftMinutes
        self.dateChanges = dateChanges
        self.locationChanges = locationChanges
    }

    /// Photos this change touched.
    var count: Int { kind == .captureTime ? dateChanges.count : locationChanges.count }

    var canUndo: Bool { undoneAt == nil && count > 0 }

    /// "Shifted the capture time of 46 photos by +1 hour" / "Added a location to 46 photos".
    var title: String {
        switch kind {
        case .captureTime:
            // Fix Times moves photos by different amounts: no single shift to name.
            guard let minutes = shiftMinutes else { return "Fixed the capture time of \(ImportCountWording.photos(count))" }
            return CaptureTimeShift.undoTitle(photos: count, hours: minutes / 60, minutes: minutes % 60)
        case .location:
            return LocationMatcher.undoTitle(photos: count)
        }
    }
}

/// What Photos holds for a photo right now (nil values: none).
struct MetadataAssetState: Equatable, Sendable {
    var creationDate: Date?
    var latitude: Double?
    var longitude: Double?

    init(creationDate: Date? = nil, latitude: Double? = nil, longitude: Double? = nil) {
        self.creationDate = creationDate
        self.latitude = latitude
        self.longitude = longitude
    }
}

/// Decides what undoing a recorded change may touch. It restores only what that change did:
/// - capture time: the previous date, for exactly the photos the change moved, and only while the photo
///   still has the date the change gave it (a date changed since is left alone);
/// - location: clears only a location this change added, and only while the photo's location still equals it.
/// A photo that is no longer in Photos is skipped and counted.
enum MetadataUndoPlanner {
    /// Dates count as equal within this many seconds (Photos may round a date it stored).
    static let dateTolerance: TimeInterval = 1
    /// Coordinates count as equal within this many degrees (about a metre).
    static let coordinateTolerance = 0.00001

    struct Plan: Equatable, Sendable {
        /// Photo id to the capture time it gets back.
        var restoreDates: [String: Date] = [:]
        /// Photos whose added location is cleared.
        var clearLocations: [String] = []
        /// No longer in Photos.
        var missing = 0
        /// Changed after this change (another date, another location): left as they are.
        var changedSince = 0
        /// Location already gone (nothing to clear).
        var alreadyClear = 0

        var restoreCount: Int { restoreDates.count + clearLocations.count }
    }

    /// `current` has an entry for every photo that is still in Photos; a photo without one is gone.
    static func plan(for record: MetadataChangeRecord, current: [String: MetadataAssetState]) -> Plan {
        var plan = Plan()
        switch record.kind {
        case .captureTime:
            for change in record.dateChanges {
                guard let state = current[change.assetID] else { plan.missing += 1; continue }
                if let date = state.creationDate, abs(date.timeIntervalSince(change.applied)) <= dateTolerance {
                    plan.restoreDates[change.assetID] = change.previous
                } else {
                    plan.changedSince += 1
                }
            }
        case .location:
            for change in record.locationChanges {
                guard let state = current[change.assetID] else { plan.missing += 1; continue }
                guard let latitude = state.latitude, let longitude = state.longitude else { plan.alreadyClear += 1; continue }
                if abs(latitude - change.latitude) <= coordinateTolerance, abs(longitude - change.longitude) <= coordinateTolerance {
                    plan.clearLocations.append(change.assetID)
                } else {
                    plan.changedSince += 1
                }
            }
        }
        return plan
    }

    // MARK: Words

    static func photos(_ n: Int) -> String { n == 1 ? "1 photo" : "\(n) photos" }

    /// The confirmation's question: "Restore capture time on 46 photos?"
    static func confirmationTitle(kind: MetadataChangeRecord.Kind, count: Int) -> String {
        switch kind {
        case .captureTime: return "Restore capture time on \(photos(count))?"
        case .location: return "Remove the location added to \(photos(count))?"
        }
    }

    /// What the confirmation says besides the count: what is not touched.
    static func confirmationMessage(kind: MetadataChangeRecord.Kind, plan: Plan) -> String {
        var parts: [String] = []
        switch kind {
        case .captureTime:
            parts.append("This puts back the capture time saved in Photos before the change. Your original image files are not changed.")
        case .location:
            parts.append("This removes only the locations this change added. Your original image files are not changed.")
        }
        if let skipped = skippedSentence(plan) { parts.append(skipped) }
        return parts.joined(separator: " ")
    }

    /// The confirm button: "Restore 46 Photos" / "Remove 46 Locations".
    static func confirmButton(kind: MetadataChangeRecord.Kind, count: Int) -> String {
        switch kind {
        case .captureTime: return count == 1 ? "Restore 1 Photo" : "Restore \(count) Photos"
        case .location: return count == 1 ? "Remove 1 Location" : "Remove \(count) Locations"
        }
    }

    /// "2 are no longer in Photos and 1 changed since, so they stay as they are." (nil when nothing is skipped)
    static func skippedSentence(_ plan: Plan) -> String? {
        var reasons: [String] = []
        if plan.missing > 0 { reasons.append(plan.missing == 1 ? "1 is no longer in Photos" : "\(plan.missing) are no longer in Photos") }
        if plan.changedSince > 0 { reasons.append("\(plan.changedSince) changed since") }
        if plan.alreadyClear > 0 { reasons.append(plan.alreadyClear == 1 ? "1 has no location now" : "\(plan.alreadyClear) have no location now") }
        guard !reasons.isEmpty else { return nil }
        let skipped = plan.missing + plan.changedSince + plan.alreadyClear
        return reasons.joined(separator: " and ") + ", so \(skipped == 1 ? "it stays" : "they stay") as \(skipped == 1 ? "it is" : "they are")."
    }

    /// What happened, after the undo ran (`restored` is what Photos accepted).
    static func outcomeText(kind: MetadataChangeRecord.Kind, restored: Int, plan: Plan) -> String {
        var text: String
        switch kind {
        case .captureTime: text = restored == 0 ? "No capture times were restored." : "Restored capture time on \(photos(restored))."
        case .location: text = restored == 0 ? "No locations were removed." : "Removed the location from \(photos(restored))."
        }
        if let skipped = skippedSentence(plan) { text += " " + skipped }
        return text
    }
}

/// The recorded changes, newest first, as JSON in the app's own storage. Entries this build cannot read
/// stay in the file as they are (the same way Import History keeps them).
final class MetadataChangeStore: @unchecked Sendable {
    static let shared = MetadataChangeStore(fileURL: ImportPaths.root.appendingPathComponent("metadata-changes.json"))
    static let limit = 60

    let fileURL: URL
    private let lock = NSLock()
    /// Changes recorded while the file was there but could not be read (a phone locked since it started), or whose
    /// save failed: kept here, never written over the file, and added to it once it can be read and the save
    /// succeeds. Under `lock`.
    private var pending: [MetadataChangeRecord] = []
    /// Undos of changes already in the file, made while it could not be read (or whose save failed): applied to the
    /// file at its next readable save, and shown as undone meanwhile. Under `lock`.
    private var pendingUndos: [String: (date: Date, summary: String?)] = [:]

    init(fileURL: URL) {
        self.fileURL = fileURL
    }

    func records() -> [MetadataChangeRecord] {
        lock.lock()
        defer { lock.unlock() }
        let loaded = load()
        let all = mergedLocked(loaded).sorted { $0.appliedAt > $1.appliedAt }
        // What was held while the file could not be read is written once it reads again (as Import History does).
        if !pending.isEmpty || !pendingUndos.isEmpty, !loaded.cannotRead, !loaded.wholeFileUnreadable,
           save(Array(all.prefix(MetadataChangeStore.limit)), keeping: loaded.damaged) {
            pending = []
            pendingUndos = [:]
        }
        return all
    }

    /// The changes made to one import's photos, newest first.
    func records(forSession sessionID: String) -> [MetadataChangeRecord] {
        records().filter { $0.sessionID == sessionID }
    }

    func record(_ record: MetadataChangeRecord) {
        lock.lock()
        defer { lock.unlock() }
        let loaded = load()
        if loaded.cannotRead {
            holdLocked(record)
            return
        }
        guard !loaded.wholeFileUnreadable else { return }
        // With the changes recorded while the file could not be read (they are newer than its copies).
        var all = mergedLocked(loaded).filter { $0.id != record.id }
        all.insert(record, at: 0)
        all.sort { $0.appliedAt > $1.appliedAt }
        if save(Array(all.prefix(MetadataChangeStore.limit)), keeping: loaded.damaged) {
            pending = []
            pendingUndos = [:]
        } else {
            holdLocked(record)
        }
    }

    /// Marks a change as undone (so History stops offering it).
    func markUndone(id: String, summary: String?, at date: Date = Date()) {
        lock.lock()
        defer { lock.unlock() }
        let loaded = load()
        if loaded.cannotRead {
            if let index = pending.firstIndex(where: { $0.id == id }) {
                pending[index].undoneAt = date
                pending[index].undoSummary = summary
            } else {
                // Already in the file: written once the file can be read.
                pendingUndos[id] = (date, summary)
            }
            return
        }
        guard !loaded.wholeFileUnreadable else { return }
        var all = mergedLocked(loaded)
        guard let index = all.firstIndex(where: { $0.id == id }) else { return }
        all[index].undoneAt = date
        all[index].undoSummary = summary
        let found = all[index]
        all.sort { $0.appliedAt > $1.appliedAt }
        if save(all, keeping: loaded.damaged) {
            pending = []
            pendingUndos = [:]
        } else {
            holdLocked(found)
        }
    }

    /// The file's changes with those held here: held changes replace the file's copies, held undos are applied.
    private func mergedLocked(_ loaded: Loaded) -> [MetadataChangeRecord] {
        var all = loaded.records.filter { record in !pending.contains { $0.id == record.id } } + pending
        for index in all.indices {
            if let undo = pendingUndos[all[index].id], all[index].undoneAt == nil {
                all[index].undoneAt = undo.date
                all[index].undoSummary = undo.summary
            }
        }
        return all
    }

    private func holdLocked(_ record: MetadataChangeRecord) {
        pending.removeAll { $0.id == record.id }
        pending.append(record)
    }

    private struct Loaded {
        var records: [MetadataChangeRecord] = []
        var damaged: [Any] = []
        /// The file exists but is not a list: it is left alone, never overwritten.
        var wholeFileUnreadable = false
        /// The file exists but could not be read (`ChangeLog.Snapshot.unreadable`): nothing is written over it.
        var cannotRead = false
    }

    private func load() -> Loaded {
        let data: Data
        switch ChangeLog.readSnapshot(fileURL) {
        case .missing: return Loaded()
        case .unreadable: return Loaded(cannotRead: true)
        case .data(let contents): data = contents
        }
        guard let elements = (try? JSONSerialization.jsonObject(with: data)) as? [Any] else {
            return Loaded(wholeFileUnreadable: true)
        }
        var result = Loaded()
        for element in elements {
            if JSONSerialization.isValidJSONObject(element),
               let elementData = try? JSONSerialization.data(withJSONObject: element),
               let record = try? JSONDecoder().decode(MetadataChangeRecord.self, from: elementData) {
                result.records.append(record)
            } else {
                result.damaged.append(element)
            }
        }
        return result
    }

    /// False when nothing was written.
    private func save(_ records: [MetadataChangeRecord], keeping damaged: [Any]) -> Bool {
        guard let encoded = try? JSONEncoder().encode(records),
              let objects = try? JSONSerialization.jsonObject(with: encoded) as? [Any],
              let data = try? JSONSerialization.data(withJSONObject: objects + damaged) else { return false }
        try? FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        return (try? data.write(to: fileURL, options: .atomic)) != nil
    }
}
