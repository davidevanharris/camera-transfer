import SwiftUI
import UIKit
import Observation
import os

/// How long to wait between regroups while the analysis delivers results.
enum CullRegroupPacing {
    static let minimum: TimeInterval = 0.4
    static let maximum: TimeInterval = 5
    static let share = 4.0

    static func delay(lastDuration: TimeInterval) -> TimeInterval {
        min(maximum, max(minimum, max(0, lastDuration) * share))
    }
}

/// A burst with its ranking, as the review UI sees it.
struct CullBurstState: Identifiable, Hashable {
    let burst: Burst
    var ranks: [CullContentID: FrameRank]
    /// Every frame analysed (or failed): suggestions are final.
    var isReady: Bool
    /// A focus stack (not ranked like a burst).
    var stack: FocusStackSet? = nil
    /// What the burst shows (your "Treat as" choice, else detected); nil before analysis.
    var kind: SubjectKindEvidence? = nil

    var id: CullContentID { burst.id }
    var frameIDs: [CullContentID] { burst.frameIDs }
    var count: Int { burst.count }

    /// Suggested best picks, best first.
    var picks: [CullContentID] {
        let sorted = frameIDs.filter { ranks[$0]?.suggestion == .best }
            .sorted { (ranks[$0]?.score ?? 0) > (ranks[$1]?.score ?? 0) }
        // A focus stack's stacked result comes first.
        guard let result = stack?.result, sorted.contains(result) else { return sorted }
        return [result] + sorted.filter { $0 != result }
    }

    /// The single best frame (or the first frame while analysing).
    /// An empty burst gives the burst's (empty) id rather than stopping the app on `frameIDs[0]`.
    var bestID: CullContentID { picks.first ?? frameIDs.first ?? id }

    /// The row's thumbnails: up to three picks, else the first frame; none for an empty burst (its photos went
    /// away while the list showed it), where `frameIDs[0]` stopped the app.
    var thumbnailIDs: [CullContentID] {
        let picks = picks
        return picks.isEmpty ? Array(frameIDs.prefix(1)) : Array(picks.prefix(3))
    }

    var isSimilarShots: Bool { burst.kind == .similarShots && count > 1 }

    /// "Single", "Burst · 8 frames", "Similar shots · 5".
    var label: String {
        if count == 1 { return "Single" }
        return isSimilarShots ? "Similar shots · \(count)" : "Burst · \(count) frames"
    }
}

/// What the species pass needs from the identifier (a stand-in in tests).
protocol SpeciesIdentifying: Sendable {
    var isAvailable: Bool { get }
    func evidenceInBackground(_ image: CGImage, subject: NormRect?, kind: SubjectKind?) async -> SpeciesEvidence?
    /// Lets the model go (memory was short); it loads again at the next pass.
    func unloadInBackground()
    /// Prepares and loads the model before a pass: nil when ready, "cancelled", or the line to show.
    func prepareInBackground() async -> String?
    func beginPass()
    func endPass()
    /// One screen at a time per photo.
    func claim(_ key: String) -> Bool
    func release(_ key: String)
}

extension SpeciesIdentifying {
    func unloadInBackground() {}
    func prepareInBackground() async -> String? { nil }
    func beginPass() {}
    func endPass() {}
    func claim(_ key: String) -> Bool { true }
    func release(_ key: String) {}
}

extension SpeciesIdentifier: SpeciesIdentifying {}

enum CullFilter: String, CaseIterable, Identifiable {
    case all = "All"
    case needsReview = "Needs review"
    case bursts = "Bursts"
    case singles = "Singles"
    /// Bursts decided on in an earlier session (offered only when there are some).
    case reviewedEarlier = "Reviewed earlier"
    /// Bursts of animals and plants (offered only when species identification is on and there are some).
    case wildlifeAndPlants = "Wildlife and plants"

    var id: String { rawValue }
}

/// One culling session: a source, its items, analysis progress, bursts, rankings and decisions.
@MainActor
@Observable
final class CullSessionModel {
    enum Phase: Equatable {
        case idle
        case loading
        /// The source mixes cameras: waiting for the user to choose which to analyse.
        case choosingCameras
        case analysing
        case finished
    }

    var phase: Phase = .idle
    var sourceTitle = ""
    var sourceKind: CullSourceKind?
    /// Every shot of the source.
    var items: [CullItem] = []
    /// The shots of the chosen cameras: what is grouped, analysed, shown and acted on.
    private(set) var scopedItems: [CullItem] = []
    /// Cameras in the source with shot counts, and the user's choice (remembered per source).
    private(set) var cameraCounts: [CullCameraCount] = []
    private(set) var cameraSelection = CullCameraSelection.all
    /// Analysis was paused because the system ended background time; it resumes in the foreground.
    private(set) var pausedInBackground = false
    /// The analysis was paused with Pause (it continues only with Resume).
    private(set) var pausedByYou = false
    /// The analysis ended before every photo was done (stopped, or paused when the app left the foreground).
    private(set) var stoppedEarly = false
    /// While animals and plants are being identified: frames done and frames to do (0 when it is not running).
    private(set) var speciesDone = 0
    private(set) var speciesTotal = 0
    /// "About 4 min left" for the analysis (shell `TimeEstimate`).
    private(set) var analysisEstimate = TimeEstimate()
    var analyses: [CullContentID: FrameAnalysis] = [:]
    /// Frames shown with a result of an older analysis version while they are analysed again (after an app update
    /// that changed the analysis). Their suggestions are not offered for "Accept Suggestions" until updated.
    private(set) var staleFrames: Set<CullContentID> = []
    /// Older-version frames when this source was opened ("Updating analysis: 120 of 400").
    private(set) var updatingTotal = 0
    var failures: [CullContentID: String] = [:]
    var bursts: [CullBurstState] = []
    var decisions: [CullContentID: CullDecision] = [:]
    /// Shots decided on before this session (see `CullReviewedEarlier`); fixed when the source loads.
    private(set) var reviewedEarlier: Set<CullContentID> = []
    /// Frames of reviewed-earlier bursts the person opened again to review ("Review Again").
    private(set) var reopenedFrames: Set<CullContentID> = []
    /// Bursts the person finished this session with frames left undecided (`finishBurst`).
    private(set) var finishedFrames: Set<CullContentID> = []
    /// Member ids `finishBurst` recorded as reviewed this session: an undo that makes the burst new again takes
    /// them back, so Import does not count those files as reviewed.
    @ObservationIgnored private var recordedReviewed: Set<CullContentID> = []
    var loadedCount = 0
    /// How many photos the listing will read, when known up front (Apple Photos); 0 otherwise.
    var loadedTotal = 0
    var progressDone = 0
    var progressTotal = 0
    /// The analysis has started but the saved results are not matched yet ("Checking Saved Analysis…").
    private(set) var checkingSavedAnalysis = false
    /// Frames whose analysis was already saved when this run started ("2,340 of 2,400 already analyzed").
    private(set) var savedAnalysedCount = 0
    var config: CullConfig = CullPreferences.config()
    var filter: CullFilter = .all
    /// Inside "Wildlife and plants": one kind or one species only (nil: all of them).
    var wildlifeNarrow: CullWildlifeNarrow?
    /// "Group by species" chosen in the Show chooser (it applies only while offered; see `groupsBySpecies`).
    var groupBySpecies = false
    /// Bursts that are the only ones of their species or genus in this session (species on; see `RareSighting`).
    private(set) var loneSpeciesBursts: Set<CullContentID> = []
    var message: String?
    var log: [String] = []
    var selectedBurstID: CullContentID? {
        // Marks from another device held back while that burst was open now show.
        didSet { if hasHeldRemoteMarks, oldValue != selectedBurstID { refreshDecisionsFromStore() } }
    }
    /// One-Handed Review is open over the list (a full-screen cover). The review in the detail column steps
    /// aside meanwhile: two reviewers on one session both moved the selection, both saved "the frame on screen"
    /// (the hidden one could overwrite the other's) and both held full-size photos.
    var oneHandedCoverOpen = false
    /// Frames per second of the current run (for the log and the progress line).
    var rate: Double?
    /// The review's shared zoom: kept while stepping through the frames of a burst and across compare
    /// panes; reset when another burst is opened.
    var zoom = CullZoomState()
    /// Show bursts of a single photo (off by default; then singles are not analysed unless they could
    /// join a burst).
    var showSingles = CullPreferences.showSingles()
    /// Short status line in the review (e.g. after "Put in album").
    var reviewNotice: String?
    /// Manual merges and splits on top of automatic grouping.
    var burstEdits = BurstEdits()
    private(set) var history = CullUndoStack<CullEdit>()
    /// The change the shell's Undo message is bound to (`postUndo`).
    @ObservationIgnored private var postedUndo: (token: Int, actionID: UUID?, center: UndoCenter)?
    /// Shots with a heart: the Photos Favorite (with pending changes on top), or the app's own mark for
    /// card / folder / Library shots.
    private(set) var favorites: Set<CullContentID> = []
    /// Photos sources: hearts Photos refused to write; "Apply" writes them (`true` = make Favorite).
    private(set) var pendingFavorites: [CullContentID: Bool] = [:]
    /// When the hearts were last read for the source (Undo of Finish: hearts read after an Apply include
    /// the Favorites it turned on).
    @ObservationIgnored private(set) var favoritesLoadedAt: Date?
    /// Shots given a heart in the app since the hearts were read.
    @ObservationIgnored private(set) var heartedSinceLoad: Set<CullContentID> = []
    /// Star ratings shown (missing = none): the Photos item's rating, with ratings kept in this app on top
    /// (`CullStarRating.swift`).
    private(set) var ratings: [CullContentID: Int] = [:]
    /// The Photos side of ratings and the app's own record (replaceable in tests).
    @ObservationIgnored var ratingLibrary: CullRatingLibrary = PhotosRatingLibrary()
    @ObservationIgnored var ratingStore = CullRatingStore.shared
    /// Photos writes of ratings run one after another, in the order they were made.
    @ObservationIgnored private var ratingWrites: Task<Void, Never>?
    /// "Ratings are kept in this app" is said once per session.
    @ObservationIgnored private var ratingNoticeGiven = false

    // Options for other modes built on a session ("Best of the day").
    /// Show and analyse single photos whatever the Tuning switch says.
    @ObservationIgnored var forceShowSingles = false
    /// Single photos are shown for the source open now: it has no bursts, or the footer button was tapped.
    /// Reset when another source is opened.
    @ObservationIgnored private(set) var singlesShownForThisSource = false
    /// Never stop to ask which cameras to analyse.
    @ObservationIgnored var skipCameraChooser = false
    /// Only these shots of the source are used (e.g. one day of a card).
    @ObservationIgnored var itemFilter: (@Sendable (CullItem) -> Bool)?

    private(set) var source: CullSource?
    @ObservationIgnored private var itemIndex: [CullContentID: Int] = [:]
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var regroupScheduled = false
    @ObservationIgnored private let analyzer: FrameAnalyzing
    @ObservationIgnored private let cache: CullAnalysisCache
    @ObservationIgnored let decisionStore: CullDecisionStore
    @ObservationIgnored let images = CullImageCache()
    @ObservationIgnored let burstEditStore: CullBurstEditStore
    @ObservationIgnored let favoriteStore: CullFavoriteStore
    /// Photos writes of hearts run one after another, in the order they were tapped.
    @ObservationIgnored private var favoriteWrites: Task<Void, Never>?
    @ObservationIgnored private var runStarted: Date?
    @ObservationIgnored private var analysedThisRun = 0
    /// Each analysis run gets a number; a cancelled run's tail does nothing once a newer run started.
    @ObservationIgnored private var runGeneration = 0
    /// Bursts the species pass has already looked at in this session (so a failed frame is not tried again and again).
    @ObservationIgnored private var speciesTried: Set<CullContentID> = []
    /// The species identifier and its setting (replaceable in tests).
    @ObservationIgnored var speciesIdentifier: SpeciesIdentifying = SpeciesIdentifier.shared
    @ObservationIgnored var speciesEnabled: () -> Bool = { SpeciesSettings.isEnabled() }
    /// Whether the species pass must wait (the Wildlife Log sets it: it waits for other heavy work). Cull's own
    /// session never waits: its species pass belongs to its own analysis run.
    @ObservationIgnored var speciesHold: () -> SpeciesRunGate.Hold = { .none }
    /// Seconds since iOS last warned that memory is short (replaceable in tests).
    @ObservationIgnored var secondsSinceMemoryWarning: () -> TimeInterval? = { AnalysisMemoryPressure.shared.secondsSinceWarning() }
    /// Why the last species pass did not start or stopped early (`.none` when it ran to the end or never had to wait).
    private(set) var speciesHeld: SpeciesRunGate.Hold = .none
    /// The species model is being prepared or loaded ("Preparing species model…").
    private(set) var speciesPreparing = false
    @ObservationIgnored private var speciesIgnoreMemoryOnce = false
    /// Bursts whose identification failed this session (`releaseFailedSpecies` offers them to a later pass).
    @ObservationIgnored private var speciesFailed: Set<CullContentID> = []
    /// What the app may still use before iOS ends it (`os_proc_available_memory`; nil when unknown, as in the Simulator).
    @ObservationIgnored var availableMemory: () -> UInt64? = {
        let value = os_proc_available_memory()
        return value > 0 ? UInt64(value) : nil
    }
    /// Heat, Low Power Mode and the app's state, for the species pass (replaceable in tests).
    @ObservationIgnored var thermalState: () -> ProcessInfo.ThermalState = { ProcessInfo.processInfo.thermalState }
    @ObservationIgnored var lowPowerMode: () -> Bool = { ProcessInfo.processInfo.isLowPowerModeEnabled }
    @ObservationIgnored var appInBackground: @MainActor () -> Bool = { UIApplication.shared.applicationState == .background }
    /// Set by the overnight run (a background task iOS started while charging): the photo measures run although
    /// the app is not on screen. Everything else (the species pass, leaving the app) behaves as usual.
    @ObservationIgnored var mayAnalyseInBackground = false
    /// Which activity-pill slot this session reports in: Best Photos' own session uses its own, so it never
    /// overwrites or clears the Cull tab's "Analysis paused" (and the other way round).
    @ObservationIgnored var activityInstance = ""
    /// An analysis run was asked for and its task has not started yet (a second request in the same turn would
    /// start a second run that no Pause or Stop reaches).
    @ObservationIgnored private var analysisStartPending = false
    @ObservationIgnored private var backgroundWork: BackgroundWork?
    /// The job's system/Lock Screen link while analysis is paused in the background; reused on resume.
    @ObservationIgnored private var pausedWork: BackgroundWork?
    /// The job's activity pill and Live Activity; replaceable in tests. No continued processing task: the analysis
    /// stops when the app leaves the screen (see AnalysisWindDown.swift), so there is nothing for one to keep running.
    @ObservationIgnored var makeBackgroundWork: @MainActor () -> BackgroundWork? = { BackgroundWork.inAppOnly(kind: .cullingAnalysis) }
    /// The short grace period in which a run stopped by leaving the app winds down (replaceable in tests).
    @ObservationIgnored var windDown = AnalysisWindDown()
    /// Lets the big images go when the app leaves the screen (replaceable in tests).
    @ObservationIgnored var releaseImagesInBackground: @MainActor () -> Void = { CullImageStore.shared.releaseForMemoryWarning() }
    /// The app's lifecycle notifications (leaving the screen, back in front).
    @ObservationIgnored private var lifecycleObservers: NotificationObservers?
    /// Marks from another device for the burst open now, not shown until another burst opens (`refreshDecisionsFromStore`).
    @ObservationIgnored private(set) var hasHeldRemoteMarks = false
    @ObservationIgnored private var marksArrivedObserver: ResultsMarksArrivedObserver?
    /// The frame that was on screen last time, for the review to open on once its burst is open (restoring).
    @ObservationIgnored var restoreFrameID: CullContentID?
    /// The frame on screen in the review now (`rememberOpenFrame`).
    @ObservationIgnored private var openFrameID: CullContentID?
    @ObservationIgnored let cameraFilterStore: CullCameraFilterStore
    @ObservationIgnored private var scopedIDs: Set<CullContentID> = []
    /// Remembers which source is open so the Cull tab can reopen it (set by the Cull tab only).
    @ObservationIgnored var lastSourceStore: CullLastSourceStore?
    /// The burst to open once the first results are in (restoring the last session).
    @ObservationIgnored var restoreBurstID: CullContentID?
    /// Frames already counted as done before this run's own count starts (a continued run).
    @ObservationIgnored private var runBaseline = 0
    /// Continue Reviewing: this cull's row is kept up to date (set by the Cull tab only, like `lastSourceStore`).
    @ObservationIgnored var sessionIndex: CullSessionIndexStore?
    /// Photos the cull had when it was last open (opened from Continue Reviewing), to say how many are new.
    @ObservationIgnored var resumeBaseline: Int?
    /// The pending update of the Continue Reviewing row (written a moment after the last change).
    @ObservationIgnored var sessionNoteTask: Task<Void, Never>?
    /// The cull finished (Finish applied, nothing left to review) and left Continue Reviewing: not listed again
    /// until it is opened again.
    @ObservationIgnored var sessionLeftListID: String?

    private func setScope(_ list: [CullItem]) {
        scopedItems = list
        scopedIDs = Set(list.map(\.id))
    }

    /// Whether the shot is from one of the chosen cameras.
    func isInScope(_ id: CullContentID) -> Bool {
        scopedIDs.contains(id)
    }

    init(analyzer: FrameAnalyzing = VisionFrameAnalyzer(),
         cache: CullAnalysisCache = .shared,
         decisionStore: CullDecisionStore = .shared,
         burstEditStore: CullBurstEditStore = .shared,
         cameraFilterStore: CullCameraFilterStore = .shared,
         favoriteStore: CullFavoriteStore = .shared,
         lifecycle: NotificationCenter = .default) {
        self.cameraFilterStore = cameraFilterStore
        self.favoriteStore = favoriteStore
        self.analyzer = analyzer
        self.cache = cache
        self.decisionStore = decisionStore
        self.burstEditStore = burstEditStore
        // Leaving the screen stops the analysis; back in front it goes on. Every session watches for itself (the
        // screens that own a session do not all watch the scene phase).
        lifecycleObservers = NotificationObservers(center: lifecycle, [
            (UIApplication.didEnterBackgroundNotification, { [weak self] in self?.appEnteredBackground() }),
            (UIApplication.didBecomeActiveNotification, { [weak self] in self?.resumeIfPaused() }),
        ])
        // Results sync saved marks from another device in this session's store: shown now, without opening the
        // cull again.
        marksArrivedObserver = ResultsMarksArrivedObserver(store: decisionStore, center: lifecycle) { [weak self] in
            self?.refreshDecisionsFromStore()
        }
        Self.liveSessions.add(self)
    }

    /// Every session alive now (weak), so one can tell whether another is analysing (the Wildlife Log waits).
    private static let liveSessions = NSHashTable<CullSessionModel>.weakObjects()

    /// Whether a session other than this one is reading or analysing photos.
    var anotherSessionIsRunning: Bool {
        Self.liveSessions.allObjects.contains { $0 !== self && $0.isRunning }
    }

    var hasSession: Bool { source != nil }
    var isRunning: Bool { phase == .loading || phase == .analysing }

    /// Key the camera choice is remembered under: the folder's path, or the Photos scope / Library title.
    var filterSourceKey: String {
        if let files = source as? FileCullSource { return "\(files.kind.rawValue)|\(files.root.standardizedFileURL.path)" }
        return "\(sourceKind?.rawValue ?? "")|\(sourceTitle)"
    }

    func item(_ id: CullContentID) -> CullItem? {
        itemIndex[id].map { items[$0] }
    }

    func burst(_ id: CullContentID) -> CullBurstState? {
        if burstLookupSource != bursts.count { rebuildBurstLookup() }
        if let index = burstIndexByID[id], bursts.indices.contains(index), bursts[index].id == id { return bursts[index] }
        if let index = burstIndexByFrame[id], bursts.indices.contains(index), bursts[index].frameIDs.contains(id) { return bursts[index] }
        // The lookup is stale only if `bursts` changed without a regroup; fall back to the scan.
        return bursts.first { $0.id == id } ?? bursts.first { $0.frameIDs.contains(id) }
    }

    /// Burst and frame lookups (each frame is asked about on every render of the filmstrip), rebuilt in
    /// `regroup()`.
    @ObservationIgnored private var burstIndexByID: [CullContentID: Int] = [:]
    @ObservationIgnored private var burstIndexByFrame: [CullContentID: Int] = [:]
    @ObservationIgnored private var burstLookupSource = -1

    private func rebuildBurstLookup() {
        var byID: [CullContentID: Int] = [:]
        var byFrame: [CullContentID: Int] = [:]
        for (index, burst) in bursts.enumerated() {
            if byID[burst.id] == nil { byID[burst.id] = index }
            for frame in burst.frameIDs where byFrame[frame] == nil { byFrame[frame] = index }
        }
        burstIndexByID = byID
        burstIndexByFrame = byFrame
        burstLookupSource = bursts.count
    }

    func decision(_ id: CullContentID) -> CullDecision {
        decisions[id] ?? .undecided
    }

    var suggestions: [CullContentID: CullSuggestion] {
        var result: [CullContentID: CullSuggestion] = [:]
        for burst in bursts {
            for (id, rank) in burst.ranks { result[id] = rank.suggestion }
        }
        return result
    }

    /// Bursts shown: groups of two or more frames, plus single photos only when the user asked for them.
    var visibleBursts: [CullBurstState] {
        showSingles ? bursts : bursts.filter { $0.count > 1 }
    }

    /// The filter in force: a filter that is no longer offered (its bursts are gone, or its setting is off) counts as
    /// "All", so a leftover choice can never hide the list.
    var effectiveFilter: CullFilter {
        availableFilters.contains(filter) ? filter : .all
    }

    /// Bursts the filter leaves out (the header says so and offers "Show all bursts").
    var burstsHiddenByFilter: Int {
        max(0, visibleBursts.count - filteredBursts.count)
    }

    /// Shots left out because only some cameras are chosen.
    var photosHiddenByCameras: Int {
        max(0, items.count - scopedItems.count)
    }

    /// Single photos that are not shown (they are only listed when "Show single photos" is on).
    var hiddenSinglesCount: Int {
        showSingles ? 0 : bursts.filter { $0.count == 1 }.count
    }

    func showAllBursts() {
        filter = .all
        wildlifeNarrow = nil
    }

    /// The filter's name in the list title and notes ("Birds" when the wildlife filter is narrowed to birds).
    var filterTitle: String {
        if effectiveFilter == .wildlifeAndPlants, let wildlifeNarrow { return wildlifeNarrow.title }
        return effectiveFilter.rawValue
    }

    private func singlesSetting() -> Bool {
        CullSinglesRule.showsSingles(preference: CullPreferences.showSingles(), forced: forceShowSingles,
                                     shownForThisSource: singlesShownForThisSource)
    }

    /// The footer button: shows (and analyses) the single photos of the source open now.
    func showSinglesForThisSource() {
        guard !showSingles else { return }
        singlesShownForThisSource = true
        showSingles = true
        appendLog("Single photos shown for this source")
        regroup()
        ensureAnalysed()
    }

    /// A source with no bursts would leave an empty list: its single photos are shown by themselves.
    /// - Returns: true when they were just turned on.
    @discardableResult
    private func showSinglesIfNoBursts() -> Bool {
        guard !showSingles, CullSinglesRule.shouldShowAutomatically(burstSizes: bursts.map(\.count)) else { return false }
        singlesShownForThisSource = true
        showSingles = true
        appendLog("No bursts in this source: its \(bursts.count) single photos are shown")
        regroup()
        return true
    }

    func showAllCameras() {
        setCameraSelection(.all)
    }

    /// "Continue analysis" after the analysis ended early.
    func continueAnalysis() {
        guard source != nil, !isRunning else { return }
        pausedInBackground = false
        pausedByYou = false
        message = nil
        // Nothing left to measure: the analysis was in fact complete.
        if !ensureAnalysed(continuing: false) { stoppedEarly = false }
    }

    /// The analysis ended early with photos still to do: the screen says the list may be incomplete.
    var analysisIsIncomplete: Bool {
        stoppedEarly && !pausedByYou && progressDone < progressTotal
    }

    var filteredBursts: [CullBurstState] {
        let list = unorderedFilteredBursts
        guard groupsBySpecies else { return list }
        let byID = Dictionary(list.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return CullSpeciesOrder.ordered(list.map(speciesOrderItem)).compactMap { byID[$0] }
    }

    /// The bursts the filter leaves, in list order.
    private var unorderedFilteredBursts: [CullBurstState] {
        let visible = visibleBursts
        switch effectiveFilter {
        case .all: return visible
        case .needsReview: return visible.filter { needsReview($0) }
        case .bursts: return visible.filter { $0.count > 1 }
        case .singles: return showSingles ? visible.filter { $0.count == 1 } : visible
        case .reviewedEarlier: return visible.filter { isReviewedEarlier($0) }
        case .wildlifeAndPlants:
            return visible.filter { burst in
                guard isWildlifeOrPlant(burst) else { return false }
                guard let wildlifeNarrow else { return true }
                return wildlifeNarrow.matches(kind: wildlifeKind(of: burst), speciesKey: speciesKey(of: burst))
            }
        }
    }

    // MARK: Group by species

    /// A burst's name for grouping (the Best Photos key: species, else genus, else family), with its header words.
    /// No name with identification off or out of use.
    func speciesOrderItem(_ burst: CullBurstState) -> CullSpeciesOrder.Item {
        let evidence = speciesKindEvidenceInUse ? guardedSpeciesEvidence(for: burst) : nil
        return CullSpeciesOrder.Item(id: burst.id, key: BestSpeciesVariety.key(evidence), name: CullSpeciesOrder.name(evidence),
                                     time: item(burst.frameIDs.first ?? burst.bestID)?.captureDate)
    }

    /// "Group by species" is in the chooser: identification in use and two or more names among the bursts shown.
    var speciesOrderOffered: Bool {
        guard speciesKindEvidenceInUse else { return false }
        return CullSpeciesOrder.isOffered(speciesInUse: true, keys: visibleBursts.map { speciesOrderItem($0).key })
    }

    /// The list is grouped by species now (chosen and still offered).
    var groupsBySpecies: Bool { groupBySpecies && speciesOrderOffered }

    /// The list's species headers with their bursts, in list order; nil when the list is not grouped.
    var speciesSections: [(title: String, bursts: [CullBurstState])]? {
        guard groupsBySpecies else { return nil }
        let list = unorderedFilteredBursts
        let byID = Dictionary(list.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return CullSpeciesOrder.sections(list.map(speciesOrderItem)).map { section in
            (title: section.title, bursts: section.ids.compactMap { byID[$0] })
        }
    }

    func isWildlifeOrPlant(_ burst: CullBurstState) -> Bool {
        burst.kind?.kind == .plant || (burst.kind?.kind == .animal && countsAsAnimal(burst))
    }

    /// Filters offered: "Singles" only when single photos are shown; "Reviewed earlier" only when the
    /// source has such bursts.
    var availableFilters: [CullFilter] {
        var filters = showSingles ? CullFilter.allCases : CullFilter.allCases.filter { $0 != .singles }
        if reviewedEarlier.isEmpty { filters.removeAll { $0 == .reviewedEarlier } }
        if !(showsSpecies && visibleBursts.contains { isWildlifeOrPlant($0) }) { filters.removeAll { $0 == .wildlifeAndPlants } }
        return filters
    }

    /// Keep / reject / undecided over the frames shown.
    var visibleTotals: (frames: Int, keep: Int, reject: Int, undecided: Int) {
        var frames = 0
        var keep = 0
        var reject = 0
        for burst in visibleBursts {
            for id in burst.frameIDs {
                frames += 1
                switch decision(id) {
                case .keep: keep += 1
                case .reject: reject += 1
                case .undecided: break
                }
            }
        }
        return (frames, keep, reject, frames - keep - reject)
    }

    /// Every shot on the source by what happened to it, for the import plan and the end of a review.
    func importPlan() -> CullImportPlan {
        let shown = Set(visibleBursts.flatMap(\.frameIDs))
        return CullImportPlan.make(items: items.map(\.id), inScope: scopedIDs, shown: shown, decisions: decisions)
    }

    /// Photos left unmarked that cannot be reviewed yet: the burst is not analyzed, or its unmarked frames
    /// could not be analyzed. Neither to review nor reviewed (the progress headline counts these apart).
    func isNotReadyForReview(_ burst: CullBurstState) -> Bool {
        guard !isReviewedEarlier(burst), !burst.frameIDs.allSatisfy({ finishedFrames.contains($0) }),
              !needsReview(burst) else { return false }
        return burst.frameIDs.contains { decision($0) == .undecided }
    }

    /// Analysed, yet its unmarked frames could not be analysed (the files could not be read): never "Reviewed".
    func couldNotBeAnalyzed(_ burst: CullBurstState) -> Bool {
        burst.isReady && isNotReadyForReview(burst)
    }

    func needsReview(_ burst: CullBurstState) -> Bool {
        guard !isReviewedEarlier(burst), !burst.frameIDs.allSatisfy({ finishedFrames.contains($0) }) else { return false }
        return burst.isReady && burst.frameIDs.contains { decision($0) == .undecided && burst.ranks[$0]?.suggestion != .failed }
    }

    func counts(_ burst: CullBurstState) -> (kept: Int, rejected: Int) {
        var kept = 0
        var rejected = 0
        for id in burst.frameIDs {
            switch decision(id) {
            case .keep: kept += 1
            case .reject: rejected += 1
            case .undecided: break
            }
        }
        return (kept, rejected)
    }

    var totals: (keep: Int, reject: Int, undecided: Int) {
        var keep = 0
        var reject = 0
        let items = scopedItems
        for item in items {
            switch decision(item.id) {
            case .keep: keep += 1
            case .reject: reject += 1
            case .undecided: break
            }
        }
        return (keep, reject, items.count - keep - reject)
    }

    // MARK: Session

    /// - Parameters:
    ///   - openBurst: the burst to open once the first results are in (restoring the last session).
    ///   - openFrame: the frame of that burst that was on screen (restoring).
    func start(_ newSource: CullSource, openBurst: CullContentID? = nil, openFrame: CullContentID? = nil) {
        close()
        sessionLeftListID = nil
        restoreBurstID = openBurst
        restoreFrameID = openBurst == nil ? nil : openFrame
        source = newSource
        sourceTitle = newSource.title
        sourceKind = newSource.kind
        phase = .loading
        message = nil
        loadedCount = 0
        loadedTotal = (newSource as? PhotosCullSource)?.count ?? 0
        config = CullPreferences.config()
        burstEdits = burstEditStore.edits
        singlesShownForThisSource = false
        showSingles = singlesSetting()
        // A new source starts with everything shown, whatever filter the last one was left on.
        filter = .all
        wildlifeNarrow = nil
        stoppedEarly = false
        history.clear()
        withdrawPostedUndoIfGone()
        zoom = .fit
        pausedInBackground = false
        appendLog("Opened \(newSource.title) (\(newSource.kind.rawValue))")
        if let store = lastSourceStore, var record = CullLastSource.make(for: newSource) {
            record.openBurst = restoreBurstID?.rawValue
            record.openFrame = restoreFrameID?.rawValue
            store.save(record)
        }
        // Your taste: fitted in the background before the first ranking needs it.
        TasteLearner.shared.refitInBackground { [weak self] in
            Task { @MainActor in self?.regroup() }
        }
        keepAwake(true)
        task = Task { [weak self] in
            await self?.load(newSource)
        }
    }

    /// Waits until the reading and analysis started so far have ended, including a run one of them
    /// started in turn (for tests, which then wait for the work itself instead of watching the clock).
    func untilWorkEnds() async {
        var waited: Task<Void, Never>?
        while let running = task, running != waited {
            waited = running
            await running.value
        }
    }

    /// The app-wide activity pill (shell): "Analyzing 120 of 350" while the analysis runs.
    private func reportActivity() {
        guard phase == .analysing else { return }
        ActivityCenter.shared.update(.cullAnalysis, instance: activityInstance, verb: JobWords.analysis.running, done: progressDone, total: progressTotal, detail: sourceTitle)
    }

    func cancelAnalysis() {
        if pausedByYou {
            pausedByYou = false
            ActivityCenter.shared.finish(.cullAnalysis, instance: activityInstance, status: .stopped, title: "Analysis stopped", detail: sourceTitle)
        }
        task?.cancel()
        task = nil
        analysisStartPending = false
        runGeneration += 1
        let wasRunning = isRunning
        // A run paused because the app left the screen is stopped too: it must not start again on return.
        if pausedInBackground {
            pausedInBackground = false
            ActivityCenter.shared.end(.cullAnalysis, instance: activityInstance)
        }
        endSpeciesProgress()
        if wasRunning {
            phase = .finished
            stoppedEarly = true
            appendLog("Analysis stopped by the user (\(progressDone) of \(progressTotal) done; results so far are kept)")
            message = "Analysis stopped. Results so far are kept; open the source again to continue."
            ActivityCenter.shared.finish(.cullAnalysis, instance: activityInstance, status: .stopped, title: "Analysis stopped", detail: sourceTitle)
        }
        finishBackgroundWork(.cancelled)
        keepAwake(false)
        // What arrived before the stop is grouped now, not left to a regroup that may never come.
        if wasRunning { regroup() }
    }

    /// The app left the screen (UIKit's didEnterBackground; tests call it directly). A running analysis stops
    /// now: the frames being measured finish and are saved inside a short grace period from iOS, nothing new
    /// starts, and it goes on when the app is in front again (`resumeIfPaused`). The big images are let go either
    /// way. See AnalysisWindDown.swift for why.
    func appEnteredBackground() {
        // Written off the main thread, inside a background-task assertion: iOS ends an app whose main thread is
        // stuck while it leaves the screen.
        decisionStore.flushBeforeSuspending()
        if source != nil { lastSourceStore?.updateOpenFrame(openFrameToSave?.rawValue) }
        releaseImagesInBackground()
        let running = task
        guard phase == .analysing else {
            // Nothing being measured: the analyses in memory go too (read back from the file when needed).
            if AnalysisGate.shared.active == 0 { cache.releaseMemory() } else { cache.flush() }
            return
        }
        // The overnight task runs this session while the app is not on screen: leaving the app again (opened during
        // the night, then closed) must not pause it, or the night waits for nothing until iOS ends the task.
        guard !mayAnalyseInBackground else {
            cache.flush()
            return
        }
        pauseForBackground(cause: .appNotOnScreen)
        let cache = self.cache
        windDown.start(waitingFor: running) { superseded in
            // Results of the frames that were in flight are written now, then the analyses in memory go (they
            // are read back when the analysis continues). Not when the app came back first: the resumed run
            // uses them, and letting them go would read the whole file back for its next result.
            cache.flush()
            if !superseded, AnalysisGate.shared.active == 0 { cache.releaseMemory() }
        }
    }

    /// Stop cleanly (every result is cached) and continue when the app is in front again: the app left the
    /// screen, or a continued task's background time ended.
    private func pauseForBackground(cause: JobPauseCause? = nil) {
        guard phase == .analysing else { return }
        task?.cancel()
        task = nil
        runGeneration += 1
        phase = .finished
        pausedInBackground = true
        stoppedEarly = true
        endSpeciesProgress()
        backgroundWork?.finish(.paused, pauseCause: cause)
        pausedWork = backgroundWork
        backgroundWork = nil
        appendLog("Analysis paused in the background (\(progressDone) of \(progressTotal) done)")
        if progressTotal > 0 && progressDone >= progressTotal {
            // Every photo was already analyzed: nothing waits for the app, so the pill says it is finished.
            ActivityCenter.shared.finish(.cullAnalysis, instance: activityInstance, status: .done,
                                         title: JobWords.analysis.finished,
                                         detail: "\(progressTotal.formatted()) \(progressTotal == 1 ? "photo" : "photos") analyzed")
        } else {
            message = "Analysis paused while the app was in the background; it continues when you return."
            ActivityCenter.shared.update(.cullAnalysis, instance: activityInstance, title: JobWords.analysis.paused,
                                         detail: "Continues when you open the app", status: .paused)
        }
        keepAwake(false)
        regroup()
    }

    /// Pause (status rules: Pause is direct; ending the analysis is in More and asks first). Every result
    /// so far is cached; Resume continues where it stopped.
    func pauseAnalysis() {
        guard phase == .analysing else { return }
        task?.cancel()
        task = nil
        runGeneration += 1
        phase = .finished
        pausedByYou = true
        endSpeciesProgress()
        finishBackgroundWork(.paused, pauseCause: .you)
        keepAwake(false)
        appendLog("Analysis paused (\(progressDone) of \(progressTotal) done)")
        let left = max(0, progressTotal - progressDone)
        ActivityCenter.shared.update(.cullAnalysis, instance: activityInstance, title: JobWords.analysis.paused, detail: "\(left.formatted()) left to analyze", status: .paused)
        regroup()
    }

    func resumeAnalysis() {
        guard pausedByYou, source != nil, !isRunning else { return }
        pausedByYou = false
        message = nil
        releaseFailedSpecies()
        if !ensureAnalysed(continuing: false) { endPausedJob() }
    }

    /// Back in the foreground after a pause: continue the analysis.
    func resumeIfPaused() {
        // A wind-down from leaving the screen that has not ended yet ends now, before any new run starts.
        windDown.supersede()
        guard BackgroundPolicy.shouldResume(pausedInBackground: pausedInBackground, hasSource: source != nil,
                                            isRunning: isRunning, appIsActive: !appInBackground()) else { return }
        pausedInBackground = false
        message = nil
        releaseFailedSpecies()
        if !ensureAnalysed(continuing: false) { endPausedJob() }
    }

    /// Resume found nothing left to start (every frame measured; the species pass off or held): the paused job
    /// ends, so Home and the Lock Screen no longer say "Analysis paused" for work that will not go on by itself.
    private func endPausedJob() {
        // The paused job ends done (every frame measured), not "Analysis stopped" on the Lock Screen.
        pausedWork?.finish(.success)
        pausedWork = nil
        finishBackgroundWork(.success)
        ActivityCenter.shared.end(.cullAnalysis, instance: activityInstance)
        appendLog("Nothing left to analyze after the pause")
    }

    /// The person pressed Close: ends the session and the next launch starts on the list of sources.
    func closeByUser() {
        lastSourceStore?.markClosed()
        restoreBurstID = nil
        restoreFrameID = nil
        close()
    }

    /// Saves which burst is open (called when the selection changes).
    func rememberOpenBurst() {
        guard source != nil else { return }
        lastSourceStore?.updateOpenBurst(selectedBurstID?.rawValue)
    }

    /// Notes which frame of the open burst is on screen (the review calls it as the frame changes). Written when
    /// the app leaves the screen, not on every step, so a relaunch after iOS ended the app opens on the same photo.
    func rememberOpenFrame(_ id: CullContentID?) {
        openFrameID = id
    }

    /// The frame on screen, when it belongs to the burst that is open.
    var openFrameToSave: CullContentID? {
        guard let frame = openFrameID, let selected = selectedBurstID,
              burst(selected)?.frameIDs.contains(frame) == true else { return nil }
        return frame
    }

    /// The frame to open `burst` on when it is the burst being restored (used once; nil otherwise).
    func takeRestoredFrame(in burst: CullBurstState) -> CullContentID? {
        guard let frame = restoreFrameID else { return nil }
        restoreFrameID = nil
        return burst.frameIDs.contains(frame) ? frame : nil
    }

    /// Ends the session (decisions stay saved).
    func close() {
        noteSessionProgressNow()
        regroupGeneration &+= 1
        ActivityCenter.shared.end(.cullAnalysis, instance: activityInstance)
        pausedByYou = false
        if !analyses.isEmpty { TasteLearner.shared.refitInBackground() }
        task?.cancel()
        task = nil
        analysisStartPending = false
        source?.close()
        source = nil
        items = []
        setScope([])
        cameraCounts = []
        cameraSelection = .all
        pausedInBackground = false
        runGeneration += 1
        speciesTried = []
        speciesFailed = []
        stoppedEarly = false
        endSpeciesProgress()
        finishBackgroundWork(.cancelled)
        itemIndex = [:]
        analyses = [:]
        staleFrames = []
        updatingTotal = 0
        failures = [:]
        bursts = []
        rebuildBurstLookup()
        decisions = [:]
        reviewedEarlier = []
        reopenedFrames = []
        finishedFrames = []
        recordedReviewed = []
        favorites = []
        pendingFavorites = [:]
        favoritesLoadedAt = nil
        heartedSinceLoad = []
        selectedBurstID = nil
        history.clear()
        withdrawPostedUndoIfGone()
        zoom = .fit
        progressDone = 0
        progressTotal = 0
        checkingSavedAnalysis = false
        savedAnalysedCount = 0
        runBaseline = 0
        rate = nil
        phase = .idle
        images.removeAll()
        // On the store's write queue, not here: waiting on the main thread for every queued mark and a write of
        // the whole decisions file froze the screen as the cull closed.
        decisionStore.flushBeforeSuspending()
        keepAwake(false)
    }

    private func load(_ source: CullSource) async {
        var loaded: [CullItem]
        do {
            loaded = try await source.loadItems { count in
                Task { @MainActor [weak self] in self?.loadedCount = count }
            }
        } catch {
            guard self.source === source else { return }
            phase = .idle
            message = error is CancellationError ? "Cancelled." : "Couldn't read \(source.title). Nothing on it was changed, and your marks are saved. Reconnect it and open it again."
            appendLog("Load failed: \(error.localizedDescription)")
            self.source?.close()
            self.source = nil
            keepAwake(false)
            return
        }
        guard self.source === source, !Task.isCancelled else { return }
        if let itemFilter { loaded = loaded.filter(itemFilter) }
        await loadFavorites(loaded, kind: source.kind)
        await loadRatings(loaded, kind: source.kind)
        guard self.source === source, !Task.isCancelled else { return }
        // Results from another device waiting for these photos (marks, analyses) are added first.
        if decisionStore === CullDecisionStore.shared, !SampleMode.isActive {
            let waiting = loaded
            await Task.detached(priority: .userInitiated) { ResultsLocalEngine.shared.applyPending(to: waiting) }.value
            guard self.source === source, !Task.isCancelled else { return }
        }
        items = loaded
        itemIndex = Dictionary(loaded.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { first, _ in first })
        decisions = decisionStore.decisions(forItems: loaded)
        reviewedEarlier = CullReviewedEarlier.items(loaded, decisions: decisions, index: decisionStore.reviewHistory?.index())
        reopenedFrames = []
        finishedFrames = []
        recordedReviewed = []
        progressTotal = loaded.count
        progressDone = 0
        appendLog("\(loaded.count) shots (\(loaded.reduce(0) { $0 + $1.files.count }) files); \(decisions.count) already decided; \(reviewedEarlier.count) reviewed earlier")
        if loaded.isEmpty {
            message = "No photos (JPEG, HEIF or RAW) were found in \(source.title)."
        }
        cameraCounts = CullCameraFilter.counts(loaded)
        let key = filterSourceKey
        let remembered = cameraFilterStore.hasChoice(for: key)
        cameraSelection = cameraFilterStore.selection(for: key).effective(available: cameraCounts.map(\.name))
        setScope(CullCameraFilter.apply(cameraSelection, to: loaded))
        if cameraCounts.count > 1 {
            appendLog("Cameras: " + cameraCounts.map { "\($0.name) \($0.count)" }.joined(separator: ", "))
        }
        regroup()
        if !skipCameraChooser, CullCameraFilter.shouldAsk(counts: cameraCounts, hasRememberedChoice: remembered) {
            // Nothing is analysed until the user chooses: excluded cameras cost no time.
            phase = .choosingCameras
            keepAwake(false)
            return
        }
        await analyseScope(from: source)
    }

    private func analyseScope(from source: CullSource) async {
        let order = analysisOrder(for: scopedItems)
        if order.count < scopedItems.count {
            appendLog("\(scopedItems.count - order.count) single photos are not analyzed (single photos are hidden)")
        }
        // Frames that could not be analysed earlier in this session are not tried again on their own.
        let todo = order.filter { failures[$0.id] == nil }
        await analyse(todo, from: source, alreadyDone: order.count - todo.count)
    }

    /// The user chose cameras (from the chooser or the burst list). Remembered for this source; analysis
    /// is restarted for the new scope (results already cached are reused).
    func setCameraSelection(_ selection: CullCameraSelection) {
        guard let source else { return }
        let effective = selection.effective(available: cameraCounts.map(\.name))
        cameraFilterStore.save(effective, for: filterSourceKey)
        let changed = effective != cameraSelection
        cameraSelection = effective
        setScope(CullCameraFilter.apply(effective, to: items))
        if changed {
            appendLog("Cameras: \(effective.label(available: cameraCounts.map(\.name))) (\(scopedItems.count) shots)")
            if let selected = selectedBurstID, !scopedItems.contains(where: { $0.id == selected }) { selectedBurstID = nil }
        }
        regroup()
        if phase == .choosingCameras || (changed && phase == .analysing) {
            task?.cancel()
            task = nil
            runGeneration += 1
            endSpeciesProgress()
            phase = .finished
            task = Task { [weak self] in
                await self?.analyseScope(from: source)
            }
        } else if changed {
            ensureAnalysed()
        }
    }

    /// Frames of multi-frame bursts first, then singles that could still join a burst, then (when shown)
    /// the other singles.
    private func analysisOrder(for list: [CullItem]) -> [CullItem] {
        let ids = BurstGrouper.analysisOrder(list.map(BurstFrame.init(item:)), config: config, includeSingles: showSingles)
        return ids.compactMap { item($0) }
    }

    /// - Parameter alreadyDone: frames of the whole scope that are done already (a continued run), so the
    ///   count does not start from zero again.
    private func analyse(_ list: [CullItem], from source: CullSource, alreadyDone: Int = 0) async {
        analysisStartPending = false
        // Stopped or closed before the run began: nothing starts (no pill, no screen kept awake).
        guard !Task.isCancelled, self.source === source else { return }
        runGeneration += 1
        let generation = runGeneration
        phase = .analysing
        pausedByYou = false
        stoppedEarly = false
        endSpeciesProgress()
        analysisEstimate = TimeEstimate()
        runStarted = Date()
        analysedThisRun = 0
        // This run's speed only: an earlier run's would show in the log of a run that analyses nothing new.
        rate = nil
        runBaseline = alreadyDone
        progressTotal = list.count + alreadyDone
        progressDone = alreadyDone
        savedAnalysedCount = alreadyDone
        // Never started while the app is not on screen (a source that finished reading after the person left):
        // it waits, paused, for the app to be in front again.
        if appInBackground() && !mayAnalyseInBackground {
            pauseForBackground(cause: .appNotOnScreen)
            return
        }
        // Until the saved results are matched nothing is "left": the screen says so (and the activity
        // pill stays quiet) instead of counting from zero.
        checkingSavedAnalysis = true
        keepAwake(true)
        beginBackgroundWork(total: list.count + alreadyDone)

        var pipeline = CullPipeline(source: source, analyzer: analyzer, cache: cache, config: config)
        pipeline.keepOrder = true
        // Cull Settings › Subject detector: a model is loaded on first use (on the CPU only) and kept for later runs;
        // it is let go on memory warnings (ModelCompute).
        SubjectDetectorCenter.shared.beginPass()
        await pipeline.run(items: list) { [weak self] batch in
            await self?.receive(batch, from: source, generation: generation)
        }
        // A second look for small moving subjects in bursts where nothing living was found, while the detector is
        // still in use for this run (SmallSubjectSearch.swift).
        if !Task.isCancelled, self.source === source, generation == runGeneration {
            await searchSmallSubjects(source: source, generation: generation)
        }
        if let fallback = SubjectDetectorCenter.shared.endPass() {
            appendLog(fallback)
            if self.source === source { message = fallback }
        }
        guard self.source === source, generation == runGeneration else { return }
        if !Task.isCancelled, speciesEnabled() {
            // Species of animal and plant bursts, after the measures, still inside the analysis run: it stops
            // with Pause, Stop and the background-time limit like the rest of it.
            regroup()
            await identifySpecies(source: source, generation: generation)
            guard self.source === source, generation == runGeneration else { return }
        }
        if !Task.isCancelled {
            phase = .finished
            if let runStarted { AnalysisEstimate.record(seconds: Date().timeIntervalSince(runStarted), photos: analysedThisRun) }
            let failed = failures.count
            ActivityCenter.shared.finish(.cullAnalysis, instance: activityInstance, status: .done,
                                         title: "Analyzed \(progressTotal) photo\(progressTotal == 1 ? "" : "s")", detail: sourceTitle)
            appendLog("Analysis finished: \(analyses.count) analyzed, \(failed) not analyzed" + (rate.map { String(format: ", %.1f frames/s", $0) } ?? ""))
            logSummary()
        }
        regroup()
        keepAwake(false)
        if !Task.isCancelled {
            showSinglesIfNoBursts()
            if !ensureAnalysed(continuing: true) { finishBackgroundWork(.success) }
        }
    }

    // MARK: Second look for small subjects

    /// Bursts of this session that qualify for the second look (every frame analysed with a current result).
    func smallSubjectWork() -> [[SmallSubjectRefresher.Entry]] {
        bursts.compactMap { burst -> [SmallSubjectRefresher.Entry]? in
            guard burst.burst.kind == .burst, burst.stack == nil, burst.count >= 3 else { return nil }
            let entries = burst.frameIDs.compactMap { id -> SmallSubjectRefresher.Entry? in
                guard let item = item(id), let analysis = analyses[id], !staleFrames.contains(id) else { return nil }
                return (item: item, analysis: analysis)
            }
            guard entries.count == burst.count, SmallSubjectSearch.qualifies(entries.map(\.analysis)) else { return nil }
            return entries
        }
    }

    private func searchSmallSubjects(source: CullSource, generation: Int) async {
        regroup()
        let work = smallSubjectWork()
        guard !work.isEmpty else { return }
        appendLog("Looking for small moving subjects in \(work.count) burst\(work.count == 1 ? "" : "s")")
        let refresher = SmallSubjectRefresher(source: source, cache: cache, analyzer: analyzer, config: config)
        await refresher.run(work) { [weak self] updates, outcome in
            await self?.applySmallSubjects(updates, outcome: outcome, source: source, generation: generation)
        }
    }

    private func applySmallSubjects(_ updates: [(CullContentID, FrameAnalysis)], outcome: SmallSubjectRefresher.Outcome,
                                    source: CullSource, generation: Int) {
        guard self.source === source, generation == runGeneration else { return }
        for (id, analysis) in updates where analyses[id] != nil { analyses[id] = analysis }
        appendLog(String(format: "Second look, %d frames: %@, %d with a closer look, %d analyzed again, %.0f ms a frame",
                         outcome.frames, outcome.found ? "subject found" : (outcome.movement ? "movement, no subject" : "nothing"),
                         outcome.detectorFrames, outcome.reanalysed, outcome.seconds * 1000 / Double(max(1, outcome.frames))))
        scheduleRegroup()
    }

    // MARK: Background progress

    private func beginBackgroundWork(total: Int) {
        // `isActive` is about a continued task; an in-app job never has one, so a job still running (not finished
        // or paused, which set it to nil) is reported on rather than replaced and left on the pill.
        if backgroundWork == nil || (backgroundWork?.isActive != true && backgroundWork?.isInAppJobRunning != true) {
            backgroundWork = pausedWork ?? makeBackgroundWork()
            pausedWork = nil
            backgroundWork?.onPause = { [weak self] in self?.pauseForBackground() }
            backgroundWork?.begin(title: "Analyzing \(sourceTitle)", subtitle: CountText.of(total, "photo"))
        } else {
            backgroundWork?.report(done: 0, of: total, verb: "Analyzed", subtitle: sourceTitle)
        }
    }

    private func finishBackgroundWork(_ outcome: BackgroundWorkOutcome, pauseCause: JobPauseCause? = nil) {
        backgroundWork?.finish(outcome, pauseCause: pauseCause)
        backgroundWork = nil
        pausedWork?.finish(outcome == .success ? .cancelled : outcome, pauseCause: pauseCause)
        pausedWork = nil
    }

    /// After "Show single photos" is turned on: analyse the frames that were skipped.
    func ensureAnalysed() {
        _ = ensureAnalysed(continuing: false)
    }

    /// Starts analysis of frames in scope not analysed yet; false when there are none.
    @discardableResult
    private func ensureAnalysed(continuing: Bool) -> Bool {
        // Paused by you: a settings change, a camera choice or Try Again waits for Resume.
        guard let source, !isRunning, !analysisStartPending, phase != .choosingCameras, !pausedByYou else { return false }
        let order = analysisOrder(for: scopedItems)
        let missing = order.filter { (analyses[$0.id] == nil || staleFrames.contains($0.id)) && failures[$0.id] == nil }
        guard !missing.isEmpty else {
            // Nothing left to measure; species may still be pending (a run that was paused or stopped).
            // A held pass (memory short, other work running) is not started again here, or this would loop.
            guard speciesEnabled(), speciesIdentifier.isAvailable, !appInBackground(), !speciesTargets(limit: 1).isEmpty,
                  currentSpeciesHold() == .none else { return false }
            let done = order.count
            analysisStartPending = true
            task = Task { [weak self] in
                await self?.analyse([], from: source, alreadyDone: done)
            }
            return true
        }
        appendLog("Analyzing \(missing.count) more frames")
        let done = order.count - missing.count
        analysisStartPending = true
        task = Task { [weak self] in
            await self?.analyse(missing, from: source, alreadyDone: done)
        }
        return true
    }

    private func receive(_ batch: CullAnalysisBatch, from source: CullSource, generation: Int) {
        guard self.source === source, generation == runGeneration else { return }
        // Earlier results first (an app update changed the analysis): the list shows at once, nothing is redone
        // before it; each is replaced as soon as the photo is analysed again.
        for (id, analysis) in batch.stale where analyses[id] == nil || staleFrames.contains(id) {
            analyses[id] = analysis
            staleFrames.insert(id)
        }
        if !batch.stale.isEmpty { updatingTotal = max(updatingTotal, staleFrames.count) }
        for (id, analysis) in batch.analyses {
            analyses[id] = analysis
            staleFrames.remove(id)
        }
        for (id, reason) in batch.failures {
            failures[id] = reason
            if !batch.fromCache { appendLog("Not analyzed: \(item(id)?.name ?? id.rawValue): \(reason)") }
        }
        if batch.fromCache {
            appendLog("\(batch.analyses.count) results from the cache" + (batch.failures.isEmpty ? "" : ", \(batch.failures.count) not analyzable earlier"))
            checkingSavedAnalysis = false
            savedAnalysedCount = runBaseline + batch.analyses.count
        } else {
            analysedThisRun += batch.analyses.count
            if let runStarted {
                let elapsed = Date().timeIntervalSince(runStarted)
                if elapsed > 1 { rate = Double(analysedThisRun) / elapsed }
            }
        }
        progressDone = runBaseline + batch.done
        analysisEstimate.add(done: Double(progressDone), total: Double(progressTotal), at: Date())
        reportActivity()
        backgroundWork?.report(done: progressDone, of: progressTotal, verb: "Analyzed", subtitle: sourceTitle)
        if batch.fromCache {
            // The saved results are shown at once, not after the regroup delay; then the burst that was
            // open when the app was last used.
            regroup()
            openRestoredBurst()
        } else {
            scheduleRegroup()
        }
    }

    /// Opens the burst that was open last time, once the first results are in. Does nothing when it is not shown.
    private func openRestoredBurst() {
        guard let saved = restoreBurstID else { return }
        restoreBurstID = nil
        let shown = visibleBursts.map { (id: $0.id, frames: $0.frameIDs) }
        if let target = CullRestore.burstToOpen(saved: saved.rawValue, shown: shown) {
            selectedBurstID = target
        }
    }

    /// "Try N Photos Again": forgets the saved "could not analyse" marks of this source and analyses them again.
    func retryFailures() {
        guard source != nil, !isRunning, !failures.isEmpty else { return }
        let ids = Set(failures.keys)
        cache.forgetFailures(forKeys: items.filter { ids.contains($0.id) }.map(\.analysisKey))
        failures = [:]
        appendLog("Trying \(ids.count) photos again")
        ensureAnalysed()
    }

    private func scheduleRegroup() {
        guard !regroupScheduled else { return }
        regroupScheduled = true
        // Wait at least four times as long as the last regroup took, so a big library does not spend more
        // than about a fifth of its time regrouping while it is being analysed (the computation itself runs
        // off the main actor).
        let delay = CullRegroupPacing.delay(lastDuration: lastRegroupSeconds)
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            // Not while the results list is being scrolled (see GentleScroll); at most about a minute.
            var waits = 0
            while GentleScroll.shared.isGentle(), waits < 120, !Task.isCancelled {
                waits += 1
                try? await Task.sleep(nanoseconds: 500_000_000)
            }
            guard let self else { return }
            self.regroupScheduled = false
            await self.regroupInBackground()
        }
    }

    /// The analysis cache, for the faces-only refresh (`GazeRefresher`).
    var gazeCache: CullAnalysisCache { cache }

    /// Puts refreshed analyses (same photos, gaze fields filled in) in place of the ones held, then regroups.
    func replaceAnalyses(_ updates: [(CullContentID, FrameAnalysis)]) {
        guard !updates.isEmpty else { return }
        for (id, analysis) in updates where analyses[id] != nil { analyses[id] = analysis }
        scheduleRegroup()
    }

    /// What a regroup reads, copied now (on the main actor).
    private func regroupInput() -> CullRegroupInput {
        CullRegroupInput(items: scopedItems, analyses: analyses, failed: Set(failures.keys), burstEdits: burstEdits,
                         config: config, taste: TasteLearner.shared.active, defaultStackOption: CullPreferences.stackOption(),
                         useSpecies: speciesKindEvidenceInUse)
    }

    /// Stored species results count as evidence for a burst's kind only with identification on and its model in
    /// the build (`SpeciesKindRule`).
    var speciesKindEvidenceInUse: Bool { speciesEnabled() && speciesIdentifier.isAvailable }

    /// Groups and ranks from what is known now, here and now (no files are read). For callers that read
    /// `bursts` right after. Any regroup still computing in the background is dropped as stale.
    func regroup() {
        regroupGeneration &+= 1
        let started = Date()
        let result = CullRegrouper.compute(regroupInput())
        applyRegroup(result, seconds: Date().timeIntervalSince(started))
    }

    /// The same regroup computed off the main actor. The inputs are copied first; the result is applied only
    /// if no other regroup was requested meanwhile and the session is still the same one.
    func regroupInBackground() async {
        regroupGeneration &+= 1
        let generation = regroupGeneration
        let sourceAtStart = source
        let input = regroupInput()
        let (result, seconds) = await Task.detached(priority: .userInitiated) { () -> ([CullBurstState], TimeInterval) in
            let started = Date()
            let computed = CullRegrouper.compute(input)
            return (computed, Date().timeIntervalSince(started))
        }.value
        guard generation == regroupGeneration, source === sourceAtStart, source != nil else { return }
        applyRegroup(result, seconds: seconds)
    }

    private func applyRegroup(_ result: [CullBurstState], seconds: TimeInterval) {
        bursts = result
        rebuildBurstLookup()
        selectedBurstID = CullSelection.resolve(selectedBurstID, bursts: bursts.map { ($0.id, $0.frameIDs) },
                                                visible: Set(visibleBursts.map(\.id)))
        lastRegroupSeconds = seconds
        noteSessionProgress()
        refreshLoneSpecies()
    }

    /// Recomputes `loneSpeciesBursts` from the stored species results (nothing when identification is off).
    func refreshLoneSpecies() {
        guard speciesKindEvidenceInUse else {
            if !loneSpeciesBursts.isEmpty { loneSpeciesBursts = [] }
            return
        }
        var keys: [CullContentID: String] = [:]
        for burst in bursts { if let key = speciesKey(of: burst) { keys[burst.id] = key } }
        let lone = RareSighting.lone(keys)
        if lone != loneSpeciesBursts { loneSpeciesBursts = lone }
    }

    /// Bumped by every regroup request; a background result applies only if it is still the latest.
    @ObservationIgnored private var regroupGeneration = 0

    /// How long the last regroup computation took.
    @ObservationIgnored private(set) var lastRegroupSeconds: TimeInterval = 0

    /// "Treat as focus stack" (true), "Treat as normal burst" (false) or automatic (nil). Undoable.
    func setStack(_ value: Bool?, for burst: CullBurstState) {
        var edits = burstEdits
        edits.setStack(value, for: burst.frameIDs)
        changeBurstEdits(edits)
    }

    func setStackOption(_ option: FocusStackOption, for burst: CullBurstState) {
        var edits = burstEdits
        edits.setStackOption(option, for: burst.frameIDs)
        changeBurstEdits(edits)
    }

    func stackOption(for burst: CullBurstState) -> FocusStackOption {
        burstEdits.stackOption(for: burst.frameIDs) ?? FocusStackOption.automatic(for: burst.stack, preference: CullPreferences.stackOption())
    }

    /// Re-reads the tuning settings and re-ranks from the cached analysis.
    func applyTuning() {
        config = CullPreferences.config()
        showSingles = singlesSetting()
        if filter == .singles && !showSingles { filter = .all }
        regroup()
        ensureAnalysed()
        appendLog(String(format: "Tuning: keep margin %.2f, keepers %d/%d/%d, burst gap %.2fs × %.1f",
                         config.keepMargin, config.keepersSmall, config.keepersMedium, config.keepersLarge,
                         config.minBurstGap, config.cadenceMultiplier))
    }

    // MARK: Decisions

    /// Takes the marks results sync saved (another device's) from the store, which always holds the latest
    /// mark, the person's own included, so nothing they just did is undone. The burst open now keeps what it
    /// shows until another burst opens: the photo and marks under the person's finger never change.
    /// The selection, the list order and the undo history are not touched.
    func refreshDecisionsFromStore() {
        guard !items.isEmpty, phase != .loading else { return }
        // By shot, as on load: a mark another device saved for one file of a pair only is found too.
        let stored = decisionStore.decisions(forItems: items)
        let open = Set(selectedBurstID.flatMap { burst($0)?.frameIDs } ?? [])
        var held = false
        var changed = false
        for item in items {
            let latest = stored[item.id]
            guard decisions[item.id] != latest else { continue }
            if open.contains(item.id) {
                held = true
                continue
            }
            decisions[item.id] = latest
            changed = true
        }
        hasHeldRemoteMarks = held
        if changed { noteSessionProgress() }
    }

    @discardableResult
    func setDecision(_ decision: CullDecision, for id: CullContentID) -> Bool {
        setDecisions([id: decision])
    }

    /// Records decisions (undoable).
    /// - Returns: false when nothing changed (no undo step was recorded, so no Undo message may be posted:
    ///   it would undo an earlier change under this one's name).
    @discardableResult
    func setDecisions(_ changes: [CullContentID: CullDecision]) -> Bool {
        guard !changes.isEmpty else { return false }
        var before: [CullContentID: CullDecision] = [:]
        for id in changes.keys { before[id] = decision(id) }
        guard before != changes else { return false }
        history.record(.decisions(before: before, after: changes))
        applyDecisions(changes)
        // Single choices teach your taste; bulk actions ("Reject the rest") do not.
        if changes.count == 1, let change = changes.first { recordTaste(decision: change.value, for: change.key) }
        return true
    }

    private func applyDecisions(_ changes: [CullContentID: CullDecision]) {
        // One store update for all of them: a burst can be hundreds of frames, and the store saves and
        // notifies once per call.
        var stored: [CullContentID: CullDecision] = [:]
        for (id, decision) in changes {
            decisions[id] = decision == .undecided ? nil : decision
            for member in item(id)?.memberIDs ?? [id] { stored[member] = decision }
        }
        decisionStore.set(stored)
        noteSessionProgress()
    }

    // MARK: Favorites

    func isFavorite(_ id: CullContentID) -> Bool {
        favorites.contains(id)
    }

    /// The heart: favourite (and keep) or un-favourite one shot. Undoable.
    func toggleFavorite(_ id: CullContentID) {
        let adding = !favorites.contains(id)
        record(CullFavoritePlanner.toggle(id, favorites: favorites, decisions: decisions))
        if adding { recordFavoriteTaste(id) }
    }

    /// Hearts several shots at once ("Favorite top N"). Undoable as one step.
    func setFavorite(_ value: Bool, for ids: [CullContentID]) {
        record(CullFavoritePlanner.set(value, ids: ids, favorites: favorites, decisions: decisions))
    }

    private func record(_ change: CullFavoritePlanner.Change) {
        guard !change.isEmpty else { return }
        history.record(.favorites(change))
        applyDecisions(change.decisionsAfter)
        applyFavorites(change.favoritesAfter)
        let on = change.favoritesAfter.values.filter { $0 }.count
        let off = change.favoritesAfter.count - on
        if on > 0 { appendLog("Favorite: \(on) shot(s)") }
        if off > 0 { appendLog("Removed favorite: \(off) shot(s)") }
    }

    /// Shows and stores hearts: files in the app's store; Photos straight into the library.
    private func applyFavorites(_ values: [CullContentID: Bool]) {
        guard !values.isEmpty else { return }
        for (id, value) in values {
            if value { favorites.insert(id) } else { favorites.remove(id) }
            if value { heartedSinceLoad.insert(id) } else { heartedSinceLoad.remove(id) }
        }
        guard sourceKind == .photos else {
            for (id, value) in values {
                favoriteStore.set(value ? true : nil, for: item(id)?.memberIDs ?? [id])
            }
            return
        }
        for value in [true, false] {
            let ids = values.filter { $0.value == value }.map { $0.key }.sorted()
            guard !ids.isEmpty else { continue }
            let assets = ids.flatMap { item($0)?.allAssetIdentifiers ?? [] }
            let previous = favoriteWrites
            favoriteWrites = Task { [weak self] in
                await previous?.value
                do {
                    try await CullPhotosUserState.setFavorite(value, identifiers: assets)
                    self?.favoritesWritten(ids)
                } catch {
                    self?.favoritesPending(ids, value: value, reason: error.localizedDescription)
                }
            }
        }
    }

    private func favoritesWritten(_ ids: [CullContentID]) {
        let wasPending = ids.filter { pendingFavorites[$0] != nil }
        guard !wasPending.isEmpty else { return }
        for id in wasPending { pendingFavorites[id] = nil }
        favoriteStore.set(nil, for: wasPending)
    }

    private func favoritesPending(_ ids: [CullContentID], value: Bool, reason: String) {
        for id in ids { pendingFavorites[id] = value }
        favoriteStore.set(value, for: ids)
        reviewNotice = "Photos did not take the Favorite change. It is kept and tried again when you tap Apply."
        appendLog("Favorite pending for \(ids.count) shot(s): \(reason)")
    }

    /// Writes pending hearts (Photos sources) as part of "Apply". Returns a summary line, nil when none.
    func applyPendingFavorites() async -> String? {
        await favoriteWrites?.value
        guard sourceKind == .photos, !pendingFavorites.isEmpty else { return nil }
        var done = 0
        var problems: [String] = []
        for value in [true, false] {
            let ids = pendingFavorites.filter { $0.value == value }.map { $0.key }.sorted()
            guard !ids.isEmpty else { continue }
            do {
                try await CullPhotosUserState.setFavorite(value, identifiers: ids.flatMap { item($0)?.allAssetIdentifiers ?? [] })
                favoritesWritten(ids)
                done += ids.count
            } catch {
                problems.append(error.localizedDescription)
            }
        }
        let written = "\(CountText.of(done, "Favorite change")) written to Photos"
        if problems.isEmpty { return written }
        appendLog("Favorites still pending after Apply: \(problems[0])")
        return written + "; \(CountText.of(pendingFavorites.count, "change")) not taken by Photos, kept to try again"
    }

    /// After shots from a card were imported to Photos: the hearted ones become Favorites. When Photos
    /// refuses (add-only access), the wish is kept as pending for those assets and the line says so.
    func favoriteImportedShots(_ imported: [CullContentID: String]) async -> String? {
        let assets = CullFavoritePlanner.assetsToFavorite(imported: imported, favorites: favorites)
        guard !assets.isEmpty else { return nil }
        do {
            try await CullPhotosUserState.setFavorite(true, identifiers: assets)
            appendLog("Import: \(assets.count) hearted photos marked Favorite in Photos")
            return assets.count == 1 ? "The photo you marked as Favorite is a Favorite in Photos." : "\(assets.count.formatted()) photos you marked as Favorite are Favorites in Photos."
        } catch {
            favoriteStore.set(true, for: assets.map(CullContentID.photosAsset))
            appendLog("Import: \(assets.count) hearted photos could not be made Favorites: \(error.localizedDescription)")
            return assets.count == 1 ? "The photo you marked as Favorite is in Photos but not a Favorite yet. To set it, cull that photo in Photos and tap Apply." : "\(assets.count.formatted()) photos you marked as Favorite are in Photos but not Favorites yet. To set them, cull those photos in Photos and tap Apply."
        }
    }

    /// Reads hearts for a newly loaded source.
    private func loadFavorites(_ loaded: [CullItem], kind: CullSourceKind) async {
        defer {
            favoritesLoadedAt = Date()
            heartedSinceLoad = []
        }
        if kind == .photos {
            let library = await Task.detached(priority: .userInitiated) {
                CullPhotosUserState.favorites(of: loaded)
            }.value
            let pending = favoriteStore.values(for: loaded.map(\.id))
            pendingFavorites = pending
            favorites = CullFavoritePlanner.effective(library: library, pending: pending)
        } else {
            let values = favoriteStore.values(for: loaded.flatMap(\.memberIDs))
            pendingFavorites = [:]
            favorites = Set(loaded.filter { item in item.memberIDs.contains { values[$0] == true } }.map(\.id))
        }
    }

    // MARK: Star ratings

    func rating(_ id: CullContentID) -> Int { ratings[id] ?? 0 }

    /// A tap on a star: that rating, or none when it is the rating already (as in Photos).
    @discardableResult
    func tapStar(_ star: Int, for id: CullContentID) -> String? {
        setRating(CullStarRating.afterTap(current: rating(id), tapped: star), for: id)
    }

    /// Rates one photo (a star or a number key; 0 clears). Undoable. Returns the message to show, nil when nothing
    /// changed. Only ever for the photo the person rated: there is no bulk rating.
    @discardableResult
    func setRating(_ stars: Int, for id: CullContentID) -> String? {
        let value = CullStarRating.clamp(stars)
        let before = rating(id)
        guard value != before, item(id) != nil else { return nil }
        history.record(.ratings(before: [id: before], after: [id: value]))
        applyRatings([id: value])
        appendLog(value == 0 ? "Rating cleared" : "Rating: \(value) star(s)")
        return CullStarRating.doneMessage(value)
    }

    /// Shows and keeps ratings: in Photos when it can take them (iOS 27, full access), else in this app.
    func applyRatings(_ values: [CullContentID: Int]) {
        guard !values.isEmpty else { return }
        let supported = ratingLibrary.supportsRatings
        let fullAccess = ratingLibrary.hasFullAccess
        for (id, value) in values.sorted(by: { $0.key.rawValue < $1.key.rawValue }) {
            ratings[id] = value == 0 ? nil : value
            let members = item(id)?.memberIDs ?? [id]
            let assets = item(id)?.allAssetIdentifiers ?? []
            let inPhotos = sourceKind == .photos && !assets.isEmpty
            switch CullRatingRoute.of(inPhotos: inPhotos, supported: supported, fullAccess: fullAccess) {
            case .app(let reason):
                // A Photos item keeps "no rating" too (it wins over the rating Photos still has); a card shot drops it.
                ratingStore.set(inPhotos || value > 0 ? value : nil, for: members)
                if let reason { ratingKeptInApp(reason) }
            case .photos:
                let library = ratingLibrary
                let previous = ratingWrites
                ratingWrites = Task { [weak self] in
                    await previous?.value
                    do {
                        try await library.setStars(value, identifiers: assets)
                        self?.ratingStore.set(nil, for: members)
                    } catch {
                        self?.ratingStore.set(value, for: members)
                        self?.ratingKeptInApp(.refused)
                        self?.appendLog("Rating kept in the app: \(error.localizedDescription)")
                    }
                }
            }
        }
    }

    private func ratingKeptInApp(_ reason: CullRatingAppOnlyReason) {
        guard !ratingNoticeGiven else { return }
        ratingNoticeGiven = true
        reviewNotice = CullRatingWording.appOnly(reason)
    }

    /// Waits for rating writes to Photos (tests, and before reading them back).
    func ratingWritesFinished() async {
        await ratingWrites?.value
    }

    /// Reads ratings for a newly loaded source: Photos' own (iOS 27), then the app's record on top.
    func loadRatings(_ loaded: [CullItem], kind: CullSourceKind) async {
        var result: [CullContentID: Int] = [:]
        if kind == .photos {
            let library = ratingLibrary
            let identifiers = loaded.compactMap(\.assetIdentifier)
            let fromPhotos = await Task.detached(priority: .userInitiated) { library.stars(of: identifiers) }.value
            for item in loaded {
                if let identifier = item.assetIdentifier, let stars = fromPhotos[identifier], stars > 0 { result[item.id] = stars }
            }
        }
        let stored = ratingStore.values(for: loaded.flatMap(\.memberIDs))
        for item in loaded {
            guard let value = item.memberIDs.lazy.compactMap({ stored[$0] }).first else { continue }
            result[item.id] = value == 0 ? nil : value
        }
        ratings = result
    }

    /// After shots from a card were imported to Photos: their ratings go to the new Photos items (iOS 27, full
    /// access); otherwise they are kept in the app for those items. Returns a line for the import summary.
    func rateImportedShots(_ imported: [CullContentID: String]) async -> String? {
        var byStars: [Int: [String]] = [:]
        for (id, asset) in imported {
            let stars = rating(id)
            if stars > 0 { byStars[stars, default: []].append(asset) }
        }
        guard !byStars.isEmpty else { return nil }
        let count = byStars.values.reduce(0) { $0 + $1.count }
        guard ratingLibrary.supportsRatings, ratingLibrary.hasFullAccess else {
            for (stars, assets) in byStars { ratingStore.set(stars, for: assets.map(CullContentID.photosAsset)) }
            return nil
        }
        do {
            for (stars, assets) in byStars.sorted(by: { $0.key < $1.key }) {
                try await ratingLibrary.setStars(stars, identifiers: assets.sorted())
            }
            appendLog("Import: \(count) rated photos got their stars in Photos")
            return count == 1 ? "The photo you rated has its stars in Photos." : "\(count.formatted()) photos you rated have their stars in Photos."
        } catch {
            for (stars, assets) in byStars { ratingStore.set(stars, for: assets.map(CullContentID.photosAsset)) }
            appendLog("Import: ratings not written to Photos: \(error.localizedDescription)")
            return nil
        }
    }

    // MARK: Undo

    var canUndo: Bool { history.canUndo }
    var canRedo: Bool { history.canRedo }

    /// Offers the shell's Undo for the change just made, bound to exactly that change: the offer undoes
    /// nothing else, and is withdrawn as soon as the change is undone another way (in-view Undo, ⌘Z).
    func postUndo(_ title: String, center: UndoCenter = .shared) {
        guard let token = history.topID else { return }
        center.post(title) { [weak self] in _ = self?.undo(onlyIf: token) }
        postedUndo = (token, center.current?.id, center)
    }

    /// Undoes the change only while it is the latest one; false (nothing changed) otherwise.
    @discardableResult
    func undo(onlyIf token: Int) -> Bool {
        guard history.topID == token else { return false }
        undo()
        return true
    }

    /// Withdraws the shell's Undo offer once its change is no longer done.
    private func withdrawPostedUndoIfGone() {
        guard let posted = postedUndo, !history.isDone(posted.token) else { return }
        if let id = posted.actionID { posted.center.withdraw(id: id) }
        postedUndo = nil
    }

    func undo() {
        defer { withdrawPostedUndoIfGone() }
        guard let edit = history.undo() else { return }
        switch edit {
        case .decisions(let before, _): applyDecisions(before)
        case .bursts(let before, _): applyBurstEdits(before)
        case .favorites(let change):
            applyDecisions(change.decisionsBefore)
            applyFavorites(change.favoritesBefore)
        case .ratings(let before, _): applyRatings(before)
        }
        unfinishBurstsNoLongerStarted()
        appendLog("Undo: \(edit.label)")
    }

    func redo() {
        guard let edit = history.redo() else { return }
        switch edit {
        case .decisions(_, let after): applyDecisions(after)
        case .bursts(_, let after): applyBurstEdits(after)
        case .favorites(let change):
            applyDecisions(change.decisionsAfter)
            applyFavorites(change.favoritesAfter)
        case .ratings(_, let after): applyRatings(after)
        }
        appendLog("Redo: \(edit.label)")
    }

    // MARK: Manual merge / split

    func mergeWithPrevious(_ burst: CullBurstState) {
        merge(joining(burst, forward: false))
    }

    func mergeWithNext(_ burst: CullBurstState) {
        merge(joining(burst, forward: true))
    }

    /// The bursts that join the one before them when `burst` merges with its neighbour in the list (the
    /// previous or next shown burst): that neighbour or `burst`, and any single photos hidden between them
    /// ("Show single photos" off), so a merge never joins only a photo the list does not show.
    /// Empty when the list shows no neighbour on that side.
    private func joining(_ burst: CullBurstState, forward: Bool) -> [CullBurstState] {
        guard let index = bursts.firstIndex(where: { $0.id == burst.id }) else { return [] }
        let shown = Set(visibleBursts.map(\.id))
        if forward {
            guard let next = bursts[(index + 1)...].firstIndex(where: { shown.contains($0.id) }) else { return [] }
            return Array(bursts[(index + 1)...next])
        }
        guard let previous = bursts[..<index].lastIndex(where: { shown.contains($0.id) }) else { return [] }
        return Array(bursts[(previous + 1)...index])
    }

    private func merge(_ joining: [CullBurstState]) {
        guard !joining.isEmpty else { return }
        changeBurstEdits(joining.reduce(burstEdits) { BurstEditor.mergeWithPrevious($1.burst, edits: $0) })
    }

    /// Starts a new burst at `frame`.
    func split(_ burst: CullBurstState, before frame: CullContentID) {
        changeBurstEdits(BurstEditor.split(before: frame, in: burst.burst, edits: burstEdits))
    }

    func resetBurstEdits(_ burst: CullBurstState) {
        changeBurstEdits(BurstEditor.reset(burst.burst, edits: burstEdits))
    }

    func canMergeWithPrevious(_ burst: CullBurstState) -> Bool {
        !joining(burst, forward: false).isEmpty
    }

    func canMergeWithNext(_ burst: CullBurstState) -> Bool {
        !joining(burst, forward: true).isEmpty
    }

    private func changeBurstEdits(_ edits: BurstEdits) {
        guard edits != burstEdits else { return }
        history.record(.bursts(before: burstEdits, after: edits))
        applyBurstEdits(edits)
    }

    private func applyBurstEdits(_ edits: BurstEdits) {
        let selectedFrame = selectedBurstID
        burstEdits = edits
        burstEditStore.save(edits)
        regroup()
        if let selectedFrame { selectedBurstID = burst(selectedFrame)?.id ?? bursts.first?.id }
    }

    /// Ratings for applying picks in Photos, per asset (both assets of a separately added RAW + JPEG).
    func pickMarks() -> [CullContentID: CullPhotoMark] {
        var scores: [CullContentID: Double] = [:]
        for burst in bursts {
            for (id, rank) in burst.ranks { scores[id] = rank.score }
        }
        var marks = CullRatingPlanner.marks(bursts: bursts.map(\.frameIDs), scores: scores, decisions: decisions)
        // A rating you gave a photo yourself stays: Apply's 5 / 4 stars are only for photos you did not rate.
        for (id, _) in marks where rating(id) > 0 { marks[id]?.stars = 0 }
        return marks
    }

    func photoMarks() -> [String: CullPhotoMark] {
        let marks = pickMarks()
        var result: [String: CullPhotoMark] = [:]
        for (id, mark) in marks {
            for asset in item(id)?.allAssetIdentifiers ?? [] { result[asset] = mark }
        }
        return result
    }

    // MARK: Finding a frame in Apple Photos
    // There is no public API to open the Photos app at a given asset, so the app offers what it can do
    // honestly: put the photo in a small album, or copy its capture date for the Photos search.

    /// Adds the frame (every asset of it) to "Cull – Look at this". Needs Full library access.
    func putInLookAlbum(_ id: CullContentID) async -> String {
        guard let item = item(id), !item.allAssetIdentifiers.isEmpty else { return "Only photos from Apple Photos can be put in an album." }
        guard CullPhotosAccess.canUseAlbums else {
            return "Albums need full access to Photos (Settings › Photos Access & Saving)."
        }
        do {
            try await CullPhotosActions.addToAlbum(titled: CullPhotosActions.lookAtThisAlbumTitle, identifiers: item.allAssetIdentifiers)
            appendLog("Put \(item.name) in \"\(CullPhotosActions.lookAtThisAlbumTitle)\"")
            return "\(item.name) is in the album \"\(CullPhotosActions.lookAtThisAlbumTitle)\" (Photos > Albums)."
        } catch {
            return PlainError.line("Not added to the album. The photo is unchanged; try again.", detail: error.localizedDescription)
        }
    }

    /// Copies the capture date (searchable in Photos) and says which photo to look for.
    func copyFindDetails(_ id: CullContentID) -> String {
        guard let item = item(id), let date = item.captureDate else { return "This photo has no capture date." }
        let day = date.formatted(date: .long, time: .omitted)
        UIPasteboard.general.string = day
        return "Copied \"\(day)\": paste it into the Photos search, then look for \(item.name) at \(date.formatted(date: .omitted, time: .standard))."
    }

    // MARK: Explanations and anchors

    /// One or two sentences for keepers, a short reason for the others (see `CullExplainer`).
    func caption(for id: CullContentID) -> String? {
        guard let burst = burst(id), let rank = burst.ranks[id] else { return nil }
        // Second and third choices (and other kept frames) say what measurably sets them apart from the pick.
        if rank.why.stack == nil, burst.count > 1, burst.isReady, burst.picks.first.map({ $0 != id }) ?? true,
           let text = runnerUpCaptions(burst)[id] {
            return text
        }
        let items = self.items
        let index = self.itemIndex
        return CullExplainer.caption(why: rank.why, suggestion: rank.suggestion, decision: decision(id), selfName: item(id)?.name) { other in
            index[other].map { items[$0].name }
        }
    }

    func runnerUpCaptions(_ burst: CullBurstState) -> [CullContentID: String] {
        var dates: [CullContentID: Date] = [:]
        for id in burst.frameIDs {
            if let date = item(id)?.captureDate { dates[id] = date }
        }
        return CullRunnerUpExplainer.captions(frameIDs: burst.frameIDs, picks: burst.picks, decisions: decisions,
                                              analyses: analyses, ranks: burst.ranks, dates: dates, config: config)
    }

    // MARK: Whole bursts

    /// Every frame of the burst is marked reject.
    func isFullyRejected(_ burst: CullBurstState) -> Bool {
        CullWholeBurst.isFullyRejected(burst.frameIDs, decisions: decisions)
    }

    /// Visible bursts whose every frame is rejected.
    var fullyRejectedBurstCount: Int {
        CullWholeBurst.fullyRejectedCount(visibleBursts.map(\.frameIDs), decisions: decisions)
    }

    /// "Reject whole burst": every frame rejected in one undoable step. Non-destructive like any reject.
    /// Frames you kept and favorites are spared (as Keep Best and Keep 1 per Burst spare them): one tap
    /// never sends a photo you chose to Finish › Delete.
    func rejectWholeBurst(_ burst: CullBurstState) {
        let spared = Set(burst.frameIDs.filter { decision($0) == .keep || isFavorite($0) })
        let changes = CullWholeBurst.rejectAll(burst.frameIDs.filter { !spared.contains($0) })
        guard setDecisions(changes) else { return }
        appendLog("Rejected the whole burst (\(changes.count) of \(burst.count) frames)")
    }

    /// Reject Burst has something to do: a frame of a burst (two or more) that is neither rejected, kept nor a favorite.
    func canRejectWholeBurst(_ burst: CullBurstState) -> Bool {
        burst.count > 1 && burst.frameIDs.contains { decision($0) == .undecided && !isFavorite($0) }
    }

    /// The frames Reject Burst would mark rejected (all but those you kept and favorites).
    func wholeBurstRejectCount(_ burst: CullBurstState) -> Int {
        burst.frameIDs.filter { decision($0) != .keep && !isFavorite($0) }.count
    }

    /// Whether the explicit Delete path exists for this source (Photos, the app's Library, or a card
    /// with "Offer to delete rejects from cards" on).
    var canDeleteDirectly: Bool {
        switch sourceKind {
        case .photos?, .library?: return true
        // Cull never deletes from a card or folder (design rules §10); the Import tab owns that.
        case .folder?: return false
        case nil: return false
        }
    }

    /// The frame's eye / head position for head-locked zoom (nil when not reliable).
    func anchor(for id: CullContentID) -> CGPoint? {
        let eye = burst(id)?.ranks[id]?.eye
        guard let point = EyeClassifier.anchor(analyses[id]?.eye, state: eye, config: config) else { return nil }
        return CGPoint(x: point.x, y: point.y)
    }

    /// Keep picks and keep candidates, reject the rest (suggestions only for analysed frames). Frames
    /// you already decided are left as they are.
    /// What "Accept Suggestions" would change in this burst: how many frames it keeps and rejects.
    func acceptSuggestionsCounts(_ burst: CullBurstState) -> (keep: Int, reject: Int) {
        let changes = suggestedChanges(burst)
        let keep = changes.values.filter { $0 == .keep }.count
        let reject = changes.values.filter { $0 == .reject }.count
        return (keep, reject)
    }

    /// "Keep 3, Reject 9" for the Accept Suggestions button ("Nothing to accept" when it changes nothing).
    func acceptSuggestionsTitle(_ burst: CullBurstState) -> String {
        CullBulkWording.acceptButtonTitle(acceptSuggestionsCounts(burst), isReady: burst.isReady,
                                          yours: burst.frameIDs.filter { decisions[$0] == .keep }.count)
    }

    func hasSuggestionsToAccept(_ burst: CullBurstState) -> Bool {
        // Not from an older analysis: its suggestions may be the ones the update corrected.
        guard staleFrames.isEmpty || !burst.frameIDs.contains(where: staleFrames.contains) else { return false }
        let counts = acceptSuggestionsCounts(burst)
        return counts.keep + counts.reject > 0
    }

    func acceptSuggestions(_ burst: CullBurstState) {
        guard staleFrames.isEmpty || !burst.frameIDs.contains(where: staleFrames.contains) else { return }
        setDecisions(suggestedChanges(burst))
    }

    /// What Accept Suggestions changes. The only burst of its species is never rejected whole by a suggestion: its best
    /// frame is left for the person to decide (`RareSighting.guarded`). The person can still reject it themselves.
    private func suggestedChanges(_ burst: CullBurstState) -> [CullContentID: CullDecision] {
        let changes = CullBulkDecisions.acceptSuggestions(frameIDs: burst.frameIDs,
                                                          suggestions: burst.ranks.mapValues(\.suggestion),
                                                          decisions: decisions)
        guard loneSpeciesBursts.contains(burst.id) else { return changes }
        return RareSighting.guarded(changes, frameIDs: burst.frameIDs, decisions: decisions, best: burst.bestID)
    }

    /// What "Reject the Other N" would do in this burst: how many frames you kept yourself and how
    /// many undecided frames it would reject. `rest` is 0 when you kept nothing or nothing is left.
    func keepOnlyKeptCounts(_ burst: CullBurstState) -> (kept: Int, rest: Int) {
        let kept = burst.frameIDs.filter { decisions[$0] == .keep }.count
        let rest = CullBulkDecisions.keepOnlyKept(frameIDs: burst.frameIDs, decisions: decisions, favorites: favorites).count
        return (kept, rest)
    }

    /// Keeps only the frames you kept yourself: every undecided frame of the burst becomes reject
    /// (one undoable step). Favorites are left alone.
    func keepOnlyKept(_ burst: CullBurstState) {
        setDecisions(CullBulkDecisions.keepOnlyKept(frameIDs: burst.frameIDs, decisions: decisions, favorites: favorites))
    }

    /// Keep the undecided best picks, reject every other undecided analysed frame. Frames you kept (or
    /// rejected) yourself stay as they are.
    func rejectAllButPicks(_ burst: CullBurstState) {
        setDecisions(CullBulkDecisions.rejectRest(frameIDs: burst.frameIDs, picks: burst.picks,
                                                  suggestions: burst.ranks.mapValues(\.suggestion),
                                                  decisions: decisions))
    }

    /// "Blur is intentional": keeps the frame and exempts it from blur-based rejection (undoable).
    func setBlurIntentional(_ value: Bool, for id: CullContentID) {
        var edits = burstEdits
        if value { edits.intentionalBlur.insert(id) } else { edits.intentionalBlur.remove(id) }
        changeBurstEdits(edits)
        if value, let burst = burst(id),
           let sharpest = burst.frameIDs.filter({ $0 != id }).min(by: { (burst.ranks[$0]?.sharpnessRank ?? .max) < (burst.ranks[$1]?.sharpnessRank ?? .max) }) {
            recordPair(chosen: id, passed: sharpest, in: burst, decision: .blurIntentional)
        }
        if value { setDecision(.keep, for: id) }
    }

    /// "Treat as": the kind used for this burst's ranking and wording (nil = automatic). Undoable.
    func setSubjectKind(_ kind: SubjectKind?, for burst: CullBurstState) {
        var edits = burstEdits
        let detected = burst.kind?.source == .you ? nil : burst.kind?.kind
        edits.setSubjectKind(kind, for: burst.frameIDs)
        changeBurstEdits(edits)
        if let kind, TasteLearner.isEnabled() {
            TasteStore.shared.append(TasteExample(id: UUID().uuidString, date: Date(), kind: kind, decision: .kindCorrected,
                                                  weight: 0, chosen: [:], passed: [:], detectedKind: detected))
            showTasteNoticeOnce()
        }
        appendLog("Treat as: \(kind?.label ?? "automatic") for the group starting with \(item(burst.id)?.name ?? "?")")
    }

    // MARK: Your taste (numbers only, in a local file; see Taste.swift)

    /// The numbers recorded for a frame: its kind-gated features.
    func tasteFeatures(_ id: CullContentID, in burst: CullBurstState) -> [String: Double]? {
        guard let analysis = analyses[id] else { return nil }
        let gated = analysis.gated(for: burst.kind, config: config.kinds)
        return TasteFeature.extract(gated, eye: burst.ranks[id]?.eye, kind: burst.kind?.kind, config: config)
    }

    func recordPair(chosen: CullContentID, passed: CullContentID, in burst: CullBurstState, decision: TasteDecision) {
        guard TasteLearner.isEnabled(), chosen != passed, let kind = burst.kind?.kind,
              let a = tasteFeatures(chosen, in: burst), let b = tasteFeatures(passed, in: burst) else { return }
        let difference = (burst.ranks[chosen]?.why.unlearnedScore ?? burst.ranks[chosen]?.score)
            .flatMap { c in (burst.ranks[passed]?.why.unlearnedScore ?? burst.ranks[passed]?.score).map { c - $0 } }
        TasteStore.shared.append(.pair(kind: kind, decision: decision, chosen: a, passed: b, scoreDifference: difference))
        showTasteNoticeOnce()
    }

    /// The frame the app ranks highest after `id` among the burst's other frames (not rejected by you).
    private func runnerUp(to id: CullContentID, in burst: CullBurstState) -> CullContentID? {
        burst.frameIDs.filter { $0 != id && decision($0) != .reject && burst.ranks[$0] != nil }
            .max { (burst.ranks[$0]?.score ?? -10) < (burst.ranks[$1]?.score ?? -10) }
    }

    private func recordTaste(decision: CullDecision, for id: CullContentID) {
        guard let burst = burst(id), burst.count > 1, burst.isReady, burst.stack == nil,
              let pick = burst.picks.first, let suggestion = burst.ranks[id]?.suggestion else { return }
        let suggestedKeep = suggestion == .best || suggestion == .keep
        switch decision {
        case .keep where id != pick && suggestion != .best:
            recordPair(chosen: id, passed: pick, in: burst, decision: .keptOverPick)
        case .keep where id == pick:
            if let other = runnerUp(to: id, in: burst) { recordPair(chosen: id, passed: other, in: burst, decision: .agreed) }
        case .reject where id == pick:
            if let other = runnerUp(to: id, in: burst) { recordPair(chosen: other, passed: id, in: burst, decision: .rejectedPick) }
        case .reject where !suggestedKeep:
            recordPair(chosen: pick, passed: id, in: burst, decision: .agreed)
        default:
            break
        }
    }

    private func recordFavoriteTaste(_ id: CullContentID) {
        guard let burst = burst(id), burst.count > 1, burst.isReady, burst.stack == nil, let pick = burst.picks.first else { return }
        if id != pick {
            recordPair(chosen: id, passed: pick, in: burst, decision: .favorite)
        } else if let other = runnerUp(to: id, in: burst) {
            recordPair(chosen: id, passed: other, in: burst, decision: .agreed)
        }
    }

    private func showTasteNoticeOnce() {
        let defaults = UserDefaults.standard
        guard !defaults.bool(forKey: TasteLearner.noticeKey) else { return }
        defaults.set(true, forKey: TasteLearner.noticeKey)
        message = "Your choices are now remembered on this device (numbers only) to learn your taste. Cull Settings › Your taste shows what was learned and can reset it."
    }

    func subjectKindOverride(_ burst: CullBurstState) -> SubjectKind? {
        burstEdits.subjectKind(for: burst.frameIDs)
    }

    func isBlurIntentional(_ id: CullContentID) -> Bool {
        burstEdits.intentionalBlur.contains(id)
    }

    /// "Reject all but picks" or "Reject the rest (keeps your 3 manual keeps)".
    func rejectRestTitle(_ burst: CullBurstState) -> String {
        CullBulkDecisions.rejectRestTitle(manualKeeps: CullBulkDecisions.manualKeeps(frameIDs: burst.frameIDs, picks: burst.picks, decisions: decisions))
    }

    /// What a frame shows (your decision first, then the suggestion).
    func mark(_ id: CullContentID) -> CullFrameMark {
        CullFrameMark.of(suggestion: burst(id)?.ranks[id]?.suggestion, decision: decision(id))
    }

    /// The next burst (after `current`, in list order) that still needs review; nil when none.
    /// The list as shown first (its filter and species order), so Next goes where the list and the chevrons
    /// (`adjacentBurst`) go; the other bursts only when the filter has none left to review.
    func nextBurstNeedingReview(after current: CullContentID?) -> CullContentID? {
        nextBurstNeedingReview(in: filteredBursts, after: current) ?? nextBurstNeedingReview(in: visibleBursts, after: current)
    }

    private func nextBurstNeedingReview(in list: [CullBurstState], after current: CullContentID?) -> CullContentID? {
        var start = current.flatMap { id in list.firstIndex { $0.id == id } }.map { $0 + 1 }
        if start == nil, let current, let position = bursts.firstIndex(where: { $0.id == current }) {
            // The burst on screen is not in this list (it left Needs Review once decided): start after it in
            // the session's order, not at the top.
            let later = Set(bursts[(position + 1)...].map(\.id))
            start = list.firstIndex { later.contains($0.id) } ?? list.count
        }
        let from = min(start ?? 0, list.count)
        let ordered = Array(list[from...]) + Array(list[..<from])
        return ordered.first { needsReview($0) && $0.id != current }?.id
    }

    func adjacentBurst(to current: CullContentID?, offset: Int) -> CullContentID? {
        let list = filteredBursts
        guard !list.isEmpty else { return nil }
        guard let current else { return list.first?.id }
        guard let index = list.firstIndex(where: { $0.id == current }) else {
            // The burst on screen has left the filtered list (decided under Needs Review): its neighbour in the
            // session's order, not the first burst.
            guard !groupsBySpecies, offset != 0, let position = bursts.firstIndex(where: { $0.id == current }) else { return list.first?.id }
            let shown = Set(list.map(\.id))
            return offset > 0
                ? bursts[(position + 1)...].first { shown.contains($0.id) }?.id
                : bursts[..<position].last { shown.contains($0.id) }?.id
        }
        let target = index + offset
        return list.indices.contains(target) ? list[target].id : nil
    }

    // MARK: After actions

    /// Drops deleted (or moved) shots from the session; deleted shots' decisions are forgotten.
    func removeItems(_ ids: [CullContentID], forgetDecisions: Bool = true) {
        let gone = Set(ids)
        guard !gone.isEmpty else { return }
        // The open burst is named by its first frame: when that frame goes, the review stays on what is left of
        // the burst (or the next one), not the first burst of the session.
        if let selected = selectedBurstID, gone.contains(selected),
           let position = bursts.firstIndex(where: { $0.id == selected }) {
            selectedBurstID = bursts[position...].lazy.compactMap { $0.frameIDs.first { !gone.contains($0) } }.first
                ?? bursts[..<position].reversed().lazy.compactMap { $0.frameIDs.first { !gone.contains($0) } }.first
        }
        history.clear()
        withdrawPostedUndoIfGone()
        for id in ids {
            if forgetDecisions, let item = item(id) { decisionStore.forget(item.memberIDs) }
            decisions[id] = nil
            favorites.remove(id)
            analyses[id] = nil
            failures[id] = nil
        }
        items.removeAll { gone.contains($0.id) }
        setScope(scopedItems.filter { !gone.contains($0.id) })
        cameraCounts = CullCameraFilter.counts(items)
        itemIndex = Dictionary(items.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { first, _ in first })
        progressTotal = scopedItems.count
        progressDone = min(progressDone, scopedItems.count)
        regroup()
    }

    @ObservationIgnored private var holdsIdleTimer = false
    @ObservationIgnored private let idleTimerOwner = "cull-analysis-" + UUID().uuidString

    /// Keeps the screen on while analysing (only undoes what it did itself).
    private func keepAwake(_ on: Bool) {
        if on && !holdsIdleTimer {
            holdsIdleTimer = true
            KeepAwake.hold(idleTimerOwner)
        } else if !on && holdsIdleTimer {
            holdsIdleTimer = false
            // Never lets the screen lock while an import still keeps it on.
            KeepAwake.release(idleTimerOwner)
        }
    }

    // MARK: Log

    func appendLog(_ line: String) {
        let stamp = Date().formatted(date: .omitted, time: .standard)
        log.append("\(stamp) \(line)")
        if log.count > 2000 { log.removeFirst(log.count - 2000) }
    }

    func clearLog() {
        log = []
    }

    private func logSummary() {
        var methods: [SubjectMethod: Int] = [:]
        var low = 0
        var faces = 0
        var aesthetics = 0
        var eyeSources: [EyeSource: Int] = [:]
        for analysis in analyses.values {
            methods[analysis.subjectMethod, default: 0] += 1
            if let eye = analysis.eye { eyeSources[eye.source, default: 0] += 1 }
            if analysis.lowConfidence { low += 1 }
            if analysis.faceCount > 0 { faces += 1 }
            if analysis.aesthetics != nil { aesthetics += 1 }
        }
        appendLog("Eye evidence: face \(eyeSources[.face] ?? 0), cat/dog pose \(eyeSources[.animalPose] ?? 0), blob heuristic \(eyeSources[.blob] ?? 0)")
        appendLog("Subject found by mask: \(methods[.foregroundMask] ?? 0), animal pose: \(methods[.animalPose] ?? 0), saliency: \(methods[.saliency] ?? 0), centre fallback: \(methods[.centre] ?? 0); small previews: \(low); with faces: \(faces); aesthetics scored: \(aesthetics)")
        appendLog("\(bursts.count) bursts (\(bursts.filter { $0.count > 1 }.count) with several frames)")
        var millis: [String: [Double]] = [:]
        for analysis in analyses.values {
            for (name, value) in analysis.assessorMillis ?? [:] { millis[name, default: []].append(value) }
        }
        if !millis.isEmpty {
            appendLog("Analysis time per photo (mean ms): " + millis.keys.sorted().map { name in
                let values = millis[name] ?? []
                return String(format: "%@ %.0f (%d photos)", name, values.reduce(0, +) / Double(max(1, values.count)), values.count)
            }.joined(separator: ", "))
        }
        let warm = AssessmentModels.shared.lastWarmUp
        if !warm.isEmpty {
            appendLog("Model warm-up: " + warm.keys.sorted().map { key in
                (warm[key] ?? nil).map { String(format: "%@ %.0f ms", key, $0) } ?? "\(key) not available"
            }.joined(separator: ", "))
        }
        for model in AssessmentModels.shared.models where !model.isAvailable || model.failure != nil {
            appendLog("Assessment model \(model.info.title): \(model.failure ?? "not in this build"); its signal is left out")
        }
        var kinds: [SubjectKind: Int] = [:]
        for burst in bursts { if let kind = burst.kind?.kind { kinds[kind, default: 0] += 1 } }
        appendLog("Groups by subject: " + SubjectKind.allCases.map { "\($0.label) \(kinds[$0] ?? 0)" }.joined(separator: ", ")
                  + "; head / eye logic only for people and animals")
    }
}

// MARK: - Reviewed earlier

/// Hooks for the burst list and the review: bursts decided on in an earlier session are not offered as
/// new to review; they can be opened again.
extension CullSessionModel {
    /// Every frame was decided on before this session, and the person has not opened it again.
    func isReviewedEarlier(_ burst: CullBurstState) -> Bool {
        CullReviewedEarlier.isReviewedEarlier(frameIDs: burst.frameIDs, earlier: reviewedEarlier, reopened: reopenedFrames)
    }

    var reviewedEarlierBursts: [CullBurstState] {
        visibleBursts.filter { isReviewedEarlier($0) }
    }

    /// "Review Again": the burst is offered like a new one (its decisions stay).
    func reopen(_ burst: CullBurstState) {
        reopenedFrames.formUnion(burst.frameIDs)
        finishedFrames.subtract(burst.frameIDs)
    }

    /// Every reviewed-earlier burst of the source, again.
    func reopenAllReviewedEarlier() {
        reopenedFrames.formUnion(reviewedEarlier)
    }

    /// The person is done with a burst and left some frames undecided (e.g. kept the best and moved
    /// on): recorded, so opening the source again shows it as reviewed earlier, not as new.
    func finishBurst(_ burst: CullBurstState) {
        let undecided = burst.frameIDs.filter { decision($0) == .undecided }
        finishedFrames.formUnion(burst.frameIDs)
        guard !undecided.isEmpty, let history = decisionStore.reviewHistory else { return }
        let members = undecided.flatMap { item($0)?.memberIDs ?? [$0] }
        history.recordReviewed(members)
        recordedReviewed.formUnion(members)
    }

    /// After an undo: a burst finished by leaving it once decided is new again when the undo left it with no
    /// decision (Keep one frame, Next Burst, Undo: the burst needs review again, as before the keep).
    func unfinishBurstsNoLongerStarted() {
        guard !finishedFrames.isEmpty else { return }
        for burst in bursts where burst.frameIDs.contains(where: { finishedFrames.contains($0) })
            && !CullReviewedEarlier.wasStarted(decisions: burst.frameIDs.map { decision($0) }) {
            finishedFrames.subtract(burst.frameIDs)
            // The "reviewed" lines `finishBurst` wrote for its undecided frames are taken back too.
            let members = burst.frameIDs.flatMap { item($0)?.memberIDs ?? [$0] }.filter { recordedReviewed.contains($0) }
            guard !members.isEmpty else { continue }
            recordedReviewed.subtract(members)
            decisionStore.reviewHistory?.record(.undecided, for: members)
        }
    }

    /// Leaving a burst for the next one: it counts as finished only if at least one of its frames
    /// was decided. A burst that was only looked at stays new.
    func finishBurstIfStarted(_ id: CullContentID?) {
        guard let id, let burst = burst(id) else { return }
        guard CullReviewedEarlier.wasStarted(decisions: burst.frameIDs.map { decision($0) }) else { return }
        finishBurst(burst)
    }
}

extension CullSessionModel {
    /// Screenshot mode only (sample data): the burst list header in a given state of the analysis, without
    /// analysing anything.
    func showSampleProgress(analysing: Bool, checkingSaved: Bool = false, done: Int = 0, total: Int = 0,
                            saved: Int = 0, failed: Int = 0, cameras: [CullCameraCount] = []) {
        guard SampleMode.isActive else { return }
        if !cameras.isEmpty { cameraCounts = cameras }
        phase = analysing ? .analysing : .finished
        message = nil
        checkingSavedAnalysis = checkingSaved
        savedAnalysedCount = saved
        progressDone = done
        progressTotal = total
        failures = Dictionary((0..<failed).map {
            (CullContentID(rawValue: "sample-failed-\($0)"), "Could not be read")
        }, uniquingKeysWith: { first, _ in first })
    }
}


// MARK: - Species (animals and plants)

extension CullSessionModel {
    struct SpeciesTarget {
        let item: CullItem
        /// The subject box when the analysis found a real subject; nil means the whole frame.
        let box: NormRect?
        let kind: SubjectKind
        let burst: CullContentID
    }

    /// Species lines are shown when the setting is on; in screenshot mode without a model, canned lines stand in.
    var showsSpecies: Bool {
        speciesEnabled() || (SampleMode.isActive && !speciesIdentifier.isAvailable)
    }

    /// "Probably a red fox (Vulpes vulpes)": the clearest result among the frames of the burst. The rest of the
    /// burst reuses it. nil when the setting is off or nothing was identified.
    func speciesLine(for burst: CullBurstState) -> String? {
        guard showsSpecies else { return nil }
        if let text = guardedSpeciesText(for: burst) { return text }
        guard SampleMode.isActive, !speciesIdentifier.isAvailable,
              let kind = burst.kind?.kind, kind == .animal || kind == .plant else { return nil }
        return SpeciesSample.line(kind: kind, wildlife: nil, seed: burst.id.rawValue)
    }

    /// The best one or two frames of every animal or plant burst that has no result yet (`limit`: stop after that many,
    /// for a cheap "is there any").
    func speciesTargets(limit: Int = .max) -> [SpeciesTarget] {
        var result: [SpeciesTarget] = []
        for burst in bursts where !speciesTried.contains(burst.id) {
            guard let kind = burst.kind?.kind else { continue }
            guard SpeciesPass.needsIdentifying(kind: kind, existing: burst.frameIDs.map { analyses[$0]?.species }),
                  speciesPassAllowed(burst) else { continue }
            let scores = burst.frameIDs.compactMap { id -> (id: CullContentID, score: Double)? in
                guard let rank = burst.ranks[id], rank.suggestion != .failed, analyses[id] != nil else { return nil }
                return (id: id, score: rank.score)
            }
            for id in SpeciesPass.frames(scores: scores) {
                guard let frame = item(id), let analysis = analyses[id], !frameIsPerson(analysis, in: burst) else { continue }
                let box: NormRect? = analysis.subjectMethod == .centre ? nil : analysis.subjectBox
                result.append(SpeciesTarget(item: frame, box: box, kind: kind, burst: burst.id))
                if result.count >= limit { return result }
            }
        }
        return result
    }

    /// Results are written to `analyses` (one screen update each time) this many at a time.
    static let speciesWriteBatch = 10

    /// Identifies the frames from `speciesTargets()` one at a time on the identifier's own queue, and keeps each result
    /// with the frame's saved analysis. Prepares the model first as its own step ("Preparing species model…").
    /// Stops early (results so far are kept) when the run is cancelled or replaced, the app goes to the background,
    /// memory is short or the device is hot.
    func identifySpecies(source: CullSource, generation: Int) async {
        guard speciesEnabled(), speciesIdentifier.isAvailable, !appInBackground() else { return }
        let targets = speciesTargets()
        guard !targets.isEmpty else {
            speciesHeld = .none
            return
        }
        AnalysisMemoryPressure.shared.startListening()
        let hold = currentSpeciesHold()
        speciesIgnoreMemoryOnce = false
        speciesHeld = hold
        guard hold == .none else {
            appendLog("Species identification waits (\(hold))")
            return
        }
        speciesIdentifier.beginPass()
        defer { speciesIdentifier.endPass() }
        // First use: unpack, check and compile (once per model version), then load. Its own step, cancellable.
        speciesPreparing = true
        let problem = await speciesIdentifier.prepareInBackground()
        speciesPreparing = false
        if Task.isCancelled || generation != runGeneration || self.source !== source || problem == "cancelled" { return }
        if let problem {
            // Not again in this run (that would loop); the next pass (Try Again, Resume) tries once more.
            let bursts = Set(targets.map(\.burst))
            speciesTried.formUnion(bursts)
            speciesFailed.formUnion(bursts)
            speciesHeld = .unavailable(problem)
            appendLog("Species model not ready: \(problem)")
            return
        }
        let passStarted = Date()
        appendLog("Identifying animals and plants in \(targets.count) frames")
        speciesDone = 0
        speciesTotal = targets.count
        var writes: [(CullItem, SpeciesEvidence)] = []
        func flush() {
            guard !writes.isEmpty else { return }
            for (item, evidence) in writes {
                guard var analysis = analyses[item.id] else { continue }
                analysis.species = evidence
                analyses[item.id] = analysis
                cache.store(analysis, forKey: item.analysisKey)
            }
            writes = []
            cache.flush()
        }
        // Whatever happens here (a failure, a slow first start of the model, a stop) only the species lines are
        // affected: the bursts were grouped before this started and are grouped again when it ends.
        defer {
            // Results already identified are kept also when the run was paused or stopped meanwhile (the
            // generation changed): they belong to this source, and their bursts are marked as tried.
            if self.source === source { flush() }
            if generation == runGeneration { endSpeciesProgress() }
        }
        var done = 0
        for target in targets {
            if Task.isCancelled || generation != runGeneration || self.source !== source { return }
            // In the background nothing more is identified; the rest waits for the next pass.
            if appInBackground() {
                appendLog("Species identification stopped: app in the background (\(done) of \(targets.count) done)")
                break
            }
            // Memory was short since this pass started: stop here and let the model go (results so far are kept;
            // the rest is identified next time).
            guard SpeciesRunGate.mayContinue(runningFor: Date().timeIntervalSince(passStarted),
                                             secondsSinceMemoryWarning: secondsSinceMemoryWarning()) else {
                speciesHeld = .memory
                speciesIdentifier.unloadInBackground()
                appendLog("Species identification stopped: memory warning (\(done) of \(targets.count) done)")
                break
            }
            switch SpeciesRunGate.heat(thermalState(), lowPower: lowPowerMode()) {
            case .stop:
                speciesHeld = .heat
                appendLog("Species identification stopped: device hot (\(done) of \(targets.count) done)")
                return
            case .slow:
                try? await Task.sleep(nanoseconds: UInt64(SpeciesRunGate.slowPauseSeconds * 1_000_000_000))
                if Task.isCancelled || generation != runGeneration || self.source !== source { return }
            case .go:
                break
            }
            speciesTried.insert(target.burst)
            ActivityCenter.shared.update(.cullAnalysis, instance: activityInstance, verb: "Identifying wildlife", done: done, total: targets.count, detail: sourceTitle)
            speciesDone = done
            done += 1
            if done % Self.speciesWriteBatch == 0 { flush() }
            // Another screen is identifying this photo now: its result reaches the saved analysis.
            let key = target.item.analysisKey
            guard speciesIdentifier.claim(key) else { continue }
            defer { speciesIdentifier.release(key) }
            guard let loaded = try? await source.image(for: target.item, maxPixelSize: 1024, purpose: .analysis) else { continue }
            if Task.isCancelled || generation != runGeneration || self.source !== source {
                speciesTried.remove(target.burst)
                return
            }
            guard let evidence = await speciesIdentifier.evidenceInBackground(loaded.image, subject: target.box, kind: target.kind) else {
                // The model gave no answer (it failed; "nothing identified" is still a result): try this burst again
                // in a later pass, not in this one (that could loop).
                speciesFailed.insert(target.burst)
                if Task.isCancelled { return }
                continue
            }
            guard generation == runGeneration, self.source === source else { continue }
            writes.append((target.item, evidence))
        }
    }

    /// What holds the species pass now: the screen's own rule (`speciesHold`), then a recent memory warning (which
    /// `ignoreMemoryOnce` skips once: the person tapped Try Again) or too little memory left for the app.
    func currentSpeciesHold() -> SpeciesRunGate.Hold {
        let custom = speciesHold()
        if custom != .none { return custom }
        if SpeciesRunGate.heat(thermalState(), lowPower: lowPowerMode()) == .stop { return .heat }
        return SpeciesRunGate.hold(otherAnalysisRunning: false, importRunning: false,
                                   secondsSinceMemoryWarning: speciesIgnoreMemoryOnce ? nil : secondsSinceMemoryWarning(),
                                   availableMemory: availableMemory())
    }

    /// Identifies what is left now, when nothing else runs (the Wildlife Log's Identify Species and Try Again). Bursts
    /// whose identification failed earlier are tried again. `afterMemoryWarning`: the person asked again after a stop,
    /// so a recent warning does not hold it once.
    func identifyRemainingSpecies(afterMemoryWarning: Bool = false) {
        guard !isRunning else { return }
        speciesIgnoreMemoryOnce = afterMemoryWarning
        speciesTried = []
        speciesFailed = []
        speciesHeld = .none
        // The flag is used up by the pass itself (it starts a moment later), or here when nothing starts.
        if !ensureAnalysed(continuing: false) { speciesIgnoreMemoryOnce = false }
    }

    /// Bursts whose identification failed in this session get another try in the next pass (Resume, back in front).
    func releaseFailedSpecies() {
        speciesTried.subtract(speciesFailed)
        speciesFailed = []
    }

    /// The species pass is not running (any more): the header stops mentioning it.
    func endSpeciesProgress() {
        speciesDone = 0
        speciesTotal = 0
    }
}
