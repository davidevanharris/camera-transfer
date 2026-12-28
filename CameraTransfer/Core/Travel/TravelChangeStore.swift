import Foundation

// What Fix Times and Add Locations changed, kept in this app's own storage (Application Support) with
// exactly what is needed to take it back, and to apply it again. Undo and Redo touch a photo only while
// it still holds what the change left (a date or location changed since is left alone). Pure rules plus
// a JSON store; nothing here touches Photos.

struct TravelItemRecord: Codable, Equatable, Sendable {
    var assetID: String
    /// Date before the change (set only when the change moved the date).
    var previousDate: Date?
    var appliedDate: Date?
    /// The approximate location this change added (the photo had none before).
    var latitude: Double?
    var longitude: Double?
    var radiusMetres: Double?
    /// Put into the "Approximate Locations" album by this change.
    var addedToAlbum: Bool

    var addedLocation: Bool { latitude != nil && longitude != nil }
}

struct TravelRun: Codable, Identifiable, Equatable, Sendable {
    enum State: String, Codable, Sendable { case applied, undone }

    var id: String
    var appliedAt: Date
    /// "Import from SD_CARD", "1 Mar – 9 Mar", "Photos from 2023".
    var scopeTitle: String
    /// Import History entry, when the photos came from one import.
    var sessionID: String?
    var items: [TravelItemRecord]
    var state: State
    var changedAt: Date?
    /// Whether Photos kept the radius written as the location's horizontal accuracy (nil: not checked).
    var accuracyKept: Bool?

    init(id: String = UUID().uuidString, appliedAt: Date = Date(), scopeTitle: String, sessionID: String? = nil,
         items: [TravelItemRecord], state: State = .applied, accuracyKept: Bool? = nil) {
        self.id = id
        self.appliedAt = appliedAt
        self.scopeTitle = scopeTitle
        self.sessionID = sessionID
        self.items = items
        self.state = state
        self.accuracyKept = accuracyKept
    }

    var dateCount: Int { items.filter { $0.appliedDate != nil }.count }
    var locationCount: Int { items.filter(\.addedLocation).count }

    var title: String {
        var parts: [String] = []
        if dateCount > 0 { parts.append("\(TravelFixPlanner.photos(dateCount)) with a fixed time") }
        if locationCount > 0 { parts.append("\(locationCount.formatted()) with an approximate location") }
        return parts.isEmpty ? "No changes" : parts.joined(separator: ", ")
    }
}

/// What undoing or redoing a run may touch.
enum TravelUndoPlanner {
    struct Plan: Equatable, Sendable {
        var setDates: [String: Date] = [:]
        /// Asset id to the location to set (nil: clear).
        var setLocations: [String: TravelApproxLocation?] = [:]
        var albumAssets: [String] = []
        var missing = 0
        var changedSince = 0

        var count: Int { Set(setDates.keys).union(setLocations.keys).count }
    }

    /// Undo: dates back to before, locations this run added cleared, its album additions taken out.
    static func undoPlan(_ run: TravelRun, current: [String: MetadataAssetState]) -> Plan {
        var plan = Plan()
        for item in run.items {
            guard let state = current[item.assetID] else { plan.missing += 1; continue }
            var touched = false, skipped = false
            if let applied = item.appliedDate, let previous = item.previousDate {
                if let date = state.creationDate, abs(date.timeIntervalSince(applied)) <= MetadataUndoPlanner.dateTolerance {
                    plan.setDates[item.assetID] = previous; touched = true
                } else { skipped = true }
            }
            if item.addedLocation {
                if sameLocation(state, item) {
                    plan.setLocations[item.assetID] = .some(nil); touched = true
                } else if state.latitude != nil { skipped = true }
            }
            if item.addedToAlbum { plan.albumAssets.append(item.assetID) }
            if skipped && !touched { plan.changedSince += 1 }
        }
        return plan
    }

    /// Redo: the same change again, only where the photo still holds what it had before the change.
    static func redoPlan(_ run: TravelRun, current: [String: MetadataAssetState]) -> Plan {
        var plan = Plan()
        for item in run.items {
            guard let state = current[item.assetID] else { plan.missing += 1; continue }
            var touched = false, skipped = false
            if let applied = item.appliedDate, let previous = item.previousDate {
                if let date = state.creationDate, abs(date.timeIntervalSince(previous)) <= MetadataUndoPlanner.dateTolerance {
                    plan.setDates[item.assetID] = applied; touched = true
                } else { skipped = true }
            }
            if item.addedLocation, let lat = item.latitude, let lon = item.longitude {
                if state.latitude == nil {
                    plan.setLocations[item.assetID] = TravelApproxLocation(latitude: lat, longitude: lon,
                                                                           radiusMetres: item.radiusMetres ?? 0,
                                                                           method: .nearest, timeGap: 0)
                    touched = true
                } else if !sameLocation(state, item) { skipped = true }
            }
            if item.addedToAlbum { plan.albumAssets.append(item.assetID) }
            if skipped && !touched { plan.changedSince += 1 }
        }
        return plan
    }

    private static func sameLocation(_ state: MetadataAssetState, _ item: TravelItemRecord) -> Bool {
        guard let a = state.latitude, let b = state.longitude, let lat = item.latitude, let lon = item.longitude else { return false }
        return abs(a - lat) <= MetadataUndoPlanner.coordinateTolerance && abs(b - lon) <= MetadataUndoPlanner.coordinateTolerance
    }

    /// `run` without the part a History record of it took back (pure). Album additions stay, so undoing the
    /// run in Fix Times still takes the photos out of the album.
    static func removing(_ record: MetadataChangeRecord, from run: TravelRun) -> TravelRun {
        var run = run
        switch record.kind {
        case .captureTime:
            let ids = Set(record.dateChanges.map(\.assetID))
            for index in run.items.indices where ids.contains(run.items[index].assetID) {
                run.items[index].previousDate = nil
                run.items[index].appliedDate = nil
            }
        case .location:
            let ids = Set(record.locationChanges.map(\.assetID))
            for index in run.items.indices where ids.contains(run.items[index].assetID) {
                run.items[index].latitude = nil
                run.items[index].longitude = nil
                run.items[index].radiusMetres = nil
            }
        }
        if !run.items.contains(where: { $0.appliedDate != nil || $0.addedLocation || $0.addedToAlbum }) { run.state = .undone }
        return run
    }

    /// The run's state after an undo or redo: it only changes when Photos took every part, so a run that
    /// is still partly applied keeps offering Undo.
    static func finalState(undo: Bool, failed: Int, previous: TravelRun.State) -> TravelRun.State {
        guard failed == 0 else { return previous }
        return undo ? .undone : .applied
    }

    static func outcome(undo: Bool, restored: Int, failed: Int = 0, plan: Plan) -> String {
        if failed > 0 {
            let done = undo ? "Undid the change on \(TravelFixPlanner.photos(restored))" : "Applied the change again to \(TravelFixPlanner.photos(restored))"
            let left = undo ? "they still have the change" : "they still don't have it"
            return "\(done). Photos did not accept it for \(TravelFixPlanner.photos(failed)): \(left). Try again."
        }
        var text = undo ? (restored == 0 ? "Nothing needed undoing." : "Undid the change on \(TravelFixPlanner.photos(restored)).")
            : (restored == 0 ? "Nothing needed redoing." : "Applied the change again to \(TravelFixPlanner.photos(restored)).")
        var reasons: [String] = []
        if plan.missing > 0 { reasons.append("\(plan.missing) no longer in Photos") }
        if plan.changedSince > 0 { reasons.append("\(plan.changedSince) changed since") }
        if !reasons.isEmpty { text += " Left as they are: " + reasons.joined(separator: ", ") + "." }
        return text
    }
}

/// Progress of the whole-library location pass, year by year (so it can stop and continue later).
struct TravelLibraryProgress: Codable, Equatable, Sendable {
    /// Years whose changes were written, with the run that wrote them.
    var writtenYears: [Int: String] = [:]
    /// Years checked and found to have nothing to change.
    var emptyYears: Set<Int> = []

    func isDone(_ year: Int) -> Bool { writtenYears[year] != nil || emptyYears.contains(year) }
}

/// The runs, newest first, plus the library pass progress, as JSON in Application Support/TravelTimes.
final class TravelChangeStore: @unchecked Sendable {
    static let shared: TravelChangeStore = {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return TravelChangeStore(directory: support.appendingPathComponent("TravelTimes", isDirectory: true))
    }()

    let directory: URL
    private let lock = NSLock()
    private var cachedApproximate: Set<String>?

    init(directory: URL) {
        self.directory = directory
    }

    private var runsURL: URL { directory.appendingPathComponent("runs.json") }
    private var progressURL: URL { directory.appendingPathComponent("library-progress.json") }

    func runs() -> [TravelRun] {
        lock.lock()
        defer { lock.unlock() }
        return loadRuns()
    }

    /// Adds or replaces a run (written before Photos is changed, then updated, so an interrupted run can
    /// still be undone). False when the record could not be kept (an unreadable file, a full disk):
    /// nothing may then be written to Photos, because it could not be undone.
    @discardableResult
    func save(_ run: TravelRun) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard let loaded = loadRunsForWriting() else { return false }
        var all = loaded.filter { $0.id != run.id }
        all.append(run)
        all.sort { $0.appliedAt > $1.appliedAt }
        cachedApproximate = nil
        return write(all, to: runsURL)
    }

    func setState(_ id: String, _ state: TravelRun.State, at date: Date = Date()) {
        lock.lock()
        defer { lock.unlock() }
        guard var all = loadRunsForWriting() else { return }
        guard let index = all.firstIndex(where: { $0.id == id }) else { return }
        all[index].state = state
        all[index].changedAt = date
        write(all, to: runsURL)
        cachedApproximate = nil
    }

    /// History undid one part of a Fix Times run (its capture times or its locations, `record`): the run keeps
    /// only what is still applied, so later previews, Past Changes and the approximate locations agree with
    /// Photos. A run left with nothing becomes undone.
    func historyUndid(_ record: MetadataChangeRecord, at date: Date = Date()) {
        guard let runID = record.travelRunID else { return }
        lock.lock()
        defer { lock.unlock() }
        guard var all = loadRunsForWriting(), let index = all.firstIndex(where: { $0.id == runID }) else { return }
        all[index] = TravelUndoPlanner.removing(record, from: all[index])
        all[index].changedAt = date
        write(all, to: runsURL)
        cachedApproximate = nil
    }

    /// Photos that hold an approximate location added by a run that is not undone.
    func approximateLocationIDs() -> Set<String> {
        lock.lock()
        defer { lock.unlock() }
        if let cachedApproximate { return cachedApproximate }
        let ids = Set(loadRuns().filter { $0.state == .applied }.flatMap { $0.items.filter(\.addedLocation).map(\.assetID) })
        cachedApproximate = ids
        return ids
    }

    func progress() -> TravelLibraryProgress {
        lock.lock()
        defer { lock.unlock() }
        guard let data = try? Data(contentsOf: progressURL),
              let progress = try? JSONDecoder().decode(TravelLibraryProgress.self, from: data) else { return TravelLibraryProgress() }
        return progress
    }

    func saveProgress(_ progress: TravelLibraryProgress) {
        lock.lock()
        defer { lock.unlock() }
        write(progress, to: progressURL)
    }

    private func loadRuns() -> [TravelRun] {
        loadRunsForWriting() ?? []
    }

    /// nil when the file exists but cannot be read: it is then never overwritten (its undo data stays).
    private func loadRunsForWriting() -> [TravelRun]? {
        guard FileManager.default.fileExists(atPath: runsURL.path) else { return [] }
        guard let data = try? Data(contentsOf: runsURL) else { return nil }
        return try? JSONDecoder().decode([TravelRun].self, from: data)
    }

    @discardableResult
    private func write<T: Encodable>(_ value: T, to url: URL) -> Bool {
        guard let data = try? JSONEncoder().encode(value) else { return false }
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        do { try data.write(to: url, options: .atomic) } catch { return false }
        return true
    }
}
