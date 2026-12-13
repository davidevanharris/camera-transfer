import Foundation
import UIKit
import BackgroundTasks

/// Keeps an import going when the user leaves the app.
///
/// - iOS 26 and later: a `BGContinuedProcessingTask` (user-initiated, progress-reporting work that
///   starts in the foreground; the system shows its progress and lets the user cancel it). Apple's DTS
///   guidance is to register a handler for a unique identifier right before submitting it; the
///   identifiers match the wildcard `$(PRODUCT_BUNDLE_IDENTIFIER).import.*` in
///   BGTaskSchedulerPermittedIdentifiers. The work itself does not wait for the task to start.
/// - Always: `beginBackgroundTask` around the current item, so a copy in progress can finish when the
///   app is suspended on older systems; the import resumes when the app returns.
@MainActor
final class ImportBackgroundActivity {
    private var itemTask: UIBackgroundTaskIdentifier = .invalid
    private var continued: AnyObject?
    private var totalUnits: Int64 = 1
    /// Called when the system or the user (system UI) ends the continued task early.
    var onExpire: (() -> Void)?

    nonisolated static let taskPrefix = (Bundle.main.bundleIdentifier ?? "app") + ".import."

    func start(title: String, subtitle: String, totalBytes: Int64) {
        totalUnits = max(1, totalBytes / (1024 * 1024))
        if #available(iOS 26.0, *) {
            startContinued(title: title, subtitle: subtitle)
        }
    }

    @available(iOS 26.0, *)
    private func startContinued(title: String, subtitle: String) {
        let identifier = ImportBackgroundActivity.taskPrefix + UUID().uuidString
        let registered = BGTaskScheduler.shared.register(forTaskWithIdentifier: identifier, using: nil) { [weak self] task in
            guard let task = task as? BGContinuedProcessingTask else {
                task.setTaskCompleted(success: false)
                return
            }
            let box = TaskBox(task)
            Task { @MainActor in
                guard let self else {
                    box.task.setTaskCompleted(success: false)
                    return
                }
                if let continued = box.task as? BGContinuedProcessingTask {
                    self.attach(continued)
                }
            }
        }
        guard registered else {
            ImportLog.shared.append("Background import: could not register the continued task")
            return
        }
        let request = BGContinuedProcessingTaskRequest(identifier: identifier, title: title, subtitle: subtitle)
        request.strategy = .fail
        if #available(iOS 27.0, *) {
            BGTaskScheduler.shared.submitTaskRequest(request) { error in
                if let error {
                    ImportLog.shared.append("Background import not available: \(error.localizedDescription)")
                }
            }
        } else {
            do {
                try BGTaskScheduler.shared.submit(request)
            } catch {
                ImportLog.shared.append("Background import not available: \(error.localizedDescription)")
            }
        }
    }

    @available(iOS 26.0, *)
    private func attach(_ task: BGContinuedProcessingTask) {
        continued = task
        task.progress.totalUnitCount = totalUnits
        task.expirationHandler = { [weak self] in
            Task { @MainActor in
                ImportLog.shared.append("Background import ended by the system or from the progress view")
                self?.continued = nil
                self?.onExpire?()
            }
        }
    }

    func update(bytesDone: Int64, subtitle: String) {
        if #available(iOS 26.0, *), let task = continued as? BGContinuedProcessingTask {
            task.progress.completedUnitCount = min(totalUnits, bytesDone / (1024 * 1024))
            task.updateTitle(task.title, subtitle: subtitle)
        }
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
        if #available(iOS 26.0, *), let task = continued as? BGContinuedProcessingTask {
            task.progress.completedUnitCount = totalUnits
            task.setTaskCompleted(success: success)
        }
        continued = nil
    }
}

private final class TaskBox: @unchecked Sendable {
    let task: BGTask
    init(_ task: BGTask) { self.task = task }
}
