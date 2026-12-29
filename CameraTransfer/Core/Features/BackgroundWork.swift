import Foundation
import UIKit
import BackgroundTasks

// Keeps long, user-started work (import, Wi-Fi catch-up, RAW pairing, culling analysis, verified
// backup) running when the user leaves the app, using a continued processing task (iOS/iPadOS 26+).
// The system shows the task's title, subtitle and progress in its own Live Activity-style UI (Dynamic
// Island / Lock Screen on iPhone, a status indicator on iPad) and lets the user stop it there. The app
// cannot change how that UI looks or what tapping it does.
//
// Rules this type follows (Apple's "Performing long-running tasks on iOS and iPadOS" and DTS notes):
// - Submit only when real work starts (user-initiated), with a unique identifier under a wildcard in
//   BGTaskSchedulerPermittedIdentifiers, registering its launch handler right before submitting.
// - Report progress regularly: the system marks a task stalled when progress does not change for
//   about 30 seconds and ends stalled tasks first. A heartbeat moves progress by a hair (at most
//   0.5 % over the real value) while a step without progress callbacks (a Photos save, a long
//   analysis) is still running.
// - Complete the task exactly once; also when the work finished before the system launched the task
//   (which otherwise leaves an indicator with nothing behind it). The last title and subtitle go out
//   first, so the indicator's final words match the job (see JobStatusRules).
// - `success` is false only for a real failure: false makes the system show "Task failed" with an
//   exclamation mark. A pause, a stop and finished work complete with true.
// - On expiration (system or the user's Stop in the system UI; the app cannot tell which), complete
//   the task, and pause the work only when the app is not in the foreground, so it resumes later.
// - One indicator: while the continued task holds the job, the job's own Live Activity stays off
//   (iOS shows the task's indicator and the app cannot hide it). The submission cannot wait for the
//   moment the app leaves the screen: Apple requires it from the foreground, as a result of the
//   person's action, so iPadOS may show the indicator while the app is still open.

/// The work types that can run as continued tasks. Each maps to a permitted identifier prefix.
enum BackgroundWorkKind: String, CaseIterable, Sendable {
    case importing
    case wirelessCatchUp
    case rawPairing
    case cullingAnalysis
    case verifiedBackup
    case storyEdit
    case videoExport
    case libraryAnalysis

    /// Unique task identifier. Imports keep the existing `<bundle>.import.<uuid>` pattern; the others
    /// use `<bundle>.work.<kind>-<uuid>` (matched by `$(PRODUCT_BUNDLE_IDENTIFIER).work.*`).
    func identifier(bundleID: String, unique: String = UUID().uuidString) -> String {
        switch self {
        case .importing: return bundleID + ".import." + unique
        default: return bundleID + ".work." + rawValue + "-" + unique
        }
    }
}

enum BackgroundWorkOutcome: Equatable, Sendable {
    case success
    case failure
    /// The person stopped it.
    case cancelled
    /// Stopped for now (iOS ended the background time, or Pause); it goes on later. Never a failure.
    case paused

    var isSuccess: Bool { self == .success }
}

// MARK: - State machine (pure)

/// Decides what to tell the system for each event. Pure, so every path is unit-tested.
struct BackgroundWorkMachine: Equatable, Sendable {
    enum Phase: Equatable, Sendable {
        case idle
        /// Submitted; the system has not launched the task yet.
        case waitingForLaunch
        case running
        /// The work ended before the system launched the task; complete it as soon as it arrives.
        case finishedBeforeLaunch(BackgroundWorkMachine.Ending)
        case ended
    }

    enum Command: Equatable, Sendable {
        case submit(attempt: Int, title: String, subtitle: String)
        case setProgress(completed: Int64, total: Int64)
        case updateTitle(title: String, subtitle: String)
        case complete(success: Bool)
        /// Stop the work cleanly so it can resume later (app in the background, task expired).
        case pauseWork
        case log(String)
    }

    /// How the task ends: its last words, whether the bar is full, and the `success` value.
    struct Ending: Equatable, Sendable {
        var title: String
        var subtitle: String
        var success: Bool
        var fullProgress: Bool
    }

    /// Progress resolution: 0.01 %.
    static let totalUnits: Int64 = 10_000

    /// Without a progress change for this long, the heartbeat nudges progress (system cadence ~30 s).
    var stallAfter: TimeInterval = 10
    /// Title/subtitle updates at most this often (they go to another process).
    var titleInterval: TimeInterval = 1
    /// Heartbeat nudges never show more than this many units above the real progress (0.5 %).
    var maxNudgeUnits: Int64 = 50

    private(set) var phase: Phase = .idle
    private(set) var attempt = 0
    private(set) var title = ""
    private(set) var subtitle = ""
    /// Progress from the work itself.
    private(set) var realUnits: Int64 = 0
    /// Progress shown to the system (never goes backwards).
    private(set) var shownUnits: Int64 = 0
    /// Once nudges reach the cap, progress is sent at a finer scale (`padScale` times the units) and each
    /// further nudge adds one fine unit: the value keeps changing (an unchanged value reads as stalled)
    /// while the shown fraction stays below the next whole unit.
    private(set) var padUnits: Int64 = 0
    static let padScale: Int64 = 1_000
    private var lastProgressSent: Date?
    private var lastTitleSent: Date?
    private var sentSubtitle: String?
    private var sentTitle: String?

    init() {}

    var isActive: Bool {
        switch phase {
        case .waitingForLaunch, .running: return true
        case .idle, .finishedBeforeLaunch, .ended: return false
        }
    }

    /// The system launched the task and it has not ended: the app keeps running in the background.
    var holdsTask: Bool { phase == .running }

    /// Fraction 0...1 to units, clamped (NaN counts as 0).
    static func units(forFraction fraction: Double) -> Int64 {
        guard fraction.isFinite, fraction > 0 else { return 0 }
        return min(totalUnits, Int64((fraction * Double(totalUnits)).rounded(.down)))
    }

    mutating func begin(title: String, subtitle: String) -> [Command] {
        var commands: [Command] = []
        if phase == .running {
            // Not a failure: the work goes on under the new task.
            commands.append(.complete(success: true))
            commands.append(.log("A new job replaced an unfinished one"))
        }
        attempt += 1
        phase = .waitingForLaunch
        self.title = title
        self.subtitle = subtitle
        realUnits = 0
        shownUnits = 0
        padUnits = 0
        lastProgressSent = nil
        lastTitleSent = nil
        sentSubtitle = nil
        sentTitle = nil
        commands.append(.submit(attempt: attempt, title: title, subtitle: subtitle))
        return commands
    }

    /// The system launched the task of `attempt`. nil: not wanted (stale or already ended); the
    /// caller completes that task with failure.
    mutating func launched(attempt launched: Int, now: Date) -> [Command]? {
        guard launched == attempt else { return nil }
        switch phase {
        case .waitingForLaunch:
            phase = .running
            shownUnits = max(shownUnits, realUnits)
            lastProgressSent = now
            lastTitleSent = now
            sentTitle = title
            sentSubtitle = subtitle
            return [.setProgress(completed: shownUnits, total: Self.totalUnits),
                    .updateTitle(title: title, subtitle: subtitle)]
        case .finishedBeforeLaunch(let ending):
            phase = .ended
            return endCommands(ending)
        case .idle, .running, .ended:
            return nil
        }
    }

    /// Progress from the work. `title`/`subtitle` nil keep the current text.
    mutating func report(fraction: Double, title: String? = nil, subtitle: String? = nil, now: Date) -> [Command] {
        guard isActive else { return [] }
        if let title { self.title = title }
        if let subtitle { self.subtitle = subtitle }
        // Until the work says it finished, never show 100 % (a finished Progress can read as done).
        realUnits = min(Self.units(forFraction: fraction), Self.totalUnits - 1)
        guard phase == .running else { return [] }
        var commands: [Command] = []
        if realUnits > shownUnits {
            // A whole unit more is above any padded value, so the plain scale goes back on.
            padUnits = 0
            shownUnits = realUnits
            commands.append(shownProgress)
            lastProgressSent = now
        }
        commands.append(contentsOf: titleUpdate(now: now, force: false))
        return commands
    }

    /// Called every few seconds while active.
    mutating func heartbeat(now: Date) -> [Command] {
        guard phase == .running else { return [] }
        var commands = titleUpdate(now: now, force: false)
        if let last = lastProgressSent, now.timeIntervalSince(last) < stallAfter { return commands }
        let cap = min(Self.totalUnits - 1, realUnits + maxNudgeUnits)
        if shownUnits < cap { shownUnits += 1 } else if padUnits < Self.padScale - 1 { padUnits += 1 }
        commands.append(shownProgress)
        lastProgressSent = now
        return commands
    }

    private var shownProgress: Command {
        guard padUnits > 0 else { return .setProgress(completed: shownUnits, total: Self.totalUnits) }
        return .setProgress(completed: shownUnits * Self.padScale + padUnits, total: Self.totalUnits * Self.padScale)
    }

    /// The work ended. The final words go out at once (not throttled), then the completion.
    mutating func finish(_ ending: Ending) -> [Command] {
        switch phase {
        case .running:
            phase = .ended
            return endCommands(ending)
        case .waitingForLaunch:
            phase = .finishedBeforeLaunch(ending)
            return []
        case .idle, .finishedBeforeLaunch, .ended:
            return []
        }
    }

    /// The system ended the task (resource pressure, stall, or the user's Stop in the system UI).
    /// `paused`: the words when the work pauses (app in the background); `continuing`: when it goes on
    /// in the open app. Either way nothing failed, so the task completes with success (false would show
    /// "Task failed").
    mutating func expired(attempt expiredAttempt: Int, appIsActive: Bool,
                          paused: (title: String, subtitle: String),
                          continuing: (title: String, subtitle: String)) -> [Command] {
        guard expiredAttempt == attempt, isActive else { return [] }
        let wasRunning = phase == .running
        phase = .ended
        var commands: [Command] = []
        if wasRunning {
            let words = appIsActive ? continuing : paused
            commands.append(.updateTitle(title: words.title, subtitle: words.subtitle))
            commands.append(.complete(success: true))
        }
        if appIsActive {
            commands.append(.log("The background task ended; the work continues while the app is open"))
        } else {
            commands.append(.log("The background task ended; pausing so the work resumes later"))
            commands.append(.pauseWork)
        }
        return commands
    }

    /// The system refused the request (e.g. too many tasks; strategy `.fail`).
    mutating func submissionFailed(attempt failed: Int, reason: String) -> [Command] {
        guard failed == attempt else { return [] }
        switch phase {
        case .waitingForLaunch, .finishedBeforeLaunch:
            phase = .ended
            return [.log("Background continuation not available: \(reason)")]
        case .idle, .running, .ended:
            return []
        }
    }

    private mutating func endCommands(_ ending: Ending) -> [Command] {
        var commands: [Command] = [.updateTitle(title: ending.title, subtitle: ending.subtitle)]
        title = ending.title
        subtitle = ending.subtitle
        sentTitle = ending.title
        sentSubtitle = ending.subtitle
        if ending.fullProgress {
            shownUnits = Self.totalUnits
            padUnits = 0
            commands.append(.setProgress(completed: Self.totalUnits, total: Self.totalUnits))
        }
        commands.append(.complete(success: ending.success))
        return commands
    }

    private mutating func titleUpdate(now: Date, force: Bool) -> [Command] {
        guard title != sentTitle || subtitle != sentSubtitle else { return [] }
        if !force, let last = lastTitleSent, now.timeIntervalSince(last) < titleInterval { return [] }
        sentTitle = title
        sentSubtitle = subtitle
        lastTitleSent = now
        return [.updateTitle(title: title, subtitle: subtitle)]
    }
}

// MARK: - System seam

/// A launched continued task.
protocol ContinuedTaskHandle: AnyObject {
    func setProgress(completed: Int64, total: Int64)
    func updateTitle(_ title: String, subtitle: String)
    /// Idempotent: only the first call reaches the system.
    func complete(success: Bool)
}

/// Submits continued tasks. Callbacks arrive on the main actor.
@MainActor
protocol ContinuedTaskScheduling: AnyObject {
    func submit(identifier: String, title: String, subtitle: String,
                launched: @escaping @MainActor (ContinuedTaskHandle) -> Void,
                expired: @escaping @MainActor (ContinuedTaskHandle) -> Void,
                failed: @escaping @MainActor (String) -> Void)
}

@available(iOS 26.0, *)
final class SystemContinuedTaskHandle: ContinuedTaskHandle, @unchecked Sendable {
    let task: BGContinuedProcessingTask
    private let lock = NSLock()
    private var completed = false

    init(_ task: BGContinuedProcessingTask) {
        self.task = task
    }

    func setProgress(completed done: Int64, total: Int64) {
        if task.progress.totalUnitCount != total { task.progress.totalUnitCount = total }
        task.progress.completedUnitCount = done
    }

    func updateTitle(_ title: String, subtitle: String) {
        task.updateTitle(title, subtitle: subtitle)
    }

    func complete(success: Bool) {
        lock.lock()
        let first = !completed
        completed = true
        lock.unlock()
        if first { task.setTaskCompleted(success: success) }
    }
}

/// BGTaskScheduler on iOS/iPadOS 26 and later.
@available(iOS 26.0, *)
@MainActor
final class SystemContinuedTaskScheduler: ContinuedTaskScheduling {
    func submit(identifier: String, title: String, subtitle: String,
                launched: @escaping @MainActor (ContinuedTaskHandle) -> Void,
                expired: @escaping @MainActor (ContinuedTaskHandle) -> Void,
                failed: @escaping @MainActor (String) -> Void) {
        // The launch handler runs on a background queue. The expiration handler is set there at once,
        // before hopping to the main actor, so an early expiration is never missed.
        let registered = BGTaskScheduler.shared.register(forTaskWithIdentifier: identifier, using: nil,
                                                         launchHandler: Self.launchHandler(launched: launched, expired: expired))
        guard registered else {
            failed("could not register the task")
            return
        }
        let request = BGContinuedProcessingTaskRequest(identifier: identifier, title: title, subtitle: subtitle)
        // The work runs in the foreground anyway; a queued task that starts later would only add an
        // indicator for work that may be finished by then.
        request.strategy = .fail
        if #available(iOS 27.0, *) {
            let handler = Self.submissionHandler(failed: failed)
            BGTaskScheduler.shared.submitTaskRequest(request) { error in handler(error) }
        } else {
            do {
                try BGTaskScheduler.shared.submit(request)
            } catch {
                failed(error.localizedDescription)
            }
        }
    }
}

@available(iOS 26.0, *)
extension SystemContinuedTaskScheduler {
    /// Built outside the main actor: the system calls it on a background queue. The expiration handler
    /// is set there at once, before hopping to the main actor, so an early expiration is never missed.
    nonisolated static func launchHandler(launched: @escaping @MainActor (ContinuedTaskHandle) -> Void,
                                          expired: @escaping @MainActor (ContinuedTaskHandle) -> Void) -> @Sendable (BGTask) -> Void {
        return { task in
            guard let continued = task as? BGContinuedProcessingTask else {
                task.setTaskCompleted(success: false)
                return
            }
            let handle = SystemContinuedTaskHandle(continued)
            continued.expirationHandler = expirationHandler(for: handle, expired: expired)
            Task { @MainActor in launched(handle) }
        }
    }

    /// Ends the task on the calling thread, at once, then hops for the bookkeeping. iOS ends the app if
    /// an expired task is not completed in time, and the main actor may be busy when it expires.
    nonisolated static func expirationHandler(for handle: ContinuedTaskHandle & Sendable,
                                              expired: @escaping @MainActor (ContinuedTaskHandle) -> Void) -> @Sendable () -> Void {
        return {
            handle.complete(success: true)
            Task { @MainActor in expired(handle) }
        }
    }

    @available(iOS 27.0, *)
    nonisolated static func submissionHandler(failed: @escaping @MainActor (String) -> Void) -> @Sendable (Error?) -> Void {
        return { error in
            guard let error else { return }
            let text = error.localizedDescription
            Task { @MainActor in failed(text) }
        }
    }
}

// MARK: - Driver

/// One long job's link to the system UI and its Live Activity. Create one per job type, call `begin`
/// when the user starts the work, `report` as it progresses and `finish` once at the end. All on the
/// main actor.
///
/// The Lock Screen words come from `JobStatusRules` (the job's `words` and one `JobSnapshot`), not from
/// the titles the callers pass: those go to the in-app activity pill, where a longer line fits.
@MainActor
final class BackgroundWork {
    let kind: BackgroundWorkKind
    /// This job's own identity: several jobs share a kind (Library Tools, Best Photos and Cull all run
    /// `.cullingAnalysis`), and each needs its own pill and breadcrumb so one ending does not end or
    /// overwrite another's.
    let instance = UUID().uuidString
    private(set) var machine = BackgroundWorkMachine()
    private let scheduler: ContinuedTaskScheduling?
    private let isAppActive: @MainActor () -> Bool
    private let now: () -> Date
    private let heartbeatInterval: TimeInterval
    private let bundleID: String
    private var handle: ContinuedTaskHandle?
    private var heartbeatTask: Task<Void, Never>?

    /// Called when the task expired while the app was not in the foreground: stop the work cleanly
    /// (it should be resumable).
    var onPause: (() -> Void)?
    /// Diagnostics.
    var log: (String) -> Void = { ImportLog.shared.append("Background work: " + $0) }
    /// The activity pill (nil: not reported, as in tests). Set before `begin`.
    var activityCenter: ActivityCenter? = ActivityCenter.shared
    /// The pill source this job reports with. A job that has no screen model reporting it (Library Tools,
    /// Best Photos' videos) reports as `.model`, so another screen's model report of the same kind (a Cull
    /// analysis, even one paused) no longer hides it.
    var pillSource: ActivitySource = .backgroundWork
    /// The pill's kind for this job, decided at `begin`.
    private var activityKind: ActivityKind?
    /// The job's own Live Activity (Lock Screen, Dynamic Island), shown only while no continued task
    /// holds the job (see `surface`). nil = none (the designated initializer, so tests opt in).
    var liveActivity: ImportLiveActivity?
    /// Lock Screen words for this job; nil = the kind's (or, for a kind without its own, the title
    /// given to `begin` with plain state words). Set before `begin`.
    var customWords: JobWords?
    /// Told when the surface that shows this job changes (Wi-Fi downloads keep their Live Activity
    /// elsewhere and use it to keep only one on screen).
    var onSurfaceChange: ((JobSurface) -> Void)?

    /// The words in use for the current job.
    private(set) var words = JobWords.generic(running: "")
    /// What the job has done: the one source of counts for both surfaces.
    private(set) var job = JobSnapshot()
    private var secondsRemaining: TimeInterval?
    private var lastSurface: JobSurface?

    /// `scheduler` nil = no continued task (before iOS 26, or in tests that only check the machine).
    init(kind: BackgroundWorkKind,
         scheduler: ContinuedTaskScheduling?,
         // Only "in the background" pauses work: a pulled-down Control Center, a system alert or the
         // app switcher make the app inactive while it is still on screen, and pausing then stopped
         // imports with no visible reason.
         isAppActive: @escaping @MainActor () -> Bool = { UIApplication.shared.applicationState != .background },
         now: @escaping () -> Date = { Date() },
         heartbeatInterval: TimeInterval = 5,
         bundleID: String = Bundle.main.bundleIdentifier ?? "app") {
        self.kind = kind
        self.scheduler = scheduler
        self.isAppActive = isAppActive
        self.now = now
        self.heartbeatInterval = heartbeatInterval
        self.bundleID = bundleID
    }

    /// The system scheduler on iOS/iPadOS 26 and later, nothing before.
    convenience init(kind: BackgroundWorkKind) {
        self.init(kind: kind, scheduler: BackgroundWork.defaultScheduler())
        liveActivity = ImportLiveActivity.makeDefault(kind: ImportActivityAttributes.Kind(kind))
    }

    /// A job that stops when the app leaves the screen (photo analysis, see AnalysisWindDown.swift): the activity
    /// pill and its Live Activity, no continued processing task.
    static func inAppOnly(kind: BackgroundWorkKind) -> BackgroundWork {
        let work = BackgroundWork(kind: kind, scheduler: nil)
        work.liveActivity = ImportLiveActivity.makeDefault(kind: ImportActivityAttributes.Kind(kind))
        return work
    }

    static func defaultScheduler() -> ContinuedTaskScheduling? {
        if #available(iOS 26.0, *) { return SystemContinuedTaskScheduler() }
        return nil
    }

    var isActive: Bool { machine.isActive }

    /// Begun and not finished yet (whether or not a continued task holds it).
    private(set) var isInAppJobRunning = false
    /// Finished since the last `begin`: a late report (a progress callback that arrives after the end)
    /// changes nothing. A report before `begin` still shows, as before.
    private var endedSinceBegin = false
    /// The outcome a continued task launched after this driver is gone completes with (outside review B15).
    private let launchOutcome = LaunchOutcomeBox()

    /// A continued task is held right now (launched by the system, not ended).
    var holdsContinuedTask: Bool { scheduler != nil && machine.holdsTask }

    /// Where the job shows outside the app: the system's indicator while a continued task holds it,
    /// otherwise the Live Activity.
    var surface: JobSurface {
        JobStatusRules.surface(continuedTaskHoldsJob: scheduler != nil && machine.isActive)
    }

    /// Starts a job: "Importing from OM-3", "800 items" (the pill's words; see `words` for the Lock Screen).
    func begin(title: String, subtitle: String) {
        BackgroundCompute.start()
        isInAppJobRunning = true
        endedSinceBegin = false
        launchOutcome.success = true
        crumb(.started, detail: subtitle, force: true)
        if let activityCenter {
            let activity = ActivityKind.from(kind, awake: KeepAwake.active)
            activityKind = activity
            activityCenter.update(activity, source: pillSource, instance: instance, title: title, detail: subtitle, progress: nil)
        }
        words = customWords ?? JobWords.forKind(kind) ?? .generic(running: title)
        // The Live Activity's own words (its stale title, a pause it reports itself) are the job's.
        liveActivity?.words = words
        job = JobSnapshot(state: .running, detail: subtitle)
        secondsRemaining = nil
        lastSurface = nil
        liveActivity?.newJob()
        if scheduler != nil {
            run(machine.begin(title: systemTitle, subtitle: systemSubtitle))
            startHeartbeat()
        }
        surfaceMayHaveChanged()
    }

    /// Progress as a fraction 0...1, with optional new text. `title` goes to the pill only; `done` and
    /// `total` (items) are the count both Lock Screen surfaces show.
    func report(fraction: Double, title: String? = nil, subtitle: String? = nil, done: Int? = nil, total: Int? = nil) {
        guard !endedSinceBegin else { return }
        crumb(.running, detail: "\(Int((min(1, max(0, fraction.isFinite ? fraction : 0)) * 100).rounded(.down))) %", force: false)
        job.state = .running
        job.fraction = fraction
        if let total {
            job.done = done
            job.total = total
        }
        if let subtitle { job.detail = subtitle }
        reportToPill(fraction: fraction, title: title, subtitle: subtitle)
        reportToSurfaces()
    }

    /// Progress as a count: "<verb> <done> of <total>" becomes the pill's title; the Lock Screen shows
    /// the job's words and "<done> of <total>".
    func report(done: Int, of total: Int, verb: String, subtitle: String? = nil) {
        guard !endedSinceBegin else { return }
        let fraction = total > 0 ? Double(done) / Double(total) : 0
        crumb(.running, detail: "\(done) of \(total)", force: false)
        job.state = .running
        job.done = done
        job.total = total
        job.fraction = nil
        if let subtitle { job.detail = subtitle }
        // The pill says what is running ("Analyzing photos · 557 of 1,939"), never the past-tense verb.
        reportToPill(fraction: fraction, title: StatusWording.progress(verb: words.running, done: done, total: total), subtitle: subtitle)
        reportToSurfaces()
    }

    /// Estimated time left for the Live Activity's countdown (nil = unknown). The system UI has no
    /// field for it.
    func setTimeRemaining(_ seconds: TimeInterval?) {
        secondsRemaining = seconds
        syncLiveActivity()
    }

    /// A step without measurable progress ("Checking for duplicates"); the heartbeat keeps the task alive.
    func setPhase(_ subtitle: String) {
        job.detail = subtitle
        reportToSurfaces()
    }

    /// `pauseCause`: why it paused, for the Lock Screen; nil keeps a cause already known (iOS ended the task).
    func finish(_ outcome: BackgroundWorkOutcome, pauseCause: JobPauseCause? = nil) {
        // Every item done: finished, whatever paused or stopped it on the way out.
        let outcome = JobStatusRules.outcome(outcome, done: job.done, total: job.total)
        isInAppJobRunning = false
        endedSinceBegin = true
        if outcome == .paused {
            if let pauseCause { job.pauseCause = pauseCause }
        } else {
            job.pauseCause = nil
        }
        switch outcome {
        case .success: crumb(.finished, detail: "", force: true)
        case .cancelled: crumb(.stoppedByUser, detail: "", force: true)
        case .paused: crumb(job.pauseCause == .you ? .pausedByYou : .pausedByIOS, detail: lastDetail, force: true)
        case .failure: crumb(.failed, detail: "", force: true)
        }
        if let activityKind {
            // A result stays on the pill for a few seconds; a failure or a pause is told by the screen
            // that owns it.
            switch outcome {
            case .success: activityCenter?.finish(activityKind, source: pillSource, instance: instance, status: .done)
            case .cancelled: activityCenter?.finish(activityKind, source: pillSource, instance: instance, status: .stopped)
            case .failure, .paused: activityCenter?.end(activityKind, source: pillSource, instance: instance)
            }
            self.activityKind = nil
        }
        job.state = JobStatusRules.state(for: outcome)
        launchOutcome.success = JobStatusRules.completesTaskSuccessfully(job.state)
        if job.state == .finished, let total = job.total { job.done = total }
        secondsRemaining = nil
        run(machine.finish(BackgroundWorkMachine.Ending(title: systemTitle, subtitle: systemSubtitle,
                                                         success: JobStatusRules.completesTaskSuccessfully(job.state),
                                                         fullProgress: JobStatusRules.showsFullProgress(job.state))))
        if !machine.isActive { stopHeartbeat() }
        endLiveActivity()
    }

    /// Exposed for the heartbeat timer and tests.
    func heartbeat() {
        run(machine.heartbeat(now: now()))
        if !machine.isActive { stopHeartbeat() }
    }

    // MARK: Internals

    private var lastDetail = ""

    private var systemTitle: String { JobStatusRules.title(words, job.state) }
    private var systemSubtitle: String { JobStatusRules.systemSubtitle(words, job) }

    /// The fraction the system's bar shows: the job's own, or its count.
    private var jobFraction: Double {
        if let fraction = job.fraction { return fraction }
        if let total = job.total, total > 0 { return Double(job.done ?? 0) / Double(total) }
        return Double(machine.realUnits) / Double(BackgroundWorkMachine.totalUnits)
    }

    private func reportToPill(fraction: Double, title: String?, subtitle: String?) {
        if let activityKind, let activityCenter {
            activityCenter.update(activityKind, source: pillSource, instance: instance, title: title, detail: subtitle,
                                  progress: fraction)
        }
    }

    private func reportToSurfaces() {
        run(machine.report(fraction: jobFraction, title: systemTitle, subtitle: systemSubtitle, now: now()))
        syncLiveActivity()
    }

    /// What the Live Activity shows, from the same snapshot as the system's indicator (its widget shows
    /// the count beside the detail line only while running or paused).
    var liveActivityProgress: LiveActivityProgress {
        let state: ImportActivityAttributes.RunState
        switch job.state {
        case .running: state = .running
        case .paused: state = .paused
        case .stopped: state = .stopped
        case .finished: state = .done
        case .failed: state = .needsYou
        }
        return LiveActivityProgress(title: systemTitle, phase: JobStatusRules.liveActivityDetail(words, job),
                                    done: job.done ?? 0, total: job.total ?? 0,
                                    fraction: job.fraction, secondsRemaining: job.state == .running ? secondsRemaining : nil,
                                    state: state)
    }

    /// Keeps the Live Activity in step with the surface rule: off while the system's indicator holds the
    /// job; on (started only while the app is in front, as ActivityKit requires) for a running job otherwise.
    private func syncLiveActivity() {
        guard let liveActivity else { return }
        switch surface {
        case .system:
            if liveActivity.isShowing { liveActivity.end(liveActivityProgress, dismissAfter: 0) }
        case .liveActivity:
            if liveActivity.isShowing {
                liveActivity.update(liveActivityProgress)
            } else if job.state == .running, isAppActive() {
                liveActivity.start(liveActivityProgress)
            }
        }
    }

    /// The job ended: a Live Activity on screen shows the result (a pause stays until the job resumes).
    private func endLiveActivity() {
        guard let liveActivity, liveActivity.isShowing else { return }
        if job.state == .paused {
            liveActivity.update(liveActivityProgress)
        } else {
            liveActivity.end(liveActivityProgress)
        }
    }

    /// Only a running job moves between surfaces; once it ended or paused nothing new is shown.
    private func surfaceMayHaveChanged() {
        guard job.state == .running else { return }
        syncLiveActivity()
        let current = surface
        guard current != lastSurface else { return }
        lastSurface = current
        onSurfaceChange?(current)
    }

    /// The local note of what this job was doing (see RunBreadcrumb).
    private func crumb(_ phase: RunBreadcrumb.Phase, detail: String, force: Bool) {
        // With the free memory, so a report of a crash says whether the app was short of it.
        if !detail.isEmpty { lastDetail = RunBreadcrumb.withMemory(detail, availableMB: AnalysisLoad.availableMemoryMB()) }
        let scene: RunBreadcrumb.Scene = BackgroundCompute.isBackground ? .background : .foreground
        RunBreadcrumbStore.shared.write(kind: kind.rawValue, instance: instance, phase: phase, scene: scene,
                                        detail: lastDetail, now: now(), force: force)
    }

    private func run(_ commands: [BackgroundWorkMachine.Command]) {
        for command in commands {
            switch command {
            case .submit(let attempt, let title, let subtitle):
                submit(attempt: attempt, title: title, subtitle: subtitle)
            case .setProgress(let completed, let total):
                handle?.setProgress(completed: completed, total: total)
            case .updateTitle(let title, let subtitle):
                handle?.updateTitle(title, subtitle: subtitle)
            case .complete(let success):
                handle?.complete(success: success)
                handle = nil
            case .pauseWork:
                crumb(.pausedByIOS, detail: lastDetail, force: true)
                job.state = .paused
                job.pauseCause = .systemEnded
                secondsRemaining = nil
                onPause?()
            case .log(let text):
                log(text)
            }
        }
    }

    private func submit(attempt: Int, title: String, subtitle: String) {
        guard let scheduler else { return }
        let outcome = launchOutcome
        scheduler.submit(identifier: kind.identifier(bundleID: bundleID), title: title, subtitle: subtitle,
                         launched: { [weak self] launchedHandle in
                             guard let self else {
                                 // The driver is gone (its job ended): the task ends with the job's outcome.
                                 launchedHandle.complete(success: outcome.success)
                                 return
                             }
                             guard let commands = self.machine.launched(attempt: attempt, now: self.now()) else {
                                 // Not wanted (stale, or the job already ended): nothing failed.
                                 launchedHandle.complete(success: true)
                                 return
                             }
                             self.handle = launchedHandle
                             self.run(commands)
                             if !self.machine.isActive { self.stopHeartbeat() }
                         },
                         expired: { [weak self] expiredHandle in
                             if let self {
                                 let active = self.isAppActive()
                                 var paused = self.job
                                 paused.state = .paused
                                 paused.pauseCause = .systemEnded
                                 let commands = self.machine.expired(
                                     attempt: attempt, appIsActive: active,
                                     paused: (JobStatusRules.title(self.words, .paused), JobStatusRules.systemSubtitle(self.words, paused)),
                                     continuing: (self.systemTitle, JobStatusRules.continuesInApp))
                                 if self.handle === expiredHandle || self.handle == nil {
                                     self.run(commands)
                                 }
                                 if !self.machine.isActive { self.stopHeartbeat() }
                                 // In the open app the work goes on; the Live Activity takes over.
                                 self.surfaceMayHaveChanged()
                             }
                             // The system needs completion after expiration in every case (ignored when
                             // already completed). Nothing failed.
                             expiredHandle.complete(success: true)
                         },
                         failed: { [weak self] reason in
                             guard let self else { return }
                             self.run(self.machine.submissionFailed(attempt: attempt, reason: reason))
                             if !self.machine.isActive { self.stopHeartbeat() }
                             self.surfaceMayHaveChanged()
                         })
    }

    private func startHeartbeat() {
        stopHeartbeat()
        let interval = heartbeatInterval
        heartbeatTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: UInt64(max(interval, 0.1) * 1_000_000_000))
                guard let self, !Task.isCancelled else { return }
                self.heartbeat()
            }
        }
    }

    private func stopHeartbeat() {
        heartbeatTask?.cancel()
        heartbeatTask = nil
    }
}

// MARK: - Policy (pure decisions, unit-tested)

/// What happens to a long job when the person leaves the app, and how it comes back. Pure.
enum BackgroundPolicy {
    enum Continuation: Equatable, Sendable {
        /// iOS/iPadOS 26+: a continued processing task keeps the job running with system progress.
        case continuedTask
        /// Before iOS 26 (or no scheduler): iOS suspends the app soon after it leaves the screen; the
        /// job freezes where it is and carries on by itself when the app is back in front.
        case suspendsWithApp
    }

    static func continuation(osMajorVersion: Int, hasScheduler: Bool) -> Continuation {
        osMajorVersion >= 26 && hasScheduler ? .continuedTask : .suspendsWithApp
    }

    /// Should a job that was paused because background time ended start again now?
    static func shouldResume(pausedInBackground: Bool, hasSource: Bool, isRunning: Bool, appIsActive: Bool) -> Bool {
        pausedInBackground && hasSource && !isRunning && appIsActive
    }

    /// Vision and Core ML must not use the GPU while the app is not in front (the GPU entitlement for
    /// continued tasks is not part of this app); CPU-only requests are allowed.
    static func cpuOnly(appIsInBackground: Bool) -> Bool { appIsInBackground }
}

/// True while the app is in the background, readable from any thread (Vision work runs off the main
/// thread). Kept up to date by the app lifecycle notifications once `BackgroundCompute.start()` ran.
enum BackgroundCompute {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var background = false
    nonisolated(unsafe) private static var started = false

    static var isBackground: Bool {
        lock.lock(); defer { lock.unlock() }
        return background
    }

    static var cpuOnly: Bool {
        lock.lock(); defer { lock.unlock() }
        return BackgroundPolicy.cpuOnly(appIsInBackground: background)
    }

    static func set(background value: Bool) {
        lock.lock()
        if value && !background { departures += 1 }
        background = value
        lock.unlock()
    }

    /// Counts the times the app went to the background. A step that starts, then fails once the app is back,
    /// compares the count it saw at its start (`departuresSoFar`) with `leftTheApp(since:)`: the app left (and
    /// iOS may have suspended it, taking the camera's Wi-Fi) while the step ran, although it is in front now.
    nonisolated(unsafe) private static var departures = 0

    static var departuresSoFar: Int {
        lock.lock(); defer { lock.unlock() }
        return departures
    }

    /// The app is in the background now, or went there after `mark` (from `departuresSoFar`).
    static func leftTheApp(since mark: Int) -> Bool {
        lock.lock(); defer { lock.unlock() }
        return background || departures != mark
    }

    /// Whether the lifecycle notifications are watched (from launch on).
    static var isStarted: Bool {
        lock.lock(); defer { lock.unlock() }
        return started
    }

    /// Idempotent; call on the main actor.
    @MainActor static func start() {
        lock.lock()
        let first = !started
        started = true
        lock.unlock()
        guard first else { return }
        set(background: UIApplication.shared.applicationState == .background)
        let center = NotificationCenter.default
        center.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: nil) { _ in
            BackgroundCompute.set(background: true)
            RunBreadcrumbStore.shared.sceneChanged(.background)
        }
        center.addObserver(forName: UIApplication.willEnterForegroundNotification, object: nil, queue: nil) { _ in
            BackgroundCompute.set(background: false)
            RunBreadcrumbStore.shared.sceneChanged(.foreground)
        }
        // Active means in front. At launch the state read above can say background (the scene is not connected yet
        // when the app delegate starts this), and the first activation posts no willEnterForeground: without this
        // the app stayed "in the background" until it had left and come back once (CPU-only, one photo at a time,
        // no species identification).
        center.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: nil) { _ in
            BackgroundCompute.set(background: false)
        }
    }
}

extension BackgroundWork {
    /// Calls `action` each time the app becomes active. `action` returns false when its owner is gone,
    /// which ends the watching. Use it to resume a job that `onPause` stopped:
    ///
    ///     activeWatcher = BackgroundWork.whenAppBecomesActive { [weak self] in
    ///         guard let self else { return false }
    ///         self.resumeIfPaused()
    ///         return true
    ///     }
    @MainActor
    static func whenAppBecomesActive(_ action: @escaping @MainActor () -> Bool) -> Task<Void, Never> {
        BackgroundCompute.start()
        return Task { @MainActor in
            for await _ in NotificationCenter.default.notifications(named: UIApplication.didBecomeActiveNotification) {
                if Task.isCancelled || !action() { return }
            }
        }
    }
}


/// The outcome a late-launched continued task completes with once its driver is gone.
final class LaunchOutcomeBox: @unchecked Sendable {
    private let lock = NSLock()
    private var value = true
    var success: Bool {
        get { lock.withLock { value } }
        set { lock.withLock { value = newValue } }
    }
}
