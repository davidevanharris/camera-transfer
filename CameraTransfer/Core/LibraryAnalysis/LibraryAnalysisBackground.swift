import Foundation
import BackgroundTasks
import UserNotifications

// Running Library Analysis: one run at a time, started by the screen (Start or Resume) or by iOS (a
// background processing task the app asks for after every run that did not finish, and weekly once it has).
// The processing task needs no network; by default it does not need power either, so it can run while the
// app is closed ("Only When Charging" makes it wait for power). Its expiration handler stops the run and
// saves the state at once. One notification when a run completes, only if notifications were allowed
// earlier: the app never asks for that permission here.

/// The switches on the screen.
enum LibraryAnalysisSettings {
    static let backgroundKey = "libraryAnalysisBackground"
    static let chargingKey = "libraryAnalysisOnlyCharging"

    /// Continue in the background (on unless turned off).
    static func runsInBackground(_ defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: backgroundKey) as? Bool ?? true
    }

    /// Wait for power before running in the background (off unless turned on).
    static func onlyWhenCharging(_ defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: chargingKey) as? Bool ?? false
    }
}

// MARK: - Runner

/// The one place a run starts, so the screen and a background task never run two at once.
final class LibraryAnalysisRunner: @unchecked Sendable {
    static let shared = LibraryAnalysisRunner()

    let store: LibraryAnalysisStore
    let runStore: LibraryAnalysisRunStore
    private let makeEngine: (LibraryAnalysisStore, LibraryAnalysisRunStore) -> LibraryAnalysisEngine
    private let lock = NSLock()
    private var current: (task: Task<LARunOutcome, Never>, stop: LAStopFlag, heldBySystemTask: Bool)?
    private var observers: [UUID: (LAProgress) -> Void] = [:]
    private var finishedHandlers: [UUID: (LARunOutcome) -> Void] = [:]
    var log: (String) -> Void = { ImportLog.shared.append($0) }

    init(store: LibraryAnalysisStore = .shared, runStore: LibraryAnalysisRunStore = .shared,
         makeEngine: ((LibraryAnalysisStore, LibraryAnalysisRunStore) -> LibraryAnalysisEngine)? = nil) {
        self.store = store
        self.runStore = runStore
        self.makeEngine = makeEngine ?? { store, runStore in
            LibraryAnalysisEngine(library: LAPhotoLibrary(), analyzer: LAPhotoKitAnalyzer(), store: store,
                                  runStore: runStore, conditions: LASystemConditions())
        }
    }

    var isRunning: Bool {
        lock.lock()
        defer { lock.unlock() }
        return current != nil
    }

    /// The running run was started by the background processing task, which keeps the app running for it:
    /// leaving the app must not stop it when the short background time runs out (night-library-07).
    var isHeldBySystemTask: Bool {
        lock.lock()
        defer { lock.unlock() }
        return current?.heldBySystemTask ?? false
    }

    @discardableResult
    func observeProgress(_ handler: @escaping (LAProgress) -> Void) -> UUID {
        let id = UUID()
        lock.lock()
        observers[id] = handler
        lock.unlock()
        return id
    }

    @discardableResult
    func observeFinish(_ handler: @escaping (LARunOutcome) -> Void) -> UUID {
        let id = UUID()
        lock.lock()
        finishedHandlers[id] = handler
        lock.unlock()
        return id
    }

    func removeObserver(_ id: UUID) {
        lock.lock()
        observers[id] = nil
        finishedHandlers[id] = nil
        lock.unlock()
    }

    /// Starts a run, or returns the one already running.
    @discardableResult
    func start(heldBySystemTask: Bool = false) -> Task<LARunOutcome, Never> {
        lock.lock()
        if let current {
            lock.unlock()
            return current.task
        }
        let stop = LAStopFlag()
        let engine = makeEngine(store, runStore)
        engine.log = { [weak self] in self?.log($0) }
        engine.onProgress = { [weak self] progress in self?.broadcast(progress) }
        let task = Task.detached(priority: .utility) { [weak self] () -> LARunOutcome in
            let outcome = await engine.run(stop: stop)
            self?.ended(outcome)
            return outcome
        }
        current = (task, stop, heldBySystemTask)
        lock.unlock()
        return task
    }

    /// The person's Pause: the photo being read finishes, then the run stops.
    func pauseByUser() {
        lock.lock()
        let running = current
        lock.unlock()
        if let running {
            running.stop.pauseByUser()
        } else {
            markPaused(.user)
        }
    }

    /// iOS needs the time back: stop at once and save the state now.
    func expire() {
        lock.lock()
        let running = current
        lock.unlock()
        running?.stop.expire()
        running?.task.cancel()
        markPaused(.expired)
    }

    /// The app left the screen with no background time to keep the run going.
    func stopForBackground() {
        lock.lock()
        let running = current
        lock.unlock()
        guard let running else { return }
        running.stop.expire()
        running.task.cancel()
        markPaused(.background)
    }

    func markPaused(_ reason: LAPauseReason) {
        runStore.update { state in
            guard state.phase == .running || (state.phase == .paused && reason == .user) else { return }
            state.phase = .paused
            state.pauseReason = reason
            state.lastUpdate = Date()
        }
    }

    /// Start Over: forget every result. Only while nothing runs.
    func startOver() {
        guard !isRunning else { return }
        store.removeAllResults()
        runStore.save(LARunState())
    }

    private func broadcast(_ progress: LAProgress) {
        lock.lock()
        let handlers = Array(observers.values)
        lock.unlock()
        handlers.forEach { $0(progress) }
    }

    private func ended(_ outcome: LARunOutcome) {
        lock.lock()
        current = nil
        let handlers = Array(finishedHandlers.values)
        lock.unlock()
        handlers.forEach { $0(outcome) }
        if outcome == .finished { LibraryAnalysisReminderPoster.postIfWanted(runStore: runStore, store: store) }
    }
}

// MARK: - Background processing task

/// Asks iOS for a processing task (a fake in tests).
protocol LATaskScheduling: AnyObject {
    func submit(identifier: String, requiresPower: Bool, earliestBegin: Date?) throws
    func cancel(identifier: String)
}

final class LASystemTaskScheduler: LATaskScheduling, @unchecked Sendable {
    func submit(identifier: String, requiresPower: Bool, earliestBegin: Date?) throws {
        let request = BGProcessingTaskRequest(identifier: identifier)
        request.requiresExternalPower = requiresPower
        // Offline: nothing here uses the network.
        request.requiresNetworkConnectivity = false
        request.earliestBeginDate = earliestBegin
        try BGTaskScheduler.shared.submit(request)
    }

    func cancel(identifier: String) {
        BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: identifier)
    }
}

/// When the next background run is wanted. Pure.
enum LABackgroundPlan {
    /// A finished analysis looks for new photos again after this long.
    static let refreshInterval: TimeInterval = 7 * 86_400

    enum Request: Equatable, Sendable {
        case none
        case submit(earliestBegin: Date?)
    }

    static func next(state: LARunState, enabled: Bool, access: LAAccess, now: Date) -> Request {
        guard enabled, access != .none else { return .none }
        switch state.phase {
        case .idle:
            return .none
        case .running:
            return .submit(earliestBegin: nil)
        case .paused:
            // The person's Pause holds until they resume.
            if state.pauseReason == .user || state.pauseReason == .noAccess { return .none }
            return .submit(earliestBegin: nil)
        case .finished:
            let from = state.finishedAt ?? now
            return .submit(earliestBegin: max(now, from.addingTimeInterval(refreshInterval)))
        }
    }
}

/// Schedules and runs the background task: the expiration handler is set before anything else, stops the
/// run and saves at once; the task is completed exactly once; the next run is asked for every time.
final class LABackgroundController: @unchecked Sendable {
    static let identifierSuffix = ".library-analysis"

    let identifier: String
    private let scheduler: LATaskScheduling
    private let runStore: LibraryAnalysisRunStore
    private let work: @Sendable () async -> LARunOutcome
    private let expire: @Sendable () -> Void
    private let isEnabled: @Sendable () -> Bool
    private let requiresPower: @Sendable () -> Bool
    private let access: @Sendable () -> LAAccess
    private let now: @Sendable () -> Date
    var log: @Sendable (String) -> Void = { _ in }

    init(identifier: String, scheduler: LATaskScheduling, runStore: LibraryAnalysisRunStore,
         work: @escaping @Sendable () async -> LARunOutcome, expire: @escaping @Sendable () -> Void,
         isEnabled: @escaping @Sendable () -> Bool = { LibraryAnalysisSettings.runsInBackground() },
         requiresPower: @escaping @Sendable () -> Bool = { LibraryAnalysisSettings.onlyWhenCharging() },
         access: @escaping @Sendable () -> LAAccess = { LAPhotoAccess.current() },
         now: @escaping @Sendable () -> Date = { Date() }) {
        self.identifier = identifier
        self.scheduler = scheduler
        self.runStore = runStore
        self.work = work
        self.expire = expire
        self.isEnabled = isEnabled
        self.requiresPower = requiresPower
        self.access = access
        self.now = now
    }

    func scheduleNext() {
        switch LABackgroundPlan.next(state: runStore.load(), enabled: isEnabled(), access: access(), now: now()) {
        case .none:
            scheduler.cancel(identifier: identifier)
        case .submit(let earliest):
            do {
                try scheduler.submit(identifier: identifier, requiresPower: requiresPower(), earliestBegin: earliest)
            } catch {
                log("Library Analysis: background run not scheduled: \(error.localizedDescription)")
            }
        }
    }

    @discardableResult
    func handle(_ task: NightTaskHandle) -> Task<Void, Never> {
        let completion = NightCompletion(task)
        let expired = NightExpiry()
        let expire = self.expire
        let runStore = self.runStore
        let now = self.now
        // First, before any work starts.
        // On expiry the run is told to stop and the task is completed at once, on this thread (iOS ends the app
        // when an expired task is not completed in time); the state is saved and the next run asked for after.
        task.expirationHandler = { [weak self] in
            expired.expire()
            // Completed first: `expire` saves the run's state (a lock and a file write that the run's own save
            // may hold), and iOS ends the app when an expired task is not completed in time.
            completion.complete(success: false)
            expire()
            // Saved here too, so the state is right even if the run's own save never comes.
            runStore.update { state in
                if state.phase == .running {
                    state.phase = .paused
                    state.pauseReason = .expired
                    state.lastUpdate = now()
                }
            }
            self?.scheduleNext()
        }
        let work = self.work
        return Task { [weak self] in
            let outcome = await work()
            self?.log("Library Analysis: background run ended (\(outcome))")
            self?.scheduleNext()
            completion.complete(success: !expired.expired)
        }
    }
}

/// The app's background task: registered at launch, asked for again after every run and when the app goes
/// to the background.
enum LibraryAnalysisBackground {
    static var identifier: String {
        (Bundle.main.bundleIdentifier ?? "app") + LABackgroundController.identifierSuffix
    }

    static let controller = makeController(runStore: .shared, runner: { LibraryAnalysisRunner.shared })

    /// The runner opens and checks the analysis database (a read of the whole file), so it is made only when a
    /// run starts, on the task's own thread: never at launch, where it held the first screen on the main thread
    /// (on a launch in the background with the phone locked, long enough for iOS to end the app).
    static func makeController(runStore: LibraryAnalysisRunStore, scheduler: LATaskScheduling = LASystemTaskScheduler(),
                               runner: @escaping @Sendable () -> LibraryAnalysisRunner) -> LABackgroundController {
        let controller = LABackgroundController(identifier: identifier, scheduler: scheduler,
                                                runStore: runStore,
                                                work: { await runner().start(heldBySystemTask: true).value },
                                                expire: { runner().expire() })
        controller.log = { ImportLog.shared.append($0) }
        return controller
    }

    private static let registration = NSLock()
    nonisolated(unsafe) private static var registered = false

    /// Must run before the app finishes launching. Safe to call twice.
    static func registerAtLaunch() {
        registration.lock()
        defer { registration.unlock() }
        guard !registered, !SampleMode.isActive else { return }
        registered = true
        let controller = self.controller
        let ok = BGTaskScheduler.shared.register(forTaskWithIdentifier: identifier, using: nil) { task in
            // The app is not on screen: CPU-only Vision from the first request.
            BackgroundCompute.set(background: true)
            AppDiagnostics.noteBackgroundTask("Library Analysis")
            controller.handle(SystemNightTaskHandle(task))
            Task { @MainActor in NightAnalysis.prepareComputeForNightTask() }
        }
        if !ok { ImportLog.shared.append("Library Analysis: the background task could not be registered") }
        controller.scheduleNext()
    }

    static func scheduleNext() {
        registration.lock()
        let ready = registered
        registration.unlock()
        guard ready else { return }
        controller.scheduleNext()
    }
}

// MARK: - Notification

enum LibraryAnalysisReminder {
    static let identifier = "library-analysis-ready"
    static let title = "Library Analysis is ready"

    /// One notification per run, only when it analysed something, only with permission given earlier.
    static func action(state: LARunState, permission: NightReminder.Permission) -> NightReminder.Action {
        guard state.phase == .finished, state.analysedThisRun > 0, state.notifiedRunID != state.runID,
              permission == .allowed else { return .none }
        return .post(title: title, body: body(analysed: state.analysedThisRun))
    }

    static func body(analysed: Int) -> String {
        let photos = analysed == 1 ? "1 photo" : "\(LAStatsWording.grouped(analysed)) photos"
        return "Analyzed \(photos). See your focal lengths, cameras, suggested favorites and slide backgrounds."
    }
}

enum LibraryAnalysisReminderPoster {
    static func postIfWanted(runStore: LibraryAnalysisRunStore, store: LibraryAnalysisStore) {
        guard !SampleMode.isActive, !ImportLiveActivity.isRunningUnitTests else { return }
        let center = UNUserNotificationCenter.current()
        center.getNotificationSettings { settings in
            let state = runStore.load()
            guard case .post(let title, let body) = LibraryAnalysisReminder.action(
                state: state, permission: NightReminderPoster.permission(settings.authorizationStatus)) else { return }
            runStore.update { $0.notifiedRunID = state.runID }
            let content = UNMutableNotificationContent()
            content.title = title
            content.body = body
            content.sound = nil
            content.interruptionLevel = .passive
            center.add(UNNotificationRequest(identifier: LibraryAnalysisReminder.identifier, content: content, trigger: nil))
        }
    }
}
