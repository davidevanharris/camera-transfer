import SwiftUI
import Photos
import Observation
import UIKit

/// State of the three library tools. One shared instance, so a scan keeps running (and its results stay)
/// while you move between screens. Only one job runs at a time.
@MainActor
@Observable
final class LibraryToolsModel {
    static let shared = LibraryToolsModel()

    enum Job: String, Equatable {
        case index, duplicates, health, subjects, album

        /// The Lock Screen's words: each state names the job ("Library checked"), never a bare "Finished",
        /// and every title fits its line (22 characters).
        var words: JobWords {
            switch self {
            case .index:
                return JobWords(running: "Reading your library", paused: "Reading paused", stopped: "Reading stopped",
                                finished: "Library read", failed: "Reading needs you", doneVerb: nil)
            case .duplicates:
                return JobWords(running: "Finding similar photos", paused: "Search paused", stopped: "Search stopped",
                                finished: "Search finished", failed: "Search needs you", doneVerb: nil)
            case .health:
                return JobWords(running: "Checking your library", paused: "Check paused", stopped: "Check stopped",
                                finished: "Library checked", failed: "Check needs you", doneVerb: nil)
            case .subjects:
                return JobWords(running: "Looking for subjects", paused: "Search paused", stopped: "Search stopped",
                                finished: "Search finished", failed: "Search needs you", doneVerb: nil)
            case .album:
                return JobWords(running: "Adding to an album", paused: "Adding paused", stopped: "Adding stopped",
                                finished: "Added to the album", failed: "Adding needs you", doneVerb: nil)
            }
        }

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
    private let background: BackgroundWork = {
        let work = BackgroundWork(kind: .cullingAnalysis)
        // No model report of its own: a Cull analysis report must not hide it (ActivityCenter.merge).
        work.pillSource = .model
        return work
    }()
    private let store: LTIndexStore

    // MARK: Similar Photos (F5)

    private(set) var duplicates: LTDuplicateScan.Outcome? = nil
    /// Groups with your keeper choices applied.
    private(set) var similarGroups: [LTDuplicateGroup] = []
    @ObservationIgnored private var keeperChoices: [String: String] = [:]
    private(set) var duplicatesScopeText = ""
    /// After "Add to Album": how many rejected photos are in the album.
    private(set) var similarAdded: Int? = nil
    /// Your Keep / Reject decisions (app decisions only; nothing in Photos changes).
    private(set) var review = LTSimilarReview()

    // MARK: Library Check (F6)

    private(set) var health: LTHealthReport? = nil
    /// Findings you marked as not a problem ("Not a Date Error").
    private(set) var dismissedChecks: Set<String>

    // MARK: Subject Albums (F10)

    private(set) var subjectsLoaded: LTSubjectScan.Loaded? = nil
    private(set) var corrections: [String: LTSubjectCorrection]
    private(set) var certainty: LTSubjectCertainty = .confident
    /// The preview, rebuilt when the results, the certainty or a correction change.
    private(set) var subjectPlan: LTSubjectPlan? = nil
    private(set) var subjectsScopeText = ""
    /// Ticked albums. People is unticked by default.
    var subjectSelection: Set<LTSubject> = Set(LTSubject.allCases.filter { $0 != .people })
    /// Where each subject's photos would go (checked against Photos when the preview is made).
    private(set) var subjectDestinations: [LTSubject: LTSubjectDestination] = [:]
    /// Album names you changed.
    private(set) var subjectTitles: [LTSubject: String] = [:]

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
    /// The last job was paused (Pause keeps what is done); Resume runs it again from there.
    private(set) var paused = false
    @ObservationIgnored private var lastRun: (() -> Void)? = nil

    init(store: LTIndexStore = .shared) {
        self.store = store
        manifest = store.manifest()
        corrections = store.corrections()
        dismissedChecks = store.dismissedChecks()
        subjectTitles = LTSubjectTitles.load()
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
    /// system's background continuation; `done` gets the result on the main actor, `stopped` runs after
    /// a Pause or a failure. Returns whether the job started (one job at a time).
    @discardableResult
    private func run<T: Sendable>(_ job: Job, keepAwake: Bool = true,
                                  work: @escaping @Sendable (LTRunControl) async throws -> T,
                                  done: @escaping @MainActor (T) -> Void,
                                  stopped: @escaping @MainActor (BackgroundWorkOutcome) -> Void = { _ in }) -> Bool {
        guard self.job == nil else { return false }
        guard PhotoAccess.hasFullLibrary() else {
            message = LTError.noAccess.errorDescription
            return false
        }
        self.job = job
        message = nil
        paused = false
        progress = LTProgress(title: job.verb)
        let control = LTRunControl(report: { [self] update in
            Task { @MainActor in
                guard self.job != nil else { return }
                self.progress = update
                if let fraction = update.fraction {
                    self.background.report(fraction: fraction, title: update.title, subtitle: update.detail ?? "On this \(DeviceWords.word)")
                }
            }
        })
        self.control = control
        if keepAwake { KeepAwake.begin(.libraryTools) }
        // Its own words on the Lock Screen ("Finding duplicates"), not Cull's ("Analyzing photos").
        background.customWords = job.words
        background.begin(title: job.verb, subtitle: "On this \(DeviceWords.word)")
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
            await self.finish(outcome, keepAwake: keepAwake, value: result, error: text, done: done, stopped: stopped)
        }
        return true
    }

    private func finish<T>(_ outcome: BackgroundWorkOutcome, keepAwake: Bool, value: T?, error: String?,
                           done: @MainActor (T) -> Void, stopped: @MainActor (BackgroundWorkOutcome) -> Void) {
        if keepAwake { KeepAwake.end(.libraryTools) }
        // A Pause (Resume continues) is paused on the Lock Screen too, not stopped.
        background.finish(outcome == .cancelled && lastRun != nil ? .paused : outcome)
        job = nil
        progress = nil
        control = nil
        manifest = store.manifest()
        switch outcome {
        case .success:
            if let value { done(value) }
        case .cancelled, .paused:
            paused = lastRun != nil
            message = paused ? "Paused. What was done so far is kept; Resume continues from there." : "Stopped."
        case .failure:
            message = PlainError.line("Couldn't finish. What was done so far is kept. Try again.",
                                      detail: error)
        }
        if outcome != .success { stopped(outcome) }
    }

    func resume() {
        guard paused, let lastRun else { return }
        paused = false
        lastRun()
    }

    // MARK: Index

    func updateIndex() {
        lastRun = { [weak self] in self?.updateIndex() }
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
        lastRun = { [weak self] in self?.findSimilar(scope: scope, scopeText: scopeText, settings: settings) }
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
            // Decisions for photos still in a group are kept across checks.
            let ids = Set(outcome.groups.flatMap(\.members))
            self.review.decisions = self.review.decisions.filter { ids.contains($0.key) }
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

    func decision(_ id: String) -> LTDecision { review.decision(id) }

    func setDecision(_ decision: LTDecision, for id: String) {
        review.set(decision, for: id)
        similarAdded = nil
    }

    /// More › "Accept Suggestions in All Groups…" (never on the main button).
    func acceptAllSuggestions() {
        review.acceptSuggestions(similarGroups)
        similarAdded = nil
    }

    /// Puts the photos you rejected in the album "Review Album". Album membership only; nothing is deleted.
    func addRejectedToAlbum() {
        let ids = review.rejected(similarGroups)
        addToAlbums([(LTAlbums.review, ids)], folder: nil, kind: .duplicates) { [weak self] results in
            self?.similarAdded = results.reduce(0) { $0 + $1.added + $1.alreadyThere }
        }
    }

    // MARK: Library Check (F6)

    func runLibraryCheck() {
        lastRun = { [weak self] in self?.runLibraryCheck() }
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

    /// A finding's items, without the ones you marked as not a problem.
    func checkItems(_ category: LTHealthCategory) -> [LTHealthItem] {
        (health?.items(category) ?? []).filter { !LTHealthDismissals.isDismissed($0.id, in: category, saved: dismissedChecks) }
    }

    func addCheckListToAlbum(_ category: LTHealthCategory) {
        guard let title = category.albumTitle else { return }
        addToAlbums([(title, checkItems(category).flatMap(\.assetIDs))], folder: nil, kind: .health)
    }

    /// "Not a Date Error": these items are no longer listed (nothing in Photos is touched).
    func dismissChecks(_ category: LTHealthCategory) {
        dismissedChecks.formUnion(checkItems(category).map { LTHealthDismissals.key($0.id, category) })
        store.saveDismissedChecks(dismissedChecks)
    }

    // MARK: Subject Albums (F10)

    func classifySubjects(scope: LTScope, scopeText: String) {
        lastRun = { [weak self] in self?.classifySubjects(scope: scope, scopeText: scopeText) }
        let store = self.store
        run(.subjects, work: { control -> LTSubjectScan.Loaded in
            try LTIndexer.update(store: store, control: control)
            try LTAnalyzer.run(.subjects, scope: scope, store: store, control: control)
            return LTSubjectScan.load(scope: scope, store: store)
        }, done: { [weak self] loaded in
            self?.subjectsLoaded = loaded
            self?.subjectsScopeText = scopeText
            self?.rebuildPlan()
            Task { await self?.refreshSubjectDestinations() }
        })
    }

    /// A different range was chosen: the proposal no longer matches it (stored results stay on disk).
    func clearSubjectPlan() {
        subjectsLoaded = nil
        subjectsScopeText = ""
        subjectDestinations = [:]
        rebuildPlan()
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

    func subjectTitle(_ subject: LTSubject) -> String { subjectTitles[subject] ?? subject.albumTitle }

    func renameSubjectAlbum(_ subject: LTSubject, to title: String) {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        subjectTitles[subject] = trimmed.isEmpty || trimmed == subject.albumTitle ? nil : trimmed
        LTSubjectTitles.save(subjectTitles)
        Task { await refreshSubjectDestinations() }
    }

    /// Looks up, for each proposed album, whether it exists in Photos and how many photos are in it already.
    func refreshSubjectDestinations() async {
        guard let plan = subjectPlan, PhotoAccess.hasFullLibrary() else {
            subjectDestinations = [:]
            return
        }
        let writer = LTLiveAlbumWriter()
        var found: [LTSubject: LTSubjectDestination] = [:]
        for subject in LTSubject.allCases where plan.count(subject) > 0 {
            let ids = plan.entries[subject]?.map(\.id) ?? []
            if let albumID = await writer.findAlbum(title: subjectTitle(subject), inFolder: LTSubject.folderTitle) {
                let already = await writer.members(ofAlbum: albumID, among: ids).count
                found[subject] = LTSubjectDestination(exists: true, alreadyIn: already)
            } else {
                found[subject] = LTSubjectDestination(exists: false, alreadyIn: 0)
            }
        }
        subjectDestinations = found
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
        let work = subjectsToCreate.map { (subjectTitle($0), plan.entries[$0]?.map(\.id) ?? []) }
        addToAlbums(work, folder: LTSubject.folderTitle, kind: .subjects)
    }

    // MARK: Albums and Undo

    private func addToAlbums(_ work: [(String, [String])], folder: String?, kind: Job,
                             then: @escaping @MainActor ([LTAlbumAddResult]) -> Void = { _ in }) {
        // Another job is running: leave the current Undo alone (nothing starts).
        guard job == nil else { return }
        let work = work.filter { !$0.1.isEmpty }
        guard !work.isEmpty else {
            message = "Nothing to add."
            return
        }
        let total = work.reduce(0) { $0 + $1.1.count }
        let ledger = LTAlbumAddLedger()
        let previous = undo
        undo = nil
        // Resume after a Pause would re-run an earlier scan: an add is started again from its button
        // (it adds nothing twice).
        lastRun = nil
        let started = run(.album, work: { control -> [LTAlbumAddResult] in
            var before = 0
            control.begin("Adding", purpose: "to the album", total: total)
            for (title, ids) in work {
                let result = try await LTAlbumAdder.add(ids, toAlbumTitled: title, inFolder: folder, writer: LTLiveAlbumWriter(),
                                                        isCancelled: { control.isCancelled },
                                                        progress: { done, _ in control.progress("Adding", done: before + done, total: total) },
                                                        soFar: { ledger.update($0) })
                ledger.finishCurrent()
                before += ids.count
            }
            return ledger.results
        }, done: { [weak self] results in
            guard let self else { return }
            let text = LTUndoWording.message(results, subjects: kind == .subjects)
            if kind == .subjects { Task { await self.refreshSubjectDestinations() } }
            self.undo = UndoAction(message: text, results: results, kind: kind)
            then(results)
        }, stopped: { [weak self] outcome in
            // Stopped part-way: what was added stays in the albums and can still be taken out again.
            guard let self else { return }
            let results = ledger.results
            if kind == .subjects { Task { await self.refreshSubjectDestinations() } }
            guard results.contains(where: { $0.added > 0 || $0.createdAlbum }) else { return }
            // After a Pause the Undo line says it all ("Stopped. 120 of 450 …"); an error keeps its message.
            if outcome == .cancelled { self.message = nil }
            self.undo = UndoAction(message: LTUndoWording.stopped(results, total: total), results: results, kind: kind)
        })
        if !started { undo = previous }
    }

    func dismissUndo(_ id: UUID) {
        if undo?.id == id { undo = nil }
    }

    /// Takes the photos the last action added out of the album again (the photos stay in Photos).
    func performUndo() {
        guard job == nil, let action = undo else { return }
        undo = nil
        lastRun = nil
        let started = run(.album, work: { control -> Int in
            control.begin("Undoing", purpose: nil, total: 1)
            return try await LTAlbumAdder.undo(action.results, writer: LTLiveAlbumWriter())
        }, done: { [weak self] _ in
            guard let self else { return }
            if action.kind == .duplicates { self.similarAdded = nil }
            if action.kind == .subjects { Task { await self.refreshSubjectDestinations() } }
            UIAccessibility.post(notification: .announcement, argument: "Undone")
        }, stopped: { [weak self] _ in
            // The undo did not finish: offer it again (taking out a photo that is already out is harmless).
            self?.undo = action
        })
        if !started { undo = action }
    }
}

// MARK: - Review source (hook for the shared review workspace)

extension LibraryToolsModel: LTReviewSource {
    var reviewTitle: String { "Similar Photos" }
    var reviewGroupIDs: [String] { similarGroups.map(\.id) }
    func reviewItems(inGroup groupID: String) -> [String] { similarGroup(groupID)?.members ?? [] }
    func reviewSuggestion(inGroup groupID: String) -> String? { similarGroup(groupID)?.keeper }
    func reviewReason(inGroup groupID: String) -> String { similarGroup(groupID).map(LTSimilarWording.suggestion) ?? "" }
    func reviewDecision(for itemID: String) -> LTDecision { decision(itemID) }
    func setReviewDecision(_ decision: LTDecision, for itemID: String) { setDecision(decision, for: itemID) }

    var reviewFinalActions: [LTReviewFinalAction] {
        let count = review.rejected(similarGroups).count
        return count > 0 ? [.addRejectedToAlbum(count: count, albumTitle: LTAlbums.review), .notNow] : [.notNow]
    }

    func performReviewFinalAction(_ action: LTReviewFinalAction) {
        if case .addRejectedToAlbum = action { addRejectedToAlbum() }
    }
}

enum LTAlbums {
    static let review = "Review Album"
}

/// Your names for the subject albums (UserDefaults).
enum LTSubjectTitles {
    static let key = "libraryTools.subjectAlbumTitles"

    static func load(_ defaults: UserDefaults = .standard) -> [LTSubject: String] {
        let raw = defaults.dictionary(forKey: key) as? [String: String] ?? [:]
        var result: [LTSubject: String] = [:]
        for (key, value) in raw { if let subject = LTSubject(rawValue: key) { result[subject] = value } }
        return result
    }

    static func save(_ titles: [LTSubject: String], _ defaults: UserDefaults = .standard) {
        defaults.set(Dictionary(titles.map { ($0.key.rawValue, $0.value) }, uniquingKeysWith: { first, _ in first }), forKey: key)
    }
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
