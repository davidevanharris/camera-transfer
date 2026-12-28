import Foundation
import Observation

/// Fix Times and Add Locations from iPhone Photos: one import's photos, a date range, or the whole library
/// year by year. Always a preview first; writing records the originals so Undo and Redo work later too.
@MainActor
@Observable
final class TravelTimesModel {
    enum Mode: Equatable {
        case importSession(ids: [String], sessionID: String?, cardName: String)
        case library
    }

    enum LibraryScope: String, CaseIterable, Identifiable {
        case dates = "Dates"
        case allPhotos = "All Photos"
        var id: String { rawValue }
    }

    enum Phase: Equatable {
        case idle
        case working(String)
        case preview
        case writing(done: Int, total: Int)
    }

    let library: TravelLibraryProviding
    let mode: Mode
    private let defaults: UserDefaults
    /// Sample screens keep their clocks in memory, never in the real settings.
    private let storesClocks: Bool

    var clocks: [String: CameraHomeClock]
    var options: TravelOptions
    var useAlbum: Bool
    var libraryScope: LibraryScope = .dates
    var start: Date
    var end: Date
    var years: [TravelYear] = []
    var progress: TravelLibraryProgress
    var selectedYear: Int?
    var phase: Phase = .idle
    var plan: TravelPlan?
    /// Leave the dates of photos changed by hand since import as they are (the preview's switch).
    var leaveHandChangedDates = false
    var timeline: TravelTimeline?
    var runs: [TravelRun]
    var message: String?
    var errorText: String?
    /// Camera keys seen in the last preview.
    var camerasInScope: [String] = []
    /// The preview the button started, stopped when the screen goes away (reading phone photos can take long).
    @ObservationIgnored private var previewTask: Task<Void, Never>?

    init(library: TravelLibraryProviding, mode: Mode, defaults: UserDefaults = .standard,
         clocks: [String: CameraHomeClock]? = nil, now: Date = Date()) {
        self.library = library
        self.mode = mode
        self.defaults = defaults
        self.storesClocks = clocks == nil
        self.clocks = clocks ?? TravelSettings.clocks(defaults)
        self.options = TravelOptions(fixTimes: true, addLocations: TravelSettings.addLocations(defaults))
        self.useAlbum = TravelSettings.useAlbum(defaults)
        self.end = now
        self.start = now.addingTimeInterval(-14 * 86_400)
        self.progress = clocks == nil ? TravelChangeStore.shared.progress() : TravelLibraryProgress()
        self.runs = clocks == nil ? TravelChangeStore.shared.runs() : []
    }

    var isBusy: Bool {
        switch phase {
        case .working, .writing: return true
        default: return false
        }
    }

    var scope: TravelScope {
        switch mode {
        case .importSession(let ids, _, _): return .assets(ids)
        case .library:
            if libraryScope == .allPhotos, let selectedYear { return .year(selectedYear) }
            // Whole days, as the date pickers show them (they keep the time of day they were opened at).
            let calendar = Calendar.current
            let from = calendar.startOfDay(for: min(start, end))
            let to = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: max(start, end))) ?? end
            return .dates(from, to)
        }
    }

    var scopeTitle: String {
        switch mode {
        case .importSession(_, _, let card): return "Import from \(card)"
        case .library:
            if libraryScope == .allPhotos, let selectedYear { return "Photos from \(selectedYear)" }
            return "\(start.formatted(date: .abbreviated, time: .omitted)) \u{2013} \(end.formatted(date: .abbreviated, time: .omitted))"
        }
    }

    func setClock(_ clock: CameraHomeClock) {
        clocks[clock.cameraKey] = clock
        if storesClocks { TravelSettings.save(clock, defaults) }
        plan = nil
        if phase == .preview { phase = .idle }
    }

    func setAddLocations(_ on: Bool) {
        options.addLocations = on
        defaults.set(on, forKey: TravelSettings.addLocationsKey)
        invalidate()
    }

    func setFixTimes(_ on: Bool) {
        options.fixTimes = on
        invalidate()
    }

    func setUseAlbum(_ on: Bool) {
        useAlbum = on
        defaults.set(on, forKey: TravelSettings.useAlbumKey)
    }

    func invalidate() {
        plan = nil
        if phase == .preview { phase = .idle }
    }

    func loadYears() async {
        guard years.isEmpty else { return }
        phase = .working("Counting photos without a location\u{2026}")
        years = await library.years()
        phase = .idle
        if selectedYear == nil { selectedYear = nextYear() }
    }

    /// The newest year not done yet (with photos to look at).
    func nextYear() -> Int? {
        years.first { !progress.isDone($0.year) && $0.withoutLocation > 0 }?.year
            ?? years.first { !progress.isDone($0.year) }?.year
    }

    /// Starts a preview that `stopPreview` can stop.
    func startPreview() {
        previewTask?.cancel()
        previewTask = Task { await preview() }
    }

    func stopPreview() {
        previewTask?.cancel()
        previewTask = nil
    }

    func preview() async {
        errorText = nil
        message = nil
        phase = .working("Reading photos\u{2026}")
        let items = await library.items(scope)
        camerasInScope = Array(Set(items.compactMap(\.cameraKey))).sorted()
        let dates = items.flatMap { item -> [Date] in
            var list: [Date] = []
            if let date = item.currentDate { list.append(date) }
            if let clock = item.cameraClock { list.append(clock) }
            return list
        }
        guard let first = dates.min(), let last = dates.max() else {
            plan = TravelPlan(total: 0)
            phase = .preview
            return
        }
        // Camera readings are within ±14 h of the instant: widen by that much.
        let timeline = await library.timeline(from: first.addingTimeInterval(-14 * 3600), to: last.addingTimeInterval(14 * 3600)) { [weak self] text in
            Task { @MainActor in
                guard let self, case .working = self.phase else { return }
                self.phase = .working(text)
            }
        }
        // Stopped (the screen went away): the partial reading is not a preview.
        guard !Task.isCancelled else {
            phase = .idle
            return
        }
        self.timeline = timeline
        let options = self.options, clocks = self.clocks, readsStores = storesClocks
        plan = await Task.detached(priority: .userInitiated) {
            let written = readsStores ? TravelAppWrittenDates.current() : [:]
            return TravelFixPlanner.plan(items: items, timeline: timeline, clocks: clocks, options: options, appWritten: written)
        }.value
        leaveHandChangedDates = false
        phase = .preview
    }

    func apply() async {
        let plan = self.plan.map { leaveHandChangedDates ? $0.leavingDates(of: $0.changedByHand) : $0 }
        guard let plan, !plan.isEmpty else {
            markYearDone(runID: nil)
            return
        }
        errorText = nil
        phase = .writing(done: 0, total: plan.changes.count)
        let total = plan.changes.count
        let sessionID: String?
        if case .importSession(_, let id, _) = mode { sessionID = id } else { sessionID = nil }
        do {
            let run = try await library.apply(plan, scopeTitle: scopeTitle, sessionID: sessionID,
                                              useAlbum: useAlbum && options.addLocations) { [weak self] done in
                Task { @MainActor in self?.phase = .writing(done: done, total: total) }
            }
            runs.removeAll { $0.id == run.id }
            runs.insert(run, at: 0)
            markYearDone(runID: run.id)
            self.plan = nil
            phase = .idle
            message = "Done: \(run.title)."
            let library = self.library
            UndoCenter.shared.postReportingOutcome(TravelFixPlanner.undoTitle(plan)) { [weak self] in
                Task { @MainActor in
                    let text = await library.undo(run)
                    self?.markRun(run.id, .undone)
                    UndoCenter.shared.reportUndoOutcome(text)
                }
            }
        } catch TravelWriteError.cannotRecordUndo {
            phase = .preview
            errorText = TravelWriteError.cannotRecordUndo.errorDescription.map { $0 + "." }
        } catch {
            phase = .preview
            errorText = "Photos did not accept the change: \(error.localizedDescription). What was written so far can be undone below."
            runs = storesClocks ? TravelChangeStore.shared.runs() : runs
        }
    }

    private func markYearDone(runID: String?) {
        guard case .library = mode, libraryScope == .allPhotos, let year = selectedYear else { return }
        if let runID { progress.writtenYears[year] = runID } else { progress.emptyYears.insert(year) }
        if storesClocks { TravelChangeStore.shared.saveProgress(progress) }
        plan = nil
        phase = .idle
        selectedYear = nextYear()
    }

    func undo(_ run: TravelRun) async {
        phase = .working("Undoing\u{2026}")
        message = await library.undo(run)
        markRun(run.id, .undone)
        phase = .idle
    }

    func redo(_ run: TravelRun) async {
        phase = .working("Applying again\u{2026}")
        message = await library.redo(run)
        markRun(run.id, .applied)
        phase = .idle
    }

    /// The run's state as the store has it after an undo or redo (a part Photos refused keeps it applied).
    private func markRun(_ id: String, _ state: TravelRun.State) {
        if storesClocks, let stored = TravelChangeStore.shared.runs().first(where: { $0.id == id }),
           let index = runs.firstIndex(where: { $0.id == id }) {
            runs[index] = stored
            return
        }
        if let index = runs.firstIndex(where: { $0.id == id }) {
            runs[index].state = state
            runs[index].changedAt = Date()
        }
    }

    func suggestion(for cameraKey: String) async -> CameraClockSuggestion? {
        await library.suggestion(cameraKey: cameraKey)
    }
}

/// The date this app last wrote to each photo, from changes not undone (Fix Times runs, Adjust Capture Time).
enum TravelAppWrittenDates {
    static func current() -> [String: Date] {
        var latest: [String: (at: Date, date: Date)] = [:]
        func note(_ id: String, _ date: Date, at: Date) {
            if let known = latest[id], known.at > at { return }
            latest[id] = (at, date)
        }
        for run in TravelChangeStore.shared.runs() where run.state == .applied {
            for item in run.items { if let applied = item.appliedDate { note(item.assetID, applied, at: run.appliedAt) } }
        }
        for record in MetadataChangeStore.shared.records() where record.kind == .captureTime && record.undoneAt == nil {
            for change in record.dateChanges { note(change.assetID, change.applied, at: record.appliedAt) }
        }
        return latest.mapValues(\.date)
    }
}
