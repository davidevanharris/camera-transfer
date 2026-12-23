import Foundation
import ActivityKit

// The app's side of the import Live Activity (Lock Screen and Dynamic Island). The widget extension
// CameraTransferLiveActivity draws it; both share ImportActivityAttributes (LiveActivityShared/).
//
// - Local updates only: no push token is requested (pushType nil) and nothing here uses the network.
// - Updates are throttled (LiveActivityThrottle): at most every few seconds, state changes at once.
// - A running activity carries a stale date a little ahead and is refreshed while the app runs; when
//   iOS suspends the app (locked phone without a continued task), the activity turns stale and reads
//   "Paused · open the app" instead of a frozen bar.
// - Live Activities switched off by the user (Settings > Photo Super App > Live Activities), an iPad,
//   or a refusal by the system: nothing is shown and the work runs as before. If the user removes the
//   activity while it runs, it is not started again for that job.
// - Leftovers from an earlier run of the app (killed during an import) are ended at the first start.

/// The system seam, so the controller is tested without ActivityKit.
@MainActor
protocol LiveActivityPresenting: AnyObject {
    /// The user allows Live Activities for this app (and the device supports them).
    var areActivitiesEnabled: Bool { get }
    /// The activity is still on screen (not ended or removed by the user or the system).
    var isAlive: Bool { get }
    func request(kind: ImportActivityAttributes.Kind, content: ImportActivityAttributes.ContentState, staleDate: Date?) throws
    func update(content: ImportActivityAttributes.ContentState, staleDate: Date?)
    func end(content: ImportActivityAttributes.ContentState, dismissAt: Date)
}

/// One job's Live Activity. Call `start` when the work begins, `update` (or the shortcuts) as it goes and
/// `end`/`finish` once. All on the main actor; every call is cheap and safe when nothing is shown.
@MainActor
final class ImportLiveActivity {
    typealias RunState = ImportActivityAttributes.RunState

    let kind: ImportActivityAttributes.Kind
    private let presenter: LiveActivityPresenting
    private let now: () -> Date
    private let usesTimer: Bool
    private(set) var throttle: LiveActivityThrottle
    /// The latest progress the job reported (sent or still pending).
    private(set) var current: LiveActivityProgress?
    /// An activity is on screen for this job.
    private(set) var isShowing = false
    private var timer: Task<Void, Never>?
    private var loggedDisabled = false

    /// A running activity turns stale this long after its last update.
    var staleAfter: TimeInterval = 90
    /// A finished activity stays on the Lock Screen this long.
    var dismissAfter: TimeInterval = 10 * 60
    var log: (String) -> Void = { ImportLog.shared.append("Live Activity: " + $0) }

    init(kind: ImportActivityAttributes.Kind,
         presenter: LiveActivityPresenting,
         now: @escaping () -> Date = { Date() },
         throttle: LiveActivityThrottle = LiveActivityThrottle(),
         usesTimer: Bool = true) {
        self.kind = kind
        self.presenter = presenter
        self.now = now
        self.throttle = throttle
        self.usesTimer = usesTimer
    }

    /// Unit tests run inside the app; they must never put a real activity on the simulator's screen.
    nonisolated static var isRunningUnitTests: Bool {
        ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil || NSClassFromString("XCTestCase") != nil
    }

    /// The real one, or nil in unit tests.
    static func makeDefault(kind: ImportActivityAttributes.Kind) -> ImportLiveActivity? {
        guard !isRunningUnitTests else { return nil }
        return ImportLiveActivity(kind: kind, presenter: SystemLiveActivityPresenter())
    }

    // MARK: Main API

    func start(_ progress: LiveActivityProgress) {
        current = progress
        if isShowing && presenter.isAlive {
            // A new job on the same driver: show it at once.
            throttle.reset()
            send(progress)
            return
        }
        stopShowing()
        guard presenter.areActivitiesEnabled else {
            if !loggedDisabled { log("off (switched off in Settings or not supported here)") }
            loggedDisabled = true
            return
        }
        let at = now()
        do {
            try presenter.request(kind: kind, content: progress.contentState(now: at), staleDate: staleDate(for: progress, at: at))
        } catch {
            log("not started: \(error.localizedDescription)")
            return
        }
        isShowing = true
        throttle.reset()
        throttle.didSend(progress, at: at)
        startTimer()
    }

    func update(_ progress: LiveActivityProgress) {
        current = progress
        guard isShowing else { return }
        guard presenter.isAlive else {
            log("removed by the user or the system; not shown again for this job")
            stopShowing()
            return
        }
        flush()
    }

    /// Ends the activity with a final state; it stays visible for `dismissAfter` (0 = removed at once).
    func end(_ final: LiveActivityProgress, dismissAfter: TimeInterval? = nil) {
        current = final
        guard isShowing else { return }
        let at = now()
        if presenter.isAlive {
            presenter.end(content: final.contentState(now: at), dismissAt: at.addingTimeInterval(max(0, dismissAfter ?? self.dismissAfter)))
        }
        throttle.didSend(final, at: at)
        stopShowing()
    }

    /// Called by the timer every `minInterval`; sends a held-back update or a keep-alive. Exposed for tests.
    func tick() {
        guard isShowing else { return }
        guard presenter.isAlive else {
            log("removed by the user or the system; not shown again for this job")
            stopShowing()
            return
        }
        flush()
    }

    // MARK: Shortcuts (keep the rest of the current progress)

    func report(fraction: Double, title: String? = nil, phase: String? = nil) {
        guard var progress = current else { return }
        progress.fraction = fraction
        if let title { progress.title = title }
        if let phase { progress.phase = phase }
        progress.state = .running
        update(progress)
    }

    func report(done: Int, total: Int, title: String? = nil, phase: String? = nil) {
        guard var progress = current else { return }
        progress.done = done
        progress.total = total
        progress.fraction = nil
        if let title { progress.title = title }
        if let phase { progress.phase = phase }
        progress.state = .running
        update(progress)
    }

    func setPhase(_ phase: String) {
        guard var progress = current else { return }
        progress.phase = phase
        update(progress)
    }

    func setTimeRemaining(_ seconds: TimeInterval?) {
        guard var progress = current else { return }
        progress.secondsRemaining = seconds
        update(progress)
    }

    func setState(_ state: RunState, phase: String? = nil) {
        guard var progress = current else { return }
        progress.state = state
        if let phase { progress.phase = phase }
        if state != .running { progress.secondsRemaining = nil }
        if state.isFinal {
            end(progress)
        } else {
            update(progress)
        }
    }

    /// The words for this activity's states (JobStatusRules); nil = the kind's.
    var words: JobWords?

    private var resolvedWords: JobWords {
        if let words { return words }
        switch kind {
        case .importing: return .importing
        case .wireless: return .download
        case .analysis: return .analysis
        case .pairing: return .pairing
        case .backup: return .backup
        case .video: return .export
        case .editing, .other: return .generic(running: current?.title ?? "")
        }
    }

    /// The work was paused to resume later (the app is in the background). Never "failed", never "done".
    func pause() {
        guard var progress = current else { return }
        progress.title = JobStatusRules.title(resolvedWords, .paused)
        progress.phase = JobStatusRules.openToContinue
        progress.secondsRemaining = nil
        progress.state = .paused
        update(progress)
    }

    /// Ends with the outcome of a job, in the same words as the system's indicator.
    func finish(_ outcome: BackgroundWorkOutcome) {
        guard var progress = current else { return }
        let state = JobStatusRules.state(for: outcome)
        progress.secondsRemaining = nil
        if state == .finished, progress.total > 0 { progress.done = progress.total }
        let snapshot = JobSnapshot(state: state, done: progress.total > 0 ? progress.done : nil,
                                   total: progress.total > 0 ? progress.total : nil, fraction: progress.fraction)
        let words = resolvedWords
        progress.title = JobStatusRules.title(words, state)
        progress.phase = JobStatusRules.liveActivityDetail(words, snapshot)
        switch state {
        case .finished:
            progress.state = .done
            if progress.fraction != nil { progress.fraction = 1 }
        case .stopped: progress.state = .stopped
        case .failed: progress.state = .needsYou
        case .paused, .running: progress.state = .paused
        }
        if state == .paused {
            progress.phase = JobStatusRules.openToContinue
            update(progress)
        } else {
            end(progress)
        }
    }

    // MARK: Internals

    private func flush() {
        guard let progress = current else { return }
        switch throttle.decide(progress, now: now()) {
        case .sendNow: send(progress)
        case .wait, .skip: break
        }
    }

    private func send(_ progress: LiveActivityProgress) {
        let at = now()
        presenter.update(content: progress.contentState(now: at), staleDate: staleDate(for: progress, at: at))
        throttle.didSend(progress, at: at)
    }

    private func staleDate(for progress: LiveActivityProgress, at date: Date) -> Date? {
        progress.state == .running ? date.addingTimeInterval(staleAfter) : nil
    }

    private func stopShowing() {
        isShowing = false
        timer?.cancel()
        timer = nil
    }

    private func startTimer() {
        guard usesTimer else { return }
        timer?.cancel()
        let interval = max(1, throttle.minInterval)
        timer = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: UInt64(interval * 1_000_000_000))
                guard let self, !Task.isCancelled else { return }
                self.tick()
            }
        }
    }
}

extension ImportActivityAttributes.Kind {
    /// Which symbol each job shows. A table, not a switch, so a job kind added elsewhere still builds
    /// (it shows the generic symbol until it is listed here).
    static let forWork: [BackgroundWorkKind: ImportActivityAttributes.Kind] = [
        .importing: .importing,
        .wirelessCatchUp: .wireless,
        .rawPairing: .pairing,
        .cullingAnalysis: .analysis,
        .verifiedBackup: .backup,
        .storyEdit: .editing,
        .videoExport: .video,
    ]

    init(_ kind: BackgroundWorkKind) {
        self = Self.forWork[kind] ?? .other
    }
}

// MARK: - ActivityKit

/// ActivityKit with local updates only.
///
/// Every ActivityKit call (asking whether activities are allowed, requesting, updating, ending) can wait
/// on the system for a long time; `Activity.request` is a synchronous call to another process. None of
/// them may run on the main thread: the screen would stop answering while the system is slow. They all
/// run on `LiveActivityWorker`, one after another, and this class only keeps what the last call found.
@MainActor
final class SystemLiveActivityPresenter: LiveActivityPresenting {
    private let worker = LiveActivityWorker()
    /// Calls go to the system one after another, in order.
    private var lastOperation: Task<Void, Never>?
    /// A request is on its way and has not been answered yet.
    private var pending = false
    /// What the last finished call found: the activity is on screen.
    private var alive = false
    /// What the system last said; allowed until it says otherwise (the request itself checks again).
    private static var enabledCache = true
    private static var askedEnabled = false

    init() {
        Self.refreshEnabled()
    }

    var areActivitiesEnabled: Bool { Self.enabledCache }

    var isAlive: Bool { pending || alive }

    func request(kind: ImportActivityAttributes.Kind, content: ImportActivityAttributes.ContentState, staleDate: Date?) throws {
        pending = true
        enqueue { [worker] in await worker.request(kind: kind, content: content, staleDate: staleDate) }
    }

    func update(content: ImportActivityAttributes.ContentState, staleDate: Date?) {
        guard isAlive else { return }
        enqueue { [worker] in await worker.update(content: content, staleDate: staleDate) }
    }

    func end(content: ImportActivityAttributes.ContentState, dismissAt: Date) {
        guard isAlive else { return }
        enqueue(endsActivity: true) { [worker] in await worker.end(content: content, dismissAt: dismissAt) }
        pending = false
        alive = false
    }

    /// Runs `work` off the main thread after the calls before it, then keeps what it found.
    private func enqueue(endsActivity: Bool = false, _ work: @escaping @Sendable () async -> LiveActivityWorker.Found) {
        let previous = lastOperation
        lastOperation = Task { @MainActor [weak self] in
            await previous?.value
            let found = await work()
            guard let self, !endsActivity else { return }
            self.pending = false
            self.alive = found.alive
            if let enabled = found.enabled { Self.enabledCache = enabled }
        }
    }

    /// Asks the system once, in the background, whether Live Activities are allowed.
    private static func refreshEnabled() {
        guard !askedEnabled else { return }
        askedEnabled = true
        Task.detached(priority: .utility) {
            let enabled = ActivityAuthorizationInfo().areActivitiesEnabled
            await MainActor.run { enabledCache = enabled }
        }
    }
}

/// Owns the system activity and talks to ActivityKit, never on the main thread.
actor LiveActivityWorker {
    struct Found: Sendable {
        var alive: Bool
        /// Set by a request: what the system said about Live Activities being allowed.
        var enabled: Bool?
    }

    private var activity: Activity<ImportActivityAttributes>?
    private static var endedLeftovers = false

    private var found: Found {
        guard let activity else { return Found(alive: false) }
        let state = activity.activityState
        return Found(alive: state == .active || state == .stale)
    }

    func request(kind: ImportActivityAttributes.Kind, content: ImportActivityAttributes.ContentState, staleDate: Date?) async -> Found {
        guard ActivityAuthorizationInfo().areActivitiesEnabled else {
            activity = nil
            return Found(alive: false, enabled: false)
        }
        await endLeftoversOnce()
        if let old = activity {
            await old.end(nil, dismissalPolicy: .immediate)
            activity = nil
        }
        do {
            activity = try Activity<ImportActivityAttributes>.request(
                attributes: ImportActivityAttributes(kind: kind),
                content: ActivityContent(state: content, staleDate: staleDate),
                pushType: nil)
        } catch {
            activity = nil
            ImportLog.shared.append("Live Activity: not started: \(error.localizedDescription)")
        }
        var result = found
        result.enabled = true
        return result
    }

    func update(content: ImportActivityAttributes.ContentState, staleDate: Date?) async -> Found {
        guard let activity else { return Found(alive: false) }
        await activity.update(ActivityContent(state: content, staleDate: staleDate))
        return found
    }

    func end(content: ImportActivityAttributes.ContentState, dismissAt: Date) async -> Found {
        guard let activity else { return Found(alive: false) }
        self.activity = nil
        let policy: ActivityUIDismissalPolicy = dismissAt <= Date() ? .immediate : .after(dismissAt)
        await activity.end(ActivityContent(state: content, staleDate: nil), dismissalPolicy: policy)
        return Found(alive: false)
    }

    /// Activities left by an earlier run of the app (it was killed mid-import) would otherwise sit there
    /// until the system removes them hours later.
    /// At launch: an activity left on the Lock Screen by an earlier run of the app (the system ended the
    /// app in the background) can no longer be updated by anyone and would keep saying "Paused" or show
    /// progress that is not happening. It is removed as soon as the app starts.
    nonisolated static func endLeftoversAtLaunch() {
        guard !ImportLiveActivity.isRunningUnitTests else { return }
        Task.detached(priority: .utility) {
            await LiveActivityWorker().endLeftoversOnce()
        }
    }

    private func endLeftoversOnce() async {
        guard !Self.endedLeftovers else { return }
        Self.endedLeftovers = true
        for leftover in Activity<ImportActivityAttributes>.activities {
            await leftover.end(nil, dismissalPolicy: .immediate)
        }
    }
}
