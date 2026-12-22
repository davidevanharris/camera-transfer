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
// - Complete the task exactly once: success, failure or cancel; also when the work finished before the
//   system launched the task (which otherwise leaves an indicator with nothing behind it).
// - On expiration (system or the user's Stop in the system UI; the app cannot tell which), complete
//   the task, and pause the work only when the app is not in the foreground, so it resumes later.

/// The work types that can run as continued tasks. Each maps to a permitted identifier prefix.
enum BackgroundWorkKind: String, CaseIterable, Sendable {
    case importing
    case wirelessCatchUp
    case rawPairing
    case cullingAnalysis
    case verifiedBackup
    case storyEdit
    case videoExport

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
    case cancelled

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
        case finishedBeforeLaunch(success: Bool)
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

    /// Fraction 0...1 to units, clamped (NaN counts as 0).
    static func units(forFraction fraction: Double) -> Int64 {
        guard fraction.isFinite, fraction > 0 else { return 0 }
        return min(totalUnits, Int64((fraction * Double(totalUnits)).rounded(.down)))
    }

    mutating func begin(title: String, subtitle: String) -> [Command] {
        var commands: [Command] = []
        if phase == .running {
            commands.append(.complete(success: false))
            commands.append(.log("A new job replaced an unfinished one"))
        }
        attempt += 1
        phase = .waitingForLaunch
        self.title = title
        self.subtitle = subtitle
        realUnits = 0
        shownUnits = 0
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
        case .finishedBeforeLaunch(let success):
            phase = .ended
            var commands: [Command] = []
            if success { commands.append(.setProgress(completed: Self.totalUnits, total: Self.totalUnits)) }
            commands.append(.complete(success: success))
            return commands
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
            shownUnits = realUnits
            commands.append(.setProgress(completed: shownUnits, total: Self.totalUnits))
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
        if shownUnits < cap { shownUnits += 1 }
        commands.append(.setProgress(completed: shownUnits, total: Self.totalUnits))
        lastProgressSent = now
        return commands
    }

    mutating func finish(_ outcome: BackgroundWorkOutcome) -> [Command] {
        switch phase {
        case .running:
            phase = .ended
            var commands: [Command] = []
            if outcome.isSuccess {
                shownUnits = Self.totalUnits
                commands.append(.setProgress(completed: Self.totalUnits, total: Self.totalUnits))
            }
            commands.append(.complete(success: outcome.isSuccess))
            return commands
        case .waitingForLaunch:
            phase = .finishedBeforeLaunch(success: outcome.isSuccess)
            return []
        case .idle, .finishedBeforeLaunch, .ended:
            return []
        }
    }

    /// The system ended the task (resource pressure, stall, or the user's Stop in the system UI).
    mutating func expired(attempt expiredAttempt: Int, appIsActive: Bool) -> [Command] {
        guard expiredAttempt == attempt, isActive else { return [] }
        let wasRunning = phase == .running
        phase = .ended
        var commands: [Command] = []
        if wasRunning { commands.append(.complete(success: false)) }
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
            continued.expirationHandler = {
                Task { @MainActor in expired(handle) }
            }
            Task { @MainActor in launched(handle) }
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

/// One long job's link to the system UI. Create one per job type, call `begin` when the user starts
/// the work, `report` as it progresses and `finish` once at the end. All on the main actor.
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
    /// The pill's kind for this job, decided at `begin`.
    private var activityKind: ActivityKind?
    /// The job's own Live Activity (Lock Screen, Dynamic Island) on every iOS version, beside the
    /// system's continued-task UI. nil = none (the designated initializer, so tests opt in).
    var liveActivity: ImportLiveActivity?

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

    static func defaultScheduler() -> ContinuedTaskScheduling? {
        if #available(iOS 26.0, *) { return SystemContinuedTaskScheduler() }
        return nil
    }

    var isActive: Bool { machine.isActive }

    /// Starts a job: "Importing from OM-3", "800 items".
    func begin(title: String, subtitle: String) {
        BackgroundCompute.start()
        crumb(.started, detail: subtitle, force: true)
        if let activityCenter {
            let activity = ActivityKind.from(kind, awake: KeepAwake.active)
            activityKind = activity
            activityCenter.update(activity, source: .backgroundWork, instance: instance, title: title, detail: subtitle, progress: nil)
        }
        liveActivity?.start(LiveActivityProgress(title: title, phase: subtitle))
        guard scheduler != nil else { return }
        run(machine.begin(title: title, subtitle: subtitle))
        startHeartbeat()
    }

    /// Progress as a fraction 0...1, with optional new text ("Importing 120 of 800").
    func report(fraction: Double, title: String? = nil, subtitle: String? = nil) {
        crumb(.running, detail: "\(Int((min(1, max(0, fraction.isFinite ? fraction : 0)) * 100).rounded(.down))) %", force: false)
        liveActivity?.report(fraction: fraction, title: title, phase: subtitle)
        reportToPillAndSystem(fraction: fraction, title: title, subtitle: subtitle)
    }

    /// The activity pill and the continued task (the Live Activity is told by the callers).
    private func reportToPillAndSystem(fraction: Double, title: String?, subtitle: String?) {
        if let activityKind, let activityCenter {
            activityCenter.update(activityKind, source: .backgroundWork, instance: instance, title: title, detail: subtitle,
                                  progress: fraction)
        }
        run(machine.report(fraction: fraction, title: title, subtitle: subtitle, now: now()))
    }

    /// Progress as a count: "<verb> <done> of <total>" becomes the title.
    func report(done: Int, of total: Int, verb: String, subtitle: String? = nil) {
        let fraction = total > 0 ? Double(done) / Double(total) : 0
        let title = "\(verb) \(done) of \(total)"
        crumb(.running, detail: "\(done) of \(total)", force: false)
        // The Live Activity keeps the job's title ("Analysing OM-3") and shows the count itself.
        liveActivity?.report(done: done, total: total, phase: subtitle)
        reportToPillAndSystem(fraction: fraction, title: title, subtitle: subtitle)
    }

    /// Estimated time left for the Live Activity's countdown (nil = unknown). The system UI has no
    /// field for it.
    func setTimeRemaining(_ seconds: TimeInterval?) {
        liveActivity?.setTimeRemaining(seconds)
    }

    /// A step without measurable progress ("Checking for duplicates"); the heartbeat keeps the task alive.
    func setPhase(_ subtitle: String) {
        liveActivity?.setPhase(subtitle)
        run(machine.report(fraction: Double(machine.realUnits) / Double(BackgroundWorkMachine.totalUnits),
                           subtitle: subtitle, now: now()))
    }

    func finish(_ outcome: BackgroundWorkOutcome) {
        switch outcome {
        case .success: crumb(.finished, detail: "", force: true)
        case .cancelled: crumb(.stoppedByUser, detail: "", force: true)
        case .failure: crumb(.failed, detail: "", force: true)
        }
        if let activityKind {
            // A result stays on the pill for a few seconds; a failure is told by the screen that owns it.
            switch outcome {
            case .success: activityCenter?.finish(activityKind, source: .backgroundWork, instance: instance, status: .done)
            case .cancelled: activityCenter?.finish(activityKind, source: .backgroundWork, instance: instance, status: .stopped)
            case .failure: activityCenter?.end(activityKind, source: .backgroundWork, instance: instance)
            }
            self.activityKind = nil
        }
        liveActivity?.finish(outcome)
        run(machine.finish(outcome))
        if !machine.isActive { stopHeartbeat() }
    }

    /// Exposed for the heartbeat timer and tests.
    func heartbeat() {
        run(machine.heartbeat(now: now()))
        if !machine.isActive { stopHeartbeat() }
    }

    // MARK: Internals

    private var lastDetail = ""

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
                liveActivity?.pause()
                onPause?()
            case .log(let text):
                log(text)
            }
        }
    }

    private func submit(attempt: Int, title: String, subtitle: String) {
        guard let scheduler else { return }
        scheduler.submit(identifier: kind.identifier(bundleID: bundleID), title: title, subtitle: subtitle,
                         launched: { [weak self] launchedHandle in
                             guard let self, let commands = self.machine.launched(attempt: attempt, now: self.now()) else {
                                 launchedHandle.complete(success: false)
                                 return
                             }
                             self.handle = launchedHandle
                             self.run(commands)
                             if !self.machine.isActive { self.stopHeartbeat() }
                         },
                         expired: { [weak self] expiredHandle in
                             if let self {
                                 let active = self.isAppActive()
                                 let commands = self.machine.expired(attempt: attempt, appIsActive: active)
                                 if self.handle === expiredHandle || self.handle == nil {
                                     self.run(commands)
                                 }
                                 if !self.machine.isActive { self.stopHeartbeat() }
                             }
                             // The system needs completion after expiration in every case.
                             expiredHandle.complete(success: false)
                         },
                         failed: { [weak self] reason in
                             guard let self else { return }
                             self.run(self.machine.submissionFailed(attempt: attempt, reason: reason))
                             if !self.machine.isActive { self.stopHeartbeat() }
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

    /// Lock Screen wording for a paused job. Counts are shown only when known.
    static func pausedPhase(done: Int, total: Int) -> String {
        guard total > 0, done >= 0 else { return "Paused \u{00B7} open the app to continue" }
        return "Paused at \(grouped(done)) of \(grouped(total)) \u{00B7} open the app to continue"
    }

    private static func grouped(_ value: Int) -> String {
        let digits = String(max(0, value))
        var out = ""
        for (index, character) in digits.reversed().enumerated() {
            if index > 0, index % 3 == 0 { out.append(",") }
            out.append(character)
        }
        return String(out.reversed())
    }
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
        lock.lock(); background = value; lock.unlock()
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
