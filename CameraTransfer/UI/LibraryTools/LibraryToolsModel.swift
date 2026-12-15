import SwiftUI
import Photos
import Observation

/// State of the three library tools. One shared instance, so a scan keeps running (and its results stay)
/// while you move between screens. Only one job runs at a time.
@MainActor
@Observable
final class LibraryToolsModel {
    static let shared = LibraryToolsModel()

    enum Job: String, Equatable {
        case index, duplicates, health, subjects, album

        var verb: String {
            switch self {
            case .index: return "Updating the library index"
            case .duplicates: return "Finding duplicates"
            case .health: return "Checking your library"
            case .subjects: return "Sorting photos by subject"
            case .album: return "Adding to an album"
            }
        }
    }

    // MARK: Common

    private(set) var job: Job? = nil
    private(set) var progress: LTProgress? = nil
    /// The last result or problem, in plain words.
    var message: String? = nil
    private(set) var manifest: LTIndexStore.Manifest
    @ObservationIgnored private var control: LTRunControl? = nil
    private let background = BackgroundWork(kind: .cullingAnalysis)
    private let store: LTIndexStore

    // MARK: Duplicates

    private(set) var duplicates: LTDuplicateScan.Outcome? = nil
    /// Suggested items you took out of the album action.
    var excludedFromDuplicates: Set<String> = []
    private(set) var duplicatesScopeText = ""

    // MARK: Health

    private(set) var health: LTHealthReport? = nil

    // MARK: Subjects

    private(set) var subjectsLoaded: LTSubjectScan.Loaded? = nil
    private(set) var corrections: [String: LTSubjectCorrection]
    private(set) var certainty: LTSubjectCertainty = .likely
    /// The preview, rebuilt when the results, the certainty or a correction change.
    private(set) var subjectPlan: LTSubjectPlan? = nil
    private(set) var subjectsScopeText = ""

    init(store: LTIndexStore = .shared) {
        self.store = store
        manifest = store.manifest()
        corrections = store.corrections()
        background.onPause = { [weak self] in self?.cancel() }
    }

    var isRunning: Bool { job != nil }

    var hasFullLibrary: Bool { PhotoAccess.hasFullLibrary() }

    func refreshManifest() {
        manifest = store.manifest()
    }

    func cancel() {
        control?.cancel()
    }

    /// Runs `work` off the main thread with progress, Cancel, a kept-awake screen and (iOS 26+) the
    /// system's background continuation; `done` gets the result on the main actor.
    private func run<T: Sendable>(_ job: Job, keepAwake: Bool = true,
                                  work: @escaping @Sendable (LTRunControl) async throws -> T,
                                  done: @escaping @MainActor (T) -> Void) {
        guard self.job == nil else { return }
        guard PhotoAccess.hasFullLibrary() else {
            message = LTError.noAccess.errorDescription
            return
        }
        self.job = job
        message = nil
        progress = LTProgress(title: job.verb)
        let control = LTRunControl(report: { [self] update in
            Task { @MainActor in
                guard self.job != nil else { return }
                self.progress = update
                if let fraction = update.fraction {
                    self.background.report(fraction: fraction, title: update.title, subtitle: update.detail ?? "On this iPhone")
                }
            }
        })
        self.control = control
        if keepAwake { KeepAwake.begin(.libraryTools) }
        background.begin(title: job.verb, subtitle: "On this iPhone")
        Task.detached(priority: .utility) { [self] in
            let outcome: BackgroundWorkOutcome
            var value: T?
            var problem: String?
            do {
                value = try await work(control)
                outcome = .success
            } catch is CancellationError {
                outcome = .cancelled
            } catch {
                outcome = .failure
                problem = error.localizedDescription
            }
            let result = value
            let text = problem
            await self.finish(outcome, keepAwake: keepAwake, value: result, error: text, done: done)
        }
    }

    private func finish<T>(_ outcome: BackgroundWorkOutcome, keepAwake: Bool, value: T?, error: String?,
                           done: @MainActor (T) -> Void) {
        if keepAwake { KeepAwake.end(.libraryTools) }
        background.finish(outcome)
        job = nil
        progress = nil
        control = nil
        manifest = store.manifest()
        switch outcome {
        case .success:
            if let value { done(value) }
        case .cancelled:
            message = "Stopped. Everything done so far is saved; run it again to continue from there."
        case .failure:
            message = "Could not finish: \(error ?? "unknown problem")"
        }
    }

    // MARK: Index

    func updateIndex() {
        let store = self.store
        run(.index, work: { control -> LTIndexStore.Manifest in
            try LTIndexer.update(store: store, control: control)
        }, done: { [weak self] manifest in
            self?.manifest = manifest
            self?.message = "Library index is up to date: \(LTFormat.items(manifest.total))."
        })
    }

    // MARK: Duplicates (F5)

    func findDuplicates(scope: LTScope, scopeText: String, settings: LTDuplicateSettings) {
        let store = self.store
        run(.duplicates, work: { control -> LTDuplicateScan.Outcome in
            try LTIndexer.update(store: store, control: control)
            try LTAnalyzer.run(.prints, scope: scope, store: store, control: control)
            control.begin("Grouping similar photos", total: 1)
            return try LTDuplicateScan.run(scope: scope, settings: settings, store: store,
                                           isCancelled: { control.isCancelled },
                                           progress: { done, total in control.progress("Grouping similar photos", done: done, total: total) })
        }, done: { [weak self] outcome in
            guard let self else { return }
            self.duplicates = outcome
            self.excludedFromDuplicates = []
            self.duplicatesScopeText = scopeText
            if outcome.groups.isEmpty { self.message = "No duplicates found in \(scopeText.lowercased())." }
        })
    }

    var duplicateSummary: LTDuplicateSummary {
        LTDuplicateSummary(duplicates?.groups ?? [], excluded: excludedFromDuplicates)
    }

    func toggleDuplicateSuggestion(_ id: String) {
        if excludedFromDuplicates.contains(id) { excludedFromDuplicates.remove(id) } else { excludedFromDuplicates.insert(id) }
    }

    /// The only action: put the suggested items into "Possible Duplicates". Nothing is deleted.
    func addDuplicatesToAlbum() {
        let excluded = excludedFromDuplicates
        let ids = (duplicates?.groups ?? []).flatMap { $0.suggested }.filter { !excluded.contains($0) }
        addToAlbum(ids, title: LTAlbums.possibleDuplicates, folder: nil)
    }

    // MARK: Health (F6)

    func runHealthCheck() {
        let store = self.store
        run(.health, work: { control -> LTHealthReport in
            try LTIndexer.update(store: store, control: control)
            control.begin("Checking your library", total: 1)
            let accumulator = try LTHealthScan.accumulate(store: store, now: Int64(Date().timeIntervalSince1970),
                                                          isCancelled: { control.isCancelled })
            let cameras = try LTCameraReader.cameras(for: accumulator.splitCandidates, control: control)
            let onlyHere = LTAppOnlyFiles.items()
            return accumulator.report(cameras: cameras, onlyInApp: onlyHere)
        }, done: { [weak self] report in
            self?.health = report
        })
    }

    func addHealthListToAlbum(_ category: LTHealthCategory) {
        guard let title = category.albumTitle, let items = health?.items(category) else { return }
        addToAlbum(items.flatMap(\.assetIDs), title: title, folder: nil)
    }

    // MARK: Subjects (F10)

    func classifySubjects(scope: LTScope, scopeText: String) {
        let store = self.store
        run(.subjects, work: { control -> LTSubjectScan.Loaded in
            try LTIndexer.update(store: store, control: control)
            try LTAnalyzer.run(.subjects, scope: scope, store: store, control: control)
            return LTSubjectScan.load(scope: scope, store: store)
        }, done: { [weak self] loaded in
            self?.subjectsLoaded = loaded
            self?.subjectsScopeText = scopeText
            self?.rebuildPlan()
        })
    }

    func setCertainty(_ value: LTSubjectCertainty) {
        certainty = value
        rebuildPlan()
    }

    private func rebuildPlan() {
        guard let loaded = subjectsLoaded else {
            subjectPlan = nil
            return
        }
        subjectPlan = LTSubjectPlanner.plan(results: loaded.results, corrections: corrections, created: loaded.created,
                                            certainty: certainty)
    }

    func detectedSubject(_ id: String) -> LTSubjectResult? {
        subjectsLoaded?.results[id]
    }

    /// Your correction for one photo (nil subject: no album). Recorded for Your taste as a "Treat as"
    /// choice when that is on.
    func correct(_ id: String, to subject: LTSubject?) {
        let detected = subjectsLoaded?.results[id]?.subject
        if subject == detected {
            corrections[id] = nil
        } else {
            corrections[id] = LTSubjectCorrection(subject: subject, detected: detected)
            if let subject, TasteLearner.isEnabled(), subject.subjectKind != detected?.subjectKind {
                TasteStore.shared.append(TasteExample(id: UUID().uuidString, date: Date(), kind: subject.subjectKind,
                                                      decision: .kindCorrected, weight: 0, chosen: [:], passed: [:],
                                                      detectedKind: detected?.subjectKind))
            }
        }
        store.saveCorrections(corrections)
        rebuildPlan()
    }

    func correction(_ id: String) -> LTSubjectCorrection? { corrections[id] }

    /// Adds each subject's photos to "Subjects – <name>" in the "Subjects" folder. Additive; photos
    /// already in an album are skipped.
    func addSubjectAlbums() {
        guard let plan = subjectPlan else { return }
        let work: [(title: String, ids: [String])] = LTSubject.allCases.compactMap { subject -> (title: String, ids: [String])? in
            let ids = plan.entries[subject]?.map(\.id) ?? []
            return ids.isEmpty ? nil : (subject.albumTitle, ids)
        }
        guard !work.isEmpty else { return }
        run(.album, work: { control -> String in
            var lines: [String] = []
            let total = work.reduce(0) { $0 + $1.ids.count }
            var before = 0
            control.begin("Adding to subject albums", total: total)
            for item in work {
                let result = try await LTAlbumAdder.add(item.ids, toAlbumTitled: item.title, inFolder: LTSubject.folderTitle,
                                                        writer: LTLiveAlbumWriter(), isCancelled: { control.isCancelled },
                                                        progress: { done, _ in
                                                            control.progress("Adding to subject albums", done: before + done, total: total)
                                                        })
                before += item.ids.count
                lines.append(result.line)
            }
            return lines.joined(separator: "\n")
        }, done: { [weak self] text in
            self?.message = text
        })
    }

    // MARK: Albums

    private func addToAlbum(_ ids: [String], title: String, folder: String?) {
        guard !ids.isEmpty else {
            message = "Nothing to add."
            return
        }
        run(.album, work: { control -> String in
            control.begin("Adding to \u{201C}\(title)\u{201D}", total: ids.count)
            let result = try await LTAlbumAdder.add(ids, toAlbumTitled: title, inFolder: folder, writer: LTLiveAlbumWriter(),
                                                    isCancelled: { control.isCancelled },
                                                    progress: { done, total in
                                                        control.progress("Adding to \u{201C}\(title)\u{201D}", done: done, total: total)
                                                    })
            return result.line
        }, done: { [weak self] text in
            self?.message = text
        })
    }
}

enum LTAlbums {
    static let possibleDuplicates = "Possible Duplicates"
}

/// Files kept in this app that are not in Photos: the On iPhone tab's own "Only in This App" logic.
enum LTAppOnlyFiles {
    static func items(store: LibraryStore = .shared) -> [LTHealthItem] {
        var files: [LocalFile] = []
        for camera in CameraModel.allCases { files.append(contentsOf: store.files(for: camera)) }
        guard !files.isEmpty else { return [] }
        let knowledge = PhotosKnowledgeLoader.load()
        let facts = PhotosKnowledgeLoader.facts(for: files)
        return files.compactMap { file -> LTHealthItem? in
            guard let fact = facts[file.id], !knowledge.status(fact).isInPhotos else { return nil }
            return LTHealthItem(id: file.id, assetIDs: [], detail: "\(file.name) \u{00B7} \(file.camera.displayName) \u{00B7} \(LTFormat.bytes(file.size))",
                                created: Int64(file.modified.timeIntervalSince1970))
        }
        .sorted { ($0.created ?? 0) > ($1.created ?? 0) }
    }
}
