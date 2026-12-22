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
    /// Called when the continued task expired while the app was in the background: stop cleanly so
    /// the import can resume later.
    var onExpire: (() -> Void)? {
        didSet { work.onPause = onExpire }
    }

    nonisolated static let taskPrefix = (Bundle.main.bundleIdentifier ?? "app") + ".import."

    /// Starts and ends the per-item background task (UIApplication; tests replace them).
    var beginTask: @MainActor (String, @escaping @MainActor () -> Void) -> UIBackgroundTaskIdentifier = { name, expired in
        UIApplication.shared.beginBackgroundTask(withName: name) {
            MainActor.assumeIsolated { expired() }
        }
    }
    var endTask: @MainActor (UIBackgroundTaskIdentifier) -> Void = { identifier in
        UIApplication.shared.endBackgroundTask(identifier)
    }

    init(work: BackgroundWork? = nil) {
        self.work = work ?? BackgroundWork(kind: .importing)
    }

    func start(title: String, subtitle: String, totalBytes: Int64) {
        self.totalBytes = max(1, totalBytes)
        work.onPause = onExpire
        work.begin(title: title, subtitle: subtitle)
    }

    func update(bytesDone: Int64, title: String? = nil, subtitle: String) {
        work.report(fraction: Double(max(0, bytesDone)) / Double(totalBytes), title: title, subtitle: subtitle)
    }

    /// Time left for the Live Activity's countdown (nil = unknown).
    func setTimeRemaining(_ seconds: TimeInterval?) { work.setTimeRemaining(seconds) }

    func beginItem(_ name: String) {
        endItem()
        itemTask = beginTask("Import \(name)") { [weak self] in
            guard let self else { return }
            self.endItem()
            // iOS is about to suspend the app. Unless a continued task keeps it running, pause cleanly
            // now: the read in progress is cancelled and stays to do (nothing is marked failed), and
            // the import carries on when the app is back.
            if !self.work.isActive { self.onExpire?() }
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

    func finish(outcome: BackgroundWorkOutcome) {
        endItem()
        work.finish(outcome)
    }

    /// How a run ended, in the system's words: only an import that really failed items is a failure.
    /// One that was stopped, paused, or has photos waiting is never "failed".
    static func outcome(summary: ImportRunSummary, state: ImportSessionState) -> BackgroundWorkOutcome {
        if summary.isSuccess { return .success }
        if summary.cancelled || summary.stopReason != nil { return .cancelled }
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
