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
        // Sample screens (screenshots and interaction tests) never put an activity on the simulator.
        guard !SampleMode.isActive else { return nil }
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

    /// The work was paused to resume later (the app is in the background).
    func pause() {
        setState(.paused, phase: "Paused \u{00B7} continues when you open the app")
    }

    /// Ends with the outcome of a `BackgroundWork` job.
    func finish(_ outcome: BackgroundWorkOutcome) {
        guard var progress = current else { return }
        progress.secondsRemaining = nil
        switch outcome {
        case .success:
            progress.state = .done
            progress.phase = "Finished"
            if progress.total > 0 { progress.done = progress.total }
            if progress.fraction != nil { progress.fraction = 1 }
        case .cancelled:
            progress.state = .stopped
            progress.phase = "Stopped"
        case .failure:
            progress.state = .needsYou
            progress.phase = "Finished with problems \u{00B7} open the app for details"
        }
        end(progress)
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
    ]

    init(_ kind: BackgroundWorkKind) {
        self = Self.forWork[kind] ?? .other
    }
}

// MARK: - ActivityKit

/// ActivityKit with local updates only.
@MainActor
final class SystemLiveActivityPresenter: LiveActivityPresenting {
    private var activity: Activity<ImportActivityAttributes>?
    /// Updates go to the system one after another, in order.
    private var lastOperation: Task<Void, Never>?
    private static var endedLeftovers = false

    var areActivitiesEnabled: Bool { ActivityAuthorizationInfo().areActivitiesEnabled }

    var isAlive: Bool {
        guard let activity else { return false }
        let state = activity.activityState
        return state == .active || state == .stale
    }

    func request(kind: ImportActivityAttributes.Kind, content: ImportActivityAttributes.ContentState, staleDate: Date?) throws {
        Self.endLeftoversOnce()
        activity = try Activity<ImportActivityAttributes>.request(
            attributes: ImportActivityAttributes(kind: kind),
            content: ActivityContent(state: content, staleDate: staleDate),
            pushType: nil)
    }

    func update(content: ImportActivityAttributes.ContentState, staleDate: Date?) {
        guard let activity else { return }
        let previous = lastOperation
        lastOperation = Task { @MainActor in
            await previous?.value
            await activity.update(ActivityContent(state: content, staleDate: staleDate))
        }
    }

    func end(content: ImportActivityAttributes.ContentState, dismissAt: Date) {
        guard let activity else { return }
        self.activity = nil
        let previous = lastOperation
        let policy: ActivityUIDismissalPolicy = dismissAt <= Date() ? .immediate : .after(dismissAt)
        lastOperation = Task { @MainActor in
            await previous?.value
            await activity.end(ActivityContent(state: content, staleDate: nil), dismissalPolicy: policy)
        }
    }

    /// Activities left by an earlier run of the app (it was killed mid-import) would otherwise sit there
    /// until the system removes them hours later.
    private static func endLeftoversOnce() {
        guard !endedLeftovers else { return }
        endedLeftovers = true
        for leftover in Activity<ImportActivityAttributes>.activities {
            Task { @MainActor in
                await leftover.end(nil, dismissalPolicy: .immediate)
            }
        }
    }
}
