import Foundation
import ActivityKit
import UIKit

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
// - One activity per kind of work (LiveActivityPlanner): a start reuses the kind's activity or first
//   removes every other one of that kind, and work the user stopped is removed at once.
// - Activities no live work drives (left by an earlier run that iOS ended, or by a job that went away)
//   are removed at launch and whenever the app comes to the front (LiveActivityHub.reconcile).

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
    /// Newer work of the same kind took this job's activity; the job does not ask for another.
    var wasReplaced: Bool { get }
}

extension LiveActivityPresenting {
    var wasReplaced: Bool { false }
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
    /// Newer work of the same kind took the Lock Screen during this job: not shown again until the next job.
    private(set) var replaced = false

    /// A running activity turns stale this long after its last update.
    var staleAfter: TimeInterval = 90
    /// A result (finished, needs you) stays on the Lock Screen this long; stopped work goes at once, and a
    /// result goes at once when newer work of its kind starts (LiveActivityPlanner).
    var dismissAfter: TimeInterval = 5 * 60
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

    /// A new job begins on this driver: it may show again even if the last job's activity was replaced.
    func newJob() {
        replaced = false
    }

    func start(_ progress: LiveActivityProgress) {
        current = progress
        guard !replaced else { return }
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
            try presenter.request(kind: kind, content: content(progress, at: at), staleDate: staleDate(for: progress, at: at))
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
            lostActivity()
            return
        }
        flush()
    }

    /// Ends the activity with a final state. It stays visible for `dismissAfter` (0 = removed at once);
    /// by default a result stays for `self.dismissAfter` and stopped work is removed at once.
    func end(_ final: LiveActivityProgress, dismissAfter: TimeInterval? = nil) {
        current = final
        guard isShowing else { return }
        let at = now()
        let delay = dismissAfter ?? LiveActivityPlanner.dismissDelay(for: final.state, linger: self.dismissAfter)
        if presenter.isAlive {
            presenter.end(content: content(final, at: at), dismissAt: at.addingTimeInterval(max(0, delay)))
        }
        throttle.didSend(final, at: at)
        stopShowing()
    }

    /// Called by the timer every `minInterval`; sends a held-back update or a keep-alive. Exposed for tests.
    func tick() {
        guard isShowing else { return }
        guard presenter.isAlive else {
            lostActivity()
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
        case .library: return .libraryAnalysis
        case .editing, .other: return .generic(running: current?.title ?? "")
        }
    }

    /// The work was paused to resume later (the app is in the background). Never "failed", never "done".
    func pause() {
        guard var progress = current else { return }
        // Nothing left to do: it is finished, not paused (the last item ended as the app left the screen).
        if JobStatusRules.outcome(.paused, done: progress.done, total: progress.total) == .success {
            finish(.success)
            return
        }
        progress.title = JobStatusRules.title(resolvedWords, .paused)
        progress.phase = JobStatusRules.openToContinue
        progress.secondsRemaining = nil
        progress.state = .paused
        update(progress)
    }

    /// Ends with the outcome of a job, in the same words as the system's indicator.
    func finish(_ outcome: BackgroundWorkOutcome, pauseCause: JobPauseCause? = nil) {
        guard var progress = current else { return }
        let state = JobStatusRules.state(for: JobStatusRules.outcome(outcome, done: progress.done, total: progress.total))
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
            progress.phase = JobStatusRules.pausedLine(pauseCause)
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
        presenter.update(content: content(progress, at: at), staleDate: staleDate(for: progress, at: at))
        throttle.didSend(progress, at: at)
    }

    /// What goes to the system, with the title the widget shows once the activity turns stale (this job's
    /// paused title, from the same words as the app's job table).
    private func content(_ progress: LiveActivityProgress, at date: Date) -> ImportActivityAttributes.ContentState {
        var content = progress.contentState(now: date)
        content.staleTitle = JobStatusRules.title(resolvedWords, .paused)
        return content
    }

    private func staleDate(for progress: LiveActivityProgress, at date: Date) -> Date? {
        progress.state == .running ? date.addingTimeInterval(staleAfter) : nil
    }

    /// The activity is gone: removed by the user or the system, or taken by newer work of the same kind.
    private func lostActivity() {
        if presenter.wasReplaced {
            replaced = true
            log("replaced by newer work of the same kind; not shown again for this job")
        } else {
            log("removed by the user or the system; not shown again for this job")
        }
        stopShowing()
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
        .libraryAnalysis: .library,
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
/// run on the one `LiveActivityHub`, one after another, and this class only keeps what the last call found.
@MainActor
final class SystemLiveActivityPresenter: LiveActivityPresenting {
    /// This job driver's name in the hub, so the hub knows which activity is whose.
    private let token = UUID().uuidString
    private let hub: LiveActivityHub
    /// Calls go to the system one after another, in order.
    private var lastOperation: Task<Void, Never>?
    /// A request is on its way and has not been answered yet.
    private var pending = false
    /// What the last finished call found: the activity is on screen.
    private var alive = false
    private(set) var wasReplaced = false
    /// What the system last said; allowed until it says otherwise (the request itself checks again).
    private static var enabledCache = true
    private static var askedEnabled = false

    init(hub: LiveActivityHub = .shared) {
        self.hub = hub
        Self.refreshEnabled()
    }

    deinit {
        // The job driver went away: an activity it still holds would sit there with no one to update it.
        let token = token
        let hub = hub
        Task.detached(priority: .utility) { await hub.release(owner: token) }
    }

    var areActivitiesEnabled: Bool { Self.enabledCache }

    var isAlive: Bool { pending || alive }

    func request(kind: ImportActivityAttributes.Kind, content: ImportActivityAttributes.ContentState, staleDate: Date?) throws {
        pending = true
        wasReplaced = false
        enqueue { [hub, token] in await hub.request(owner: token, kind: kind, content: content, staleDate: staleDate) }
    }

    func update(content: ImportActivityAttributes.ContentState, staleDate: Date?) {
        guard isAlive else { return }
        enqueue { [hub, token] in await hub.update(owner: token, content: content, staleDate: staleDate) }
    }

    func end(content: ImportActivityAttributes.ContentState, dismissAt: Date) {
        guard isAlive else { return }
        enqueue(endsActivity: true) { [hub, token] in await hub.end(owner: token, content: content, dismissAt: dismissAt) }
        pending = false
        alive = false
    }

    /// Runs `work` off the main thread after the calls before it, then keeps what it found.
    private func enqueue(endsActivity: Bool = false, _ work: @escaping @Sendable () async -> LiveActivityHub.Found) {
        let previous = lastOperation
        lastOperation = Task { @MainActor [weak self] in
            await previous?.value
            let found = await work()
            guard let self, !endsActivity else { return }
            self.pending = false
            self.alive = found.alive
            self.wasReplaced = found.replaced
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

/// The app's only door to ActivityKit: owns every activity the app shows, never on the main thread.
/// One for the whole app, so that two jobs of the same kind (or one job's old and new driver) can never
/// each put their own activity on the Lock Screen. What to end, reuse or request is decided by
/// `LiveActivityPlanner`; this only carries it out.
actor LiveActivityHub {
    typealias Planner = LiveActivityPlanner

    static let shared = LiveActivityHub()

    struct Found: Sendable {
        var alive: Bool
        /// Set by a request: what the system said about Live Activities being allowed.
        var enabled: Bool?
        /// Newer work of the same kind took the Lock Screen; this job does not ask again.
        var replaced = false
    }

    /// The activity each live job driver holds, by its token.
    private var owned: [String: Activity<ImportActivityAttributes>] = [:]
    /// Activities ended here with a result that stays visible for a while.
    private var finishedHere: Set<String> = []
    /// Drivers whose activity was removed for newer work of the same kind.
    private var replaced: Set<String> = []

    /// Calls run one at a time, even across the waits on ActivityKit inside them: two starts of the same
    /// kind interleaving would each see no activity and ask for one.
    private var busy = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    private func lock() async {
        if busy {
            await withCheckedContinuation { waiters.append($0) }
        } else {
            busy = true
        }
    }

    private func unlock() {
        if waiters.isEmpty { busy = false } else { waiters.removeFirst().resume() }
    }

    // MARK: Work

    func request(owner: String, kind: ImportActivityAttributes.Kind, content: ImportActivityAttributes.ContentState,
                 staleDate: Date?) async -> Found {
        await lock()
        defer { unlock() }
        guard ActivityAuthorizationInfo().areActivitiesEnabled else {
            owned[owner] = nil
            return Found(alive: false, enabled: false)
        }
        replaced.remove(owner)
        let existing = snapshot()
        let plan = Planner.start(kind: kind, owner: owner, existing: existing)
        for activity in existing where plan.endImmediately.contains(activity.id) {
            if case .work(let other) = activity.owner, other != owner { replaced.insert(other) }
        }
        await endNow(plan.endImmediately)
        let fresh = ActivityContent(state: content, staleDate: staleDate)
        if let id = plan.reuse, let activity = Self.activity(id) {
            owned[owner] = activity
            await activity.update(fresh)
        } else if plan.request || plan.reuse != nil {
            do {
                owned[owner] = try Activity<ImportActivityAttributes>.request(
                    attributes: ImportActivityAttributes(kind: kind), content: fresh, pushType: nil)
            } catch {
                owned[owner] = nil
                ImportLog.shared.append("Live Activity: not started: \(error.localizedDescription)")
            }
        }
        var result = found(owner)
        result.enabled = true
        return result
    }

    func update(owner: String, content: ImportActivityAttributes.ContentState, staleDate: Date?) async -> Found {
        await lock()
        defer { unlock() }
        guard let activity = owned[owner], Self.phase(activity.activityState).canUpdate else {
            owned[owner] = nil
            return found(owner)
        }
        await activity.update(ActivityContent(state: content, staleDate: staleDate))
        return found(owner)
    }

    func end(owner: String, content: ImportActivityAttributes.ContentState, dismissAt: Date) async -> Found {
        await lock()
        defer { unlock() }
        guard let activity = owned.removeValue(forKey: owner) else { return found(owner) }
        let immediate = dismissAt <= Date()
        if !immediate { finishedHere.insert(activity.id) }
        await activity.end(ActivityContent(state: content, staleDate: nil),
                           dismissalPolicy: immediate ? .immediate : .after(dismissAt))
        return found(owner)
    }

    /// A job driver went away without ending its activity: remove it at once.
    func release(owner: String) async {
        await lock()
        defer { unlock() }
        replaced.remove(owner)
        guard let activity = owned.removeValue(forKey: owner) else { return }
        await activity.end(nil, dismissalPolicy: .immediate)
    }

    /// Removes every activity that no live work in this process drives (see `LiveActivityPlanner.reconcile`),
    /// and keeps the one each live job holds.
    func reconcile() async {
        await lock()
        defer { unlock() }
        for (owner, activity) in owned where !Self.phase(activity.activityState).canUpdate {
            owned[owner] = nil
        }
        let plan = Planner.reconcile(existing: snapshot(), liveOwners: Set(owned.keys))
        if !plan.endImmediately.isEmpty {
            ImportLog.shared.append("Live Activity: removed \(plan.endImmediately.count) left without work")
        }
        await endNow(plan.endImmediately)
    }

    // MARK: Launch and return to the front

    /// At launch (an activity left on the Lock Screen by an earlier run that iOS ended can no longer be
    /// updated by anyone and would keep saying "Paused" or show progress that is not happening) and each
    /// time the app comes back to the front.
    nonisolated static func reconcileAtLaunchAndForeground() {
        guard !ImportLiveActivity.isRunningUnitTests else { return }
        Task.detached(priority: .utility) { await LiveActivityHub.shared.reconcile() }
        NotificationCenter.default.addObserver(forName: UIApplication.willEnterForegroundNotification,
                                               object: nil, queue: nil) { _ in
            Task.detached(priority: .utility) { await LiveActivityHub.shared.reconcile() }
        }
    }

    // MARK: Internals

    private func found(_ owner: String) -> Found {
        let alive = owned[owner].map { Self.phase($0.activityState).canUpdate } ?? false
        return Found(alive: alive, replaced: replaced.contains(owner))
    }

    private func snapshot() -> [Planner.Existing] {
        var ownerOf: [String: String] = [:]
        for (owner, activity) in owned { ownerOf[activity.id] = owner }
        let all = Activity<ImportActivityAttributes>.activities
        finishedHere.formIntersection(all.map(\.id))
        return all.map { activity in
            let owner: Planner.Owner
            if let token = ownerOf[activity.id] {
                owner = .work(token)
            } else if finishedHere.contains(activity.id) {
                owner = .finishedHere
            } else {
                owner = .none
            }
            return Planner.Existing(id: activity.id, kind: activity.attributes.kind,
                                    phase: Self.phase(activity.activityState), owner: owner)
        }
    }

    private func endNow(_ ids: [String]) async {
        guard !ids.isEmpty else { return }
        for id in ids {
            finishedHere.remove(id)
            for (owner, activity) in owned where activity.id == id { owned[owner] = nil }
            guard let activity = Self.activity(id) else { continue }
            await activity.end(nil, dismissalPolicy: .immediate)
        }
    }

    private static func activity(_ id: String) -> Activity<ImportActivityAttributes>? {
        Activity<ImportActivityAttributes>.activities.first { $0.id == id }
    }

    private static func phase(_ state: ActivityState) -> Planner.Phase {
        switch state {
        case .active: return .active
        case .stale: return .stale
        case .ended: return .ended
        case .dismissed: return .dismissed
        @unknown default: return .ended
        }
    }
}
