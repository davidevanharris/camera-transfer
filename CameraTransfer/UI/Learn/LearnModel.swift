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
    var problem: String?
    /// A manual just added, waiting for "Which camera is this for?".
    var pendingManual: LearnPendingManual?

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
    init(sampleProfile: LearnProfile, manuals: [LearnManual], library: LearnManualLibrary) {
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
    var unreadInLibrary: Int { max(0, libraryPhotoCount - photosItemsRead) }

    func load() {
        guard !isSample else { return }
        let state = store.load()
        profile = state.photos.merged(with: state.files)
        libraryPhotoCount = state.libraryPhotoCount
        photosItemsRead = store.readCount
        manuals = library.manuals()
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
        stopReading()
        store.reset()
        load()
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
