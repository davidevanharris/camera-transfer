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
            case .index: return "Reading your library"
            case .duplicates: return "Checking for similar photos"
            case .health: return "Checking your library"
            case .subjects: return "Looking for subjects"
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

    // MARK: Similar Photos (F5)

    private(set) var duplicates: LTDuplicateScan.Outcome? = nil
    /// Groups with your keeper choices applied.
    private(set) var similarGroups: [LTDuplicateGroup] = []
    @ObservationIgnored private var keeperChoices: [String: String] = [:]
    private(set) var duplicatesScopeText = ""
    /// After "Add to Album": how many of the others are in the album, and the space they take.
    private(set) var similarAdded: (count: Int, bytes: Int64)? = nil

    // MARK: Library Check (F6)

    private(set) var health: LTHealthReport? = nil

    // MARK: Subject Albums (F10)

    private(set) var subjectsLoaded: LTSubjectScan.Loaded? = nil
    private(set) var corrections: [String: LTSubjectCorrection]
    private(set) var certainty: LTSubjectCertainty = .confident
    /// The preview, rebuilt when the results, the certainty or a correction change.
    private(set) var subjectPlan: LTSubjectPlan? = nil
    private(set) var subjectsScopeText = ""
    /// Ticked albums. People is unticked by default.
    var subjectSelection: Set<LTSubject> = Set(LTSubject.allCases.filter { $0 != .people })
    /// Subject albums that already exist in Photos (checked before confirming).
    private(set) var existingSubjectAlbums: Set<LTSubject> = []

    // MARK: Undo

    struct UndoAction: Identifiable, Sendable {
        let id = UUID()
        /// "Added 46 photos to the album “Similar Photos to Review”."
        let message: String
        let results: [LTAlbumAddResult]
        let kind: Job
    }

    /// The banner: the last album change that can be taken back.
    private(set) var undo: UndoAction? = nil
    /// "Undone. …" for a few seconds after Undo.
    private(set) var undoneNotice: String? = nil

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
            self?.message = "Read \(LTFormat.items(manifest.total)). Later checks only look at what changed."
        })
    }

    // MARK: Similar Photos (F5)

    func findSimilar(scope: LTScope, scopeText: String, settings: LTDuplicateSettings) {
        let store = self.store
        run(.duplicates, work: { control -> LTDuplicateScan.Outcome in
            try LTIndexer.update(store: store, control: control)
            try LTAnalyzer.run(.prints, scope: scope, store: store, control: control)
            control.begin("Grouping", purpose: "similar photos", total: 1)
            return try LTDuplicateScan.run(scope: scope, settings: settings, store: store,
                                           isCancelled: { control.isCancelled },
                                           progress: { done, total in control.progress("Grouping", done: done, total: total) })
        }, done: { [weak self] outcome in
            guard let self else { return }
            self.duplicates = outcome
            self.keeperChoices = [:]
            self.similarAdded = nil
            self.duplicatesScopeText = scopeText
            self.rebuildSimilar()
        })
    }

    private func rebuildSimilar() {
        guard let outcome = duplicates else {
            similarGroups = []
            return
        }
        similarGroups = outcome.groups.map { group -> LTDuplicateGroup in
            guard let choice = keeperChoices[group.id] else { return group }
            let members = group.members.compactMap { outcome.assets[$0] }
            return LTDuplicateFinder.makeGroup(group.kind, members: members, keeperID: choice).map { regrouped -> LTDuplicateGroup in
                var copy = regrouped
                copy.id = group.id
                return copy
            } ?? group
        }
    }

    func similarGroup(_ id: String) -> LTDuplicateGroup? { similarGroups.first { $0.id == id } }

    func asset(_ id: String) -> LTAsset? { duplicates?.assets[id] }

    /// "Choose a Different Keeper".
    func chooseKeeper(_ assetID: String, in groupID: String) {
        keeperChoices[groupID] = assetID
        rebuildSimilar()
    }

    var similarSummary: LTDuplicateSummary { LTDuplicateSummary(similarGroups) }

    /// Puts the others (never the keeper, never edited, favorite, shared or hidden photos) in the album
    /// "Similar Photos to Review". Nothing is deleted.
    func addSimilarToAlbum(groupIDs: Set<String>? = nil) {
        let groups = similarGroups.filter { groupIDs?.contains($0.id) ?? true }
        let ids = groups.flatMap(\.suggested)
        let bytes = groups.reduce(Int64(0)) { $0 + $1.bytesFreed }
        addToAlbums([(LTAlbums.similarPhotos, ids)], folder: nil, kind: .duplicates) { [weak self] results in
            let count = results.reduce(0) { $0 + $1.added + $1.alreadyThere }
            if groupIDs == nil { self?.similarAdded = (count, bytes) }
        }
    }

    // MARK: Library Check (F6)

    func runLibraryCheck() {
        let store = self.store
        run(.health, work: { control -> LTHealthReport in
            try LTIndexer.update(store: store, control: control)
            control.begin("Checking", purpose: "your library", total: 1)
            let accumulator = try LTHealthScan.accumulate(store: store, now: Int64(Date().timeIntervalSince1970),
                                                          isCancelled: { control.isCancelled })
            let cameras = try LTCameraReader.cameras(for: accumulator.splitCandidates, control: control)
            let onlyHere = LTAppOnlyFiles.items()
            return accumulator.report(cameras: cameras, onlyInApp: onlyHere)
        }, done: { [weak self] report in
            self?.health = report
        })
    }

    func addCheckListToAlbum(_ category: LTHealthCategory) {
        guard let title = category.albumTitle, let items = health?.items(category) else { return }
        addToAlbums([(title, items.flatMap(\.assetIDs))], folder: nil, kind: .health)
    }

    // MARK: Subject Albums (F10)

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

    func toggleSubject(_ subject: LTSubject) {
        if subjectSelection.contains(subject) { subjectSelection.remove(subject) } else { subjectSelection.insert(subject) }
    }

    private func rebuildPlan() {
        guard let loaded = subjectsLoaded else {
            subjectPlan = nil
            return
        }
        subjectPlan = LTSubjectPlanner.plan(results: loaded.results, corrections: corrections, created: loaded.created,
                                            certainty: certainty)
    }

    /// Ticked albums that have photos.
    var subjectsToCreate: [LTSubject] {
        guard let plan = subjectPlan else { return [] }
        return LTSubject.allCases.filter { subjectSelection.contains($0) && plan.count($0) > 0 }
    }

    /// Looks up which subject albums already exist (for the confirm sheet).
    func checkExistingSubjectAlbums() async {
        let writer = LTLiveAlbumWriter()
        var found: Set<LTSubject> = []
        for subject in LTSubject.allCases {
            let existing = await writer.findAlbum(title: subject.albumTitle, inFolder: LTSubject.folderTitle)
            if existing != nil { found.insert(subject) }
        }
        existingSubjectAlbums = found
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

    /// Adds the ticked subjects' photos to "Subjects – <name>" in the "Subjects" folder. Additive; photos
    /// already in an album are skipped.
    func createSubjectAlbums() {
        guard let plan = subjectPlan else { return }
        let work = subjectsToCreate.map { ($0.albumTitle, plan.entries[$0]?.map(\.id) ?? []) }
        addToAlbums(work, folder: LTSubject.folderTitle, kind: .subjects)
    }

    // MARK: Albums and Undo

    private func addToAlbums(_ work: [(String, [String])], folder: String?, kind: Job,
                             then: @escaping @MainActor ([LTAlbumAddResult]) -> Void = { _ in }) {
        let work = work.filter { !$0.1.isEmpty }
        guard !work.isEmpty else {
            message = "Nothing to add."
            return
        }
        undo = nil
        undoneNotice = nil
        run(.album, work: { control -> [LTAlbumAddResult] in
            let total = work.reduce(0) { $0 + $1.1.count }
            var before = 0
            var results: [LTAlbumAddResult] = []
            control.begin("Adding", purpose: "to the album", total: total)
            for (title, ids) in work {
                let result = try await LTAlbumAdder.add(ids, toAlbumTitled: title, inFolder: folder, writer: LTLiveAlbumWriter(),
                                                        isCancelled: { control.isCancelled },
                                                        progress: { done, _ in control.progress("Adding", done: before + done, total: total) })
                before += ids.count
                results.append(result)
            }
            return results
        }, done: { [weak self] results in
            guard let self else { return }
            let text = LTUndoWording.message(results, subjects: kind == .subjects)
            self.undo = UndoAction(message: text, results: results, kind: kind)
            then(results)
        })
    }

    func dismissUndo(_ id: UUID) {
        if undo?.id == id { undo = nil }
    }

    func clearUndoneNotice() {
        undoneNotice = nil
    }

    /// Takes the photos the last action added out of the album again (the photos stay in Photos).
    func performUndo() {
        guard let action = undo else { return }
        undo = nil
        run(.album, work: { control -> Int in
            control.begin("Undoing", purpose: nil, total: 1)
            return try await LTAlbumAdder.undo(action.results, writer: LTLiveAlbumWriter())
        }, done: { [weak self] removed in
            guard let self else { return }
            if action.kind == .duplicates { self.similarAdded = nil }
            self.undoneNotice = LTUndoWording.undone(removed, results: action.results)
        })
    }
}

enum LTAlbums {
    static let similarPhotos = "Similar Photos to Review"
}

/// Banner words (pure).
enum LTUndoWording {
    static func message(_ results: [LTAlbumAddResult], subjects: Bool) -> String {
        let added = results.reduce(0) { $0 + $1.added }
        if subjects {
            let created = results.filter(\.createdAlbum).count
            if created == results.count {
                return "Created \(albums(created)) with \(LTFormat.photos(added))."
            }
            return "Added \(LTFormat.photos(added)) to \(albums(results.count))."
        }
        guard let first = results.first else { return "Nothing was added." }
        if added == 0 { return "All of them were in the album \u{201C}\(first.albumTitle)\u{201D} already." }
        return "Added \(LTFormat.photos(added)) to the album \u{201C}\(first.albumTitle)\u{201D}."
    }

    static func undone(_ removed: Int, results: [LTAlbumAddResult]) -> String {
        var text = results.count > 1
            ? "Undone. The \(LTFormat.photos(removed)) are out of the albums again."
            : "Undone. The \(LTFormat.photos(removed)) are out of the album again."
        if removed == 1 { text = text.replacingOccurrences(of: "are out", with: "is out") }
        let created = results.filter(\.createdAlbum).count
        if created > 0 { text += created == 1 ? " The new album stays in Photos, empty." : " The new albums stay in Photos, empty." }
        return text
    }

    static func albums(_ count: Int) -> String { count == 1 ? "1 album" : "\(count) albums" }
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
