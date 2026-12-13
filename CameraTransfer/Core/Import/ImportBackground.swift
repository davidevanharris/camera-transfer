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
///   app is suspended on older systems; the import resumes when the app returns.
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

    func beginItem(_ name: String) {
        endItem()
        itemTask = UIApplication.shared.beginBackgroundTask(withName: "Import \(name)") { [weak self] in
            self?.endItem()
        }
    }

    func endItem() {
        if itemTask != .invalid {
            UIApplication.shared.endBackgroundTask(itemTask)
            itemTask = .invalid
        }
    }

    func finish(success: Bool) {
        endItem()
        work.finish(success ? .success : .failure)
    }
}
