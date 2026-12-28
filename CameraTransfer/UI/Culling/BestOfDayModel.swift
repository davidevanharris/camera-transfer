import SwiftUI
import UIKit
import Observation
import AVFoundation

/// The chip filter above the list.
enum BestCategoryFilter: String, CaseIterable, Identifiable {
    case all = "All"
    case people = "People"
    case notPeople = "Not People"
    case videos = "Videos"

    var id: String { rawValue }
}

/// "Best of the day": runs a culling session over one day (or a range, or one import) with single
/// photos included, then ranks the day's photos and videos for favouriting (see `BestOfDay`). The list
/// fills in while the analysis runs. Hearts go through the session, so they behave exactly like the
/// hearts in the culling review (Photos Favorite right away; card shots become Favorites when imported).
/// Nothing is rejected here, and originals are never changed: trimmed videos are new copies.
@MainActor
@Observable
final class BestOfDayModel {
    enum VideoScope {
        case photos(CullPhotosScope)
        case folder(URL, Date?)
    }

    enum TrimState: Equatable {
        case working
        case done([BestTrimResult])
        case failed(String)
    }

    let session: CullSessionModel
    private(set) var suggestions: [BestSuggestion] = []
    /// "Only 31 people photos scored well enough; ..."
    private(set) var notes: [String] = []
    /// "Not this one": taken off the list (nothing else happens to the photo).
    private(set) var dismissed: Set<CullContentID> = []
    /// Look-alike swapped in by you: suggested id -> the alternative shown instead.
    private(set) var swaps: [CullContentID: CullContentID] = [:]
    private(set) var excluded: [BestExclusion: Int] = [:]
    private(set) var candidateCount = 0
    private(set) var hasResults = false
    private(set) var isRanking = false
    /// Bumped whenever the listed suggestions change (a ranking, "not this one", a swap, a new list). Screens
    /// that derive from the list compare it instead of comparing the list.
    private(set) var listVersion = 0
    /// The analysis, the faces check, the videos and the last ranking are all finished.
    private(set) var settled = false
    /// Best Photos only: after the analysis, look again at the faces of photos analysed before the gaze fields
    /// existed (`GazeRefresh`), before the final ranking.
    @ObservationIgnored var refreshGaze = false
    private(set) var gazeTotal = 0
    private(set) var gazeDone = 0
    private(set) var isRefreshingFaces = false
    private(set) var gazeEstimate = TimeEstimate()
    var category = BestCategoryFilter.all
    var settings = BestOfDaySettings.load()

    // Videos
    private(set) var videos: [BestVideoItem] = []
    private(set) var videoSummaries: [CullContentID: BestVideoSummary] = [:]
    private(set) var videoAnalyses: [CullContentID: VideoAnalysis] = [:]
    private(set) var videoDone = 0
    private(set) var isAnalysingVideos = false
    private(set) var videoFavorites: Set<CullContentID> = []
    private(set) var trimStates: [CullContentID: TrimState] = [:]
    var videoMessage: String?

    @ObservationIgnored private var photosInfo: [String: CullPhotosUserInfo] = [:]
    @ObservationIgnored let assessors: [PhotoAssessor] = [OnDeviceSignalsAssessor(), LearnedModelsAssessor()]
    @ObservationIgnored private let feedImages = NSCache<NSString, UIImage>()
    @ObservationIgnored private let gridImages = NSCache<NSString, UIImage>()
    @ObservationIgnored private var videoScope: VideoScope?
    @ObservationIgnored private var videoTask: Task<Void, Never>?
    /// Which video run owns `videoTask`: an old cancelled run ending after a restart must not clear the new one.
    @ObservationIgnored private var videoGeneration = 0
    @ObservationIgnored private var watchTask: Task<Void, Never>?
    @ObservationIgnored private var gazeTask: Task<Void, Never>?
    @ObservationIgnored private var videoIndex: [CullContentID: Int] = [:]
    @ObservationIgnored private var rankAgain = false
    /// Stop was tapped: videos are not started afterwards. Read by the day queue (BestDaysRunner).
    @ObservationIgnored private(set) var stoppedByUser = false
    @ObservationIgnored private var rankedAt = 0
    @ObservationIgnored private var videoNotOnDevice = 0
    @ObservationIgnored private var videoBackgroundWork: BackgroundWork?
    /// The video job iOS paused in the background: kept (its Live Activity stays as paused) until the app is
    /// back and the videos go on.
    @ObservationIgnored private var pausedVideoWork: BackgroundWork?
    @ObservationIgnored private var videoReturnWatcher: Task<Void, Never>?
    @ObservationIgnored var videoAnalyzer: VideoAnalyzing = BestVideoAnalyzer()
    @ObservationIgnored let videoCache = BestVideoCache.shared
    @ObservationIgnored let trimmer = BestTrimmer(backend: AVBestTrimBackend())
    @ObservationIgnored private var clipFinders: [CullContentID: ClipFinderModel] = [:]
    static let feedImageSize = 1000
    static let gridImageSize = 360
    /// Longest time spent measuring one video.
    static let videoBudget: TimeInterval = 20
    /// Set while the overnight run uses this model: photos only in iCloud are not downloaded.
    @ObservationIgnored var overnight = false

    init(session: CullSessionModel? = nil) {
        let session = session ?? CullSessionModel()
        self.session = session
        session.forceShowSingles = true
        session.skipCameraChooser = true
        session.activityInstance = "bestPhotos"
        feedImages.countLimit = 40
        gridImages.countLimit = 400
        // Also bounded by memory (cost = bytes), so a big screen never keeps hundreds of large images alive.
        feedImages.totalCostLimit = 96 * 1_048_576
        gridImages.totalCostLimit = 80 * 1_048_576
        // Emptied when iOS asks for memory and when the app goes to the background (the shared runner keeps
        // this model for the life of the app).
        ImageCacheRegistry.shared.register(feedImages, name: "Best Photos feed")
        ImageCacheRegistry.shared.register(gridImages, name: "Best Photos grid")
        // The faces pass is screen work: it stops when the app leaves (as the photo analysis does), rather than
        // decoding photos and running Vision in a suspended-soon app. It looks again next time.
        backgroundObservers = NotificationObservers(center: .default, [
            (UIApplication.didEnterBackgroundNotification, { [weak self] in self?.leftTheScreen() }),
        ])
    }

    @ObservationIgnored private var backgroundObservers: NotificationObservers?

    func leftTheScreen() {
        guard !overnight else { return }
        gazeTask?.cancel()
    }

    // MARK: Lists

    /// The list as shown: dismissed ones left out, swaps applied, the category chip applied.
    var visible: [BestSuggestion] {
        shown.filter { suggestion in
            switch category {
            case .all: return true
            case .people: return suggestion.isPeople && suggestion.kind == .photo
            case .notPeople: return !suggestion.isPeople && suggestion.kind == .photo
            case .videos: return suggestion.kind == .video
            }
        }
    }

    /// All suggestions not dismissed, swaps applied.
    var shown: [BestSuggestion] {
        suggestions.compactMap { suggestion in
            guard !dismissed.contains(suggestion.id) else { return nil }
            guard let replacement = swaps[suggestion.id] else { return suggestion }
            let others = ([suggestion.id] + suggestion.similar).filter { $0 != replacement }
            return BestSuggestion(id: replacement, position: suggestion.position, score: suggestion.score,
                                  reason: "Your choice from \(suggestion.similar.count + 1) similar shots.",
                                  alreadyPinned: false, kind: suggestion.kind, isPeople: suggestion.isPeople, similar: others)
        }
    }

    func count(_ filter: BestCategoryFilter) -> Int {
        let list = shown
        switch filter {
        case .all: return list.count
        case .people: return list.filter { $0.isPeople && $0.kind == .photo }.count
        case .notPeople: return list.filter { !$0.isPeople && $0.kind == .photo }.count
        case .videos: return list.filter { $0.kind == .video }.count
        }
    }

    /// Suggestions that can be hearted and are not yet (for "Favorite the top N").
    var notYetFavorite: [BestSuggestion] {
        visible.filter { canFavorite($0.id) && !isFavorite($0.id) }
    }

    var isRunning: Bool { session.isRunning || isAnalysingVideos }

    /// "Analysed 1,240 of 2,657" while the photos are measured.
    var photoProgress: (done: Int, total: Int)? {
        session.phase == .analysing ? (session.progressDone, session.progressTotal) : nil
    }

    // MARK: Starting

    /// `prepared`: the scope's source made off the main actor (the Best Photos queue does, its fetch can be slow).
    func start(photos scope: CullPhotosScope, prepared: PhotosCullSource? = nil) {
        reset()
        session.itemFilter = nil
        videoScope = .photos(scope)
        // Overnight nothing is downloaded from iCloud, whatever the setting (as in the rest of the night run).
        let allowNetwork = overnight ? false : CullPreferences.allowICloudDownload()
        session.start(prepared ?? PhotosCullSource(scope: scope, excludeFavorites: false, allowNetwork: allowNetwork))
        watch()
    }

    /// A card or folder; `day` keeps only that calendar day (camera clock).
    func start(folder: URL, day: Date?) {
        reset()
        if let day {
            let calendar = Calendar.current
            let start = calendar.startOfDay(for: day)
            session.itemFilter = { item in
                guard let date = item.captureDate else { return false }
                return calendar.isDate(date, inSameDayAs: start)
            }
        } else {
            session.itemFilter = nil
        }
        videoScope = .folder(folder, day)
        session.start(FileCullSource(folder: folder))
        watch()
    }

    /// A card, folder or import session opened here, not a day of the Best Photos queue: the overnight queue
    /// must not replace it.
    var holdsNonDaySession: Bool {
        guard session.hasSession else { return false }
        if case .photos(.day)? = videoScope { return false }
        return true
    }

    func close() {
        stopVideos()
        gazeTask?.cancel()
        gazeTask = nil
        watchTask?.cancel()
        watchTask = nil
        session.close()
        reset()
    }

    /// Stops measuring (photos and videos); what is done stays in the list.
    func stop() {
        stoppedByUser = true
        gazeTask?.cancel()
        session.cancelAnalysis()
        stopVideos()
        Task { await rank() }
    }

    private func reset() {
        listVersion &+= 1
        settled = false
        isRefreshingFaces = false
        gazeTotal = 0
        gazeDone = 0
        gazeEstimate = TimeEstimate()
        videoIndex = [:]
        suggestions = []
        notes = []
        dismissed = []
        swaps = [:]
        excluded = [:]
        candidateCount = 0
        hasResults = false
        photosInfo = [:]
        videos = []
        videoSummaries = [:]
        videoAnalyses = [:]
        videoDone = 0
        videoFavorites = []
        trimStates = [:]
        for finder in clipFinders.values { finder.shutDown() }
        clipFinders = [:]
        videoMessage = nil
        videoNotOnDevice = 0
        stoppedByUser = false
        rankedAt = 0
        category = .all
        feedImages.removeAllObjects()
        gridImages.removeAllObjects()
    }

    /// Re-ranks every few seconds while results come in (not while the list is being scrolled), then checks
    /// faces of earlier analyses (Best Photos) and starts the videos.
    private func watch() {
        watchTask?.cancel()
        settled = false
        watchTask = Task { [weak self] in
            var videosStarted = false
            var gazeStarted = false
            var lastRankSeconds = 0.0
            var clock = RerankClock()
            while !Task.isCancelled {
                // A big library is re-ranked less often while photos are still being analysed.
                let analysing = self?.session.phase == .analysing
                let wait = AnalysisLoad.rerankInterval(lastRankSeconds: lastRankSeconds, analysing: analysing)
                clock.reset()
                // Counted in short slices: the clock holds while the results list is being scrolled.
                repeat {
                    try? await Task.sleep(nanoseconds: UInt64(RerankClock.slice * 1_000_000_000))
                    guard self != nil, !Task.isCancelled else { return }
                } while !clock.advance(interval: wait, gentle: GentleScroll.shared.isGentle())
                guard let self, !Task.isCancelled else { return }
                let known = self.session.analyses.count + self.videoSummaries.count
                if known != self.rankedAt && (self.session.phase == .analysing || self.session.phase == .finished || self.isAnalysingVideos) {
                    let started = Date()
                    await self.rank()
                    lastRankSeconds = Date().timeIntervalSince(started)
                }
                // Paused because the app left the screen is not finished: faces and videos wait for the photos.
                let photosDone = Self.photosDone(phase: self.session.phase, pausedInBackground: self.session.pausedInBackground)
                if photosDone && !gazeStarted {
                    gazeStarted = true
                    if self.refreshGaze && !self.stoppedByUser {
                        await self.refreshFaces()
                        if !Task.isCancelled && !self.stoppedByUser { await self.rank() }
                    }
                }
                if photosDone && !videosStarted {
                    videosStarted = true
                    self.startVideos()
                }
                if videosStarted && !self.isAnalysingVideos && self.session.phase != .analysing && known == self.rankedAt {
                    self.settled = !self.stoppedByUser
                    return
                }
            }
        }
    }

    /// The day's photos are all measured: a run paused because the app left the screen is not (faces and videos
    /// started then would run in the background and be cut off by iOS).
    static func photosDone(phase: CullSessionModel.Phase, pausedInBackground: Bool) -> Bool {
        phase == .finished && !pausedInBackground
    }

    // MARK: Faces of photos analysed earlier

    /// Looks again at the faces of photos analysed before head pose and pupils were recorded (only those that
    /// have a clear face and no gaze data), and updates their saved analyses. Counted in `gazeDone` / `gazeTotal`.
    private func refreshFaces() async {
        guard let source = session.source else { return }
        let analyses = session.analyses
        let items = session.items
        let targets = await Task.detached(priority: .utility) { () -> [CullContentID] in
            GazeRefresh.select(items.compactMap { item -> (id: CullContentID, analysis: FrameAnalysis)? in
                guard let analysis = analyses[item.id] else { return nil }
                return (id: item.id, analysis: analysis)
            })
        }.value
        guard !targets.isEmpty, !Task.isCancelled else { return }
        let work: [GazeRefresher.Entry] = targets.compactMap { id in
            guard let item = session.item(id), let analysis = analyses[id] else { return nil }
            return (item: item, analysis: analysis)
        }
        guard !work.isEmpty else { return }
        gazeTotal = work.count
        gazeDone = 0
        gazeEstimate = TimeEstimate()
        isRefreshingFaces = true
        defer { isRefreshingFaces = false }
        session.appendLog("Faces: looking again at \(work.count) photos analyzed before head pose was recorded")
        let refresher = GazeRefresher(source: source, cache: session.gazeCache)
        let task = Task { [weak self] in
            await refresher.run(work) { done, updates in
                await self?.receiveGaze(done: done, updates: updates)
            }
        }
        gazeTask = task
        await withTaskCancellationHandler {
            await task.value
        } onCancel: {
            task.cancel()
        }
        gazeTask = nil
    }

    private func receiveGaze(done: Int, updates: [(CullContentID, FrameAnalysis)]) {
        session.replaceAnalyses(updates)
        gazeDone = min(done, gazeTotal)
        gazeEstimate.add(done: Double(gazeDone), total: Double(gazeTotal), at: Date())
    }

    // MARK: Ranking

    /// Ranks what is analysed so far (called while the analysis runs, when it finishes and when settings
    /// change). The work runs off the main thread; overlapping calls are merged.
    func rank() async {
        if isRanking {
            rankAgain = true
            return
        }
        isRanking = true
        defer { isRanking = false }
        repeat {
            rankAgain = false
            await rankOnce()
        } while rankAgain
    }

    private func rankOnce() async {
        let items = session.items
        if session.sourceKind == .photos, photosInfo.isEmpty, !items.isEmpty {
            let identifiers = items.compactMap(\.assetIdentifier)
            photosInfo = await Task.detached(priority: .userInitiated) {
                CullPhotosUserState.fetch(identifiers)
            }.value
        }
        // Everything per photo is built off the main thread from copies (arrays and dictionaries are copied
        // only when changed): on a big library a loop over every photo here was a visible stall.
        let info = photosInfo
        let favorites = session.favorites
        let decisions = session.decisions
        let bursts = session.bursts
        let analyses = session.analyses
        let assessors = self.assessors
        let config = session.config
        let settings = self.settings
        // Species variety uses stored species results only while species identification is in use (one rule for the
        // Wildlife Log, Cull and Best Photos: `CullSessionModel.speciesKindEvidenceInUse`).
        let speciesOn = session.speciesKindEvidenceInUse
        let taste = TasteLearner.shared.active
        var videoCandidates: [BestCandidate] = []
        var videoExcluded: [BestExclusion: Int] = [:]
        if videoNotOnDevice > 0 { videoExcluded[.notOnDevice] = videoNotOnDevice }
        if settings.videoShare != .none {
            for video in videos {
                guard let summary = videoSummaries[video.id] else { continue }
                var user = BestUserState()
                user.favorite = videoFavorites.contains(video.id)
                if let candidate = BestOfDay.videoCandidate(id: video.id, time: video.date, summary: summary,
                                                            featurePrint: videoAnalyses[video.id]?.featurePrint,
                                                            user: user, camera: video.camera) {
                    videoCandidates.append(candidate)
                } else if let exclusion = summary.exclusion {
                    videoExcluded[exclusion, default: 0] += 1
                }
            }
        }
        let known = analyses.count + videoSummaries.count
        let finalVideos = videoCandidates
        let finalVideoExcluded = videoExcluded
        let result = await Task.detached(priority: .userInitiated) { () -> (run: (suggestions: [BestSuggestion], notes: [String]), excluded: [BestExclusion: Int], count: Int) in
            var users: [CullContentID: BestUserState] = [:]
            var dates: [CullContentID: Date] = [:]
            var cameras: [CullContentID: String] = [:]
            for item in items {
                var user = BestUserState()
                if let identifier = item.assetIdentifier, let found = info[identifier] {
                    user.stars = found.stars
                    user.edited = found.edited
                    user.screenshot = found.screenshot
                }
                user.favorite = favorites.contains(item.id)
                user.rejected = (decisions[item.id] ?? .undecided) == .reject
                users[item.id] = user
                if let date = item.captureDate { dates[item.id] = date }
                if let camera = item.cameraName { cameras[item.id] = camera }
            }
            let groups = bursts.map { burst in
                BestGroup(frameIDs: burst.frameIDs, bestID: burst.bestID, isSimilarShots: burst.isSimilarShots, ranks: burst.ranks,
                          kind: burst.kind)
            }
            let built = BestOfDay.candidates(groups: groups, analyses: analyses, users: users, dates: dates,
                                             assessors: assessors, config: config, cameras: cameras, species: speciesOn)
            let all = built.candidates + finalVideos
            var excluded = built.excluded
            for (reason, count) in finalVideoExcluded { excluded[reason, default: 0] += count }
            return (BestOfDay.run(all, settings: settings, taste: taste), excluded, all.count)
        }.value
        excluded = result.excluded
        candidateCount = result.count
        suggestions = result.run.suggestions
        notes = result.run.notes
        // A swap stays only while its suggestion is still listed.
        swaps = swaps.filter { pair in suggestions.contains { $0.id == pair.key } }
        listVersion &+= 1
        hasResults = true
        rankedAt = known
        if session.phase == .finished && !isAnalysingVideos {
            session.appendLog("Best of the day: \(result.count) candidates, \(suggestions.count) listed (\(assessors.map(\.name).joined(separator: ", ")))")
        }
    }

    func updateSettings(_ new: BestOfDaySettings) {
        let videosWereOff = settings.videoShare == .none
        settings = new
        new.save()
        if hasResults { Task { await rank() } }
        if videosWereOff && new.videoShare != .none && session.phase == .finished && !isAnalysingVideos && videos.isEmpty {
            startVideos()
        }
    }

    // MARK: Videos

    private func startVideos() {
        guard settings.videoShare != .none, !stoppedByUser, let scope = videoScope, videoTask == nil else { return }
        isAnalysingVideos = true
        videoGeneration += 1
        let generation = videoGeneration
        videoTask = Task { [weak self] in
            let found: [BestVideoItem] = await Task.detached(priority: .userInitiated) { () -> [BestVideoItem] in
                switch scope {
                case .photos(let scope): return BestVideoLibrary.photosVideos(scope)
                case .folder(let url, let day): return BestVideoLibrary.folderVideos(root: url, day: day)
                }
            }.value
            guard let self, !Task.isCancelled else { return }
            self.videos = found
            self.videoIndex = Dictionary(found.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { first, _ in first })
            self.videoFavorites = Set(found.filter(\.favorite).map(\.id))
            await self.analyseVideos(found, generation: generation)
        }
    }

    private func analyseVideos(_ list: [BestVideoItem], generation: Int) async {
        defer {
            if videoGeneration == generation {
                isAnalysingVideos = false
                videoTask = nil
            }
        }
        guard !list.isEmpty else { return }
        let work = pausedVideoWork ?? BackgroundWork(kind: .cullingAnalysis)
        pausedVideoWork = nil
        // iOS ending the background time pauses the videos; it is not the person's Stop.
        work.onPause = { [weak self] in self?.pauseVideosForBackground() }
        work.customWords = .videoAnalysis
        // Its own pill line: the photo analysis' model report of the same kind must not hide it.
        work.pillSource = .model
        work.begin(title: list.count == 1 ? "Analyzing a video" : "Analyzing videos", subtitle: CountText.of(list.count, "video"))
        videoBackgroundWork = work
        let analyzer = videoAnalyzer
        let cache = videoCache
        for (index, video) in list.enumerated() {
            if Task.isCancelled { break }
            // The cached file is read off the main thread (a read waits for a save of the cache in progress).
            let key = video.cacheKey
            if let cached = await Task.detached(priority: .utility, operation: { cache.analysis(forKey: key) }).value {
                store(cached, for: video)
            } else {
                let budget = BestOfDayModel.videoBudget
                let job = Task.detached(priority: .utility) { () -> Result<VideoAnalysis, Error> in
                    do { return .success(try await analyzer.analyze(video, budget: budget)) } catch { return .failure(error) }
                }
                // Stop cancels the video being measured too, not only the ones after it.
                let outcome = await withTaskCancellationHandler {
                    await job.value
                } onCancel: {
                    job.cancel()
                }
                if Task.isCancelled { break }
                switch outcome {
                case .success(let analysis):
                    if !analysis.incomplete { Task.detached(priority: .utility) { cache.store(analysis, forKey: key) } }
                    store(analysis, for: video)
                case .failure(let error):
                    if case .notOnDevice? = error as? BestVideoLibrary.LoadError { videoNotOnDevice += 1 }
                    session.appendLog("Video not analyzed: \(video.name): \(error.localizedDescription)")
                }
            }
            videoDone = index + 1
            work.report(done: index + 1, of: list.count, verb: "Analyzed", subtitle: "Videos")
        }
        // Only while this run still owns the job: a pause or Stop already ended it.
        if videoBackgroundWork === work {
            work.finish(Task.isCancelled ? .cancelled : .success)
            videoBackgroundWork = nil
        }
        await rank()
    }

    private func store(_ analysis: VideoAnalysis, for video: BestVideoItem) {
        videoAnalyses[video.id] = analysis
        videoSummaries[video.id] = BestVideo.summarize(analysis)
    }

    func stopVideos() {
        videoTask?.cancel()
        videoTask = nil
        isAnalysingVideos = false
        videoBackgroundWork?.finish(.cancelled)
        videoBackgroundWork = nil
        pausedVideoWork?.finish(.cancelled)
        pausedVideoWork = nil
        videoReturnWatcher?.cancel()
        videoReturnWatcher = nil
    }

    /// iOS ended the background time: the videos pause (Paused, never Stopped) and go on, from the cache
    /// for the ones already measured, when the app is active again.
    func pauseVideosForBackground() {
        videoTask?.cancel()
        videoTask = nil
        isAnalysingVideos = false
        if let work = videoBackgroundWork {
            work.finish(.paused, pauseCause: .systemEnded)
            pausedVideoWork = work
        }
        videoBackgroundWork = nil
        guard videoReturnWatcher == nil else { return }
        videoReturnWatcher = BackgroundWork.whenAppBecomesActive { [weak self] in
            guard let self else { return false }
            self.videoReturnWatcher = nil
            self.startVideos()
            return false
        }
    }

    /// The video job iOS paused, waiting for the app to come back (tests).
    var videosPausedForBackground: Bool { pausedVideoWork != nil || videoReturnWatcher != nil }

    func video(_ id: CullContentID) -> BestVideoItem? {
        // Reading `videos` first lets a screen that calls this refresh when the videos arrive.
        guard !videos.isEmpty else { return nil }
        guard let index = videoIndex[id], videos.indices.contains(index), videos[index].id == id else { return nil }
        return videos[index]
    }

    /// The clip finder of a video (kept while this list is open, so its analysis goes on when the video's
    /// screen is closed and is there when it is opened again). Only the video opened last is analysed: the
    /// others stop (and start again when their video is opened), so a few long videos opened in turn never
    /// analyse all at once.
    func clipFinder(for video: BestVideoItem) -> ClipFinderModel {
        for (id, other) in clipFinders where id != video.id { other.stopForOther() }
        if let existing = clipFinders[video.id] {
            // Stopped only because another video was opened: it goes on (after this view update).
            if existing.stoppedForOther { Task { @MainActor in existing.resumeIfStoppedForOther() } }
            return existing
        }
        let finder = ClipFinderModel(video: video)
        clipFinders[video.id] = finder
        return finder
    }

    // MARK: Actions

    func dismiss(_ id: CullContentID) {
        listVersion &+= 1
        recordDismissTaste(id)
        if let original = swaps.first(where: { $0.value == id })?.key {
            dismissed.insert(original)
        } else {
            dismissed.insert(id)
        }
    }

    func restoreDismissed() {
        listVersion &+= 1
        dismissed = []
    }

    /// Shows `alternative` in place of the suggestion `id` (or back to the suggestion).
    func swap(_ id: CullContentID, with alternative: CullContentID) {
        listVersion &+= 1
        let original = swaps.first(where: { $0.value == id })?.key ?? id
        swaps[original] = alternative == original ? nil : alternative
        // Your taste: another frame of the same group chosen over the suggestion.
        if alternative != id, let burst = session.burst(id), session.burst(alternative)?.id == burst.id {
            session.recordPair(chosen: alternative, passed: id, in: burst, decision: .bestSwapped)
        }
    }

    /// "Not this one": the next listed photo of the same kind counts as preferred over it.
    private func recordDismissTaste(_ id: CullContentID) {
        guard video(id) == nil, let burst = session.burst(id), let kind = burst.kind?.kind,
              let index = suggestions.firstIndex(where: { $0.id == id }) else { return }
        guard let next = suggestions[(index + 1)...].first(where: { candidate in
            !dismissed.contains(candidate.id) && video(candidate.id) == nil && session.burst(candidate.id)?.kind?.kind == kind
        }), let nextBurst = session.burst(next.id),
              let chosen = session.tasteFeatures(next.id, in: nextBurst), let passed = session.tasteFeatures(id, in: burst),
              TasteLearner.isEnabled() else { return }
        let difference = next.score - (suggestions[index].score)
        TasteStore.shared.append(.pair(kind: kind, decision: .bestDismissed, chosen: chosen, passed: passed, scoreDifference: difference))
    }

    func canFavorite(_ id: CullContentID) -> Bool {
        if let video = self.video(id) { return video.isPhotosAsset }
        return true
    }

    func isFavorite(_ id: CullContentID) -> Bool {
        video(id) != nil ? videoFavorites.contains(id) : session.isFavorite(id)
    }

    func toggleFavorite(_ id: CullContentID) {
        setFavorite(!isFavorite(id), for: [id])
    }

    /// Photos through the session (undoable); Photos videos straight into the library.
    func setFavorite(_ value: Bool, for ids: [CullContentID]) {
        let videoIDs = ids.filter { video($0) != nil }
        let photoIDs = ids.filter { video($0) == nil }
        if !photoIDs.isEmpty { session.setFavorite(value, for: photoIDs) }
        let assets = videoIDs.compactMap { video($0)?.assetIdentifier }
        guard !assets.isEmpty else { return }
        let before = videoFavorites
        for id in videoIDs where video(id)?.isPhotosAsset == true {
            if value { videoFavorites.insert(id) } else { videoFavorites.remove(id) }
        }
        Task { [weak self] in
            do {
                try await CullPhotosUserState.setFavorite(value, identifiers: assets)
            } catch {
                self?.videoFavorites = before
                self?.videoMessage = PlainError.line("The Favorite wasn't changed in Photos. The video is unchanged; try again.",
                                                     detail: error.localizedDescription)
            }
        }
    }

    /// Hearts the first `count` suggestions not hearted yet.
    func favoriteTop(_ count: Int) {
        let ids = notYetFavorite.prefix(count).map(\.id)
        setFavorite(true, for: ids)
        CullHeartFeedback.tapped(on: true)
    }

    /// "Favorite the top N" choices that make sense for this list.
    var favoriteTopChoices: [Int] {
        let available = notYetFavorite.count
        let choices = [5, 10, 25, 50, 100, 200].filter { $0 < available }
        return choices + (available > 0 ? [available] : [])
    }

    /// Hearted photos in the list, in list order (for sharing).
    var favoritesInList: [CullContentID] {
        visible.map(\.id).filter { video($0) == nil && session.isFavorite($0) }
    }

    var excludedSummary: String? {
        let parts = BestExclusion.allCases.compactMap { reason -> String? in
            guard let count = excluded[reason], count > 0 else { return nil }
            return "\(count) \(reason.label)"
        }
        return parts.isEmpty ? nil : "Left out: " + parts.joined(separator: ", ") + "."
    }

    // MARK: Trimming

    /// Suggested videos in the list that have a best part to copy.
    var trimmableVideos: [(video: BestVideoItem, summary: BestVideoSummary)] {
        shown.compactMap { suggestion -> (video: BestVideoItem, summary: BestVideoSummary)? in
            guard suggestion.kind == .video, let video = self.video(suggestion.id), let summary = videoSummaries[suggestion.id],
                  !summary.facts.highlights.isEmpty, trimStates[suggestion.id] == nil else { return nil }
            return (video: video, summary: summary)
        }
    }

    func makePlan(_ id: CullContentID, ranges: [VideoTimeRange]) async -> BestVideo.TrimPlan? {
        guard let video = self.video(id), let analysis = videoAnalyses[id] else { return nil }
        return await trimmer.plan(video, ranges: ranges, duration: analysis.duration)
    }

    /// Saves the planned copies of one video as NEW items. The original stays as it is.
    func trim(_ id: CullContentID, plan: BestVideo.TrimPlan, favorite: Bool) async {
        guard let video = self.video(id) else { return }
        trimStates[id] = .working
        do {
            let results = try await trimmer.run(video, plan: plan, favorite: favorite && video.isPhotosAsset)
            trimStates[id] = .done(results)
            session.appendLog("Best of the day: \(results.count) trimmed copies of \(video.name)")
        } catch {
            trimStates[id] = .failed(PlainError.line("No trimmed copy was made. The original video is unchanged; try again.",
                                                     detail: error.localizedDescription))
        }
    }

    /// Plans every suggested video's copies (for the confirmation's count and size).
    func planAll() async -> [(id: CullContentID, plan: BestVideo.TrimPlan)] {
        var plans: [(id: CullContentID, plan: BestVideo.TrimPlan)] = []
        for entry in trimmableVideos {
            if let plan = await makePlan(entry.video.id, ranges: entry.summary.facts.highlights) {
                plans.append((entry.video.id, plan))
            }
        }
        return plans
    }

    func trimAll(_ plans: [(id: CullContentID, plan: BestVideo.TrimPlan)], favorite: Bool) async {
        for entry in plans {
            if Task.isCancelled { break }
            await trim(entry.id, plan: entry.plan, favorite: favorite)
        }
    }

    // MARK: Images

    func cachedImage(_ id: CullContentID, grid: Bool = false) -> UIImage? {
        let key = id.rawValue as NSString
        if grid { return gridImages.object(forKey: key) ?? feedImages.object(forKey: key) }
        return feedImages.object(forKey: key)
    }

    /// A downsized preview (videos: the best frame). Returns nil when cancelled (scrolled away).
    func image(_ id: CullContentID, grid: Bool = false) async -> UIImage? {
        if let cached = cachedImage(id, grid: grid) { return cached }
        let size = grid ? BestOfDayModel.gridImageSize : BestOfDayModel.feedImageSize
        let image: UIImage?
        if let video = self.video(id) {
            image = await videoFrame(video, at: videoAnalyses[id]?.bestFrameTime ?? 0, size: size)
        } else {
            guard let item = session.item(id), let source = session.source else { return nil }
            guard let loaded = try? await source.image(for: item, maxPixelSize: size, purpose: grid ? .thumbnail : .analysis) else {
                return nil
            }
            image = UIImage(cgImage: loaded.image)
        }
        guard let image, !Task.isCancelled else { return image }
        // Decoded off the main thread, so the first draw while scrolling does not do it.
        let ready = await image.byPreparingForDisplay() ?? image
        guard !Task.isCancelled else { return ready }
        let cost = Int(ready.size.width * ready.scale * ready.size.height * ready.scale) * 4
        (grid ? gridImages : feedImages).setObject(ready, forKey: id.rawValue as NSString, cost: cost)
        return ready
    }

    private func videoFrame(_ video: BestVideoItem, at time: Double, size: Int) async -> UIImage? {
        await Task.detached(priority: .userInitiated) { () -> UIImage? in
            guard let asset = try? await BestVideoLibrary.asset(for: video, allowNetwork: false) else { return nil }
            let generator = AVAssetImageGenerator(asset: asset)
            generator.appliesPreferredTrackTransform = true
            generator.maximumSize = CGSize(width: size, height: size)
            guard let frame = try? await generator.image(at: CMTime(seconds: time, preferredTimescale: 600)) else { return nil }
            return UIImage(cgImage: frame.image)
        }.value
    }
}
