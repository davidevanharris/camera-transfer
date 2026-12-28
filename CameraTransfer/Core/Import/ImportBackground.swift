import Foundation
import UIKit
import BackgroundTasks

/// Keeps an import going when the user leaves the app.
///
/// - iOS/iPadOS 26 and later: a continued processing task through `BackgroundWork` (see there): the
///   system shows its title, subtitle and progress and lets the user stop it. Identifiers match the
///   wildcard `$(PRODUCT_BUNDLE_IDENTIFIER).import.*` in BGTaskSchedulerPermittedIdentifiers.
///   Progress is reported in 0.01 % steps with a heartbeat, the task is completed exactly once (also
///   when the import ends before the system launched it), and an expiration pauses the import only
///   when the app is in the background (the journal resumes it later); in the foreground it goes on.
/// - Always: `beginBackgroundTask` around the current item, so a copy in progress can finish when the
///   app is suspended on older systems; the import resumes when the app returns. When that time runs
///   out and no continued task keeps the app running, the import is paused cleanly (`onExpire`)
///   before iOS suspends the app, so the read in progress stays to do instead of failing later.
@MainActor
final class ImportBackgroundActivity {
    private var itemTask: UIBackgroundTaskIdentifier = .invalid
    private let work: BackgroundWork
    private var totalBytes: Int64 = 1
    private var bytesBefore: Int64 = 0
    /// The run has finished: a late `beginItem` (hopped to the main actor after the run ended) must not
    /// open a background task that nothing ends, and whose expiry would pause an import that is over.
    private var finished = false
    /// iOS ended the item's background time while the app was away. Until the app is in front again no more
    /// is asked for: the next item's hop (`afterUnit`) used to begin a fresh grant after the expiry, in the
    /// same background session, which iOS may end at once or count against the app.
    private(set) var graceExpired = false
    /// Whether the app is in front (tests replace it).
    var isAppActive: @MainActor () -> Bool = { UIApplication.shared.applicationState == .active }
    /// Called when the continued task expired while the app was in the background: stop cleanly so
    /// the import can resume later.
    var onExpire: (() -> Void)? {
        didSet { work.onPause = onExpire }
    }

    /// The system launched the continued task for this run and has not ended it: only then does the
    /// import keep going when the person leaves the app. A request that is only submitted (or that the
    /// system refused) does not count: the screen must not promise it.
    var keepsRunningInBackground: Bool { work.holdsContinuedTask }

    nonisolated static let taskPrefix = (Bundle.main.bundleIdentifier ?? "app") + ".import."

    /// Starts and ends the per-item background task (UIApplication; tests replace them).
    var beginTask: @MainActor (String, @escaping @MainActor () -> Void) -> UIBackgroundTaskIdentifier = { name, expired in
        GraceTime.begin(name, expired: expired)
    }
    var endTask: @MainActor (UIBackgroundTaskIdentifier) -> Void = { identifier in
        GraceTime.end(identifier)
    }

    init(work: BackgroundWork? = nil) {
        self.work = work ?? BackgroundWork(kind: .importing)
    }

    /// `bytesBefore`: the session's bytes done before this run, so the system's bar goes on from
    /// there after a resume instead of starting at 0 again (audit finding 11).
    func start(title: String, subtitle: String, totalBytes: Int64, bytesBefore: Int64 = 0) {
        finished = false
        self.bytesBefore = max(0, bytesBefore)
        self.totalBytes = max(1, totalBytes + self.bytesBefore)
        work.onPause = onExpire
        work.begin(title: title, subtitle: subtitle)
    }

    /// `done`/`total`: items in Photos, the count the Lock Screen shows (the bar follows the bytes).
    func update(bytesDone: Int64, title: String? = nil, subtitle: String, done: Int? = nil, total: Int? = nil) {
        work.report(fraction: Self.fraction(done: bytesDone, before: bytesBefore, total: totalBytes), title: title,
                    subtitle: subtitle, done: done, total: total)
    }

    /// The share of the whole session done: this run's bytes on top of what was done before, 0...1.
    nonisolated static func fraction(done: Int64, before: Int64, total: Int64) -> Double {
        let value = Double(max(0, before) + max(0, done)) / Double(max(1, total))
        return min(1, max(0, value))
    }

    /// Time left for the Live Activity's countdown (nil = unknown).
    func setTimeRemaining(_ seconds: TimeInterval?) { work.setTimeRemaining(seconds) }

    func beginItem(_ name: String) {
        guard !finished else { return }
        endItem()
        if graceExpired {
            guard isAppActive() else { return }
            graceExpired = false
        }
        itemTask = beginTask("Import \(name)") { [weak self] in
            guard let self else { return }
            self.endItem()
            self.graceExpired = true
            // iOS is about to suspend the app. Unless a continued task the system launched keeps it running,
            // pause cleanly now: the read in progress is cancelled and stays to do (nothing is marked failed),
            // and the import carries on when the app is back. A task only submitted (not launched yet, or
            // refused) keeps nothing running, so it does not count.
            if !self.work.holdsContinuedTask { self.onExpire?() }
        }
    }

    func endItem() {
        if itemTask != .invalid {
            endTask(itemTask)
            itemTask = .invalid
        }
    }

    func finish(success: Bool) {
        finish(outcome: success ? .success : .failure)
    }

    func finish(outcome: BackgroundWorkOutcome, pauseCause: JobPauseCause? = nil) {
        finished = true
        endItem()
        work.finish(outcome, pauseCause: pauseCause)
    }

    /// The outcome, told apart for the person's Pause: Pause stops the run the same way Stop does (the
    /// user stop flag), so without this it read "Import stopped" on the Lock Screen, lost its Live Activity
    /// at once and logged "stopped by you", while the app showed Paused with Resume.
    static func ending(summary: ImportRunSummary, state: ImportSessionState,
                       pausedByPerson: Bool) -> (outcome: BackgroundWorkOutcome, cause: JobPauseCause?) {
        let outcome = outcome(summary: summary, state: state)
        if pausedByPerson, outcome == .cancelled { return (.paused, .you) }
        return (outcome, nil)
    }

    /// How a run ended, in the system's words: only an import that really failed items, or one that
    /// needs the person (storage full, access, card gone), is a failure. One that iOS paused is paused,
    /// never "done" and never "failed"; one the person stopped is stopped.
    static func outcome(summary: ImportRunSummary, state: ImportSessionState) -> BackgroundWorkOutcome {
        if summary.isSuccess { return .success }
        switch summary.stopReason {
        case .systemPaused?, .appEnded?, .interrupted?: return .paused
        case .userStopped?: return .cancelled
        case .storageFull?, .photosAccess?, .folderAccess?, .sourceDisconnected?: return .failure
        case nil: break
        }
        if summary.cancelled { return .cancelled }
        let counts = ImportJournalCounts(state)
        if counts.failed > 0 || !summary.failed.isEmpty { return .failure }
        return state.isComplete ? .success : .cancelled
    }
}

/// What the system's progress for a running import counts: half for reading the card, half for
/// adding to Photos, so the bar moves while a long file is copied (audit finding 5). Never more than
/// the run's bytes.
enum ImportBackgroundProgress {
    static func bytes(_ snapshot: ImportProgressSnapshot) -> Int64 {
        let total = max(0, snapshot.bytesTotal)
        let card = min(total, max(0, snapshot.cardBytesDone))
        let photos = min(total, max(0, snapshot.bytesDone))
        return card / 2 + photos / 2
    }
}
