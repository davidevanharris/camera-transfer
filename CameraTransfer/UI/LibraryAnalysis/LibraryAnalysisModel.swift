import SwiftUI
import Photos
import UIKit

// The Library Analysis screen's state: the run (through LibraryAnalysisRunner, shared with the background
// task), the numbers and suggestions read from the store off the main thread, and the two things that write
// to Photos, each only on the person's tap: Favorite, and Add to "Slide Backgrounds".

/// Small images for the grids (Photos in the app, generated pictures in sample mode).
protocol LAImageSource: Sendable {
    @MainActor func image(_ id: String, side: CGFloat) async -> UIImage?
}

struct LAPhotosImageSource: LAImageSource {
    @MainActor func image(_ id: String, side: CGFloat) async -> UIImage? {
        await LTThumbnailLoader.shared.image(for: id, side: side)
    }
}

/// The two writes, on the person's tap only.
protocol LALibraryWriting: Sendable {
    /// Marks photos as favorites in Photos. Returns how many were changed.
    func favorite(_ ids: [String]) async throws -> Int
    /// Adds photos to the album with `title`, making it the first time. Returns how many were added.
    func add(_ ids: [String], toAlbum title: String) async throws -> Int
}

struct LAPhotosWriter: LALibraryWriting {
    func favorite(_ ids: [String]) async throws -> Int {
        guard !ids.isEmpty else { return 0 }
        let assets = PHAsset.fetchAssets(withLocalIdentifiers: ids, options: nil)
        // The count said is the photos this changes: not ones Photos does not let it change, nor ones
        // already favorites.
        var changing: [PHAsset] = []
        assets.enumerateObjects { asset, _, _ in
            if asset.canPerform(.properties), !asset.isFavorite { changing.append(asset) }
        }
        guard !changing.isEmpty else { return 0 }
        try await PHPhotoLibrary.shared().performChanges {
            for asset in changing { PHAssetChangeRequest(for: asset).isFavorite = true }
        }
        return changing.count
    }

    func add(_ ids: [String], toAlbum title: String) async throws -> Int {
        guard !ids.isEmpty else { return 0 }
        let album = try await Self.album(titled: title)
        let assets = PHAsset.fetchAssets(withLocalIdentifiers: ids, options: nil)
        guard let album, assets.count > 0 else { return 0 }
        try await PHPhotoLibrary.shared().performChanges {
            PHAssetCollectionChangeRequest(for: album)?.addAssets(assets)
        }
        return assets.count
    }

    /// The user's own album with this title, made on first use.
    static func album(titled title: String) async throws -> PHAssetCollection? {
        let albums = PHAssetCollection.fetchAssetCollections(with: .album, subtype: .albumRegular, options: nil)
        var found: PHAssetCollection?
        albums.enumerateObjects { album, _, stop in
            if album.localizedTitle == title, album.canPerform(.addContent) {
                found = album
                stop.pointee = true
            }
        }
        if let found { return found }
        let box = CreatedAssetBox()
        try await PHPhotoLibrary.shared().performChanges {
            box.localIdentifier = PHAssetCollectionChangeRequest.creationRequestForAssetCollection(withTitle: title)
                .placeholderForCreatedAssetCollection.localIdentifier
        }
        guard let id = box.localIdentifier else { return nil }
        return PHAssetCollection.fetchAssetCollections(withLocalIdentifiers: [id], options: nil).firstObject
    }
}

/// Everything the screen shows, read from the store at once.
struct LAResults: Equatable, Sendable {
    var stats = LAStats()
    var favorites: [LASuggestion] = []
    var slides: [LASuggestion] = []

    /// Reads the store (two passes for the numbers, two short queries for the grids). Off the main thread.
    /// `visible`: with limited access, the photos the app can see; rows kept for the others (on purpose, so
    /// they are not analysed again) are left out of the numbers and the suggestions.
    static func load(store: LibraryAnalysisStore, calendar: Calendar = .current, visible: Set<String>? = nil) -> LAResults {
        var results = LAResults()
        let shows: (LARecord) -> Bool = { record in visible?.contains(record.id) ?? true }
        results.stats = LAStatsBuilder.build(calendar: calendar) { body in
            store.enumerateDone { record in if shows(record) { body(record) } }
        }
        results.favorites = LASuggestions.favorites(store.favoriteCandidates(limit: 3000).filter(shows), calendar: calendar)
        results.slides = LASuggestions.slides(store.slideCandidates(limit: 1000).filter(shows), calendar: calendar)
        return results
    }
}

@MainActor
@Observable
final class LibraryAnalysisModel {
    static let shared = LibraryAnalysisModel()

    private(set) var state = LARunState()
    private(set) var progress = LAProgress()
    private(set) var results = LAResults()
    private(set) var access: LAAccess = .full
    private(set) var isRunning = false
    private(set) var isLoadingResults = false
    var mode: LAStatsMode = .all
    var message: String?
    /// Photos favorited or added from this screen in this session (shown with a check).
    private(set) var favorited: Set<String> = []
    private(set) var addedToAlbum: Set<String> = []
    private(set) var hidden: Set<String> = []
    private(set) var working: String?

    @ObservationIgnored let runner: LibraryAnalysisRunner?
    @ObservationIgnored let images: LAImageSource
    @ObservationIgnored let writer: LALibraryWriting
    @ObservationIgnored private var observer: UUID?
    @ObservationIgnored private var lastResultsLoad: Date?
    @ObservationIgnored private var resultsGeneration = 0
    @ObservationIgnored private var background: BackgroundWork?
    /// Raised by Start Over and by each progress report: a count read before them is not shown.
    @ObservationIgnored private var progressGeneration = 0
    /// The driver of a paused run (its Live Activity stays on the Lock Screen until the run goes on).
    @ObservationIgnored private var pausedBackground: BackgroundWork?
    @ObservationIgnored private var activeWatcher: Task<Void, Never>?
    @ObservationIgnored private var retryTask: Task<Void, Never>?
    @ObservationIgnored private var backgroundTaskID: UIBackgroundTaskIdentifier = .invalid
    @ObservationIgnored let isSample: Bool
    /// Leaving the app and coming back, watched by the model itself: a run goes on after its screen is
    /// closed, so the screen cannot be the one that notices.
    @ObservationIgnored private var lifecycle: NotificationObservers?

    /// Seconds between two reloads of the numbers while a run goes on.
    static let resultsInterval: TimeInterval = 20

    init(runner: LibraryAnalysisRunner? = .shared, images: LAImageSource = LAPhotosImageSource(),
         writer: LALibraryWriting = LAPhotosWriter(), sample: LibraryAnalysisSample? = nil,
         center: NotificationCenter = .default) {
        self.runner = runner
        self.images = images
        self.writer = writer
        self.isSample = sample != nil
        if sample == nil, runner != nil {
            lifecycle = NotificationObservers(center: center, [
                (UIApplication.didEnterBackgroundNotification, { [weak self] in self?.sceneChanged(.background) }),
                (UIApplication.didBecomeActiveNotification, { [weak self] in self?.sceneChanged(.active) })
            ])
        }
        if let sample {
            state = sample.state
            progress = sample.progress
            results = sample.results
            access = sample.access
            isRunning = sample.state.phase == .running
            mode = sample.mode
        }
    }

    // MARK: Lifecycle

    func appeared() {
        guard !isSample, let runner else { return }
        access = LAPhotoAccess.current()
        if observer == nil {
            observer = runner.observeProgress { [weak self] progress in
                Task { @MainActor in self?.received(progress) }
            }
            runner.observeFinish { [weak self] outcome in
                Task { @MainActor in self?.ended(outcome) }
            }
        }
        isRunning = runner.isRunning
        state = runner.runStore.update { $0.hasUnseenResults = false }
        // Counted off the main thread: the first use of the store opens and checks it (all of the file).
        let store = runner.store
        let saved = state
        let generation = progressGeneration
        Task {
            let counts = await Task.detached(priority: .userInitiated) { store.counts() }.value
            // A run that reported its own progress meanwhile, or a Start Over, is newer.
            guard generation == self.progressGeneration else { return }
            guard self.progress.lastUpdate == nil || self.progress.lastUpdate == saved.lastUpdate else { return }
            self.progress = LAProgress(analysed: counts.analysed, total: max(saved.total, counts.analysed),
                                       notOnDevice: counts.notOnDevice, failed: counts.failed, lastUpdate: saved.lastUpdate)
            // A run resumed before the count landed shows its total on the Live Activity now.
            if self.progress.total > 0 {
                self.background?.report(done: self.progress.analysed, of: self.progress.total, verb: "Analyzed",
                                        subtitle: LibraryAnalysisWording.progressLine(self.progress))
            }
        }
        reloadResults()
        // Opened after iOS stopped it, or after the app was closed mid-run: it goes on, as the screen says.
        resumeIfPausedByIOS()
    }

    func sceneChanged(_ phase: ScenePhase) {
        guard !isSample, let runner else { return }
        switch phase {
        case .active:
            access = LAPhotoAccess.current()
            endBackgroundTime()
            resumeIfPausedByIOS()
        case .background:
            LibraryAnalysisBackground.scheduleNext()
            // Before iOS 26 (no continued task): keep going for the time iOS gives, then pause cleanly.
            // A run the processing task started is kept going by that task; the short time would stop it.
            if runner.isRunning, !runner.isHeldBySystemTask, background?.surface != .system {
                beginBackgroundTime()
            }
        default:
            break
        }
    }

    // MARK: Controls

    var canStart: Bool { access != .none && !isRunning }

    func start() {
        guard !isSample, let runner, access != .none else { return }
        message = nil
        retryTask?.cancel()
        isRunning = true
        state.phase = .running
        state.pauseReason = nil
        startSurfaces()
        runner.start()
        watchForReturn()
    }

    func pause() {
        guard !isSample, let runner else { return }
        runner.pauseByUser()
        state.phase = .paused
        state.pauseReason = .user
    }

    func startOver() {
        guard !isSample, let runner, !runner.isRunning else { return }
        runner.startOver()
        state = runner.runStore.load()
        // A count or results load still in flight is from before Start Over.
        progressGeneration &+= 1
        resultsGeneration &+= 1
        isLoadingResults = false
        progress = LAProgress()
        results = LAResults()
        favorited = []
        addedToAlbum = []
    }

    func setRunsInBackground(_ value: Bool) {
        UserDefaults.standard.set(value, forKey: LibraryAnalysisSettings.backgroundKey)
        LibraryAnalysisBackground.scheduleNext()
    }

    func setOnlyWhenCharging(_ value: Bool) {
        UserDefaults.standard.set(value, forKey: LibraryAnalysisSettings.chargingKey)
        LibraryAnalysisBackground.scheduleNext()
    }

    // MARK: Writes (on the person's tap only)

    func favorite(_ ids: [String]) async {
        let todo = ids.filter { !favorited.contains($0) }
        guard !todo.isEmpty else { return }
        working = todo.count == 1 ? "Adding to Favorites" : "Adding \(todo.count) to Favorites"
        defer { working = nil }
        if isSample {
            favorited.formUnion(todo)
            message = LibraryAnalysisWording.favorited(todo.count)
            return
        }
        do {
            let changed = try await writer.favorite(todo)
            favorited.formUnion(todo)
            for id in todo { runner?.store.updateFavorite(id, favorite: true) }
            message = LibraryAnalysisWording.favorited(changed)
        } catch {
            message = "Photos did not mark them as favorites: \(error.localizedDescription)"
        }
    }

    func addToSlideAlbum(_ ids: [String]) async {
        let todo = ids.filter { !addedToAlbum.contains($0) }
        guard !todo.isEmpty else { return }
        working = "Adding to \u{201C}\(LASuggestionWording.albumTitle)\u{201D}"
        defer { working = nil }
        if isSample {
            addedToAlbum.formUnion(todo)
            message = LibraryAnalysisWording.addedToAlbum(todo.count)
            return
        }
        do {
            let added = try await writer.add(todo, toAlbum: LASuggestionWording.albumTitle)
            addedToAlbum.formUnion(todo)
            message = LibraryAnalysisWording.addedToAlbum(added)
        } catch {
            message = "Photos did not add them to the album: \(error.localizedDescription)"
        }
    }

    /// "Not this one": hidden from the list for good.
    func dismiss(_ id: String, kind: LASuggestionKind) {
        hidden.insert(id)
        if !isSample { runner?.store.dismiss(id, kind: kind) }
    }

    func visibleFavorites(year: Int?) -> [LASuggestion] {
        results.favorites.filter { !hidden.contains($0.id) && (year == nil || $0.year == year) }
    }

    func visibleSlides(year: Int?) -> [LASuggestion] {
        results.slides.filter { !hidden.contains($0.id) && (year == nil || $0.year == year) }
    }

    // MARK: Internals

    private func received(_ progress: LAProgress) {
        progressGeneration &+= 1
        self.progress = progress
        if let runner { isRunning = runner.isRunning }
        background?.report(done: progress.analysed, of: progress.total, verb: "Analyzed",
                           subtitle: LibraryAnalysisWording.progressLine(progress))
        if let last = lastResultsLoad, Date().timeIntervalSince(last) < Self.resultsInterval { return }
        reloadResults()
    }

    private func ended(_ outcome: LARunOutcome) {
        isRunning = false
        if let runner { state = runner.runStore.load() }
        switch outcome {
        case .finished:
            background?.finish(.success)
        case .paused(let reason):
            let ending = Self.backgroundEnding(for: reason)
            background?.finish(ending.outcome, pauseCause: ending.cause)
            if reason == .hot || reason == .lowPower { scheduleRetry() }
        }
        // A paused run keeps its driver: freeing it ended its Live Activity at once (the presenter's
        // release), so the Lock Screen lost "Library paused". The next start reuses it.
        pausedBackground = Self.keepsDriver(after: outcome) ? background : nil
        background = nil
        endBackgroundTime()
        reloadResults()
        LibraryAnalysisBackground.scheduleNext()
        // Stopped by iOS just before the app was suspended, and the run only finished stopping once the app was
        // back: the return (didBecomeActive) found it still running and did not resume it, so the screen said
        // "It goes on when the app is open" while nothing ran. It goes on now.
        if case .paused(let reason) = outcome, reason == .background || reason == .expired,
           UIApplication.shared.applicationState == .active {
            resumeIfPausedByIOS()
        }
    }

    /// How the system indicator and the Live Activity end for a pause: the person's Pause is a pause
    /// ("Library paused", Tap Resume), never "stopped". Pure, for tests.
    static func backgroundEnding(for reason: LAPauseReason) -> (outcome: BackgroundWorkOutcome, cause: JobPauseCause?) {
        switch reason {
        case .expired: return (.paused, .systemEnded)
        case .hot: return (.paused, .hot)
        case .lowPower: return (.paused, .lowPower)
        case .background: return (.paused, .appNotOnScreen)
        case .user: return (.paused, .you)
        case .noAccess: return (.paused, nil)
        }
    }

    /// Whether the run's driver is kept after it ends (a pause), so its activity is not removed.
    static func keepsDriver(after outcome: LARunOutcome) -> Bool {
        if case .paused = outcome { return true }
        return false
    }

    func reloadResults() {
        guard !isSample, let runner else { return }
        lastResultsLoad = Date()
        isLoadingResults = true
        let store = runner.store
        // Loads can overlap (every 20 s during a run, and at its end): only the newest is shown.
        resultsGeneration += 1
        let generation = resultsGeneration
        Task {
            let limited = access == .limited
            let loaded = await Task.detached(priority: .utility) {
                LAResults.load(store: store, visible: limited ? LAPhotoAccess.visibleIdentifiers() : nil)
            }.value
            guard generation == self.resultsGeneration else { return }
            self.results = loaded
            self.isLoadingResults = false
        }
    }

    /// The Live Activity (one of its own kind, through LiveActivityHub) and, on iOS 26 and later, the
    /// continued processing task that keeps the run going after the app leaves the screen.
    private func startSurfaces() {
        // The paused run's driver, so its activity is reused rather than removed and asked for again.
        let work = pausedBackground ?? BackgroundWork(kind: .libraryAnalysis)
        pausedBackground = nil
        work.onPause = { [weak self] in self?.runner?.stopForBackground() }
        work.begin(title: "Analyzing your library", subtitle: LibraryAnalysisWording.progressLine(progress))
        if progress.total > 0 {
            work.report(done: progress.analysed, of: progress.total, verb: "Analyzed")
        }
        background = work
    }

    private func watchForReturn() {
        guard activeWatcher == nil else { return }
        activeWatcher = BackgroundWork.whenAppBecomesActive { [weak self] in
            guard let self else { return false }
            self.resumeIfPausedByIOS()
            return true
        }
    }

    /// Back in front after iOS paused the run: it goes on by itself (the person's Pause is kept).
    private func resumeIfPausedByIOS() {
        guard let runner, !runner.isRunning else { return }
        let saved = runner.runStore.load()
        state = saved
        guard LAResumeRule.resumesOnReturn(saved, isRunning: runner.isRunning), access != .none else { return }
        start()
    }

    /// Heat or Low Power Mode: try again in a few minutes while the app is open.
    private func scheduleRetry() {
        retryTask?.cancel()
        retryTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 180 * 1_000_000_000)
            guard let self, !Task.isCancelled, UIApplication.shared.applicationState == .active else { return }
            let saved = self.runner?.runStore.load()
            if saved?.phase == .paused, saved?.pauseReason == .hot || saved?.pauseReason == .lowPower { self.start() }
        }
    }

    private func beginBackgroundTime() {
        guard backgroundTaskID == .invalid else { return }
        // The time is handed back first (GraceTime), then the run stops and saves (a background
        // processing task carries on later).
        backgroundTaskID = GraceTime.begin("Library Analysis") { [weak self] in
            self?.runner?.stopForBackground()
            self?.endBackgroundTime()
        }
    }

    private func endBackgroundTime() {
        guard backgroundTaskID != .invalid else { return }
        GraceTime.end(backgroundTaskID)
        backgroundTaskID = .invalid
    }
}

// MARK: - Words

enum LibraryAnalysisWording {
    static let title = "Library Analysis"
    static let toolSubtitle = "Your focal lengths, cameras and lenses, suggested favorites and slide backgrounds."

    /// "4,212 of 11,070 photos analyzed".
    static func progressLine(_ progress: LAProgress) -> String {
        guard progress.total > 0 else { return progress.analysed > 0 ? "\(grouped(progress.analysed)) photos analyzed" : "Not started" }
        return "\(grouped(min(progress.analysed, progress.total))) of \(grouped(progress.total)) photos analyzed"
    }

    static func grouped(_ value: Int) -> String { LAStatsWording.grouped(value) }

    static func status(state: LARunState, progress: LAProgress, isRunning: Bool, access: LAAccess) -> String {
        if access == .none { return "This app cannot see your photos." }
        if isRunning { return "Analyzing. The numbers below update as it goes." }
        switch state.phase {
        case .idle: return "Tap Start to analyze the photos on this device, newest year first."
        // Read in the open app: "It goes on when the app is open again" told someone with the app open to
        // wait for nothing. Each pause says what to do.
        case .running: return "Paused. Tap Resume to go on."
        case .finished: return "Up to date: every photo on this device is analyzed."
        case .paused:
            switch state.pauseReason {
            case .user?: return "Paused. Tap Resume to go on."
            case .hot?: return "Paused while the device cools down."
            case .lowPower?: return "Paused for Low Power Mode."
            case .noAccess?: return "Paused: this app cannot see your photos."
            case .expired?, .background?, nil: return "Paused. Tap Resume to go on now."
            }
        }
    }

    static let limitedAccess = "With limited access, only the photos you picked are analyzed."
    static let noAccess = "Library Analysis needs to read your photos. Allow access to all photos in iOS Settings. Everything stays on this device."

    static func favorited(_ count: Int) -> String {
        count == 1 ? "Added 1 photo to Favorites." : "Added \(grouped(count)) photos to Favorites."
    }

    static func addedToAlbum(_ count: Int) -> String {
        "Added \(count == 1 ? "1 photo" : "\(count) photos") to \u{201C}\(LASuggestionWording.albumTitle)\u{201D}."
    }

    /// The value beside "Only in iCloud" / "Could not read": the count with its noun, once ("Could not read —
    /// 2 could not be read" said it twice).
    static func notOnDevice(_ count: Int) -> String { photos(count) }

    static func failed(_ count: Int) -> String { photos(count) }

    static func photos(_ count: Int) -> String { count == 1 ? "1 photo" : "\(grouped(count)) photos" }
}

/// When the analysis goes on by itself as the app comes back. Pure.
enum LAResumeRule {
    static func resumesOnReturn(_ state: LARunState, isRunning: Bool) -> Bool {
        guard !isRunning else { return false }
        switch state.phase {
        // Saved as running but nothing runs: the app was closed (or stopped) mid-run. The screen says
        // "It goes on when the app is open again", so it does.
        case .running: return true
        case .paused: return state.pauseReason == .background || state.pauseReason == .expired
        case .idle, .finished: return false
        }
    }
}
