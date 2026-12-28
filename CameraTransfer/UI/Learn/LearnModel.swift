import SwiftUI

/// The Learn screens' state: the profile, its tips, the manuals, and the photo reading in progress.
@MainActor
@Observable
final class LearnModel {
    private(set) var profile = LearnProfile()
    private(set) var tipSet = LearnTipSet(tips: [], dismissed: [])
    private(set) var manuals: [LearnManual] = []
    private(set) var isReading = false
    private(set) var progress: LearnScanProgress?
    private(set) var lastResult: LearnScanResult?
    private(set) var libraryPhotoCount = 0
    /// Photos items already read (all runs).
    private(set) var photosItemsRead = 0
    /// Photos items not read yet, as the last read counted them (nil before the first count).
    private(set) var unreadPhotos: Int?
    var problem: String?
    /// A manual just added, waiting for "Which camera is this for?".
    var pendingManual: LearnPendingManual?
    /// "About You" answers (on this device only).
    private(set) var answers = LearnAnswers()
    private(set) var coach = LearnCoachStore.State()
    /// Shows the quiz (first time Learn opens, or "Take It Again").
    var showQuiz = false
    /// Sample mode: today, for the coach.
    var now: () -> Date = { Date() }
    private var answersStore = LearnAnswersStore.shared
    private var coachStore = LearnCoachStore.shared

    let store: LearnStore
    let feedbackStore: LearnFeedbackStore
    let library: LearnManualLibrary
    /// Sample mode: synthetic data, nothing read or written.
    let isSample: Bool
    private var readTask: Task<Void, Never>?

    init(store: LearnStore = .shared, feedback: LearnFeedbackStore = .shared, library: LearnManualLibrary = .shared) {
        self.store = store
        self.feedbackStore = feedback
        self.library = library
        self.isSample = false
    }

    /// Sample mode.
    init(sampleProfile: LearnProfile, manuals: [LearnManual], library: LearnManualLibrary,
         answers: LearnAnswers = LearnAnswers(), coach: LearnCoachStore.State = LearnCoachStore.State()) {
        self.answers = answers
        self.coach = coach
        self.store = LearnStore(directory: FileManager.default.temporaryDirectory.appendingPathComponent("LearnSample-store"))
        self.feedbackStore = LearnFeedbackStore(directory: FileManager.default.temporaryDirectory.appendingPathComponent("LearnSample-feedback"))
        self.library = library
        self.isSample = true
        self.profile = sampleProfile
        self.manuals = manuals
        self.libraryPhotoCount = sampleProfile.photosRead + 820
        self.photosItemsRead = sampleProfile.photosRead
        self.tipSet = LearnTipEngine.evaluate(sampleProfile)
    }

    var hasPhotos: Bool { profile.photosRead > 0 }
    var cameras: [LearnCameraProfile] { profile.sortedCameras }
    var skills: [LearnSkill] { LearnTipEngine.skills(tipSet) }
    var photosAllowed: Bool { isSample || PhotoAccess.hasFullLibrary() }
    var unreadInLibrary: Int { unreadPhotos ?? max(0, libraryPhotoCount - photosItemsRead) }

    // MARK: Personal coaching

    /// Tips in your personal order (quiz answers), each with its reason and explanation.
    var personalTips: [LearnPersonalTip] { LearnPersonalizer.personalize(tipSet.tips, answers: answers) }
    var next: [LearnPersonalTip] { Array(personalTips.filter { $0.tip.kind != .goingWell }.prefix(3)) }
    var quizResult: LearnQuizResult { LearnQuiz.score(answers) }

    /// The drill this week: the one you started, else the one the coach suggests.
    var suggestedDrill: (drill: LearnDrill, camera: LearnCamera)? {
        LearnCoach.chooseDrill(personalTips, answers: answers, profile: profile)
    }

    var focusProgress: LearnProgress? { coach.focus.flatMap { LearnCoach.progress($0, profile: profile) } }
    var trends: [LearnSkillTrend] { LearnCoach.trends(profile, now: now()) }
    var recap: LearnRecap? { LearnCoach.recap(profile) }

    func saveAnswers(_ new: LearnAnswers) {
        answers = new
        if !isSample { answersStore.save(new) }
    }

    func skipQuiz() {
        var skipped = answers
        skipped.skipped = true
        saveAnswers(skipped)
    }

    func startFocus(_ drill: LearnDrill, camera: LearnCamera) {
        let focus = LearnCoach.start(drill, camera: camera, profile: profile, now: now())
        if let old = coach.focus { coach.past.append(old) }
        coach.focus = focus
        if !isSample { coachStore.update { $0 = self.coach } }
        if coach.wantsReminder { LearnFocusReminder.schedule(drill) }
    }

    func setReminder(_ wanted: Bool) {
        coach.wantsReminder = wanted
        if !isSample { coachStore.update { $0.wantsReminder = wanted } }
        if wanted, let drill = coach.focus.flatMap({ LearnCoach.drill($0.drillID) }) {
            LearnFocusReminder.schedule(drill)
        } else if !wanted {
            LearnFocusReminder.cancel()
        }
    }

    func load() {
        guard !isSample else { return }
        show(Stored(answers: answersStore.load(), coach: coachStore.load(), state: store.load(), readCount: store.readCount,
                    manuals: library.manuals()))
    }

    /// `load`, with the files read off the main thread (a read running overnight holds the store while it
    /// writes, and the first read decodes the whole profile).
    func loadInBackground() async {
        guard !isSample else { return }
        let (answersStore, coachStore, store, library) = (answersStore, coachStore, store, library)
        let stored = await Task.detached(priority: .userInitiated) {
            Stored(answers: answersStore.load(), coach: coachStore.load(), state: store.load(), readCount: store.readCount,
                   manuals: library.manuals())
        }.value
        show(stored)
    }

    private struct Stored: Sendable {
        var answers: LearnAnswers
        var coach: LearnCoachStore.State
        var state: LearnStore.State
        var readCount: Int
        var manuals: [LearnManual]
    }

    private func show(_ stored: Stored) {
        answers = stored.answers
        coach = stored.coach
        profile = stored.state.photos.merged(with: stored.state.files)
        libraryPhotoCount = stored.state.libraryPhotoCount
        unreadPhotos = stored.state.unreadPhotos
        photosItemsRead = stored.readCount
        manuals = stored.manuals
        refreshTips()
    }

    func refreshTips() {
        tipSet = LearnTipEngine.evaluate(profile, feedback: isSample ? [:] : feedbackStore.all())
    }

    /// Reads the next batch of photo details (files in this app, then not-yet-read Photos items).
    func read() {
        guard !isSample, !isReading else { return }
        isReading = true
        progress = nil
        problem = nil
        let store = store
        let (updates, sink) = AsyncStream<LearnScanProgress>.makeStream(bufferingPolicy: .bufferingNewest(1))
        readTask = Task { [weak self] in
            let relay = Task { [weak self] in
                for await value in updates { self?.progress = value }
            }
            let result = await LearnScanner.run(store: store, progress: { sink.yield($0) })
            sink.finish()
            await relay.value
            guard let self else { return }
            self.lastResult = result
            self.isReading = false
            self.progress = nil
            self.load()
        }
    }

    func stopReading() {
        readTask?.cancel()
    }

    func give(_ verdict: LearnFeedback.Verdict, to tip: LearnTip) {
        if !isSample { feedbackStore.record(verdict, for: tip) }
        withAnimation { refreshTips() }
        if isSample { tipSet.tips.removeAll { $0.id == tip.id } }
    }

    func showDismissedAgain() {
        guard !isSample else { return }
        feedbackStore.clear()
        refreshTips()
    }

    /// Forgets every photo read (the profile starts over). Manuals and tip choices stay.
    func startOver() {
        guard !isSample else { return }
        let running = readTask
        stopReading()
        store.reset()
        load()
        // A read that was running finishes its current batch after the stop: that batch was written on
        // top of the fresh start, so it is forgotten again once the read has ended.
        if let running {
            Task { [weak self] in
                await running.value
                guard let self else { return }
                self.store.reset()
                self.load()
            }
        }
    }

    // MARK: Manuals

    func manual(for camera: LearnCamera) -> LearnManual? {
        manuals.first { $0.cameraKey == camera.key } ?? manuals.first { $0.cameraName == camera.name }
    }

    func addManual(from url: URL) {
        do {
            let added = try library.add(from: url, yourCameras: cameras.map(\.camera))
            manuals = library.manuals()
            pendingManual = LearnPendingManual(manual: added.manual, suggestion: added.suggestion)
        } catch {
            problem = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }

    func assign(_ manual: LearnManual, to camera: LearnCamera?) {
        library.assign(manual.id, to: camera)
        manuals = library.manuals()
    }

    func removeManual(_ manual: LearnManual) {
        library.remove(manual.id)
        manuals = library.manuals()
    }

    func reloadManuals() {
        guard !isSample else { return }
        manuals = library.manuals()
    }
}

/// A manual just added, with the camera suggested from its text.
struct LearnPendingManual: Identifiable {
    var manual: LearnManual
    var suggestion: LearnCamera?
    var id: UUID { manual.id }
}
