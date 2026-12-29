import SwiftUI
import UIKit
import Observation
#if canImport(ImageCaptureCore)
import ImageCaptureCore
#endif

/// Thread-safe stop flag read by the import engine off the main actor, with who asked to stop.
final class ImportCancelFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false
    private var request: ImportStopRequest?
    var isSet: Bool {
        lock.lock()
        defer { lock.unlock() }
        return value
    }
    /// Who asked to stop (the first request wins).
    var stopRequest: ImportStopRequest? {
        lock.lock()
        defer { lock.unlock() }
        return request
    }
    func set(_ newValue: Bool) {
        lock.lock()
        value = newValue
        if !newValue { request = nil }
        lock.unlock()
    }
    func stop(_ by: ImportStopRequest) {
        lock.lock()
        value = true
        if request == nil { request = by }
        lock.unlock()
    }
}

/// Import tapped while the card is still being checked against Photos starts when the check ends, and
/// only for what it was tapped for. Pure.
enum ImportDeferredStart: Equatable {
    case start
    /// Another card was opened during the wait: Import was not tapped for it.
    case otherCardOpened
    /// The photos you picked turned out to be in Photos already (the check hid them). An empty
    /// selection means "everything shown", which nobody asked for.
    case pickedAlreadyInPhotos

    static let pickedAlreadyInPhotosMessage = "The photos you picked are already in Photos. Nothing was imported."

    static func decide(tappedSourceID: String, currentSourceID: String?, pickedSome: Bool, selectionNowEmpty: Bool) -> ImportDeferredStart {
        guard currentSourceID == tappedSourceID else { return .otherCardOpened }
        if pickedSome && selectionNowEmpty { return .pickedAlreadyInPhotos }
        return .start
    }
}

/// Every journal, read: the unfinished imports and what to say about finished ones not fully recorded.
struct ImportJournalScan: Sendable {
    var unfinished: [ImportSessionState] = []
    var message: String?
}

/// What `ImporterModel.start()` reads off the main thread.
struct ImportStartupLoad: Sendable {
    var journals = ImportJournalScan()
    /// Staged copies no record referred to, moved to Files.
    var recovered = 0
    /// The saved Photos index; nil without full access to Photos.
    var indexRecords: [LibraryAssetRecord]?
}

struct ImportSourceEntry: Identifiable {
    let id: String
    let name: String
    let kindLabel: String
    let source: ImportSource
}

/// State of the Import tab. Lives in AppModel for the app's lifetime, so an import keeps running while
/// the user looks at other tabs.
@MainActor
@Observable
final class ImporterModel {
    enum Phase: Equatable {
        case noSource
        case listing(String)
        case browsing
        case importing
        case finished
    }

    // Sources
    var sources: [ImportSourceEntry] = []
    /// Cards and folders whose import options (with the destination) were shown once; after that,
    /// Import starts at once. A remembered "delete from the card" still asks after every import.
    var optionsShownFor: Set<String> = []

    /// Whether Import should show the options first (the first import of each card or folder).
    var needsOptionsFirst: Bool {
        guard let id = currentSourceID else { return true }
        return !optionsShownFor.contains(id)
    }
    var currentSourceID: String?
    var deviceAuthorization = ""
    /// Camera access (which iOS uses for reading cards and cameras on a cable) was refused.
    var cardReadingIsOff: Bool { DeviceBrowserService.isOff(deviceAuthorization) }
    var rememberedFolderName: String?

    // Items
    var phase: Phase = .noSource
    var items: [ImportItem] = [] { didSet { rebuildIndex() } }
    @ObservationIgnored private(set) var itemByID: [String: ImportItem] = [:]
    var importedReasons: [String: ImportedReason] = [:]
    /// Files rejected in Cull earlier (or the unjudged partner of a rejected RAW or JPEG) that are not
    /// in Photos: not new, left out of the default import, importable with "Import Rejected Too".
    var rejectedEarlierIDs: Set<String> = []
    /// What was decided in Cull, per file (replaceable in tests).
    @ObservationIgnored var reviewHistory: ReviewHistoryStore = .shared
    var fieldJPEGIDs: Set<String> = []
    var enrichProgress: (done: Int, total: Int)?
    /// Items whose date is still being read (their duplicate check may change).
    var pendingEnrichIDs: Set<String> = []
    /// Running counts for the top of the grid, updated with every batch and check.
    var scanCounts = ImportScanCounts()
    /// Extra "already imported" sources (screenshot mode's sample data only).
    @ObservationIgnored var extraProviders: [ImportedItemProvider] = []
    @ObservationIgnored private var scanToken = UUID()
    @ObservationIgnored private var enrichDone = 0
    @ObservationIgnored private var cachedCheckerDestination: ImportDestinationKind?
    @ObservationIgnored private var cachedChecker: ImportedChecker? {
        didSet { if cachedChecker == nil { fieldJPEGProvider = nil } }
    }
    @ObservationIgnored private var fieldJPEGProvider: PhotoLinkProvider?

    // Browsing
    var filter = ImportFilter() { didSet { if filter != oldValue { applyFilter() } } }
    var visible: [ImportItem] = []
    @ObservationIgnored private(set) var visibleIndexByID: [String: Int] = [:]
    var sections: [ImportSection] = []
    var zoomLevel: Int = UserDefaults.standard.object(forKey: "importer.zoom") as? Int ?? 1 {
        didSet {
            UserDefaults.standard.set(zoomLevel, forKey: "importer.zoom")
            if ImportSections.grouping(forZoomLevel: zoomLevel) != ImportSections.grouping(forZoomLevel: oldValue) {
                regroup()
            }
        }
    }
    var isSelecting = false
    var selection: Set<String> = []
    var focusedID: String?
    /// Bumped whenever the grid's content (not just selection) changes.
    var contentVersion = 0
    var selectionVersion = 0

    // Options and running
    var options = ImportOptions.load() { didSet { if options != oldValue { options.save() } } }
    var progress = ImportProgressSnapshot()
    var summary: ImportRunSummary?
    var session: ImportSessionState?
    var pendingResume: ImportSessionState?
    /// Every unfinished import (newest first). Each keeps its own record and copies; starting another
    /// import never touches them (finding 3).
    var unfinishedSessions: [ImportSessionState] = []
    /// Moved-card checks that did not prove the same card (session id + candidate id), so they are not repeated every few seconds.
    /// When each folder was last found not to be (or not proven to be) a session's moved card. It is
    /// looked at again after `ImportCardRematch.recheckAfter` (outside review #23: a card checked once
    /// while still mounting, or before its files were back, was never looked at again in that launch).
    @ObservationIgnored private var movedCardChecked: [String: Date] = [:]
    /// Card reading ended with items not copied off the card (finding 1): the card must be kept.
    var cardKeepWarning: String?
    /// Delete from card: files checked so far (each is read again before it is deleted).
    var deleteChecking: (done: Int, total: Int)?
    var message: String?
    /// Why the open card could not be read (the grid then says so, with Read Again).
    var listFailure: String?
    /// The card being read again by itself (an unfinished import continues once it is read): the reading
    /// line says so, and Stop ends it.
    var readingAgainByItself = false
    /// The card whose reading the person stopped: its list is incomplete, and it is not read again by
    /// itself until they read it again (Read Again, Try Again, choosing it).
    var readingStoppedSourceID: String?
    /// Why Resume did not start, or that it waits for the card to be read (shown in the panel).
    var resumeNote: String?
    /// The running import's Details are open (kept here so the scrolling header keeps it).
    var showsRunDetails = false
    /// The status card asks to confirm Discard or Delete from the card (the screen presents it).
    var asksToDiscard = false
    /// More › End Import… asks first (the screen presents it).
    var asksToEnd = false
    /// The Missing Photos screen: opened by a button on the screen, presented from its root.
    let missingPhotosGate = SheetGate()
    /// The card the Missing Photos screen shows.
    var missingPhotosShownSourceID: String?
    /// Cards whose "Different card connected" screen was answered with Open (per connection).
    var differentCardDismissed: Set<String> = []
    /// Why things on the card were left out, counted when the import starts (Nothing New).
    @ObservationIgnored var runExclusions: (sessionID: String, exclusions: ImportExclusions)?
    /// The start sheet (spec 2.2) for this source, when a checked card has new photos.
    var startSheetSourceID: String?
    /// A trusted card's automatic start (ImportAutoStart.swift).
    var autoImportState = AutoImportState()
    /// Sources whose start sheet was shown in this connection (shown once per connection).
    @ObservationIgnored private var startSheetShownFor: Set<String> = []
    /// The options were changed by hand for the open card (remembered choices no longer applied).
    @ObservationIgnored var optionsTouched = false
    /// The choices last used with the open card, when there are any (the sheet says "Last Used").
    var rememberedChoices: RememberedImportChoices?
    /// Pause and End Import… (kept across launches: a paused or ended import is not continued by itself).
    @ObservationIgnored let marks = ImportSessionMarks()
    /// Bumped when a mark changes (the screens read it).
    var marksVersion = 0
    /// Session totals of the running import: photos in the session, and done before this run.
    var runSessionTotal = 0
    /// Files of the session (a pair is 2), and files done before this run (Details counts files).
    var runFilesTotal = 0
    var runFilesBaseline = 0
    var runBaseline = 0
    /// The running import's counts, straight from its journal (nil before the first progress, and in
    /// screenshot mode). Every number the running screens show comes from here.
    private(set) var liveCounts: ImportJournalCounts?
    @ObservationIgnored private var lastSnapshotSequence = 0
    /// When the number of photos in Photos last changed during this run (for "Photos is slow").
    @ObservationIgnored private var lastAddedChange = Date()
    @ObservationIgnored private var lastAddedSeen = -1
    @ObservationIgnored private var slowWatcher: Task<Void, Never>?
    /// Photos has not taken anything for a long time while photos wait for it.
    private(set) var photosIsSlow = false
    var runStartedAt: Date?
    /// Time left of the running import (`TimeEstimate`).
    @ObservationIgnored private var timeEstimate = ImportStageTimeLeft()
    var timeLeftText = "Estimating\u{2026}"
    /// The last run's duration (for "Took 11 min").
    var lastRunSeconds: Double?
    /// Local notifications when an import ends while the app is not in front (F1).
    @ObservationIgnored var notifier: ImportNotifying = ImportNotifier.shared
    var asksToDeleteFromCard = false
    /// Files left out of "Delete from card" because their imported copy is gone or changed (file id ->
    /// reason), found right before the confirmation, so its count is what will really be deleted.
    var keptOnCard: [String: String] = [:]
    /// The session `keptOnCard` was found for (another session's files are never left out by it).
    @ObservationIgnored private var keptOnCardSessionID: String?
    /// "Add Anyway": items that may already be in Photos are added on purpose (asked first).
    var asksToAddUncertain = false
    /// Resume was tapped while the card was still being read: it starts once it is.
    @ObservationIgnored private var resumeAfterListing: String?
    /// Imports of other cards waiting for the running one (each starts by itself in turn).
    var queuedImports: [QueuedImport] = []
    var deleteReport: ImportDeleteReport?
    /// Past imports, newest first (persisted).
    var history: [ImportHistoryEntry] = []
    /// The report sheet to show (an import stopped or had problems).
    var report: ImportHistoryEntry?
    /// Time remaining and speed for the progress card (nil until there is enough data).
    var eta: ImportETA?
    /// Every file of the running import is off the card (adding to Photos goes on). That is about this
    /// run's reading only: "you can remove the card" is decided by `cardRemovalVerdict`, over every
    /// session of the card.
    var cardFinished = false
    /// The running session as the engine last journaled it (newer than `session` during a run).
    private var liveJournal: ImportSessionState?
    /// Why the running import copies one item at a time (not enough free space), if it does.
    var pipelineNote: String?
    /// The running import only adds files already copied off the card (the card is not connected).
    var addingStagedOnly = false
    /// True from the start of an import to its end (independent of what the grid shows, so a scan
    /// finishing during an import can never make it look stopped or start a second one).
    private(set) var importRunning = false
    @ObservationIgnored private var estimator = ImportETAEstimator()
    /// Sample mode only: the sample run on screen (no engine behind it), so Pause and Resume can be
    /// tapped on it, and the task that advances its counts while tests run (`-SampleTick YES`).
    @ObservationIgnored private var sampleRun: (session: ImportSessionState, eta: ImportETA?, cardFinished: Bool)?
    @ObservationIgnored private var sampleTickTask: Task<Void, Never>?
    @ObservationIgnored private var lastAnnouncement: (text: String, time: Date)?
    /// Seconds spent checking what is already imported for the current card (for the timing line).
    @ObservationIgnored private var scanCheckSeconds: Double = 0
    @ObservationIgnored private var scanCheckReported = false

    // Card names (nicknames kept on this device, per card)
    /// Source id -> nickname, for the Import list and titles.
    var cardNames: [String: String] = [:]
    @ObservationIgnored private var cardRecords: [String: CardRecord] = [:]
    @ObservationIgnored private var cardInfos: [String: CardVolumeInfo] = [:]

    // Whole-library index
    var libraryIndexStatus = ""
    var libraryIndexProgress: (done: Int, total: Int)?
    /// The whole-library walk waits while an import adds to Photos.
    var libraryIndexPaused = false
    @ObservationIgnored private var libraryProvider = LibraryIndexProvider(records: [])
    /// "Already in Photos" for the open card: the Photos items in the card's dates (one bounded
    /// fetch), so the card never waits for the whole-library walk.
    var cardLibraryCheckPending = false
    @ObservationIgnored private var cardLibraryProvider = LibraryIndexProvider(records: [])
    @ObservationIgnored private var cardLibraryTask: Task<Void, Never>?
    @ObservationIgnored private var cardLibraryRanges: [ClosedRange<Date>]?
    @ObservationIgnored private var startAfterCardCheck = false
    /// From `start()` until what it reads off the main thread is in (every import journal, the ledger check, copies
    /// no record refers to, the Photos index): an import, a resume from History and "already in Photos" wait for it,
    /// so nothing is imported twice and no new import's staging folder meets the orphan recovery.
    private(set) var startupLoadPending = false
    @ObservationIgnored private(set) var startupLoadTask: Task<Void, Never>?
    @ObservationIgnored private var startAfterStartupLoad = false
    @ObservationIgnored private var cardCheckGeneration = 0
    /// Longest Import waits for the card's Photos check before going on without it (and saying so).
    @ObservationIgnored var cardCheckWaitLimit: TimeInterval = 15

    @ObservationIgnored let thumbnails = ImportThumbnailLoader()
    @ObservationIgnored private var listTask: Task<Void, Never>?
    @ObservationIgnored private var pendingScanned: [ImportItem] = []
    @ObservationIgnored private var lastScanApply: TimeInterval = 0
    @ObservationIgnored private var lastScanApplyCost: TimeInterval = 0
    @ObservationIgnored private var scanFlushTask: Task<Void, Never>?
    @ObservationIgnored private var pendingEnriched: [String: ImportItem] = [:]
    @ObservationIgnored private var lastEnrichApply: TimeInterval = 0
    @ObservationIgnored private var lastEnrichApplyCost: TimeInterval = 0
    /// Tests: how many times found files were applied to the list.
    @ObservationIgnored private(set) var scanApplyCount = 0
    @ObservationIgnored private var runTask: Task<Void, Never>?
    @ObservationIgnored private var indexTask: Task<Void, Never>?
    @ObservationIgnored private let cancelFlag = ImportCancelFlag()
    @ObservationIgnored private let indexCancel = ImportCancelFlag()
    /// The system's background time for a running import (replaceable in tests).
    @ObservationIgnored var background = ImportBackgroundActivity()
    @ObservationIgnored private var interruptedByBackground = false
    /// The queue was not started because iOS paused the running import (started when the app is back).
    @ObservationIgnored private var queueHeldForBackgroundPause = false
    /// The session iOS paused in the background that goes on by itself: its next run says so.
    @ObservationIgnored private var announceBackgroundContinue: String?
    @ObservationIgnored private var started = false
    @ObservationIgnored private var folderSource: FolderImportSource?
    @ObservationIgnored private var currentUnits: [ImportUnit] = []
    /// The session of the last run (auto-resume continues exactly that one).
    @ObservationIgnored private var lastRunSessionID: String?
    /// Automatic resumes made per session (a source that keeps failing is not retried for ever) and
    /// when the last one was made.
    @ObservationIgnored private var autoResumeCounts: [String: Int] = [:]
    @ObservationIgnored private var lastAutoResume: [String: Date] = [:]
    /// Imports whose files are being discarded, saved to Files or moved (import-engine-06): no run of
    /// them starts meanwhile, by itself or by Resume or Try Again. Observed so buttons can wait.
    private(set) var busySessionIDs: Set<String> = []
    @ObservationIgnored private var reconnectWatcher: Task<Void, Never>?
    /// Waits a moment, after the app is back, for a camera or card that iOS dropped while the app was
    /// away (`ImportReturnPlan.waitForSource`).
    @ObservationIgnored private var sourceReturnWait: Task<Void, Never>?
    /// The running import reads a source whose session iOS may close while the app is away.
    @ObservationIgnored private var runSourceMayPause = false
    /// Sessions whose last run iOS paused while the phone was locked (this launch).
    @ObservationIgnored private var pausedLocked: Set<String> = []
    /// The current card's identity, read once its listing ended (for offering delete-from-card).
    @ObservationIgnored private var currentVolumeSnapshot: String?
    /// Files on each card no import took, as last counted while that card was open and read.
    @ObservationIgnored private var notImportedByCard: [String: Int] = [:]
    #if canImport(ImageCaptureCore)
    @ObservationIgnored private var deviceSources: [ICCameraDevice: DeviceImportSource] = [:]
    @ObservationIgnored private var observer: UUID?
    #endif

    @ObservationIgnored private var reviewObserver: NSObjectProtocol?
    @ObservationIgnored private var reviewRecountScheduled = false

    init() {}

    var currentSource: ImportSource? { sources.first { $0.id == currentSourceID }?.source }
    var isImporting: Bool { importRunning }

    /// The reading line while the source is read ("Reading CARD again… 40%"); nil otherwise.
    var scanningLine: String? {
        if case .listing(let text) = phase { return text }
        return nil
    }

    /// The source is still being read (the grid fills in meanwhile).
    var isScanning: Bool {
        if case .listing = phase { return true }
        return false
    }

    /// Card tools that judge or change the whole card (Safe to Format?, Rename Card) wait for a
    /// completely read listing and an idle card (findings 10 and 18).
    var canUseCardTools: Bool {
        !isImporting && !isScanning && enrichProgress == nil
    }

    /// Duplicate status of one item, as shown on its thumbnail.
    func scanStatus(for id: String) -> ImportScanStatus {
        guard let item = itemByID[id] else { return .checking }
        return scanStatus(of: item)
    }

    private func scanStatus(of item: ImportItem) -> ImportScanStatus {
        let reason = importedReasons[item.id]
        // Undecided while its date is read or while the card is checked against Photos (not while
        // the whole-library index is built: the card's own check does not need it).
        let pending = pendingEnrichIDs.contains(item.id) || ((cardLibraryCheckPending || startupLoadPending) && reason == nil)
        return ImportScanStatus(reason: reason, pending: pending, rejectedEarlier: rejectedEarlierIDs.contains(item.id))
    }

    var statusLine: String? {
        switch phase {
        case .importing: return "importing \(progress.unitsDone)/\(progress.unitsTotal)"
        case .listing: return "reading card"
        default: return summary.map { "last import: \($0.imported) imported" }
        }
    }

    // MARK: Lifecycle

    /// Whether iOS was asked before to let the app read connected cards and cameras (so browsing can
    /// start at launch without a permission prompt; a first-time user starts it from the Import list).
    static let deviceBrowsingKey = "importDeviceBrowsingStarted"
    var browsesDevices: Bool { UserDefaults.standard.bool(forKey: ImporterModel.deviceBrowsingKey) }

    /// Starts looking for cards and cameras on a cable (iOS asks the first time).
    func startDeviceBrowsing() {
        UserDefaults.standard.set(true, forKey: ImporterModel.deviceBrowsingKey)
        started = false
        start()
    }

    func start() {
        guard !started else { return }
        started = true
        ImportAppStateMonitor.shared.start()
        // Each time the app comes to the front, whatever screen is open (import-engine-03).
        if activeObserver == nil {
            activeObserver = NotificationCenter.default.addObserver(forName: UIApplication.didBecomeActiveNotification,
                                                                    object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.appBecameActive() }
            }
        }
        startWatchingForReturnedSources()
        // The old card import's records, read once per run and off the main thread (the "already imported" check
        // uses them).
        Task.detached(priority: .utility) { _ = LegacyCardImportProvider.loadAll() }
        history = ImportHistoryStore.shared.entries()
        rememberedFolderName = rememberedFolder()?.lastPathComponent
        observeCullDecisions()
        // Every journal, the ledger check, orphan copies and the Photos index, read off the main thread: on a heavy
        // account they took seconds at the first frame of every launch. What waits for them: `startupLoadPending`.
        let sample = SampleMode.isActive
        beginStartupLoad { ImporterModel.readAtStart(sample: sample) }
        #if canImport(ImageCaptureCore)
        // Screenshot mode never browses for devices (the Simulator has none to offer).
        guard !SampleMode.isActive, browsesDevices else { return }
        let service = DeviceBrowserService.shared
        if observer == nil {
            observer = service.observe { [weak self] in
                MainActor.assumeIsolated { self?.refreshDevices() }
            }
        }
        service.start()
        #endif
    }

    /// What `start()` reads, off the main thread. Nonisolated: no screen state.
    nonisolated static func readAtStart(sample: Bool) -> ImportStartupLoad {
        var load = ImportStartupLoad()
        load.journals = scanJournals(forgetFinished: true, sample: sample)
        if !sample {
            // Copies left by older versions that no record refers to go to Files, never away. Before any new import
            // can begin (they wait for this), so a new import's staging folder is never taken for one.
            load.recovered = ImportStagingJanitor.recoverOrphans(stagingRoot: ImportPaths.staging,
                                                                 referencedSessionIDs: ImportJournal.shared.sessionIDs(),
                                                                 documents: LibraryStore.shared.documentsURL)
        }
        load.indexRecords = PhotoAccess.hasFullLibrary() ? LibraryIndexStore.shared.records() : nil
        return load
    }

    /// Starts the start-up read once (`reader` off the main thread), then puts it in on the main actor.
    func beginStartupLoad(reader: @escaping @Sendable () -> ImportStartupLoad) {
        guard startupLoadTask == nil else { return }
        startupLoadPending = true
        startupLoadTask = Task { [weak self] in
            let load = await Task.detached(priority: .userInitiated) { reader() }.value
            self?.finishStartupLoad(load)
        }
    }

    private func finishStartupLoad(_ load: ImportStartupLoad) {
        applyJournals(load.journals, forgetFinished: true)
        for pending in unfinishedSessions where !history.contains(where: { $0.id == pending.header.sessionID }) {
            // The app ended before this import did: record it so it shows at the top of the tab.
            recordInterrupted(pending)
        }
        if load.recovered > 0 {
            let recovered = load.recovered
            message = (recovered == 1 ? "1 file copied off a card by an earlier import never reached Photos. It is in" : "\(recovered.formatted()) files copied off a card by an earlier import never reached Photos. They are in") + " \(AppIdentity.filesPath(ImportStagingJanitor.recoveredFolderName))."
            ImportLog.shared.append("Recovered \(recovered) staged files no import record referred to")
        }
        if let records = load.indexRecords {
            libraryProvider = LibraryIndexProvider(records: records)
            libraryIndexStatus = records.isEmpty ? "Not built yet." : "\(PhotosWording.items(records.count).capitalizedFirst) from Photos indexed."
        } else {
            libraryIndexStatus = "Needs full access to Photos."
            libraryProvider = LibraryIndexProvider(records: [])
        }
        startupLoadPending = false
        invalidateChecker()
        recomputeImported()
        // Not while iOS launched the app in the background with nobody there: then once it is in
        // front (import-engine-12).
        if UIApplication.shared.applicationState == .active {
            continueStagedFromEarlierLaunch()
        } else {
            stagedWaitsForActive = true
        }
        if load.indexRecords != nil { updateLibraryIndex() }
    }

    /// The start-up read, while it is not in yet (nil once it is).
    private func waitsForStartupLoad() -> Task<Void, Never>? {
        startupLoadPending ? startupLoadTask : nil
    }

    /// Whether `start()` ran with the app not in front: what it would have continued waits for it.
    @ObservationIgnored private var stagedWaitsForActive = false
    @ObservationIgnored private var activeObserver: NSObjectProtocol?

    private func continueStagedFromEarlierLaunch() {
        // Files copied off a card before the app ended go on to Photos without the card.
        // Also pairs whose RAW check Photos has not answered yet.
        if !SampleMode.isActive, let pending = unfinishedSessions.first(where: {
            (!$0.stagedAwaitingIDs.isEmpty || !$0.rawCheckPendingIDs.isEmpty) && marks.mark(for: $0.header.sessionID) == nil
        }) {
            continueStaged(pending)
        } else if !SampleMode.isActive, let unconfirmed = unfinishedSessions.first(where: {
            !$0.rawUnconfirmedIDs.isEmpty && $0.stagedAwaitingIDs.isEmpty && marks.mark(for: $0.header.sessionID) == nil
        }) {
            // Once per launch: pairs in Photos whose RAW could not be confirmed are asked about again.
            // Never added again; a repeated "not kept" leaves them as they are.
            continueStaged(unconfirmed, recheckRAWUnconfirmed: true)
        }
    }

    /// Called each time the app comes to the front (observed from `start()`, whatever screen is open:
    /// import-engine-03). Safe to call more than once: each step does nothing while a run is going.
    func appBecameActive() {
        #if canImport(ImageCaptureCore)
        if !SampleMode.isActive {
            deviceAuthorization = DeviceBrowserService.shared.authorizationText
        }
        #endif
        if stagedWaitsForActive, !isImporting {
            stagedWaitsForActive = false
            continueStagedFromEarlierLaunch()
        }
        autoResumeIfNeeded()
        if queueHeldForBackgroundPause, !isImporting {
            queueHeldForBackgroundPause = false
            startNextQueued()
        }
        checkPendingRAWs(trigger: "the app came to the front")
    }

    /// Sessions with nothing left but pairs whose RAW check is pending (not paused or ended by the
    /// person): those checks can run on their own.
    private var sessionsOnlyWaitingForRAWChecks: [ImportSessionState] {
        unfinishedSessions.filter {
            !$0.rawCheckPendingIDs.isEmpty && $0.stagedAwaitingIDs.isEmpty && marks.mark(for: $0.header.sessionID) == nil
        }
    }

    /// Runs the pending RAW checks of one session when nothing else uses Photos or a card: no import
    /// running, no card being read, and no earlier check still stuck inside Photos. Each check is
    /// watched (20 s) by the engine; what Photos does not answer stays pending.
    @discardableResult
    func checkPendingRAWs(trigger: String) -> Bool {
        guard !SampleMode.isActive, !isImporting, !isScanning, enrichProgress == nil,
              !PhotoExporter.rawCheckBusy.isSet,
              let state = sessionsOnlyWaitingForRAWChecks.first else { return false }
        ImportLog.shared.append("Checking the RAW files of \(state.rawCheckPendingIDs.count) pairs (\(trigger))")
        continueStaged(state)
        return true
    }

    /// "Check RAWs Now": the open card's session first, else any session waiting only for RAW checks.
    func checkRAWsNow() {
        if PhotoExporter.rawCheckBusy.isSet {
            message = "Photos has not answered the last RAW check yet. The app checks again the next time it opens."
            return
        }
        if let state = session, !state.rawCheckPendingIDs.isEmpty, !isImporting {
            ImportLog.shared.append("Checking the RAW files of \(state.rawCheckPendingIDs.count) pairs (Check RAWs Now)")
            continueStaged(state)
            return
        }
        if !checkPendingRAWs(trigger: "Check RAWs Now") {
            message = isImporting ? "The RAW files are checked when this import has finished." : "No RAW checks are waiting."
        }
    }

    /// The session holding pairs that are in Photos with an unconfirmed RAW: the open card's, else any.
    private var sessionWithUnconfirmedRAWs: ImportSessionState? {
        if let state = session, !state.rawUnconfirmedIDs.isEmpty { return state }
        if let state = pendingResume, !state.rawUnconfirmedIDs.isEmpty { return state }
        return unfinishedSessions.first { !$0.rawUnconfirmedIDs.isEmpty }
    }

    /// "Check RAWs Again": asks Photos once more about pairs in Photos whose RAW could not be confirmed.
    /// Never adds anything to Photos: those pairs are recorded as in Photos, whatever the answer is.
    func checkRAWsAgain() {
        guard !isImporting else {
            message = "The RAW files are checked when this import has finished."
            return
        }
        if PhotoExporter.rawCheckBusy.isSet {
            message = "Photos has not answered the last RAW check yet. Try again in a moment."
            return
        }
        guard let state = sessionWithUnconfirmedRAWs else {
            message = "No RAW checks are waiting."
            return
        }
        ImportLog.shared.append("Checking the RAW files of \(state.rawUnconfirmedIDs.count) pairs again (Check RAWs Again)")
        continueStaged(state, recheckRAWUnconfirmed: true)
    }

    /// "Export Originals to Files\u{2026}": saves the kept originals of the unconfirmed pairs to Files
    /// (the "Recovered imports" folder). Nothing is deleted from the card or from Photos.
    func exportUnconfirmedOriginals() {
        guard !isImporting, let state = sessionWithUnconfirmedRAWs,
              !busySessionIDs.contains(state.header.sessionID) else { return }
        let ids = state.rawUnconfirmedIDs
        let source = StagedOnlyImportSource(id: state.header.sourceID, displayName: state.header.sourceName)
        let engine = makeEngine(source: source, options: state.header.options)
        busySessionIDs.insert(state.header.sessionID)
        Task {
            let root = LibraryStore.shared.documentsURL.appendingPathComponent(ImportStagingJanitor.recoveredFolderName, isDirectory: true)
            let (updated, kept, failures) = await engine.keepStagedInFolder(state: state, unitIDs: ids, root: root)
            self.busySessionIDs.remove(updated.header.sessionID)
            ImportLog.shared.append("Exported \(kept) pairs with an unconfirmed RAW to Files"
                                    + (failures.isEmpty ? "" : "; \(failures.count) could not be saved and stay in the app"))
            if self.session?.header.sessionID == updated.header.sessionID { self.session = updated }
            if updated.canBeForgotten { ImportJournal.shared.clear(sessionID: updated.header.sessionID) }
            self.reloadUnfinishedSessions(forgetFinished: false)
            var text = "\(kept == 1 ? "1 pair" : "\(kept) pairs") saved to \(AppIdentity.filesPath(ImportStagingJanitor.recoveredFolderName))."
            if !failures.isEmpty { text += failures.count == 1 ? " 1 could not be saved and is still kept in the app." : " \(failures.count.formatted()) could not be saved and are still kept in the app." }
            self.message = text
        }
    }

    /// After iOS paused an import (background time ended), carry on as soon as the app is in front:
    /// from the card when it is still connected, else with the files already copied off it. Called
    /// when the app becomes active and when a paused run has finished winding down (it may still
    /// have been finishing its current item when the app came back).
    func autoResumeIfNeeded() {
        resumeAfterBackgroundPause()
        resumeReturnedSource(trigger: "the app is in front")
    }

    private func resumeAfterBackgroundPause() {
        guard interruptedByBackground, !isImporting, UIApplication.shared.applicationState == .active else { return }
        // Paused or ended by the person (also after iOS paused it): never continued by itself.
        guard let id = lastRunSessionID, marks.mark(for: id) == nil,
              let state = ImportJournal.shared.load(sessionID: id), !state.isComplete else {
            interruptedByBackground = false
            return
        }
        interruptedByBackground = false
        continueAfterBackgroundPause(state)
    }

    /// Carries on with `state` after iOS paused it in the background (the app is in front again).
    /// `waited`: seconds already spent waiting for its camera or card to be listed again.
    func continueAfterBackgroundPause(_ state: ImportSessionState, waited: TimeInterval = 0) {
        // Paused or ended by the person while it waited (for the camera to be listed again): stays so.
        guard marks.mark(for: state.header.sessionID) == nil else {
            announceBackgroundContinue = nil
            return
        }
        // Said once the run is going again (the run clears older messages as it starts).
        announceBackgroundContinue = state.header.sessionID
        let present = sources.contains { $0.id == state.header.sourceID }
        // A camera or card read through ImageCaptureCore can be missing from the device list for a
        // moment after the app is back. Adding only the copies now would end the import with the rest
        // "only on the card": wait for it first.
        let plan = ImportReturnPlan.decide(sourcePresent: present,
                                           sourceComesBack: state.header.sourceID.hasPrefix("device:") && !state.remainingNeedingCardIDs.isEmpty,
                                           waited: waited, hasCopiedToAdd: !state.stagedAwaitingIDs.isEmpty)
        if plan == .waitForSource {
            pendingResume = state
            if waited == 0 { ImportLog.shared.append("Auto-resume: the app is back; waiting for \(state.header.sourceName) to be listed again") }
            sourceReturnWait?.cancel()
            sourceReturnWait = Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                guard let self, !Task.isCancelled, !self.isImporting, self.resumeAfterListing == nil else { return }
                guard UIApplication.shared.applicationState == .active else { return }
                self.continueAfterBackgroundPause(state, waited: waited + 1)
            }
            return
        }
        if state.header.sourceID != currentSourceID, sources.contains(where: { $0.id == state.header.sourceID }),
           canOpenAnotherSource {
            // Listed again as a new entry (iOS handed the camera back as a new object): open it; the
            // import continues once it is read.
            ImportLog.shared.append("Auto-resume: \(state.header.sourceName) is listed again; reading it, then continuing")
            announceBackgroundContinue = nil
            select(state.header.sourceID)
            return
        }
        if state.header.sourceID == currentSourceID, let source = currentSource {
            ImportLog.shared.append("Auto-resume: the app is back and the card is connected")
            if source.needsListingAfterSuspension, marks.mark(for: state.header.sessionID) == nil {
                // iOS closed the camera's session while the app was suspended: its old file list is
                // stale. Read the card again; the import continues once it is read (audit finding 5).
                pendingResume = state
                resumeAfterListing = state.header.sessionID
                list(source)
            } else {
                resume(state)
            }
        } else if !state.stagedAwaitingIDs.isEmpty {
            ImportLog.shared.append("Auto-resume: the app is back; adding the files already copied")
            continueStaged(state)
        } else {
            announceBackgroundContinue = nil
            pendingResume = state
        }
    }

    /// The line shown when an import iOS paused in the background goes on by itself.
    static let continuingAfterBackground = "Import paused when the app was in the background. Continuing."

    /// Said when Resume or Try Again is tapped while that import's files are being saved or discarded.
    static let busyMessage = "This import's files are being saved. Try again in a moment."

    /// Looks every few seconds for the card of an import that stopped because it was disconnected (or
    /// paused by iOS): card readers on a cable send no event when they come back.
    private func startWatchingForReturnedSources() {
        guard reconnectWatcher == nil, !SampleMode.isActive else { return }
        reconnectWatcher = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 3_000_000_000)
                self?.resumeReturnedSource(trigger: "watching")
            }
        }
    }

    /// An import that stopped because its card went away (or iOS paused it) carries on by itself
    /// when the same card is back and the app is in front: the card is read again, then the import
    /// starts. Never when the person paused or ended it, never beside a run or a listing, never for
    /// another card, and at most a few times per import (`ImportAutoResumeDecision`).
    func resumeReturnedSource(trigger: String) {
        guard !SampleMode.isActive, !isImporting, !unfinishedSessions.isEmpty else { return }
        let active = UIApplication.shared.applicationState == .active
        for state in unfinishedSessions where !busySessionIDs.contains(state.header.sessionID) {
            let id = state.header.sessionID
            let sourceID = state.header.sourceID
            guard let stopReason = history.first(where: { $0.id == id })?.stopReason, stopReason.resumesWhenSourceReturns else { continue }
            // Photos already copied here do not wait for the card.
            guard !state.remainingNeedingCardIDs.isEmpty else { continue }
            // The card is here, was read to the end, and shows none of what is left (formatted, or another
            // card under the same id): reading it again by itself every few seconds changes nothing and
            // keeps the screen jumping. Try Again stays offered.
            if sourceID == currentSourceID, cardShowsNoneOf(state) { continue }
            let entry = sources.first { $0.id == sourceID }
            var reachable = entry?.source.isReachable ?? false
            var reopenURL: URL?
            // After a relaunch the picked folder is not in the list of sources at all until it is opened:
            // its saved bookmark is tried when it names this import's folder (outside review #22).
            if entry == nil, sourceID.hasPrefix("folder:"), canOpenAnotherSource, let url = rememberedFolder() {
                let probe = FolderImportSource(root: url)
                if probe.id == sourceID, probe.isReachable {
                    reachable = true
                    reopenURL = url
                }
            }
            // A picked folder whose card was pulled can need its saved bookmark to be opened again.
            if let entry, !reachable, entry.source is FolderImportSource, let url = rememberedFolder() {
                let probe = FolderImportSource(root: url)
                if probe.id == sourceID, probe.isReachable {
                    reachable = true
                    reopenURL = url
                }
            }
            // The card came back under another path (a picked folder): carry on only when it is proven
            // to be the same card (same volume identity and the files still to do there, same sizes).
            if sourceID.hasPrefix("folder:"), !reachable, let url = rememberedFolder(), canOpenAnotherSource,
               let moved = movedCardMatch(state: state, url: url) {
                let movedInput = ImportAutoResumeDecision.Input(
                    appActive: active, isImporting: isImporting, isScanning: isScanning,
                    resumeAlreadyWaiting: resumeAfterListing != nil,
                    markedByPerson: marks.mark(for: id) != nil,
                    sessionHasWorkLeft: !state.isComplete && !state.remaining(includingFailed: false).isEmpty,
                    stopReason: stopReason, sourceListed: true, sourceReachable: true, sameVolume: true,
                    autoResumesSoFar: autoResumeCounts[id, default: 0],
                    secondsSinceLastAutoResume: lastAutoResume[id].map { Date().timeIntervalSince($0) })
                if ImportAutoResumeDecision.decideForMovedCard(movedInput, verdict: moved.verdict) == .reopenAndResume,
                   let rebound = ImportJournal.shared.rebindSource(sessionID: id, to: moved.sourceID, name: moved.name) {
                    autoResumeCounts[id, default: 0] += 1
                    lastAutoResume[id] = Date()
                    unfinishedSessions = unfinishedSessions.map { $0.header.sessionID == id ? rebound : $0 }
                    if pendingResume?.header.sessionID == id { pendingResume = rebound }
                    ImportLog.shared.append("Auto-resume: the card is back under another path (\(trigger)); same volume and files, reading it again, then continuing")
                    useFolder(url, resuming: id)
                    return
                }
            }
            let input = ImportAutoResumeDecision.Input(
                appActive: active, isImporting: isImporting, isScanning: isScanning,
                resumeAlreadyWaiting: resumeAfterListing != nil,
                markedByPerson: marks.mark(for: id) != nil,
                sessionHasWorkLeft: !state.isComplete && !state.remaining(includingFailed: false).isEmpty,
                stopReason: stopReason,
                sourceListed: entry != nil || reopenURL != nil,
                lastListingCutShort: cardListingIncomplete(forSource: sourceID) != nil,
                readingStoppedByPerson: readingStoppedSourceID == sourceID,
                sourceReachable: reachable,
                sameVolume: ImportAutoResumeDecision.sameVolume(recorded: state.header.sourceVolume,
                                                                now: entry?.source.volumeIdentity),
                autoResumesSoFar: autoResumeCounts[id, default: 0],
                secondsSinceLastAutoResume: lastAutoResume[id].map { Date().timeIntervalSince($0) })
            guard ImportAutoResumeDecision.decide(input) == .reopenAndResume else { continue }
            autoResumeCounts[id, default: 0] += 1
            lastAutoResume[id] = Date()
            ImportLog.shared.append("Auto-resume: \(state.header.sourceName) is back (\(trigger)); reading it again, then continuing")
            if let reopenURL {
                useFolder(reopenURL, resuming: id)
            } else {
                select(sourceID, byItself: true, resuming: id)
            }
            return
        }
    }

    /// Checks the remembered folder against an unfinished session whose source id (its old path) is gone:
    /// its volume identity and a sample of the files still to do (at most 20 paths, plus a few finished
    /// ones for their recorded sizes). A folder that stays unproven is checked again at most once a minute.
    private func movedCardMatch(state: ImportSessionState, url: URL) -> (verdict: ImportCardRematch.Verdict, sourceID: String, name: String)? {
        let probe = FolderImportSource(root: url)
        guard probe.id != state.header.sourceID, probe.isReachable else { return nil }
        let key = state.header.sessionID + "|" + probe.id
        if let checked = movedCardChecked[key], Date().timeIntervalSince(checked) < ImportCardRematch.recheckAfter { return nil }
        let samples: [ImportCardRematch.Sample] = ImportCardRematch.samplesToCheck(state).map { entry in
            guard ImportCardRematch.isSafeRelativePath(entry.path) else {
                return ImportCardRematch.Sample(relativePath: entry.path, recordedSize: entry.recordedSize, foundSize: nil)
            }
            let size = (try? FileManager.default.attributesOfItem(atPath: url.appendingPathComponent(entry.path).path))?[.size] as? NSNumber
            return ImportCardRematch.Sample(relativePath: entry.path, recordedSize: entry.recordedSize, foundSize: size?.int64Value)
        }
        let verdict = ImportCardRematch.verdict(recordedVolume: state.header.sourceVolume, candidateVolume: probe.volumeIdentity,
                                                recordedName: state.header.sourceName, candidateName: probe.displayName,
                                                samples: samples)
        if verdict != .sameCard { movedCardChecked[key] = Date() } else { movedCardChecked[key] = nil }
        return (verdict, probe.id, probe.displayName)
    }

    // MARK: Sources

    #if canImport(ImageCaptureCore)
    private func refreshDevices() {
        let service: DeviceBrowserService? = SampleMode.isActive ? nil : DeviceBrowserService.shared
        deviceAuthorization = service?.authorizationText ?? ""
        var entries: [ImportSourceEntry] = []
        var kept: [ICCameraDevice: DeviceImportSource] = [:]
        for device in service?.cameras ?? [] {
            let source = deviceSources[device] ?? DeviceImportSource(device: device)
            kept[device] = source
            entries.append(ImportSourceEntry(id: source.id, name: source.displayName, kindLabel: source.kindLabel, source: source))
        }
        deviceSources = kept
        defer { refreshCardNames() }
        if let folderSource {
            entries.append(ImportSourceEntry(id: folderSource.id, name: folderSource.displayName, kindLabel: folderSource.kindLabel, source: folderSource))
        }
        if let extraSource {
            entries.insert(ImportSourceEntry(id: extraSource.id, name: extraSource.displayName, kindLabel: extraSource.kindLabel, source: extraSource), at: 0)
        }
        let previous = currentSourceID
        sources = entries
        // A card that is disconnected gets its start sheet again the next time it is connected.
        startSheetShownFor = startSheetShownFor.filter { id in entries.contains { $0.id == id } }
        if let id = startSheetSourceID, !entries.contains(where: { $0.id == id }) { startSheetSourceID = nil }
        if let id = autoImportState.pendingSourceID, !entries.contains(where: { $0.id == id }) { autoImportState.pendingSourceID = nil }
        if let previous, !entries.contains(where: { $0.id == previous }), !isImporting {
            // The card or camera went away. Its reading stops too: a listing that ended later filled the
            // grid with the files of a card that is gone (and polled the gone camera for minutes).
            listTask?.cancel()
            listTask = nil
            scanToken = UUID()
            dropPendingScanned()
            items = []
            cardLibraryTask?.cancel()
            cardLibraryTask = nil
            cardLibraryCheckPending = false
            currentSourceID = nil
            phase = .noSource
            message = "The card or camera was disconnected."
        }
        defer { resumeReturnedSource(trigger: "a device appeared") }
        if currentSourceID == nil, canOpenAnotherSource, let first = entries.first {
            // Also while files already copied off a card go to Photos (after a relaunch): the card
            // that was connected opens, so its unfinished import can be resumed.
            select(first.id)
        } else if let previous, isImporting, !entries.contains(where: { $0.id == previous }) {
            // While the app is away iOS can drop a camera from the list and give it back when the app is
            // in front: card reading waits for it (`ImportAwayPolicy`), so nothing is said then.
            let away = UIApplication.shared.applicationState != .active
            message = cardFinished || away
                ? nil
                : "The card or camera was disconnected. Files already copied still go to Photos; connect it again and tap Resume for the rest."
            ImportLog.shared.append("The source of the running import disappeared from the device list" + (away ? " while the app was away" : ""))
        }
    }
    #endif

    /// A source that is neither a device nor a picked folder (screenshot mode's sample card).
    @ObservationIgnored private var extraSource: ImportSource?

    /// Waits until the card reading and the import started so far have ended, including any that one of
    /// them started in turn (for tests, which then wait for the work itself instead of watching the clock).
    func untilIdle() async {
        while true {
            let listing = listTask, running = runTask
            await listing?.value
            await running?.value
            if listTask == listing && runTask == running { return }
        }
    }

    /// nil: the source goes away (as a card that is pulled out).
    func useExtraSource(_ source: ImportSource?) {
        extraSource = source
        rebuildSourceList()
        // Rebuilding the list may already have opened it (the first source): never read it twice.
        if let source, currentSourceID != source.id { select(source.id) }
    }

    private func rebuildSourceList() {
        #if canImport(ImageCaptureCore)
        refreshDevices()
        #else
        defer { refreshCardNames() }
        sources = folderSource.map { [ImportSourceEntry(id: $0.id, name: $0.displayName, kindLabel: $0.kindLabel, source: $0)] } ?? []
        if let extraSource {
            sources.insert(ImportSourceEntry(id: extraSource.id, name: extraSource.displayName, kindLabel: extraSource.kindLabel, source: extraSource), at: 0)
        }
        #endif
    }

    /// `resuming`: the unfinished import an automatic resume already approved (and counted) for this
    /// card; it is the one continued, never another unfinished import of the same card (outside review #21).
    func select(_ sourceID: String, byItself: Bool = false, resuming approvedSessionID: String? = nil) {
        guard canOpenAnotherSource, let entry = sources.first(where: { $0.id == sourceID }) else { return }
        if currentSourceID != sourceID {
            options = options.forNewSource()
            optionsTouched = false
            rememberedChoices = nil
            // Rejected photos are imported on purpose, one card at a time: never carried over.
            filter.includeRejectedEarlier = false
        }
        currentSourceID = sourceID
        // F1: the card of an unfinished import is back. Unless the person paused or ended it, check
        // the card ("Checking Card A…") and then continue by itself.
        let approved = approvedSessionID.flatMap { id in
            unfinishedSessions.first { $0.header.sessionID == id && $0.header.sourceID == sourceID }
        }
        if !isImporting, resumeAfterListing == nil,
           let state = approved ?? unfinishedSessions.first(where: { $0.header.sourceID == sourceID }),
           marks.mark(for: state.header.sessionID) == nil, !SampleMode.isActive,
           !busySessionIDs.contains(state.header.sessionID),
           !isDifferentCard(state, entry.source) {
            let id = state.header.sessionID
            // Opening the card resumes by itself within the same limits as a card that comes back
            // (outside review R1 #19): a camera that keeps dropping and reappearing is not resumed for
            // ever. Past the limit the import waits for Resume.
            let soFar = autoResumeCounts[id, default: 0]
            let since = lastAutoResume[id].map { Date().timeIntervalSince($0) }
            let allowed = approved != nil || (soFar < ImportAutoResumeDecision.maxAutoResumes
                && (since.map { $0 >= ImportAutoResumeDecision.minimumSecondsBetween } ?? true))
            pendingResume = state
            if allowed {
                if approved == nil {
                    autoResumeCounts[id, default: 0] += 1
                    lastAutoResume[id] = Date()
                }
                resumeAfterListing = id
                ImportLog.shared.append("Auto-resume: \(entry.name) is connected; checking it before continuing")
            } else {
                ImportLog.shared.append("Auto-resume: \(entry.name) is connected, but its import was continued by itself \(soFar) times already (or moments ago); Resume continues it")
            }
        }
        list(entry.source, byItself: byItself)
        // Spec 2.4: the start sheet shows while the card is checked, once per connection, unless
        // the card has an unfinished import (that comes first) or an import is running.
        if !startSheetShownFor.contains(sourceID), !isImporting, otherCardWaitingIgnoringOpen(sourceID) == nil,
           !unfinishedSessions.contains(where: { $0.header.sourceID == sourceID }),
           !SampleMode.isActive || SampleMode.screen == .importStart || SampleMode.screen == .importOptions
               || SampleMode.screen == .importStartRejected || SampleMode.screen == .importStartNoRoom
               || SampleMode.screen == .importStartSomeRoom {
            startSheetShownFor.insert(sourceID)
            if !holdStartSheetForAutoImport(sourceID) { startSheetSourceID = sourceID }
        }
    }

    /// Whether `source` is known to be another card than `state`'s. A card with no volume UUID whose
    /// DCIM folders changed is looked at once more, so the card registry can recognise it by its
    /// looser rule (same name and capacity, overlapping folders) before Resume is refused.
    private func isDifferentCard(_ state: ImportSessionState, _ source: ImportSource) -> Bool {
        let recorded = state.header.sourceVolume
        guard ImportResumeUnits.isDifferentCard(recorded: recorded, current: source.volumeIdentity,
                                                knownCards: CardNicknameStore.shared.records()) else { return false }
        guard let folder = source as? FolderImportSource else { return true }
        CardNicknameStore.shared.see(CardVolumeReader.read(folder.root))
        return ImportResumeUnits.isDifferentCard(recorded: recorded, current: source.volumeIdentity,
                                                 knownCards: CardNicknameStore.shared.records())
    }

    func folderPicked(_ result: Result<URL, Error>) {
        switch result {
        case .failure(let error):
            message = PlainError.line("The folder could not be opened. Nothing was changed; choose it again.", detail: error.localizedDescription)
        case .success(let url):
            rememberBookmark(url)
            useFolder(url)
        }
    }

    func useRememberedFolder() {
        guard let url = rememberedFolder() else {
            message = "The card or folder is not available any more. Connect it and choose it again."
            rememberedFolderName = nil
            return
        }
        useFolder(url)
    }

    private func useFolder(_ url: URL, resuming approvedSessionID: String? = nil) {
        guard canOpenAnotherSource else { return }
        let source = FolderImportSource(root: url)
        folderSource = source
        rebuildSourceList()
        currentSourceID = nil
        select(source.id, byItself: approvedSessionID != nil, resuming: approvedSessionID)
    }

    func relist() {
        if let source = currentSource { list(source) }
    }

    /// Try Again on "N photos not found": read the card again and, when it shows them now, continue
    /// the unfinished import with only what is left (the journal and the ledger keep what is already
    /// in Photos from being added twice).
    func readAgainAndContinue() {
        guard let source = currentSource else { return }
        if !isImporting, resumeAfterListing == nil, let pending = pendingResume, pending.header.sourceID == source.id,
           marks.mark(for: pending.header.sessionID) == nil, !isDifferentCard(pending, source) {
            // Never for an import you paused or ended, and never for another card.
            resumeAfterListing = pending.header.sessionID
            ImportLog.shared.append("Try Again: reading \(source.displayName) again, then continuing the unfinished import")
        }
        list(source)
    }

    /// Stop on the reading line: the card is not read any further. What was found so far stays on the
    /// screen, the list says it is incomplete, and nothing reads it again by itself.
    func stopReading() {
        guard isScanning, let source = currentSource else { return }
        listTask?.cancel()
        listTask = nil
        flushScanned()
        scanToken = UUID()
        readingStoppedSourceID = source.id
        readingAgainByItself = false
        resumeAfterListing = nil
        cardLibraryCheckPending = false
        cancelAutoImportCheck(source.id)
        phase = .browsing
        items = ImportPlanner.ordered(items)
        recomputeImported()
        ImportLog.shared.append("Reading \(source.displayName) stopped by the person after \(items.count) files; the list is incomplete")
    }

    private func list(_ source: ImportSource, byItself: Bool = false) {
        // A rescan never replaces or disturbs a running import: another card can be read only once
        // the running import has everything off its card (its engine keeps its own source and units).
        guard canOpenAnotherSource else { return }
        listTask?.cancel()
        dropPendingScanned()
        readingAgainByItself = byItself
        if readingStoppedSourceID == source.id { readingStoppedSourceID = nil }
        scanCheckSeconds = 0
        scanCheckReported = false
        items = []
        selection = []
        // The result of a run still going on (files already copied going to Photos) stays its own.
        if !isImporting { summary = nil }
        deleteReport = nil
        enrichProgress = nil
        pendingEnrichIDs = []
        cardLibraryTask?.cancel()
        cardLibraryTask = nil
        cardCheckGeneration += 1
        cardLibraryRanges = nil
        cardLibraryProvider = LibraryIndexProvider(records: [])
        cardLibraryCheckPending = PhotoAccess.hasFullLibrary()
        listFailure = nil
        phase = .listing(ImportListingWording.line(sourceName: source.displayName, count: 0, again: byItself))
        invalidateChecker()
        recomputeImported()
        thumbnails.reset(source: source)
        let token = UUID()
        scanToken = token
        listTask = Task { [weak self] in
            // Replaced by a newer listing before it began: the card is not read for nothing.
            guard !Task.isCancelled else { return }
            do {
                let listed = try await source.listItems(progress: { count in
                    Task { @MainActor in
                        guard let self, self.scanToken == token else { return }
                        guard self.isScanning else { return }
                        self.phase = .listing(ImportListingWording.line(sourceName: source.displayName, count: count,
                                                                        again: self.readingAgainByItself))
                    }
                }, found: { batch in
                    Task { @MainActor in
                        guard let self, self.scanToken == token, self.isScanning else { return }
                        self.addScanned(batch)
                    }
                })
                // What was imported before is read at start (journals, the Photos index): the statuses, the
                // automatic start and the resume offer below need it.
                if let loading = self?.waitsForStartupLoad() { await loading.value }
                guard let self, !Task.isCancelled, self.scanToken == token else { return }
                self.readingAgainByItself = false
                self.dropPendingScanned()
                self.items = ImportPlanner.ordered(listed)
                if self.isScanning { self.phase = .browsing }
                if source.kindLabel == "Folder" {
                    self.pendingEnrichIDs = Set(listed.filter { $0.kind != .video }.map(\.id))
                }
                self.recomputeImported()
                self.applyRememberedChoices()
                if self.startSheetSourceID == source.id,
                   self.unfinishedSessions.contains(where: { $0.header.sourceID == source.id }) || self.plannedUnits.isEmpty {
                    // Nothing new (or an unfinished import comes first): no start sheet.
                    self.startSheetSourceID = nil
                }
                // Check the card against Photos with the dates known now (file dates; capture dates
                // as they are read), and again once every date is read if the span grew. Started
                // before an automatic start, which waits for it (import-engine-01).
                self.checkCardAgainstLibrary()
                self.finishAutoImportCheck(source.id)
                // An empty card is said by the grid itself (with Read Again), not by a second banner.
                ImportLog.shared.append("Listed \(listed.count) files on \(source.displayName)")
                if let resume = self.unfinishedSessions.first(where: { $0.header.sourceID == source.id }),
                   !(self.isImporting && self.session?.header.sessionID == resume.header.sessionID) {
                    // The status panel says it is unfinished (one status at a time: no extra banner).
                    self.pendingResume = resume
                    ImportLog.shared.append("Unfinished import of \(source.displayName): \(resume.remaining(includingFailed: false).count) items still to do")
                }
                if let waiting = self.resumeAfterListing {
                    self.resumeAfterListing = nil
                    if let state = self.unfinishedSessions.first(where: { $0.header.sessionID == waiting }) {
                        self.resumeNote = nil
                        self.resume(state)
                    }
                }
                self.currentVolumeSnapshot = source.volumeIdentity
                await self.enrich(source: source, items: listed)
                if self.scanToken == token {
                    self.pendingEnrichIDs = []
                    self.recomputeImported()
                    self.checkCardAgainstLibrary()
                }
            } catch {
                // Only a listing cancelled because it was replaced stops quietly; one that throws
                // CancellationError by itself must not leave the screen "Reading…" (outside review R1 #7).
                guard let self, !Task.isCancelled, self.scanToken == token else { return }
                self.readingAgainByItself = false
                self.flushScanned()
                self.cardLibraryCheckPending = false
                // The card is connected but could not be read: the grid says so, with Read Again
                // (never "Not connected" or "No photos here").
                if self.isScanning { self.phase = .browsing }
                self.listFailure = CameraError.userMessage(for: error, baseURL: nil)
                if self.startSheetSourceID == source.id { self.startSheetSourceID = nil }
                self.cancelAutoImportCheck(source.id)
                if self.resumeAfterListing != nil {
                    self.resumeAfterListing = nil
                    self.resumeNote = "Resume waits until the card can be read."
                }
                ImportLog.shared.append("Could not read \(source.displayName): \(error.localizedDescription)")
            }
        }
    }

    /// Adds files found while the source is still being read, and checks them straight away.
    ///
    /// Every pass re-sorts and re-checks the whole list, so on a card with tens of thousands of files the
    /// passes are spaced out: never more often than every half second, and never closer than four times
    /// the last pass took. The main thread then spends at most a fifth of its time on them, however
    /// large the card (one pass per catalogue batch made a 50,000-file card cost 11 s of main thread).
    func addScanned(_ batch: [ImportItem]) {
        pendingScanned.append(contentsOf: batch)
        let now = ProcessInfo.processInfo.systemUptime
        let gap = max(0.5, lastScanApplyCost * 4)
        if items.isEmpty || now - lastScanApply >= gap {
            flushScanned()
            return
        }
        guard scanFlushTask == nil else { return }
        let token = scanToken
        let wait = max(0.05, gap - (now - lastScanApply))
        scanFlushTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
            guard let self, !Task.isCancelled else { return }
            self.scanFlushTask = nil
            guard self.scanToken == token else { return }
            self.flushScanned()
        }
    }

    /// Applies the files found since the last pass (see `addScanned`).
    func flushScanned() {
        scanFlushTask?.cancel()
        scanFlushTask = nil
        guard !pendingScanned.isEmpty else { return }
        let batch = pendingScanned
        pendingScanned = []
        let started = ProcessInfo.processInfo.systemUptime
        var accumulator = ImportScanAccumulator(existing: items)
        let fresh = accumulator.add(batch)
        guard !fresh.isEmpty else { return }
        items = ImportPlanner.ordered(accumulator.items)
        recomputeImported()
        scanApplyCount += 1
        lastScanApply = ProcessInfo.processInfo.systemUptime
        lastScanApplyCost = lastScanApply - started
    }

    /// Drops found files not applied yet (a new listing, or the card's full list replaces them).
    private func dropPendingScanned() {
        scanFlushTask?.cancel()
        scanFlushTask = nil
        pendingScanned = []
        pendingEnriched = [:]
        lastEnrichApply = 0
        lastEnrichApplyCost = 0
        lastScanApply = 0
        lastScanApplyCost = 0
    }

    private func enrich(source: ImportSource, items listed: [ImportItem]) async {
        let total = listed.filter { $0.kind != .video }.count
        guard total > 0 else { return }
        enrichDone = 0
        enrichProgress = (0, total)
        await source.enrich(listed) { [weak self] batch in
            Task { @MainActor in
                guard let self, self.currentSourceID == source.id else { return }
                self.enrichDone += batch.count
                self.enrichProgress = self.enrichDone >= total ? nil : (self.enrichDone, total)
                // Applied in spaced passes, like found files (`addScanned`): a batch of 100 each re-sorting
                // and re-checking a 50,000-file list was minutes of main thread.
                for item in batch { self.pendingEnriched[item.id] = item }
                let now = ProcessInfo.processInfo.systemUptime
                if self.enrichDone >= total || now - self.lastEnrichApply >= max(0.5, self.lastEnrichApplyCost * 4) {
                    self.flushEnriched()
                }
            }
        }
        // The last batches arrive on the main actor after `enrich` returns: applied there (enrichDone
        // reaches total) or here.
        flushEnriched()
        enrichProgress = nil
    }

    private func flushEnriched() {
        guard !pendingEnriched.isEmpty else { return }
        let started = ProcessInfo.processInfo.systemUptime
        let batch = pendingEnriched
        pendingEnriched = [:]
        var updated = items
        for index in updated.indices {
            if let item = batch[updated[index].id] { updated[index] = item }
        }
        pendingEnrichIDs.subtract(batch.keys)
        items = ImportPlanner.ordered(updated)
        recomputeImported()
        lastEnrichApply = ProcessInfo.processInfo.systemUptime
        lastEnrichApplyCost = lastEnrichApply - started
    }

    // MARK: Already imported

    /// Forgets cached "already imported" knowledge (after an import or an index update).
    func invalidateChecker() { cachedChecker = nil }

    func checker() -> ImportedChecker {
        if let cachedChecker, cachedCheckerDestination == options.destination { return cachedChecker }
        cachedCheckerDestination = options.destination
        var providers: [ImportedItemProvider] = [
            // Only what went to Photos counts for a Photos import (Files copies are never hidden).
            LedgerProvider(identities: ImportLedger.shared.identities(forImportTo: options.destination)),
            LegacyCardImportProvider.loadAll(),
            PhotoLinkProvider(links: PhotoLinkStore.shared.allLinks())
        ]
        if PhotoAccess.hasFullLibrary(), !cardLibraryProvider.isEmpty {
            providers.append(cardLibraryProvider)
        }
        if PhotoAccess.hasFullLibrary(), !libraryProvider.isEmpty {
            providers.append(libraryProvider)
        }
        providers.append(contentsOf: extraProviders)
        let checker = ImportedChecker(providers: providers)
        cachedChecker = checker
        return checker
    }

    func recomputeImported() {
        let started = Date()
        defer { scanCheckSeconds += Date().timeIntervalSince(started) }
        // "Already in Photos" by name and time only at this card's own time offsets (audit finding 2).
        let checker = checker().restrictingLibraryOffsets(to: items)
        let links = fieldJPEGProvider ?? PhotoLinkProvider(links: PhotoLinkStore.shared.allLinks())
        fieldJPEGProvider = links
        var reasons: [String: ImportedReason] = [:]
        var field: Set<String> = []
        for item in items {
            if let reason = checker.reason(for: item) {
                reasons[item.id] = reason
            } else if links.hasFieldJPEG(item) {
                field.insert(item.id)
            }
        }
        importedReasons = reasons
        rejectedEarlierIDs = ImporterModel.rejectedEarlier(items, index: reviewHistory.index()).subtracting(reasons.keys)
        fieldJPEGIDs = field
        scanCounts = ImportScanCounts.count(items) { self.scanStatus(of: $0) }
        applyFilter()
    }

    /// Ids of the listed files rejected in Cull earlier (with the pair rule of `ReviewPairRule`).
    static func rejectedEarlier(_ items: [ImportItem], index: ReviewHistoryIndex) -> Set<String> {
        guard !index.isEmpty else { return [] }
        let listed = items.map { item in
            ReviewListedFile(key: item.id, filename: item.filename, folder: item.directory,
                             captureDate: item.captureDate, verdict: index.verdict(for: item.identity))
        }
        return ReviewPairRule.rejectedKeys(listed)
    }

    /// A decision made in Cull (also while this card is open, "Cull While Importing") changes what
    /// is new here at once.
    private func observeCullDecisions() {
        guard reviewObserver == nil else { return }
        reviewObserver = NotificationCenter.default.addObserver(forName: ReviewHistoryStore.didChange, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                // One recount for a run of decisions (a swipe each in Cull).
                guard let self, !self.items.isEmpty, !self.reviewRecountScheduled else { return }
                self.reviewRecountScheduled = true
                Task { @MainActor [weak self] in
                    try? await Task.sleep(nanoseconds: 300_000_000)
                    guard let self else { return }
                    self.reviewRecountScheduled = false
                    self.recomputeImported()
                }
            }
        }
    }

    /// Photos on the open card rejected in Cull earlier and not imported, counted as photos.
    var rejectedEarlierCount: Int {
        ImportPlanner.units(for: items.filter { rejectedEarlierIDs.contains($0.id) }, options: options).count
    }

    private func rebuildIndex() {
        var map: [String: ImportItem] = [:]
        for item in items { map[item.id] = item }
        itemByID = map
    }

    func item(_ id: String) -> ImportItem? { itemByID[id] }

    // MARK: Filtering and grouping

    func applyFilter() {
        let rejected = rejectedEarlierIDs
        visible = items.filter { filter.includes($0, alreadyImported: importedReasons[$0.id] != nil,
                                                 rejectedEarlier: rejected.contains($0.id)) }
        var map: [String: Int] = [:]
        for (index, item) in visible.enumerated() { map[item.id] = index }
        visibleIndexByID = map
        selection = selection.filter { map[$0] != nil }
        regroup()
    }

    private func regroup() {
        let reasons = importedReasons
        let rejected = rejectedEarlierIDs
        sections = ImportSections.groupByState(visible, by: ImportSections.grouping(forZoomLevel: zoomLevel)) {
            ImportSectionState(reason: reasons[$0.id], rejectedEarlier: rejected.contains($0.id))
        }
        contentVersion += 1
    }

    var availableExtensions: [String] { Array(Set(items.map(\.ext))).sorted() }
    var availableCameraModels: [String] { Array(Set(items.map { $0.cameraModelName ?? "" })).sorted() }

    // MARK: Selection

    func toggle(_ id: String) {
        if selection.contains(id) { selection.remove(id) } else { selection.insert(id) }
        selectionVersion += 1
    }

    func setSelection(_ ids: Set<String>) {
        selection = ids
        selectionVersion += 1
    }

    func selectSection(_ sectionID: String) {
        guard let section = sections.first(where: { $0.id == sectionID }) else { return }
        let ids = Set(section.itemIDs)
        if ids.isSubset(of: selection) {
            selection.subtract(ids)
        } else {
            selection.formUnion(ids)
        }
        isSelecting = true
        selectionVersion += 1
    }

    func selectAll() { setSelection(Set(visible.map(\.id))); isSelecting = true }
    func selectNone() { setSelection([]) }

    var selectedItems: [ImportItem] { visible.filter { selection.contains($0.id) } }
    var selectedBytes: Int64 { selectedItems.reduce(0) { $0 + $1.size } }

    // MARK: Planning

    /// What "Import" would import: the selection, or everything shown when nothing is selected.
    var chosenItems: [ImportItem] {
        var chosen = selection.isEmpty ? visible : selectedItems
        if options.skipRAWsWithFieldJPEG {
            chosen.removeAll { fieldJPEGIDs.contains($0.id) }
        }
        return chosen
    }

    var plannedUnits: [ImportUnit] { ImportPlanner.units(for: chosenItems, options: options) }

    /// Photos on the open card that are already in Photos (or imported before), counted as photos.
    var alreadyInPhotosCount: Int {
        ImportPlanner.units(for: items.filter { importedReasons[$0.id] != nil }, options: options).count
    }

    func makeDestination(for options: ImportOptions) -> ImportDestination {
        switch options.destination {
        case .photos: return PhotosImportDestination()
        case .appFolder: return FolderImportDestination(kind: .appFolder, root: LibraryStore.shared.documentsURL)
        case .share:
            let root = ImportPaths.shareStaging.appendingPathComponent(UUID().uuidString, isDirectory: true)
            return FolderImportDestination(kind: .share, root: root)
        }
    }

    /// Tests: builds the engines (with fakes) instead of the real Photos destination.
    @ObservationIgnored var engineFactory: ((ImportSource, ImportOptions) -> ImportEngine)?

    private func makeEngine(source: ImportSource, options: ImportOptions) -> ImportEngine {
        if let engineFactory { return engineFactory(source, options) }
        return ImportEngine(source: source, destination: makeDestination(for: options),
                            keepCopyRoot: options.alsoKeepCopy ? LibraryStore.shared.documentsURL : nil)
    }

    // MARK: Running

    func startImport() {
        guard let source = currentSource else { return }
        // What was imported before is still being read (journals, the Photos index): wait for it, then decide.
        if let loading = waitsForStartupLoad() {
            guard !startAfterStartupLoad else { return }
            startAfterStartupLoad = true
            let tappedSourceID = source.id
            let pickedSome = !selection.isEmpty
            Task { [weak self] in
                await loading.value
                guard let self, self.startAfterStartupLoad else { return }
                self.startAfterStartupLoad = false
                switch ImportDeferredStart.decide(tappedSourceID: tappedSourceID, currentSourceID: self.currentSourceID,
                                                  pickedSome: pickedSome, selectionNowEmpty: self.selection.isEmpty) {
                case .start:
                    self.startImport()
                case .otherCardOpened:
                    ImportLog.shared.append("Import tapped for one card did not start: another card was opened while earlier imports were read")
                case .pickedAlreadyInPhotos:
                    self.message = ImportDeferredStart.pickedAlreadyInPhotosMessage
                }
            }
            return
        }
        // "Already in Photos" decides what is imported: wait for this card's check (one bounded
        // fetch, seconds) rather than import items that are still being checked. A check that is
        // pending but not begun yet is begun now (import-engine-01).
        if cardLibraryCheckPending, cardLibraryTask == nil { checkCardAgainstLibrary() }
        if cardLibraryCheckPending, cardLibraryTask != nil {
            guard !startAfterCardCheck else { return }
            startAfterCardCheck = true
            let waiting = "Checking this card against your Photos library first\u{2026}"
            message = waiting
            let limit = cardCheckWaitLimit
            // What Import was tapped for: this card, and these photos when some were picked.
            let tappedSourceID = source.id
            let pickedSome = !selection.isEmpty
            Task { [weak self] in
                let deadline = Date().addingTimeInterval(limit)
                while let self, self.cardLibraryCheckPending, Date() < deadline {
                    try? await Task.sleep(nanoseconds: 100_000_000)
                }
                guard let self, self.startAfterCardCheck else { return }
                self.startAfterCardCheck = false
                if self.message == waiting { self.message = nil }
                switch ImportDeferredStart.decide(tappedSourceID: tappedSourceID, currentSourceID: self.currentSourceID,
                                                  pickedSome: pickedSome, selectionNowEmpty: self.selection.isEmpty) {
                case .start: break
                case .otherCardOpened:
                    ImportLog.shared.append("Import tapped for one card did not start: another card was opened during the Photos check")
                    return
                case .pickedAlreadyInPhotos:
                    self.message = ImportDeferredStart.pickedAlreadyInPhotosMessage
                    return
                }
                if self.cardLibraryCheckPending {
                    // Never wait without end: go on, and say which items were not checked.
                    let unchecked = self.chosenItems.filter { self.importedReasons[$0.id] == nil }.count
                    self.cardLibraryCheckPending = false
                    ImportLog.shared.append("The Photos check of this card did not finish in \(Int(limit)) s; importing without it (\(unchecked) items not checked)")
                    self.startImport()
                    if unchecked > 0 {
                        self.message = "\(unchecked == 1 ? "1 item" : "\(unchecked) items") could not be checked against your Photos library yet and \(unchecked == 1 ? "is" : "are") imported as new."
                    }
                } else {
                    self.startImport()
                }
            }
            return
        }
        rememberChoices()
        // In context: the first time the person starts an import, iOS asks about notifications.
        if !SampleMode.isActive { notifier.requestPermissionIfNeeded() }
        let units = plannedUnits
        guard !units.isEmpty else {
            message = "Nothing to import with the current selection and options."
            return
        }
        let options = self.options
        switch queueDecision(for: source.id) {
        case .refuse(let reason):
            message = reason
            return
        case .queue:
            let name = displayName(for: source.id) ?? source.displayName
            queueImport(source: source, sourceName: name, units: units, options: options)
            message = isImporting
                ? "\(name) is queued: its import starts by itself when the running one has finished adding to Photos."
                : "\(name) is queued behind the imports already waiting."
            if !isImporting && queuedImports.count == 1 { startNextQueued() }
            return
        case .startNow:
            break
        }
        let engine = makeEngine(source: source, options: options)
        do {
            let state = try engine.begin(units: units, options: options)
            runExclusions = (state.header.sessionID, currentExclusions)
            run(engine: engine, state: state, units: units, includeFailed: false)
        } catch {
            ImportLog.shared.append("Could not start the import: \(ImportErrorDetail(error).line)")
            message = ImportErrorWording.didntStart
        }
    }

    /// Resumes an interrupted session from the journal (only the units not finished yet). Without
    /// the card, the files already copied off it are added to Photos and the rest waits for it.
    func resume(_ state: ImportSessionState? = nil) {
        if SampleMode.isActive, sampleRun != nil, !importRunning {
            resumeSampleRun()
            return
        }
        guard !isImporting else {
            resumeNote = "Resume is possible once the running import has finished."
            return
        }
        guard let state = state ?? pendingResume ?? unfinishedSessions.first else {
            message = "Connect the card or camera of the interrupted import first."
            return
        }
        // Resume (or Import the rest after End Import…) is the person's choice: it clears the mark.
        setMark(nil, for: state.header.sessionID)
        // A queued import resumed by hand is no longer waiting in the queue (never run twice).
        queuedImports.removeAll { $0.state?.header.sessionID == state.header.sessionID }
        // Every photo still to do is already copied to this iPhone: nothing needs the card, so it is
        // neither read nor listed, whether or not it is connected.
        if !state.stagedAwaitingIDs.isEmpty, state.remainingNeedingCardIDs.isEmpty {
            continueStaged(state)
            return
        }
        guard let source = currentSource, state.header.sourceID == source.id else {
            if !state.stagedAwaitingIDs.isEmpty {
                continueStaged(state)
            } else if !state.stagedFailedIDs.isEmpty {
                continueStaged(state, includeFailed: true)
            } else {
                message = "Connect \(state.header.sourceName), then tap Resume."
            }
            return
        }
        // Another card under the same id (a card with no volume UUID, a reused reader): never read
        // its files as this import's (audit finding 3).
        if isDifferentCard(state, source) {
            pendingResume = state
            resumeNote = ImportResumeUnits.differentCardNote(state.header.sourceName)
            ImportLog.shared.append("Resume refused: the connected card is not the one \(state.header.sourceName)'s import came from")
            return
        }
        let units = units(for: state)
        // Units come from ImportResumeUnits (the listing, else the staged copies). While the card is
        // still being read Resume waits for it and then starts by itself; a card that shows none of
        // them gets no run at all (it would add nothing). Partly listed: the run imports what is
        // there and the engine reports the rest as still on the card (`unlistedStayOnCard`).
        let plan = resumePlan(for: state)
        switch plan.action(isScanning: isScanning, sourceName: displayName(for: source.id) ?? source.displayName) {
        case .waitForListing:
            resumeAfterListing = state.header.sessionID
            resumeNote = "Reading the card first. Resume starts by itself when it\u{2019}s read."
            ImportLog.shared.append("Resume waits for the listing (\(plan.missing) items not listed yet)")
            return
        case .refuse(let reason):
            pendingResume = state
            resumeNote = reason
            ImportLog.shared.append("Resume refused: \(plan.missing) items still to do are not on the card as read")
            return
        case .run:
            break
        }
        if plan.missing > 0 {
            ImportLog.shared.append("Resume: \(plan.missing) items still to do are not on the card as read; they stay to do")
        }
        resumeNote = nil
        let engine = makeEngine(source: source, options: state.header.options)
        run(engine: engine, state: state, units: units, includeFailed: false)
    }

    /// What Resume could do now for `state`: items on the card as read, or already copied here.
    func resumePlan(for state: ImportSessionState) -> ImportResumePlan {
        let cardIsOpen = state.header.sourceID == currentSourceID
        let built = ImportResumeUnits.build(state: state, listed: itemByID, cardIsOpen: cardIsOpen)
        // A file that changed on the card is something Resume can do: the run says why it failed.
        let changed = ImportResumeUnits.changedOnCard(state: state, listed: itemByID, cardIsOpen: cardIsOpen)
        return ImportResumePlan.make(remaining: state.remaining(includingFailed: false),
                                     available: Set(built.units.map(\.id)).union(changed))
    }

    /// The open card is read completely and shows none of what `state` still has to import (Resume
    /// would add nothing: the screen offers Read Again instead).
    func cardShowsNoneOf(_ state: ImportSessionState) -> Bool {
        guard currentSource != nil, state.header.sourceID == currentSourceID, !isScanning else { return false }
        // A list cut short (a camera that came back slowly after the app was away) says nothing about
        // what is missing: never "not found", never "the card may have been formatted".
        guard cardListingIncomplete(forSource: state.header.sourceID) == nil,
              readingStoppedSourceID != state.header.sourceID else { return false }
        let plan = resumePlan(for: state)
        return plan.runnable == 0 && plan.missing > 0
    }

    func retryFailed(addUncertain: Bool = false) {
        guard !isImporting, let state = retryTarget else { return }
        if let source = currentSource, state.header.sourceID == source.id {
            // Another card under the same id (a reused reader or folder): never read as this import's
            // files, as Resume already refuses (audit finding 3).
            if isDifferentCard(state, source) {
                pendingResume = state
                resumeNote = ImportResumeUnits.differentCardNote(state.header.sourceName)
                ImportLog.shared.append("Try Again refused: the connected card is not the one \(state.header.sourceName)'s import came from")
                return
            }
            let engine = makeEngine(source: source, options: state.header.options)
            run(engine: engine, state: state, units: units(for: state), includeFailed: true, retryUncertain: addUncertain)
        } else if !state.stagedRecords.isEmpty {
            // Failed items whose copies are still here can be retried without the card.
            continueStaged(state, includeFailed: true, retryUncertain: addUncertain)
        } else {
            message = "Connect \(state.header.sourceName), then tap Try Again."
        }
    }

    /// The import Try Again is shown for: the same choice the status block makes (the finished run of
    /// the open card, else the open card's unfinished import), never an older run of another card.
    var retryTarget: ImportSessionState? {
        if summary != nil, let state = session, currentSource == nil || state.header.sourceID == currentSourceID {
            return state
        }
        if let pending = pendingResume, currentSourceID == nil || pending.header.sourceID == currentSourceID {
            return pending
        }
        if currentSource != nil { return nil }
        return session ?? pendingResume ?? unfinishedSessions.first
    }

    /// Failed items that may already be in Photos (Try Again leaves them alone; finding 12).
    var uncertainFailedCount: Int {
        guard let session else { return 0 }
        return session.mayAlreadyBeInDestination.filter { id in
            if case .failed = session.status(of: id) { return true }
            return false
        }.count
    }

    /// Adds the files already copied off the card to Photos (no card needed): after a relaunch, a
    /// pause by iOS, or when the card was removed once everything was copied.
    func continueStaged(_ state: ImportSessionState, includeFailed: Bool = false, retryUncertain: Bool = false,
                        recheckRAWUnconfirmed: Bool = false) {
        guard !isImporting else { return }
        let source = StagedOnlyImportSource(id: state.header.sourceID, displayName: state.header.sourceName)
        let engine = makeEngine(source: source, options: state.header.options)
        ImportLog.shared.append("Adding \(state.stagedPendingIDs.count) copied items from \(state.header.sourceName) without the card")
        run(engine: engine, state: state, units: units(for: state), includeFailed: includeFailed, stagedOnly: true,
            retryUncertain: retryUncertain, recheckRAWUnconfirmed: recheckRAWUnconfirmed)
    }

    /// The session's units: from the current listing, and from the staged records for units whose
    /// files are already copied (also when the card is not connected).
    private func units(for state: ImportSessionState) -> [ImportUnit] {
        // Units the listing does not have and no staged copy covers are passed on as missing: the
        // engine reports them as still on the card (`unlistedStayOnCard`), never as a finished import.
        ImportResumeUnits.build(state: state, listed: itemByID, cardIsOpen: state.header.sourceID == currentSourceID).units
    }

    private func run(engine: ImportEngine, state: ImportSessionState, units: [ImportUnit], includeFailed: Bool,
                     stagedOnly: Bool = false, retryUncertain: Bool = false, recheckRAWUnconfirmed: Bool = false) {
        // Its files are being discarded, saved to Files or moved right now: no run may use them (import-engine-06).
        guard !busySessionIDs.contains(state.header.sessionID) else {
            message = ImporterModel.busyMessage
            ImportLog.shared.append("Run refused: the files of the import from \(state.header.sourceName) are being saved or discarded")
            return
        }
        // Files the card lists with other sizes than this import recorded fail with a reason (they are
        // not read, and the run is not stopped as if the card were gone).
        let changedOnCard = stagedOnly ? [] : ImportResumeUnits.changedOnCard(
            state: state, listed: itemByID, cardIsOpen: state.header.sourceID == currentSourceID, includeFailed: includeFailed)
        importRunning = true
        PhotosImportActivity.shared.begin()
        KeepAwake.begin(.cardImport)
        // A card being read keeps being read (only files already copied can go to Photos meanwhile).
        if !isScanning { phase = .importing }
        session = state
        liveJournal = state
        pendingResume = nil
        resumeNote = nil
        showsRunDetails = false
        summary = nil
        deleteReport = nil
        message = announceBackgroundContinue == state.header.sessionID ? ImporterModel.continuingAfterBackground : nil
        announceBackgroundContinue = nil
        report = nil
        eta = nil
        estimator.reset()
        timeEstimate = ImportStageTimeLeft()
        timeLeftText = timeEstimate.text
        lastAnnouncement = nil
        cardFinished = stagedOnly || (state.remainingNeedingCardIDs.isEmpty && !state.stagedAwaitingIDs.isEmpty)
        liveCounts = ImportJournalCounts(state)
        lastSnapshotSequence = 0
        lastAddedChange = Date()
        lastAddedSeen = liveCounts?.added ?? -1
        photosIsSlow = false
        slowWatcher?.cancel()
        slowWatcher = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 10_000_000_000)
                guard let self, self.isImporting else { return }
                self.refreshPhotosSlow()
            }
        }
        cardKeepWarning = nil
        lastRunSessionID = state.header.sessionID
        addingStagedOnly = stagedOnly
        runSourceMayPause = engine.source.needsListingAfterSuspension
        currentUnits = units
        cancelFlag.set(false)
        interruptedByBackground = false

        let remainingIDs = Set(state.remaining(includingFailed: includeFailed))
        let remainingUnits = units.filter { remainingIDs.contains($0.id) }
        let total = remainingUnits.count
        runSessionTotal = state.header.units.count
        // What is in Photos already, from the journal (units missing from the listing are not "done").
        runBaseline = ImportJournalCounts(state).added
        runFilesTotal = state.header.units.reduce(0) { $0 + $1.count }
        runFilesBaseline = max(0, runFilesTotal - remainingUnits.reduce(0) { $0 + $1.items.count })
        runStartedAt = Date()
        lastRunSeconds = nil
        let bytes = ImportPlanner.totalSize(remainingUnits)
        // Copy first, add to Photos alongside, when there is room for it; else one at a time.
        let plan = ImportPipelinePlan.choose(largestUnit: remainingUnits.map(\.totalSize).max() ?? 0,
                                             free: ImportSpace.availableBytes(), capacity: ImportSpace.totalCapacity())
        pipelineNote = plan.reason
        ImportLog.shared.append("Import method: \(plan.mode.rawValue)" + (plan.reason.map { " (\($0))" } ?? "")
                                + "; reserve \(ImportFormat.bytes(plan.reserve)); \(total) items, \(ImportFormat.bytes(bytes))")

        // Thumbnails and date reading yield to the card while it is being read.
        if !stagedOnly {
            ImportCardActivity.shared.setBusy(true)
            thumbnails.isPaused = true
        }

        let background = self.background
        let flag = cancelFlag
        background.onExpire = { [weak self] in
            self?.interruptedByBackground = true
            ImportLog.shared.append("Pausing the import: iOS ended its background time")
            flag.stop(.system)
            self?.runTask?.cancel()
        }
        let sourceName = engine.source.displayName
        // The system's bar goes on from what the session had done before this run (audit finding 11).
        let sessionBytes = ImportJournalCounts(state).totalBytes ?? 0
        let addingTitle = "Adding to \(ImportCardStage.placeName(state.header.options.destination))"
        background.start(title: stagedOnly ? addingTitle : "Importing from \(sourceName)",
                         subtitle: PhotosWording.items(total), totalBytes: bytes,
                         bytesBefore: sessionBytes > bytes ? sessionBytes - bytes : 0)
        // Held for the whole run, also one that only adds copies already here: when iOS ends the
        // app's background time the run pauses cleanly and goes on when the app is back (audit
        // finding 5). Renewed before and after every item.
        background.beginItem(stagedOnly ? addingTitle : "Importing from \(sourceName)")
        runTask = Task { [weak self] in
            let (summary, finalState) = await engine.run(
                state: state, units: units, includeFailed: includeFailed,
                mode: plan.mode, reserve: plan.reserve, stagedOnly: stagedOnly, retryUncertain: retryUncertain,
                unlistedStayOnCard: true, recheckRAWUnconfirmed: recheckRAWUnconfirmed, changedOnCard: changedOnCard,
                isCancelled: { flag.isSet },
                stopRequest: { flag.stopRequest },
                onProgress: { snapshot, journal in
                    Task { @MainActor in self?.apply(snapshot, journal: journal, sourceName: sourceName) }
                },
                beforeUnit: { unit in Task { @MainActor in background.beginItem(unit.name) } },
                afterUnit: { unit in Task { @MainActor in background.beginItem(unit.name) } },
                onCardFinished: {
                    Task { @MainActor in self?.cardStageFinished() }
                })
            KeepAwake.end(.cardImport)
            guard let self else { return }
            ImportCardActivity.shared.setBusy(false)
            self.thumbnails.isPaused = false
            self.importRunning = false
            PhotosImportActivity.shared.end()
            self.lastRunSeconds = self.runStartedAt.map { Date().timeIntervalSince($0) }
            ImportRecentAssets.shared.record(finalState)
            self.recordOutcome(state: finalState, summary: summary)
            if summary.stopReason == .systemPaused, summary.stopDiagnostics?.screenLocked == true {
                self.pausedLocked.insert(finalState.header.sessionID)
            } else {
                self.pausedLocked.remove(finalState.header.sessionID)
            }
            let ending = ImportBackgroundActivity.ending(
                summary: summary, state: finalState,
                pausedByPerson: self.marks.mark(for: finalState.header.sessionID) == .paused)
            background.finish(outcome: ending.outcome, pauseCause: ending.cause)
            self.liveCounts = nil
            self.photosIsSlow = false
            self.slowWatcher?.cancel()
            self.slowWatcher = nil
            self.session = finalState
            self.liveJournal = nil
            self.summary = summary
            self.eta = nil
            self.addingStagedOnly = false
            if self.isScanning {
                // A card is being read (opened while files already copied went to Photos): its
                // listing goes on; it must never be cut short (the grid would stay empty).
            } else if let open = self.currentSourceID, open != finalState.header.sourceID {
                // Another card is open (queued or browsing): its grid stays.
                self.phase = .browsing
            } else {
                self.phase = .finished
            }
            // The record goes only when nothing is left to do and no copy is kept in staging (a
            // unit Photos rejected keeps its only copy there; finding 2), and once the "already
            // imported" record is written: the journal is what restores it after a relaunch.
            if finalState.canBeForgotten && (try? engine.ledger.saveUnsaved()) != nil {
                ImportJournal.shared.clear(sessionID: finalState.header.sessionID)
            }
            self.reloadUnfinishedSessions(forgetFinished: false)
            // Only RAW checks left (no item to add, none failed): nothing to resume.
            let onlyRAWChecks = finalState.isComplete && finalState.stagedFailedIDs.isEmpty
            self.pendingResume = finalState.canBeForgotten || onlyRAWChecks ? nil : finalState
            if let source = self.currentSource, source.id == finalState.header.sourceID {
                self.currentVolumeSnapshot = source.volumeIdentity
            }
            self.invalidateChecker()
            self.recomputeImported()
            self.notifyIfInBackground(state: finalState, summary: summary)
            // "Delete After Verifying…" asks after the import, with the count (never silently).
            if finalState.header.options.deleteAfterImport, finalState.header.options.allowsDelete,
               summary.imported > 0, !self.deletableItems.isEmpty {
                self.askToDeleteFromCard()
            }
            if finalState.header.options.destination == .share && !summary.sharedFiles.isEmpty {
                self.shareURLs = summary.sharedFiles
            }
            // Paused by iOS while the app was briefly away and it is back already: carry on now.
            self.autoResumeIfNeeded()
            // The next queued import starts by itself, unless you stopped this one, or iOS paused it: the
            // app then has no background time left, and the paused import goes on first when the app
            // is back (`appBecameActive` starts the queue after it).
            self.queueHeldForBackgroundPause = false
            if summary.stopReason == .userStopped, !self.queuedImports.isEmpty {
                self.message = "You stopped the import. \(self.queuedImports.count == 1 ? "1 import is" : "\(self.queuedImports.count) imports are") still waiting: start or remove them below."
            } else if summary.stopReason == .systemPaused, !self.queuedImports.isEmpty, !self.isImporting {
                self.queueHeldForBackgroundPause = true
                ImportLog.shared.append("Queued imports wait: iOS paused the running one; it goes on first when the app is back")
            } else {
                self.startNextQueued()
            }
        }
    }

    // MARK: Queue (another card while an import adds to Photos)

    struct QueuedImport: Identifiable {
        let id = UUID()
        let source: ImportSource
        let sourceName: String
        let units: [ImportUnit]
        let options: ImportOptions
        /// Its session, begun in the journal when it was queued: if the app ends before it starts,
        /// the import is still known (unfinished, nothing done) after a relaunch (audit finding 12).
        var state: ImportSessionState? = nil
    }

    /// Queues an import behind the running one. Its session is begun in the journal at once.
    func queueImport(source: ImportSource, sourceName: String, units: [ImportUnit], options: ImportOptions) {
        var queued = QueuedImport(source: source, sourceName: sourceName, units: units, options: options)
        do {
            queued.state = try makeEngine(source: source, options: options).begin(units: units, options: options)
        } catch {
            ImportLog.shared.append("Could not record the queued import from \(sourceName): \(error.localizedDescription)")
        }
        queuedImports.append(queued)
        ImportLog.shared.append("Queued the import of \(units.count) items from \(sourceName)")
    }

    /// Whether another card or folder can be opened now (the running import is off its card).
    var canOpenAnotherSource: Bool {
        ImportQueuePolicy.canOpenAnotherSource(isImporting: isImporting, cardFinished: cardFinished)
    }

    func queueDecision(for sourceID: String) -> ImportQueuePolicy.Decision {
        ImportQueuePolicy.decide(isImporting: isImporting, cardFinished: cardFinished, sourceID: sourceID,
                                 runningSourceID: isImporting ? session?.header.sourceID : nil,
                                 queuedSourceIDs: queuedImports.map { $0.source.id })
    }

    /// Whether Import for the open card would queue it (the button then says so).
    var importWouldQueue: Bool {
        guard let id = currentSourceID else { return false }
        return queueDecision(for: id) == .queue
    }

    /// Starts the first queued import (also from the panel's Start button after a Stop).
    func startNextQueued() {
        guard !isImporting, !queuedImports.isEmpty else { return }
        let next = queuedImports.removeFirst()
        // The source as listed now: a camera that reconnected while this waited is a new object, and the
        // one captured when it was queued reads as disconnected (outside review #20).
        let source = sources.first { $0.id == next.source.id }?.source ?? next.source
        let engine = makeEngine(source: source, options: next.options)
        do {
            // The session begun when it was queued, as the journal has it now.
            let recorded = next.state.flatMap { engine.journal.load(sessionID: $0.header.sessionID) ?? $0 }
            if let recorded, recorded.isComplete {
                startNextQueued()
                return
            }
            let state = try recorded ?? engine.begin(units: next.units, options: next.options)
            ImportLog.shared.append("Starting the queued import from \(next.sourceName)")
            run(engine: engine, state: state, units: next.units, includeFailed: false)
        } catch {
            ImportLog.shared.append("Could not start the queued import from \(next.sourceName): \(ImportErrorDetail(error).line)")
            message = ImportErrorWording.queuedDidntStart(next.sourceName)
            startNextQueued()
        }
    }

    func removeQueued(_ id: UUID) {
        // A queued import that never started has nothing in its record: the record goes with it.
        for queued in queuedImports where queued.id == id {
            guard let begun = queued.state else { continue }
            let journal = makeEngine(source: queued.source, options: queued.options).journal
            if let current = journal.load(sessionID: begun.header.sessionID), current.statuses.isEmpty, current.stagedRecords.isEmpty {
                journal.clear(sessionID: begun.header.sessionID)
            }
        }
        queuedImports.removeAll { $0.id == id }
    }

    /// Progress from the engine (at most a few times a second): the card, time remaining, the
    /// system's background progress and, politely, VoiceOver.
    /// Photos has taken nothing for a minute while photos wait for it: say so plainly (a stall is not
    /// "Estimating…" for ever).
    private func refreshPhotosSlow() {
        let waiting = (liveCounts?.stagedToAdd ?? 0) > 0
        let slow = waiting && cardFinished && Date().timeIntervalSince(lastAddedChange) > 60
        if slow != photosIsSlow { photosIsSlow = slow }
    }

    private func apply(_ snapshot: ImportProgressSnapshot, journal: ImportSessionState, sourceName: String) {
        guard isImporting else { return }
        // A snapshot that arrives after a newer one is dropped (the numbers never go back).
        guard snapshot.sequence >= lastSnapshotSequence else { return }
        lastSnapshotSequence = snapshot.sequence
        liveJournal = journal
        let counts = ImportJournalCounts(journal)
        liveCounts = counts
        let now = Date()
        if counts.added != lastAddedSeen {
            lastAddedSeen = counts.added
            lastAddedChange = now
        }
        refreshPhotosSlow()
        progress = snapshot
        // Time left by size, the card and Photos timed apart: "Estimating…", then one steady figure.
        timeEstimate.add(cardBytesDone: snapshot.cardBytesDone, photosBytesDone: snapshot.bytesDone,
                         bytesTotal: snapshot.bytesTotal,
                         // Card reading ended (also when the card was pulled): only Photos is left to time.
                         cardFinished: snapshot.cardFinished || snapshot.cardStageEnded || cardFinished, at: now,
                         cardBytesSkipped: snapshot.cardBytesSkipped, photosBytesSkipped: snapshot.bytesSkipped,
                         photosHasWork: counts.stagedToAdd > 0)
        if timeEstimate.text != timeLeftText { timeLeftText = timeEstimate.text }
        if snapshot.cardStageEnded && snapshot.cardNotCopied > 0 && !addingStagedOnly {
            cardKeepWarning = ImportCardStage.message(notCopied: snapshot.cardNotCopied, keepForDelete: false,
                                                      destination: journal.header.options.destination)
        }
        // Bytes skipped without reading (already imported or already copied) are no speed: a resume that
        // skips half the card at once showed thousands of MB/s.
        let input = ImportETAEstimator.Input(cardBytesDone: max(0, snapshot.cardBytesDone - snapshot.cardBytesSkipped),
                                             cardBytesTotal: max(0, snapshot.bytesTotal - snapshot.cardBytesSkipped),
                                             cardFinished: snapshot.cardFinished || snapshot.cardStageEnded || cardFinished,
                                             photosItemsDone: snapshot.unitsDone,
                                             photosItemsTotal: snapshot.unitsTotal,
                                             photosBytesDone: max(0, snapshot.bytesDone - snapshot.bytesSkipped),
                                             photosBytesTotal: max(0, snapshot.bytesTotal - snapshot.bytesSkipped),
                                             pipelined: snapshot.mode == .pipelined)
        if let estimate = estimator.update(input, now: Date()) {
            eta = estimate
            // The one time-left figure the screen shows (not a second estimate that can disagree).
            announce(timeEstimate.seconds == nil ? nil : timeLeftText)
        }
        let place = ImportCardStage.placeName(journal.header.options.destination)
        let count = "\(counts.added.formatted()) of \(counts.total.formatted()) in \(place)"
        let left = timeEstimate.seconds == nil ? "" : " \u{00B7} \(timeLeftText)"
        let title = cardFinished ? "Adding to \(place)" : "Importing from \(sourceName)"
        // Copying counts as progress too (a long video being read is not a stall; audit finding 5).
        background.update(bytesDone: ImportBackgroundProgress.bytes(snapshot), title: title, subtitle: count + left,
                          done: counts.added, total: counts.total)
        background.setTimeRemaining(timeEstimate.seconds)
    }

    private func announce(_ line: String?) {
        guard UIAccessibility.isVoiceOverRunning, let line else { return }
        if let last = lastAnnouncement, last.text == line || Date().timeIntervalSince(last.time) < 60 { return }
        lastAnnouncement = (line, Date())
        let text = NSAttributedString(string: line, attributes: [.accessibilitySpeechAnnouncementPriority: UIAccessibilityPriority.low])
        UIAccessibility.post(notification: .announcement, argument: text)
    }

    /// Every file is off the card: it can be removed while adding to Photos continues.
    private func cardStageFinished() {
        guard isImporting, !addingStagedOnly else { return }
        cardFinished = true
        ImportCardActivity.shared.setBusy(false)
        thumbnails.isPaused = false
        // Felt in a pocket or one hand: the moment the card's originals are all copied.
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        if UIAccessibility.isVoiceOverRunning {
            UIAccessibility.post(notification: .announcement, argument: cardFinishedText)
        }
    }

    /// What the progress card says once everything is off the card.
    var cardFinishedText: String {
        let keepForDelete = session?.header.options.deleteAfterImport == true && session?.header.options.allowsDelete == true
        let needed = session.map { cardRemovalVerdict(forSource: $0.header.sourceID).count } ?? 0
        let notImported = session.map { cardFilesNotImported(forSource: $0.header.sourceID) } ?? 0
        let incomplete = session.flatMap { cardListingIncomplete(forSource: $0.header.sourceID) }
        return ImportCardStage.message(notCopied: progress.cardNotCopied, keepForDelete: keepForDelete, cardNeeded: needed,
                                       notImported: notImported, incompleteListing: incomplete,
                                       destination: session?.header.options.destination ?? .photos)
    }

    // MARK: Can the card be removed? (one rule: `CardRemovalSafety`)

    /// Whether the card `sourceID` can be removed: only when no photo of ANY of its sessions (running,
    /// just finished, unfinished in the journal) exists only on it.
    func cardRemovalVerdict(forSource sourceID: String) -> CardRemovalSafety.Verdict {
        let volume = sourceID == currentSourceID ? currentVolumeSnapshot : nil
        return CardRemovalSafety.verdict(sessions: newestSessions(), forCard: sourceID, volume: volume)
    }

    /// Files on card `sourceID` that no import of it took and no import record covers (audit finding 1).
    /// Counted from the listing while that card is open and read; the last count is kept otherwise.
    func cardFilesNotImported(forSource sourceID: String) -> Int {
        if sourceID == currentSourceID, !isScanning, !items.isEmpty {
            let count = CardRemovalSafety.filesNotInAnyImport(listed: items, sessions: newestSessions(), forCard: sourceID,
                                                              volume: currentVolumeSnapshot, reasons: importedReasons)
            notImportedByCard[sourceID] = count
            return count
        }
        return notImportedByCard[sourceID] ?? 0
    }

    /// The open card's list is not the whole card: cut short, or part of it could not be read.
    var currentListIncomplete: Bool {
        guard let source = currentSource, !isScanning else { return false }
        return source.incompleteListingPercent != nil || source.unreadableCount > 0 || readingStoppedSourceID == source.id
    }

    /// The card `sourceID` is connected and its last listing was cut short (audit finding 8): how much
    /// of it was read, in percent; nil when it is complete or the card is not connected.
    ///
    /// A listing that is still running, that the person stopped, or that left folders unread is partial in
    /// the same way (`ImportListingPart.unknown`): only Safe to Format treated a running listing so, and the
    /// done line, the card-removal line and "not in any import" read the partial list as the whole card.
    func cardListingIncomplete(forSource sourceID: String) -> Int? {
        guard let source = sources.first(where: { $0.id == sourceID })?.source else { return nil }
        if let percent = source.incompleteListingPercent { return percent }
        if sourceID == currentSourceID, isScanning { return ImportListingPart.unknown }
        if readingStoppedSourceID == sourceID || source.unreadableCount > 0 { return ImportListingPart.unknown }
        return nil
    }

    /// Every session known now, each in its newest copy (journal, resumable, finished, running).
    private func newestSessions() -> [ImportSessionState] {
        var sessions = unfinishedSessions
        let newest: [ImportSessionState?] = [pendingResume, session, isImporting ? liveJournal : nil]
        for extra in newest {
            sessions = CardRemovalSafety.merged(journal: sessions, live: extra)
        }
        return sessions
    }

    // MARK: Photos only on the card (the Missing Photos screen)

    /// The photos of card `sourceID` that exist only on it, oldest first (same rule as the verdict). A
    /// capture time the journal did not keep is taken from the card's listing only while that card is
    /// open and read; the card itself is never read for this.
    func missingPhotos(forSource sourceID: String) -> [MissingPhoto] {
        let isOpen = sourceID == currentSourceID
        let volume = isOpen ? currentVolumeSnapshot : nil
        return MissingPhotos.list(sessions: newestSessions(), forCard: sourceID, volume: volume) { [self] fileID in
            guard isOpen, let item = itemByID[fileID] else { return nil }
            return item.captureDate ?? item.modified.map { CaptureTimeReader.cameraClock(fromLocal: $0) }
        }
    }

    /// What the Missing Photos screen shows for card `sourceID`.
    func missingPhotosContent(forSource sourceID: String) -> MissingPhotosContent {
        let name = displayName(for: sourceID)
            ?? newestSessions().first(where: { $0.header.sourceID == sourceID })?.header.sourceName
            ?? "the card"
        return MissingPhotosContent(photos: missingPhotos(forSource: sourceID), cardName: name)
    }

    /// The card this screen is about, when some photo exists only on it (the button and menu item).
    var missingPhotosSourceID: String? {
        guard let id = currentSourceID ?? session?.header.sourceID else { return nil }
        return cardRemovalVerdict(forSource: id).isSafe ? nil : id
    }

    /// Opens the Missing Photos screen (presented from the screen's root through the gate).
    func showMissingPhotos(forSource sourceID: String) {
        missingPhotosShownSourceID = sourceID
        missingPhotosGate.open()
    }

    /// A thumbnail saved on this device while the card was browsed. Only the saved copy is read: never
    /// the card. A pair's thumbnail is found only while the card's listing is still known (its file
    /// sizes are not in the journal); a single file's size is the photo's size.
    func savedThumbnail(for photo: MissingPhoto) async -> UIImage? {
        for fileID in photo.fileIDs {
            let size: Int64?
            if photo.sourceID == currentSourceID, let item = itemByID[fileID] {
                size = item.size
            } else if photo.fileIDs.count == 1 {
                size = photo.bytes
            } else {
                size = nil
            }
            guard let size else { continue }
            for edge in [200, 360] {
                if let image = await thumbnails.savedImage(sourceID: photo.sourceID, itemID: fileID, itemSize: size, size: edge) {
                    return image
                }
            }
        }
        return nil
    }

    /// "Don't format this card yet. 188 photos are only on it." for the open (or running) card; nil when
    /// nothing is only on it.
    var cardWarningText: String? {
        guard let id = currentSourceID ?? session?.header.sourceID else { return nil }
        guard case .keep(let count) = cardRemovalVerdict(forSource: id) else { return nil }
        return CardRemovalWording.warning(count)
    }

    /// The warning for a card by id (the import home rows).
    func cardWarning(forSource sourceID: String) -> String? {
        guard case .keep(let count) = cardRemovalVerdict(forSource: sourceID) else { return nil }
        return CardRemovalWording.warning(count)
    }

    /// Writes the run's outcome to the history and the log, and opens the report when something
    /// went wrong (not when you stopped it, and not when iOS paused it: that resumes by itself).
    private func recordOutcome(state: ImportSessionState, summary: ImportRunSummary) {
        // The album actually used, not the current setting.
        let destination = ImportDestinationSummary.actual(state.header.options, summary: summary)
        var entry = ImportHistoryEntry(state: state, summary: summary, destination: destination,
                                       suspendedBySystem: summary.stopReason == .systemPaused)
        entry.cardID = historyCardID(for: state)
        // The checks of what is already imported, made for this card before and during the import.
        if !scanCheckReported {
            var timings = entry.timings ?? ImportTimings()
            timings.duplicateCheckSeconds += scanCheckSeconds
            entry.timings = timings
            scanCheckReported = true
        }
        // One entry per import, whatever runs it took; its numbers are the journal's.
        entry = ImportHistoryStore.shared.recordRun(entry, state: state)
        history = ImportHistoryStore.shared.entries()
        var line = "Outcome \(entry.outcome.rawValue): \(entry.imported) imported to \(destination), \(entry.notImported) not imported, \(entry.remaining) still to do"
        if let counts = summary.countsLine { line += "; \(counts)" }
        if let problem = summary.albumProblem { line += "; \(problem)" }
        if let reason = entry.stopReason { line += "; \(reason.sentence)" }
        if let cause = entry.cause { line += "; cause: \(cause.title)" }
        if let free = ImportSpace.availableBytes() { line += "; free space \(ImportFormat.bytes(free))" }
        ImportLog.shared.append(line)
        if let timings = entry.timings, !timings.line.isEmpty { ImportLog.shared.append("Speed: \(timings.line)") }
        let quietStop = entry.stopReason == .userStopped || entry.stopReason == .systemPaused
        if !quietStop && entry.outcome != .finished {
            report = entry
        }
    }

    private func recordInterrupted(_ state: ImportSessionState) {
        let done = state.statuses.values.filter { (status: ImportUnitStatus) -> Bool in
            if case .done = status { return true }
            return false
        }.count
        var entry = ImportHistoryEntry(id: state.header.sessionID, sourceName: state.header.sourceName,
                                       startedAt: state.header.startedAt, endedAt: Date(), outcome: .interrupted,
                                       destination: ImportDestinationSummary.current(state.header.options),
                                       imported: done, alreadyImported: 0, notImported: 0,
                                       remaining: state.remaining(includingFailed: false).count,
                                       cause: .suspended, problems: [])
        entry.stopReason = .appEnded
        entry.cardID = historyCardID(for: state)
        ImportHistoryStore.shared.record(entry)
        history = ImportHistoryStore.shared.entries()
        ImportLog.shared.append("Found an interrupted import from \(state.header.sourceName): \(entry.remaining) items still to do, \(state.stagedPendingIDs.count) of them already copied off the card")
    }

    /// Dismissed for this source.
    var clockWarningDismissedFor: String?

    /// The camera clock looks wrong for what is about to be imported (dates are never changed).
    var clockWarning: CameraClockCheck.Warning? {
        guard !isImporting, currentSource != nil, clockWarningDismissedFor != currentSourceID else { return nil }
        // Card dates are the camera's naive clock, kept as UTC.
        return CameraClockCheck.check(dates: visible.compactMap(\.captureDate), calendar: RawPairing.utcCalendar)
    }

    /// Reloads Import History (Wi-Fi sessions are recorded outside the importer).
    func reloadHistory() {
        history = ImportHistoryStore.shared.entries()
    }

    /// "Add them to the album": adds items already in Photos to the album they missed.
    func addMissedToAlbum() {
        guard let summary, !summary.notInAlbumAssets.isEmpty,
              let albumID = summary.albumID ?? PhotoAlbums.storedAlbumID() else { return }
        let assets = summary.notInAlbumAssets
        Task { @MainActor in
            do {
                let added = try await PhotoAlbums.addExisting(assets, toAlbumID: albumID)
                if var updated = self.summary {
                    updated.notInAlbumAssets = []
                    updated.albumProblem = added == assets.count ? nil
                        : "\(assets.count - added) still not in the album. Add them in Photos."
                    self.summary = updated
                }
                ImportLog.shared.append("Added \(added) of \(assets.count) items to the album on retry")
            } catch {
                ImportLog.shared.append("Could not add them to the album: \(ImportErrorDetail(error).line)")
                self.message = ImportErrorWording.notInAlbum
            }
        }
    }

    /// Resumes the import of a history entry (the interrupted session in the journal).
    func resumeFromHistory(_ entry: ImportHistoryEntry) {
        if let loading = waitsForStartupLoad() {
            Task { [weak self] in
                await loading.value
                self?.resumeFromHistory(entry)
            }
            return
        }
        report = nil
        guard let state = ImportJournal.shared.load(sessionID: entry.id) else {
            message = "That import can't be resumed any more. Start a new import; items already imported are skipped."
            return
        }
        resume(state)
    }

    private func source(isDevice source: ImportSource) -> Bool {
        source.kindLabel != "Folder"
    }

    var shareURLs: [URL] = []

    /// Forgets one unfinished import and removes its staged copies, after a confirmation that says
    /// how many files exist only there (`ImportSessionWording.discardMessage`).
    func discardUnfinished(_ target: ImportSessionState? = nil) {
        guard !isImporting, let state = target ?? pendingResume,
              !busySessionIDs.contains(state.header.sessionID) else { return }
        // Nothing continues this import by itself while it is being discarded (the RAW copies are saved
        // to Files first, which takes a while): outside review R1 #24.
        stopAutomaticContinuation()
        busySessionIDs.insert(state.header.sessionID)
        if resumeAfterListing == state.header.sessionID { resumeAfterListing = nil }
        // Pairs in Photos whose RAW is not checked yet: their staged copies may hold the only RAW on
        // this device. Saved to Files first (never deleted unchecked), then the rest is discarded.
        if !state.rawHeldIDs.isEmpty {
            let source = StagedOnlyImportSource(id: state.header.sourceID, displayName: state.header.sourceName)
            let engine = makeEngine(source: source, options: state.header.options)
            let pending = state.rawHeldIDs
            Task {
                let root = LibraryStore.shared.documentsURL.appendingPathComponent(ImportStagingJanitor.recoveredFolderName, isDirectory: true)
                let (updated, kept, failures) = await engine.keepStagedInFolder(state: state, unitIDs: pending, root: root)
                ImportLog.shared.append("Discarding: saved \(kept) pairs whose RAW check was pending to Files"
                                        + (failures.isEmpty ? "" : "; \(failures.count) could not be saved and stay in the app"))
                if !failures.isEmpty {
                    self.busySessionIDs.remove(state.header.sessionID)
                    self.message = "\(failures.count == 1 ? "1 pair whose RAW files are" : "\(failures.count.formatted()) pairs whose RAW files are") not checked yet could not be saved to Files; the import is kept so nothing is lost."
                    self.reloadUnfinishedSessions(forgetFinished: false)
                    return
                }
                self.message = "\(kept == 1 ? "1 pair" : "\(kept) pairs") already in Photos (RAW not checked yet) \(kept == 1 ? "was" : "were") saved to \(AppIdentity.filesPath(ImportStagingJanitor.recoveredFolderName))."
                self.discardUnfinishedNow(updated)
            }
            return
        }
        discardUnfinishedNow(state)
    }

    private func discardUnfinishedNow(_ state: ImportSessionState) {
        stopAutomaticContinuation()
        defer { busySessionIDs.remove(state.header.sessionID) }
        // A run of this import started meanwhile: its staged files and journal are in use, never deleted.
        if isImporting, session?.header.sessionID == state.header.sessionID {
            ImportLog.shared.append("Discard stopped: the import is running again")
            return
        }
        // Photos that exist only on the card: their list is saved in Files first, so the record of what
        // is missing survives removing this import from the list. If it cannot be saved, nothing is
        // discarded.
        if !SampleMode.isActive {
            let missing = MissingPhotos.list(sessions: [state], forCard: state.header.sourceID) { [self] fileID in
                guard state.header.sourceID == currentSourceID, let item = itemByID[fileID] else { return nil }
                return item.captureDate ?? item.modified.map { CaptureTimeReader.cameraClock(fromLocal: $0) }
            }
            if !missing.isEmpty {
                let folder = LibraryStore.shared.documentsURL.appendingPathComponent(ImportStagingJanitor.recoveredFolderName, isDirectory: true)
                do {
                    try MissingPhotosExport.save(photos: missing, cardName: state.header.sourceName, into: folder)
                    let note = "A list of \(missing.count == 1 ? "1 photo" : "\(missing.count.formatted()) photos") only on \(state.header.sourceName) is saved in \(AppIdentity.filesPath(ImportStagingJanitor.recoveredFolderName))."
                    message = [message, note].compactMap { $0 }.joined(separator: " ")
                } catch {
                    message = "The list of photos only on \(state.header.sourceName) could not be saved, so the import was kept in the list."
                    ImportLog.shared.append("Discard stopped: the missing photos list could not be saved")
                    return
                }
            }
        }
        let id = state.header.sessionID
        let onlyHere = state.filesOnlyInStaging
        try? FileManager.default.removeItem(at: ImportPaths.staging.appendingPathComponent(ImportJournal.folderName(id), isDirectory: true))
        ImportJournal.shared.clear(sessionID: id)
        if pendingResume?.header.sessionID == id { pendingResume = nil }
        if session?.header.sessionID == id { session = nil; summary = nil }
        if SampleMode.isActive {
            // Sample rows are not in the journal: remove exactly this one (re-reading the journal would empty the list).
            unfinishedSessions.removeAll { $0.header.sessionID == id }
            return
        }
        reloadUnfinishedSessions(forgetFinished: false)
        ImportLog.shared.append("Discarded the unfinished import from \(state.header.sourceName) (\(onlyHere) staged files deleted)")
    }

    /// Reads every unfinished import from the journal; finished ones with nothing kept are forgotten.
    func reloadUnfinishedSessions(forgetFinished: Bool) {
        applyJournals(ImporterModel.scanJournals(forgetFinished: forgetFinished, sample: SampleMode.isActive),
                      forgetFinished: forgetFinished)
    }

    /// Reads every journal; with `forgetFinished`, finished ones whose "already imported" record is complete (written
    /// from the journal first when it is not) are forgotten. Nonisolated: no screen state.
    nonisolated static func scanJournals(forgetFinished: Bool, sample: Bool) -> ImportJournalScan {
        var scan = ImportJournalScan()
        for state in ImportJournal.shared.loadAll() {
            if state.canBeForgotten {
                // A finished import whose "already imported" record could not be written: written
                // from its journal first, and the journal is kept until it is.
                if forgetFinished, !sample {
                    let lost = ImportLedger.shared.unrecordableUnitNames(for: state)
                    if !lost.isEmpty { scan.message = ImportNotRecordedWording.afterRelaunch(count: lost.count, card: state.header.sourceName) }
                }
                if forgetFinished, ImporterModel.ledgerRestored(from: state) {
                    ImportJournal.shared.clear(sessionID: state.header.sessionID)
                }
            } else {
                scan.unfinished.append(state)
            }
        }
        return scan
    }

    private func applyJournals(_ scan: ImportJournalScan, forgetFinished: Bool) {
        if let text = scan.message { message = text }
        let unfinished = scan.unfinished
        unfinishedSessions = unfinished
        if forgetFinished { marks.prune(keeping: Set(unfinished.map(\.header.sessionID))) }
        if pendingResume == nil || !unfinished.contains(where: { $0.header.sessionID == pendingResume?.header.sessionID }) {
            pendingResume = unfinished.first { $0.header.sourceID == currentSourceID } ?? unfinished.first
        }
    }

    /// Whether `ledger` holds every import `state`'s journal proves (written now if it did not).
    nonisolated static func ledgerRestored(from state: ImportSessionState, ledger: ImportLedger = .shared) -> Bool {
        do {
            let written = try ledger.restore(from: state)
            if written > 0 {
                ImportLog.shared.append("Recorded \(written) files of an earlier import from \(state.header.sourceName) as imported (the record could not be written then)")
            }
            let lost = ledger.unrecordableUnitNames(for: state)
            if !lost.isEmpty {
                ImportLog.shared.append("\(lost.count) items of an earlier import from \(state.header.sourceName) are in Photos but could not be recorded as imported: \(lost.prefix(20).joined(separator: ", "))")
            }
            return true
        } catch {
            ImportLog.shared.append("Could not record the files of an earlier import as imported yet: \(ImportErrorDetail(error).line); its journal is kept")
            return false
        }
    }

    /// Unfinished imports of other cards (or whose files need no card), for the banners.
    var otherUnfinishedSessions: [ImportSessionState] {
        unfinishedSessions.filter { $0.header.sourceID != currentSourceID && $0.header.sessionID != session?.header.sessionID }
    }

    /// Items Photos did not take whose copies are kept: moves them into the app's folder (visible in
    /// Files), so they are safe without Photos. They are never offered for deletion from the card.
    func keepFailedInAppFolder(_ target: ImportSessionState? = nil) {
        guard !isImporting, let state = target ?? session ?? pendingResume,
              !busySessionIDs.contains(state.header.sessionID) else { return }
        let ids = state.stagedFailedIDs
        guard !ids.isEmpty else { return }
        let source = StagedOnlyImportSource(id: state.header.sourceID, displayName: state.header.sourceName)
        let engine = makeEngine(source: source, options: state.header.options)
        busySessionIDs.insert(state.header.sessionID)
        Task {
            let (updated, kept, failures) = await engine.keepStagedInFolder(state: state, unitIDs: ids,
                                                                            root: LibraryStore.shared.documentsURL)
            self.busySessionIDs.remove(updated.header.sessionID)
            if self.session?.header.sessionID == updated.header.sessionID { self.session = updated }
            if updated.canBeForgotten { ImportJournal.shared.clear(sessionID: updated.header.sessionID) }
            self.reloadUnfinishedSessions(forgetFinished: false)
            if self.pendingResume?.header.sessionID == updated.header.sessionID {
                self.pendingResume = updated.canBeForgotten ? nil : updated
            }
            var text = kept == 1 ? "1 item Photos did not take is now in \(AppIdentity.filesPath()). It was not added to Photos." : "\(kept.formatted()) items Photos did not take are now in \(AppIdentity.filesPath()). They were not added to Photos."
            if !failures.isEmpty { text += failures.count == 1 ? " 1 could not be moved and is still kept in the app." : " \(failures.count.formatted()) could not be moved and are still kept in the app." }
            self.message = text
        }
    }

    /// The Stop button. The current Photos block and file finish cleanly; everything else stays to do.
    func cancel() {
        ImportLog.shared.append("Stop tapped")
        cancelFlag.stop(.user)
        // Also interrupts a long copy at once (the partial file is discarded; it stays to do).
        runTask?.cancel()
    }

    func finishShare() {
        for url in shareURLs {
            try? FileManager.default.removeItem(at: url.deletingLastPathComponent())
        }
        shareURLs = []
    }

    func done() {
        guard !isImporting else { return }
        summary = nil
        resumeNote = nil
        deleteReport = nil
        phase = currentSource == nil ? .noSource : .browsing
        setSelection([])
    }

    /// Files eligible for "Delete from card": verified in this session only.
    var deletableItems: [ImportItem] {
        // Only the card the session imported from (another card can have files with the same names),
        // and only files that still match what was copied (finding 4).
        guard let session, session.header.sourceID == currentSourceID else { return [] }
        let all = session.header.units.flatMap { $0 }.compactMap { itemByID[$0] }
        return ImportDeleteIdentity.deletable(all, state: session, currentVolume: currentVolumeSnapshot)
            .filter { keptOnCardSessionID != session.header.sessionID || keptOnCard[$0.id] == nil }
    }

    /// Checks that each imported copy is still there (Photos, or this app's folder), then asks to delete
    /// with the count that will really be deleted. When none is left, says why instead of asking.
    func askToDeleteFromCard() {
        // Never from a list still being read: the files it holds could still change ids (outside review).
        guard let session, !isImporting, !isScanning else { return }
        keptOnCard = [:]
        keptOnCardSessionID = nil
        let candidates = deletableItems
        guard !candidates.isEmpty else { return }
        let options = session.header.options
        let root = LibraryStore.shared.documentsURL
        let factory = engineFactory
        let source = currentSource
        Task {
            let missing: [String: String]
            if let factory, let source {
                // Tests: the fake destination.
                missing = ImportEngine.copiesMissing(candidates, state: session, destination: factory(source, options).destination)
            } else {
                missing = await Task.detached(priority: .userInitiated) { () -> [String: String] in
                    let destination: ImportDestination = options.destination == .appFolder
                        ? FolderImportDestination(kind: .appFolder, root: root) : PhotosImportDestination()
                    return ImportEngine.copiesMissing(candidates, state: session, destination: destination)
                }.value
            }
            guard self.session?.header.sessionID == session.header.sessionID else { return }
            self.keptOnCard = missing
            self.keptOnCardSessionID = session.header.sessionID
            if self.deletableItems.isEmpty {
                self.deleteReport = ImportDeleteReport(deleted: [], failed: candidates.compactMap { item in
                    missing[item.id].map { (item.filename, $0) }
                })
            } else {
                self.asksToDeleteFromCard = true
            }
        }
    }

    func deleteFromSource() {
        guard let session, let source = currentSource, session.header.sourceID == source.id, !isImporting, !isScanning else { return }
        let engine = ImportEngine(source: source, destination: makeDestination(for: session.header.options))
        let items = deletableItems
        deleteChecking = (0, items.count)
        Task {
            let report = await engine.deleteVerified(state: session, items: items, progress: { done, total in
                Task { @MainActor in self.deleteChecking = done >= total ? nil : (done, total) }
            })
            self.deleteChecking = nil
            self.deleteReport = report
            if var summary = self.summary {
                summary.deletedFromSource = report.deleted.count
                summary.deleteFailures = report.failed.map { "\($0.0): \($0.1)" }
                self.summary = summary
            }
            let deleted = Set(report.deleted)
            self.items.removeAll { deleted.contains($0.id) }
            self.recomputeImported()
        }
    }

    // MARK: Whole-library index

    func loadLibraryIndex() {
        guard PhotoAccess.hasFullLibrary() else {
            libraryIndexStatus = "Needs full access to Photos."
            libraryProvider = LibraryIndexProvider(records: [])
            return
        }
        let records = LibraryIndexStore.shared.records()
        libraryProvider = LibraryIndexProvider(records: records)
        libraryIndexStatus = records.isEmpty ? "Not built yet." : "\(PhotosWording.items(records.count).capitalizedFirst) from Photos indexed."
        updateLibraryIndex()
    }

    func updateLibraryIndex() {
        guard PhotoAccess.hasFullLibrary(), indexTask == nil else { return }
        indexCancel.set(false)
        let flag = indexCancel
        libraryIndexProgress = (0, 0)
        indexTask = Task { [weak self] in
            do {
                let records = try await LibraryIndexStore.shared.update(progress: { done, total in
                    Task { @MainActor in self?.libraryIndexProgress = (done, total) }
                }, isCancelled: { flag.isSet }, onPause: { paused in
                    Task { @MainActor in
                        self?.libraryIndexPaused = paused
                        if paused { ImportLog.shared.append("Photos index: paused while an import adds to Photos") }
                    }
                })
                guard let self else { return }
                self.libraryProvider = LibraryIndexProvider(records: records)
                self.libraryIndexStatus = "\(PhotosWording.items(records.count).capitalizedFirst) from Photos indexed."
                self.invalidateChecker()
                self.recomputeImported()
            } catch {
                if !(error is CancellationError) { ImportLog.shared.append("Photos index failed: \(ImportErrorDetail(error).line)") }
                self?.libraryIndexStatus = error is CancellationError ? "Checking stopped." : ImportErrorWording.indexFailed
            }
            self?.libraryIndexProgress = nil
            self?.libraryIndexPaused = false
            self?.indexTask = nil
            // Items waiting for the index are decided now.
            self?.recomputeImported()
        }
    }

    /// Checks the open card against Photos: one fetch of the Photos items whose dates fall in the
    /// card's span (a day wider on each side), off the main thread. Skipped when the span is already
    /// covered by the last check.
    func checkCardAgainstLibrary() {
        guard PhotoAccess.hasFullLibrary() else {
            cardLibraryCheckPending = false
            return
        }
        let snapshot = items
        let ranges = CardLibraryLookup.ranges(for: snapshot)
        guard !ranges.isEmpty else {
            cardLibraryCheckPending = false
            recomputeImported()
            return
        }
        if let done = cardLibraryRanges, done == ranges, cardLibraryTask == nil {
            return
        }
        cardLibraryTask?.cancel()
        cardLibraryCheckPending = true
        cardCheckGeneration += 1
        let generation = cardCheckGeneration
        let started = Date()
        let undated = CardLibraryLookup.undated(snapshot)
        let keep = CardLibraryLookup.timeFilter(for: snapshot)
        let days = ranges.reduce(0) { $0 + Int($1.upperBound.timeIntervalSince($1.lowerBound) / 86_400) }
        ImportLog.shared.append("Checking \(snapshot.count) files against Photos (\(ranges.count) date ranges, \(days) days)")
        cardLibraryTask = Task { [weak self] in
            // PhotoKit blocks: on its own queue, never a Swift concurrency thread that the import
            // and the library walk also need.
            // Watched like the RAW checks: Photos can be stuck in a resource listing for minutes.
            let answered = await PhotosWatchdog.run(seconds: 20) {
                await withCheckedContinuation { continuation in
                    CardLibraryLookup.queue.async {
                        continuation.resume(returning: CardLibraryLookup.live(ranges, keep: keep))
                    }
                }
            }
            // Only the newest check decides (an older one that ends late changes nothing).
            guard let self, self.cardCheckGeneration == generation else { return }
            guard let records = answered else {
                self.cardLibraryCheckPending = false
                self.cardLibraryTask = nil
                self.recomputeImported()
                ImportLog.shared.append("Photos did not answer the check of this card in 20 s; its items are shown as new")
                if self.message == nil {
                    self.message = ImportErrorWording.photosDidntAnswer
                }
                return
            }
            self.cardLibraryProvider = LibraryIndexProvider(records: records)
            self.cardLibraryRanges = ranges
            self.cardLibraryCheckPending = false
            self.cardLibraryTask = nil
            self.invalidateChecker()
            self.recomputeImported()
            let seconds = Date().timeIntervalSince(started)
            ImportLog.shared.append("Checked \(snapshot.count) files against Photos: \(records.count) Photos items at the card's times, \(ImportDurationText.short(seconds))"
                                    + (undated > 0 ? "; \(undated) items have no date and could not be checked against the library" : ""))
            if undated > 0 && self.message == nil {
                self.message = "\(undated == 1 ? "1 item" : "\(undated) items") could not be checked against your Photos library (no date)."
            }
        }
    }

    func cancelLibraryIndex() {
        indexCancel.set(true)
    }

    // MARK: Card names

    /// What can be read about a source's card: the volume for a card opened through Files; for a card
    /// or camera read directly only its name (identified by the device's id).
    func cardInfo(for source: ImportSource) -> CardVolumeInfo {
        if let folder = source as? FolderImportSource { return CardVolumeReader.read(folder.root) }
        return CardVolumeInfo(volumeName: source.displayName, volumeUUID: source.id)
    }

    /// Records each connected card and picks up its nickname.
    func refreshCardNames() {
        guard !SampleMode.isActive else { return }
        var names: [String: String] = [:]
        for entry in sources {
            let info = cardInfos[entry.id] ?? cardInfo(for: entry.source)
            cardInfos[entry.id] = info
            let record = cardRecords[entry.id] ?? CardNicknameStore.shared.see(info)
            cardRecords[entry.id] = record
            if let nickname = record.nickname { names[entry.id] = nickname }
        }
        if names != cardNames { cardNames = names }
    }

    func cardRecord(for sourceID: String) -> CardRecord? { cardRecords[sourceID] }
    func cardVolumeInfo(for sourceID: String) -> CardVolumeInfo? { cardInfos[sourceID] }

    /// The name to show for a source: its nickname, else its own name.
    func displayName(for sourceID: String?) -> String? {
        guard let sourceID else { return nil }
        return cardNames[sourceID] ?? sources.first { $0.id == sourceID }?.name
    }

    /// Saves a nickname and, when confirmed, also renames the card's own label.
    func renameCard(sourceID: String, nickname: String, renameVolume: Bool) -> CardRenameResult {
        guard let record = cardRecords[sourceID] else { return .nicknameOnly(reason: "The card is not connected.") }
        let source = sources.first { $0.id == sourceID }?.source
        let volumeURL = (source as? FolderImportSource)?.root
        let fileSystem = cardInfos[sourceID]?.fileSystem ?? .other
        let result = CardNamer(store: CardNicknameStore.shared).apply(nickname: nickname, to: record, volumeURL: volumeURL,
                                                                      fileSystem: fileSystem, renameVolume: renameVolume)
        cardRecords[sourceID] = CardNicknameStore.shared.records().first { $0.id == record.id } ?? record
        if case .volumeRenamed = result, let source {
            cardInfos[sourceID] = cardInfo(for: source)
        }
        refreshCardNames()
        ImportLog.shared.append("Card renamed in the app\(renameVolume ? " (card label: \(result))" : "")")
        return result
    }

    /// Name suggestions from the cameras and dates on the card.
    func cardNameSuggestions(for sourceID: String) -> [CardNameSuggestion] {
        guard let info = cardInfos[sourceID] else { return [] }
        let cameraNames = Array(Set(items.compactMap { CameraModel.fromEXIF(make: nil, model: $0.cameraModelName)?.shortName })).sorted()
        let dates = items.compactMap(\.captureDate)
        let existing = CardNicknameStore.shared.records().compactMap(\.nickname)
        return CardNameSuggester.suggestions(for: info, cameraNames: cameraNames, captureDates: dates, existingNicknames: existing)
    }

    // MARK: Remembered choices (spec 2.3)

    private var currentCardKey: String? { currentSourceID.flatMap { cardRecords[$0]?.id } }

    /// The camera model most of the open card's files name (the fallback key for remembered choices).
    var currentCameraModel: String? {
        var counts: [String: Int] = [:]
        for item in items { if let name = item.cameraModelName, !name.isEmpty { counts[name, default: 0] += 1 } }
        return counts.max { $0.value < $1.value }?.key
    }

    /// The choices now in effect for the open card.
    var currentChoices: RememberedImportChoices {
        RememberedImportChoices(options: options, newOnly: filter.notYetImported,
                                albumEnabled: PhotoAlbums.isEnabled(),
                                albumID: PhotoAlbums.storedAlbumID(), albumTitle: PhotoAlbums.chosenTitle())
    }

    /// Applies the choices last used with this card (or camera model), unless changed by hand.
    /// A card never seen starts with Settings › Import Defaults when they were set.
    func applyRememberedChoices(store: ImportChoicesStore = .shared, defaults: ImportDefaultsStore = .shared) {
        guard !optionsTouched else { return }
        guard let remembered = store.choices(cardKey: currentCardKey, cameraModel: currentCameraModel) else {
            rememberedChoices = nil
            if let chosen = defaults.load()?.forStorage() {
                // Only what the page sets: what to copy and where it goes (other options stay).
                var applied = options
                applied.what = chosen.options.what
                applied.rawJPEG = chosen.options.rawJPEG
                applied.destination = chosen.options.destination
                applied.deleteAfterImport = false
                applied.rememberDelete = false
                options = applied
                filter.notYetImported = chosen.newOnly
            }
            return
        }
        rememberedChoices = remembered
        var applied = remembered.options
        // Deleting originals is never carried over (spec 2.3).
        applied.deleteAfterImport = false
        applied.rememberDelete = false
        options = applied
        filter.notYetImported = remembered.newOnly
        UserDefaults.standard.set(remembered.albumEnabled, forKey: SettingsKey.importAlbumEnabled)
        if let title = remembered.albumTitle {
            PhotoAlbums.choose(id: remembered.albumID, title: title)
        }
    }

    /// Stores the choices of an import that starts now (never "delete from the card").
    func rememberChoices(store: ImportChoicesStore = .shared) {
        guard !SampleMode.isActive else { return }
        store.remember(currentChoices, cardKey: currentCardKey, cameraModel: currentCameraModel)
    }

    // MARK: Pause and End Import (spec 1.5)

    /// Pause: suspends and keeps progress. Not continued by itself afterwards; Resume continues.
    func pause() {
        if SampleMode.isActive, sampleRun != nil, importRunning, runTask == nil {
            pauseSampleRun()
            return
        }
        if let id = session?.header.sessionID, isImporting {
            setMark(.paused, for: id)
        } else if let id = pendingResume?.header.sessionID {
            setMark(.paused, for: id)
        }
        resumeAfterListing = nil
        stopAutomaticContinuation()
        if isImporting { cancel() }
    }

    /// Pause, End Import and Discard are the person's choice: nothing set up to carry the import on
    /// by itself after iOS paused it (the continuation when the run winds down, the wait for the
    /// camera to be listed again) may undo it.
    private func stopAutomaticContinuation() {
        interruptedByBackground = false
        sourceReturnWait?.cancel()
        sourceReturnWait = nil
        announceBackgroundContinue = nil
    }

    /// End Import… (after the confirmation): stops now and keeps everything; shown as Stopped.
    /// Nothing is deleted: the rest can still be imported ("Import 434 Photos").
    func endImport() {
        let id = isImporting ? session?.header.sessionID : (pendingResume?.header.sessionID ?? session?.header.sessionID)
        guard let id else { return }
        setMark(.ended, for: id)
        resumeAfterListing = nil
        stopAutomaticContinuation()
        ImportLog.shared.append("End Import tapped")
        if isImporting { cancel() }
    }

    func setMark(_ mark: ImportSessionMarks.Mark?, for sessionID: String) {
        marks.set(mark, for: sessionID)
        marksVersion += 1
    }

    /// The session End Import… would end (running, or unfinished on the open card), if any.
    var endableSession: ImportSessionState? {
        if isImporting { return session }
        if let pending = pendingResume, pending.header.sourceID == currentSourceID,
           marks.mark(for: pending.header.sessionID) != .ended { return pending }
        return nil
    }

    /// Counts for the End Import confirmation.
    var endCounts: (added: Int, left: Int) {
        guard let state = endableSession else { return (0, 0) }
        let total = state.header.units.count
        let added = isImporting ? (liveCounts?.added ?? min(total, runBaseline + progress.deliveredUnits)) : ImporterModel.addedCount(state)
        return (added, max(0, total - added))
    }

    /// Counts for End Import… from the activity pill: also for a paused import whose card is not the open one.
    var pillEndCounts: (added: Int, left: Int) {
        if isImporting || endableSession != nil { return endCounts }
        guard let state = pendingResume else { return (0, 0) }
        let added = ImporterModel.addedCount(state)
        return (added, max(0, state.header.units.count - added))
    }

    /// The card's name for End Import… from the activity pill.
    var pillEndCardName: String {
        let state = isImporting ? session : (endableSession ?? pendingResume)
        return state.map { displayName(for: $0.header.sourceID) ?? $0.header.sourceName } ?? "the card"
    }

    /// Photos of a session in Photos (added, or found already there).
    static func addedCount(_ state: ImportSessionState) -> Int {
        // A pair whose RAW check is pending is in Photos (not verified: never offered for deletion).
        ImportJournalCounts(state).added
    }

    // MARK: Status of the open card (spec 1.2)

    var statusInput: ImportStatusInput {
        _ = marksVersion
        let name = displayName(for: currentSourceID) ?? currentSource?.displayName ?? session?.header.sourceName ?? "the card"
        var input = ImportStatusInput(cardName: name)
        input.listFailure = listFailure
        input.cardConnected = currentSource != nil
        let onThisCard: (ImportSessionState) -> Bool = { [currentSourceID, currentSource] state in
            currentSource == nil || state.header.sourceID == currentSourceID
        }
        if isImporting, let state = session, onThisCard(state) {
            return runningInput(state, base: input)
        }
        if resumeAfterListing != nil, isScanning, let pending = pendingResume, pending.header.sourceID == currentSourceID {
            input.stage = .checking
            input.total = pending.header.units.count
            input.added = ImporterModel.addedCount(pending)
            return input
        }
        if let summary, let state = session, onThisCard(state) {
            return endedInput(state: state, summary: summary, base: input)
        }
        if let pending = pendingResume, pending.header.sourceID == currentSourceID, currentSourceID != nil {
            input.stage = .unfinished
            let counts = ImportJournalCounts(pending)
            input.total = counts.total
            input.added = counts.added
            input.failed = counts.failed
            input.failedKept = counts.failedKept
            input.needCard = counts.needCard
            input.rawUnconfirmed = counts.rawUnconfirmed
            input.cardNeeded = cardRemovalVerdict(forSource: pending.header.sourceID).count
            input.notImported = cardFilesNotImported(forSource: pending.header.sourceID)
            input.incompleteListing = cardListingIncomplete(forSource: pending.header.sourceID)
            switch marks.mark(for: pending.header.sessionID) {
            case .ended?: input.ended = true
            case .paused?: input.pauseCause = .you
            case nil:
                let reason = history.first { $0.id == pending.header.sessionID }?.stopReason
                input.pauseCause = ImportStatusWording.pauseCause(reason)
                    ?? (counts.needCard == 0 && counts.stagedToAdd > 0 ? .waiting : .appClosed)
                input.pausedWhileLocked = reason == .systemPaused && pausedLocked.contains(pending.header.sessionID)
            }
            // The card is read and shows none of what is left: say so (Resume would add nothing).
            if !input.ended, cardShowsNoneOf(pending) {
                input.pauseCause = .notListed
                input.cardShowsNone = true
            }
            return input
        }
        // Another card's unfinished import waits for its card while this one is connected.
        if let other = otherCardWaiting {
            input.otherCard = ImportStatusInput.OtherCard(
                name: displayName(for: other.header.sourceID) ?? other.header.sourceName,
                added: ImporterModel.addedCount(other),
                left: max(0, other.header.units.count - ImporterModel.addedCount(other)))
        }
        return input
    }

    /// Different card connected (spec 2.7): an unfinished import (not paused or ended by the person)
    /// still needs a card that is not connected, while another card is open and idle.
    var otherCardWaiting: ImportSessionState? {
        _ = marksVersion
        guard let open = currentSourceID, currentSource != nil, !isImporting, summary == nil,
              !differentCardDismissed.contains(open) else { return nil }
        return unfinishedSessions.first { state in
            state.header.sourceID != open
                && !sources.contains { $0.id == state.header.sourceID }
                && marks.mark(for: state.header.sessionID) == nil
                && state.remaining(includingFailed: false).count > state.stagedAwaitingIDs.count
        }
    }

    /// What the open card holds that this import leaves out (counted as photos, videos and files).
    var currentExclusions: ImportExclusions {
        var exclusions = ImportExclusions()
        exclusions.alreadyInPhotos = alreadyInPhotosCount
        if !filter.includeRejectedEarlier { exclusions.rejectedEarlier = rejectedEarlierCount }
        let notImported = items.filter { importedReasons[$0.id] == nil && (filter.includeRejectedEarlier || !rejectedEarlierIDs.contains($0.id)) }
        if !ImportOptionsWording.includesVideos(options) {
            exclusions.videosNotIncluded = notImported.filter { $0.kind == .video }.count
        }
        switch ImportRawChoice(options) {
        case .jpegOnly: exclusions.rawNotIncluded = notImported.filter { $0.kind == .raw }.count
        case .rawOnly: exclusions.jpegNotIncluded = notImported.filter(\.isJPEG).count
        case .together, .separate: break
        }
        // Folders or files the card would not let the listing read: what they hold is not in the list.
        exclusions.unreadable = currentSource?.unreadableCount ?? 0
        // Without access to the whole library, photos the app did not import itself cannot be checked.
        if !PhotoAccess.hasFullLibrary() {
            let pending = notImported.filter { scanStatus(of: $0) == .checking }
            exclusions.couldntCheck = ImportPlanner.units(for: pending, options: options).count
        }
        return exclusions
    }

    private func otherCardWaitingIgnoringOpen(_ sourceID: String) -> ImportSessionState? {
        unfinishedSessions.first { state in
            state.header.sourceID != sourceID && !sources.contains { $0.id == state.header.sourceID }
                && marks.mark(for: state.header.sessionID) == nil
                && state.remaining(includingFailed: false).count > state.stagedAwaitingIDs.count
        }
    }

    /// "Open Card B": start a new import from the card that is connected.
    func openThisCard() {
        guard let open = currentSourceID else { return }
        differentCardDismissed.insert(open)
        if !plannedUnits.isEmpty { startSheetSourceID = open }
    }

    /// The status of a finished run of `state` (also for its notification).
    func endedInput(state: ImportSessionState, summary: ImportRunSummary, base: ImportStatusInput? = nil) -> ImportStatusInput {
        var input = base ?? ImportStatusInput(cardName: displayName(for: state.header.sourceID) ?? state.header.sourceName)
        do {
            input.stage = .ended
            let counts = ImportJournalCounts(state)
            input.total = counts.total
            input.added = counts.added
            input.newlyAdded = summary.imported
            input.newlyAddedVideos = summary.importedVideos
            input.notRecorded = summary.notRecorded
            input.rawCheckPending = max(summary.rawCheckPending, state.rawCheckPendingIDs.count)
            input.rawUnconfirmed = counts.rawUnconfirmed
            input.alreadyInPhotos = summary.skippedAlreadyImported
            // From the journal, not only this run: failures of an earlier run still count.
            input.failed = max(counts.failed, summary.failed.count + summary.skippedForSpace.count)
            input.failedKept = counts.failedKept
            input.needCard = counts.needCard
            input.cardNeeded = cardRemovalVerdict(forSource: state.header.sourceID).count
            input.notImported = cardFilesNotImported(forSource: state.header.sourceID)
            input.incompleteListing = cardListingIncomplete(forSource: state.header.sourceID)
            input.cardShowsNone = (input.needCard ?? 0) > 0 && cardShowsNoneOf(state)
            input.tookSeconds = lastRunSeconds
            input.ended = marks.mark(for: state.header.sessionID) == .ended
            if marks.mark(for: state.header.sessionID) == .paused {
                input.pauseCause = ImportStatusInput.PauseCause.you
            } else {
                input.pauseCause = ImportStatusWording.pauseCause(summary.stopReason, free: ImportSpace.availableBytes())
            }
            input.pausedWhileLocked = summary.stopReason == .systemPaused && summary.stopDiagnostics?.screenLocked == true
            if input.pauseCause == nil, input.failed == 0, input.added < input.total {
                // "Not found on the card" only for photos that really need it, with their true count;
                // photos already copied here just wait for Photos.
                input.pauseCause = (input.needCard ?? 0) > 0 ? .notListed : .waiting
            }
            input.cardConnected = currentSource != nil && state.header.sourceID == currentSourceID
            if input.pauseCause == .disconnected, input.cardConnected, summary.leftByDisconnect.isEmpty,
               summary.leftOnCard > 0, (input.needCard ?? 0) > 0 {
                // The run stopped because the card's list did not have some photos (`unlistedStayOnCard`),
                // not because the card left: it is connected. Never "Reconnect" a connected card.
                input.pauseCause = .notListed
            }
            if let run = runExclusions, run.sessionID == state.header.sessionID {
                input.exclusions = run.exclusions
            }
            if case .storage? = input.pauseCause {
                // Not Enough Storage figures: what the photos left need, plus working space.
                let remainingIDs = Set(state.remaining(includingFailed: false))
                let left = units(for: state).filter { remainingIDs.contains($0.id) }
                if !left.isEmpty {
                    let estimate = ImportSpace.estimate(units: left, available: ImportSpace.availableBytes(),
                                                        destination: state.header.options.destination,
                                                        keepCopy: state.header.options.alsoKeepCopy)
                    let size = ImportPlanner.totalSize(left)
                    input.storageRemaining = size
                    input.storageWorking = max(0, estimate.needed - size)
                    input.pauseCause = .storage(needed: nil, free: estimate.available)
                }
            }
        }
        return input
    }

    /// The block of the open card; after a run that added something, the button is the first that
    /// applies of: Resume {other card} (another import is paused or needs a card) > Done.
    /// The running import's input, whichever card is open (also for the activity pill).
    func runningInput(_ state: ImportSessionState, base: ImportStatusInput? = nil) -> ImportStatusInput {
        var input = base ?? ImportStatusInput(cardName: state.header.sourceName)
        input.stage = .running
        input.cardName = displayName(for: state.header.sourceID) ?? state.header.sourceName
        input.total = runSessionTotal
        input.added = min(runSessionTotal, runBaseline + progress.deliveredUnits)
        input.copied = min(runSessionTotal, runBaseline + progress.cardUnitsDone)
        if let counts = liveCounts {
            input.total = counts.total
            input.added = counts.added
            input.copied = counts.copied
        }
        input.rawCheckPending = progress.rawChecksWaiting
        // "Keeps going" only while a continued task is really held, and not for a camera or card read
        // through ImageCaptureCore (iOS may close its session while the app is away).
        let readsCard = !addingStagedOnly && !cardFinished
        input.leaveAppLine = LeaveAppPolicy.line(.cardImport, mode: LeaveAppPolicy.mode(
            .cardImport, continuedTask: background.keepsRunningInBackground,
            sourceMayPause: readsCard && runSourceMayPause))
        input.cardFinished = cardFinished
        input.stagedOnly = addingStagedOnly
        input.cardNeeded = cardRemovalVerdict(forSource: state.header.sourceID).count
        input.notImported = cardFilesNotImported(forSource: state.header.sourceID)
        input.incompleteListing = cardListingIncomplete(forSource: state.header.sourceID)
        // The bar covers both steps by size and continues from the photos done before this run.
        let runUnits = max(0, runSessionTotal - runBaseline)
        let runFraction = progress.bytesTotal > 0 ? Double(progress.bytesDone) / Double(progress.bytesTotal) : 0
        input.bytesDone = Int64((Double(runBaseline) + runFraction * Double(runUnits)) * 1_000)
        input.bytesTotal = Int64(max(1, runSessionTotal) * 1_000)
        if let counts = liveCounts {
            input.bytesDone = Int64(counts.added) * 1_000
            input.bytesTotal = Int64(max(1, counts.total)) * 1_000
        }
        input.timeLine = photosIsSlow ? "Photos is taking a long time to answer" : timeLeftText
        input.filesTotal = runFilesTotal
        input.filesCopied = min(runFilesTotal, runFilesBaseline + progress.cardFilesDone)
        if let counts = liveCounts {
            input.filesTotal = counts.totalFiles
            input.filesCopied = counts.copiedFiles
        }
        return input
    }

    /// The running import's block, whichever card is open.
    var runningBlock: ImportStatusBlock? {
        guard isImporting, let state = session else { return nil }
        return ImportStatusWording.block(runningInput(state))
    }

    var statusBlock: ImportStatusBlock? {
        guard var block = ImportStatusWording.block(statusInput) else { return nil }
        if block.status == .done, let other = resumableOtherSession {
            block.button = .resumeOther(card: displayName(for: other.header.sourceID) ?? other.header.sourceName,
                                        sessionID: other.header.sessionID)
        }
        return block
    }

    /// Another card's unfinished import that can go on now (its card is connected, or its files are
    /// already copied), not paused or ended by the person.
    var resumableOtherSession: ImportSessionState? {
        _ = marksVersion
        return unfinishedSessions.first { state in
            state.header.sessionID != session?.header.sessionID
                && marks.mark(for: state.header.sessionID) == nil
                && (sources.contains { $0.id == state.header.sourceID } || !state.stagedAwaitingIDs.isEmpty)
        }
    }

    /// F1: a notification when an import ends while the app is not in front (none for Nothing New,
    /// Stopped or a pause the person chose).
    private func notifyIfInBackground(state: ImportSessionState, summary: ImportRunSummary) {
        guard !SampleMode.isActive, UIApplication.shared.applicationState != .active else { return }
        let input = endedInput(state: state, summary: summary)
        guard let block = ImportStatusWording.block(input),
              let content = ImportNotificationWording.content(card: input.cardName, block: block, input: input) else { return }
        ImportReviewNotificationCenter.keep(ImportReviewNotification.offer(state: state, isDone: block.status == .done))
        notifier.send(content, id: state.header.sessionID, urgent: block.status == .needsYou)
    }

    /// Resumes another card's import from the finish screen.
    func resumeOther(sessionID: String) {
        guard let state = unfinishedSessions.first(where: { $0.header.sessionID == sessionID }) else { return }
        done()
        if sources.contains(where: { $0.id == state.header.sourceID }), currentSourceID != state.header.sourceID {
            select(state.header.sourceID)
        }
        resume(state)
    }

    /// Photos identifiers of what the last import of the open card added (for Adjust Capture Time and
    /// Match Locations: only photos this app imported are changed).
    var importedAssetIDs: [String] {
        guard let state = session, state.header.sourceID == currentSourceID else { return [] }
        return state.unitIDs.compactMap { id -> String? in
            if case .done(let asset?) = state.status(of: id) { return asset }
            return nil
        }
    }

    /// The import `importedAssetIDs` belong to (its History entry has the same id).
    var importedSessionID: String? {
        guard let state = session, state.header.sourceID == currentSourceID else { return nil }
        return state.header.sessionID
    }

    /// Photos of the last run that are on the open card's listing (for the finish strip), newest last.
    var addedUnits: [ImportUnit] {
        guard let state = session, state.header.sourceID == currentSourceID else { return [] }
        return state.header.units.compactMap { ids -> ImportUnit? in
            guard case .done = state.status(of: ids.joined(separator: "+")) else { return nil }
            let found = ids.compactMap { itemByID[$0] }
            return found.count == ids.count ? ImportUnit(items: found) : nil
        }
    }

    // MARK: Screenshot mode

    /// Screenshot mode only (sample data): a running import, without running anything.
    func showSampleRun(session: ImportSessionState, progress: ImportProgressSnapshot, eta: ImportETA?, cardFinished: Bool) {
        guard SampleMode.isActive else { return }
        importRunning = true
        phase = .importing
        self.session = session
        runSessionTotal = session.header.units.count
        runFilesTotal = session.header.units.reduce(0) { $0 + $1.count }
        runBaseline = 0
        runStartedAt = Date().addingTimeInterval(-120)
        self.progress = progress
        self.eta = eta
        self.cardFinished = cardFinished
        timeLeftText = eta?.overallLine ?? "Estimating\u{2026}"
        sampleRun = (session, eta, cardFinished)
        startSampleTicks()
    }

    /// Sample mode only: Pause on the sample run. It stops where it is and shows as Paused (what the
    /// real Pause leaves behind), so tests can tap Pause and Resume without an engine.
    private func pauseSampleRun() {
        guard let run = sampleRun else { return }
        sampleTickTask?.cancel()
        sampleTickTask = nil
        let total = run.session.header.units.count
        let done = min(total, max(0, progress.deliveredUnits))
        let paused = SampleData.sampleSession(remaining: total - done, done: done)
        setMark(.paused, for: paused.header.sessionID)
        importRunning = false
        var summary = ImportRunSummary()
        summary.imported = done
        summary.importedFiles = done
        summary.stopReason = .userStopped
        showSampleResult(session: paused, summary: summary)
    }

    /// Sample mode only: Resume on the paused sample run: the same run goes on from its counts.
    private func resumeSampleRun() {
        guard let run = sampleRun else { return }
        setMark(nil, for: run.session.header.sessionID)
        summary = nil
        pendingResume = nil
        unfinishedSessions = []
        showSampleRun(session: run.session, progress: progress, eta: run.eta, cardFinished: run.cardFinished)
    }

    /// Sample mode only, with `-SampleTick YES`: the counts of the sample run move four times a second,
    /// as they do in a real import, so a screen is tested while its model keeps publishing.
    private func startSampleTicks() {
        sampleTickTask?.cancel()
        sampleTickTask = nil
        guard SampleMode.ticks else { return }
        sampleTickTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: SampleMode.tickNanoseconds)
                guard let self, self.importRunning else { return }
                var next = self.progress
                guard next.unitsDone + 2 < next.unitsTotal else { continue }
                next.unitsDone += 1
                next.cardUnitsDone += 1
                next.cardFilesDone += 1
                next.deliveredUnits += 1
                next.bytesDone += 1_000_000
                self.progress = next
            }
        }
    }

    /// Screenshot mode only: the result of a run, with its session (unfinished when items are left).
    func showSampleResult(session: ImportSessionState, summary: ImportRunSummary) {
        guard SampleMode.isActive else { return }
        self.session = session
        self.summary = summary
        lastRunSeconds = 660
        unfinishedSessions = session.isComplete ? [] : [session]
        pendingResume = session.isComplete ? nil : session
        phase = .finished
    }

    /// Screenshot mode only: an unfinished import of the open card.
    func showSampleUnfinished(_ state: ImportSessionState) {
        guard SampleMode.isActive else { return }
        unfinishedSessions = [state]
        pendingResume = state
    }

    // MARK: Folder bookmark

    private func rememberBookmark(_ url: URL) {
        let accessing = url.startAccessingSecurityScopedResource()
        defer { if accessing { url.stopAccessingSecurityScopedResource() } }
        if let data = try? url.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil) {
            UserDefaults.standard.set(data, forKey: SettingsKey.importFolderBookmark)
            rememberedFolderName = url.lastPathComponent
        }
    }

    private func rememberedFolder() -> URL? {
        guard let data = UserDefaults.standard.data(forKey: SettingsKey.importFolderBookmark) else { return nil }
        var isStale = false
        guard let url = try? URL(resolvingBookmarkData: data, options: [], relativeTo: nil, bookmarkDataIsStale: &isStale) else {
            return nil
        }
        return url
    }
}

/// Import messages that used to show raw system text: what happened, whether photos are safe, what to
/// do. The system's own text goes to the Import Log.
enum ImportErrorWording {
    static let didntStart = "The import didn\u{2019}t start. Nothing was copied, and the card is unchanged. Try again; if it fails again, reconnect the card."

    static func queuedDidntStart(_ card: String) -> String {
        "The next import (from \(NameInText.quoted(card))) didn\u{2019}t start. \(NameInText.quoted(card)) is unchanged. Open it and tap Import."
    }

    static let notInAlbum = "The photos are in Photos, but they couldn\u{2019}t be added to the album. Nothing was lost. Try again, or add them in Photos."
    static let indexFailed = "Couldn\u{2019}t read your Photos library to spot photos you already have. Imports still work; some may be added twice."
    static let photosDidntAnswer = "Photos didn\u{2019}t respond, so photos you already have may be added again. Nothing is lost."
}
