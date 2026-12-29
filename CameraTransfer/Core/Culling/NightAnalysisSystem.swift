import Foundation
import BackgroundTasks
import UserNotifications
import UIKit

/// BGTaskScheduler for the overnight analysis: a processing task that needs external power and no network,
/// not before the next local midnight. iOS chooses the real time (usually overnight while charging and idle).
final class SystemNightTaskScheduler: NightTaskScheduling, @unchecked Sendable {
    func submit(identifier: String, earliestBegin: Date) throws {
        let request = BGProcessingTaskRequest(identifier: identifier)
        request.requiresExternalPower = true
        // Offline: the analysis never uses the network.
        request.requiresNetworkConnectivity = false
        request.earliestBeginDate = earliestBegin
        try BGTaskScheduler.shared.submit(request)
    }

    func cancel(identifier: String) {
        BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: identifier)
    }
}

final class SystemNightTaskHandle: NightTaskHandle, @unchecked Sendable {
    let task: BGTask
    init(_ task: BGTask) { self.task = task }

    var expirationHandler: (() -> Void)? {
        get { task.expirationHandler }
        set { task.expirationHandler = newValue }
    }

    func setTaskCompleted(success: Bool) {
        task.setTaskCompleted(success: success)
    }
}

/// The app's overnight analysis: registered at launch, asked for again after every run, when the app goes to
/// the background and when the switch changes.
enum NightAnalysis {
    static var identifier: String {
        (Bundle.main.bundleIdentifier ?? "app") + NightRunController.identifierSuffix
    }

    static let controller: NightRunController = {
        let controller = NightRunController(identifier: identifier, scheduler: SystemNightTaskScheduler(),
                                            work: NightAnalysisWorker(),
                                            finished: { summary in NightReminderPoster.post(for: summary) })
        controller.log = { ImportLog.shared.append("Overnight analysis: " + $0) }
        controller.beforeCompletingOnExpiry = { CullAnalysisCache.shared.flush() }
        return controller
    }()

    private static let registration = NSLock()
    nonisolated(unsafe) private static var registered = false

    /// Must run before the app finishes launching (iOS rule for BGTaskScheduler). Safe to call twice.
    static func registerAtLaunch() {
        registration.lock()
        defer { registration.unlock() }
        guard !registered, !SampleMode.isActive else { return }
        registered = true
        // So a tap on the reminder opens Continue Reviewing (set before launch ends, for a tap that launches the app).
        UNUserNotificationCenter.current().delegate = NightReminderTapHandler.shared
        let controller = self.controller
        let ok = BGTaskScheduler.shared.register(forTaskWithIdentifier: identifier, using: nil) { task in
            // A launch for this task may never show a screen, so nothing else may have started tracking whether
            // the app is in the background. The task runs while the app is not in front: the CPU-only path from
            // the first request, before the work starts. The handler itself is set up here at once (it sets the
            // expiration handler before anything else); the tracking starts on the main actor just after and
            // sets the real state.
            BackgroundCompute.set(background: true)
            AppDiagnostics.noteBackgroundTask("overnight analysis")
            controller.handle(SystemNightTaskHandle(task))
            Task { @MainActor in prepareComputeForNightTask() }
        }
        if !ok { ImportLog.shared.append("Overnight analysis: the task could not be registered") }
        controller.scheduleNext()
    }

    /// Before the overnight work starts: iOS refuses GPU work from an app in the background, so the analysis
    /// must take the CPU-only path (`BackgroundCompute.cpuOnly`, as `performBackgroundSafe` reads). The task only
    /// runs while the app is not in front; coming to the front later sets it back (`BackgroundCompute.start`).
    @MainActor
    static func prepareComputeForNightTask(applicationState: UIApplication.State? = nil) {
        BackgroundCompute.start()
        let state = applicationState ?? UIApplication.shared.applicationState
        BackgroundCompute.set(background: state == .background)
    }

    /// After the switch changed or the app went to the background.
    static func scheduleNext() {
        // Read under the lock: this runs on the main thread and from background queues.
        registration.lock()
        let ready = registered
        registration.unlock()
        guard ready else { return }
        controller.scheduleNext()
    }
}

/// Posts the one "ready to review" notification after a night run, when permission was given earlier.
enum NightReminderPoster {
    static func post(for summary: NightRunSummary) {
        let center = UNUserNotificationCenter.current()
        center.getNotificationSettings { settings in
            let action = NightReminder.action(for: summary, permission: permission(settings.authorizationStatus),
                                              wanted: NightAnalysisSettings.wantsReminder())
            guard case .post(let title, let body) = action else { return }
            let content = UNMutableNotificationContent()
            content.title = title
            content.body = body
            content.sound = nil
            content.interruptionLevel = .passive
            // One at a time: a newer reminder replaces an older one.
            let request = UNNotificationRequest(identifier: NightReminder.identifier, content: content, trigger: nil)
            center.add(request) { error in
                if let error { ImportLog.shared.append("Overnight analysis: reminder not sent: \(error.localizedDescription)") }
            }
        }
    }

    static func permission(_ status: UNAuthorizationStatus) -> NightReminder.Permission {
        switch status {
        case .notDetermined: return .notDetermined
        case .denied: return .denied
        case .authorized, .provisional, .ephemeral: return .allowed
        @unknown default: return .denied
        }
    }

    static func currentPermission() async -> NightReminder.Permission {
        permission(await UNUserNotificationCenter.current().notificationSettings().authorizationStatus)
    }

    /// Asked only from the in-app switch, never by itself.
    static func requestPermission() async -> NightReminder.Permission {
        let granted = (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert])) ?? false
        return granted ? .allowed : .denied
    }
}

/// Tapping the reminder opens Cull's Continue Reviewing list. Other notifications behave as before (not shown
/// while the app is in front).
final class NightReminderTapHandler: NSObject, UNUserNotificationCenterDelegate, @unchecked Sendable {
    static let shared = NightReminderTapHandler()

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                withCompletionHandler completionHandler: @escaping () -> Void) {
        if let action = Self.route(forNotification: response.notification.request.identifier) {
            Task { @MainActor in ShellRouter.shared.request(action) }
        }
        completionHandler()
    }

    /// Where a tapped notification leads: the overnight reminder to Continue Reviewing, Library Analysis'
    /// "ready" to its screen (it only opened the app on Home).
    static func route(forNotification identifier: String) -> ShellQuickAction? {
        switch identifier {
        case NightReminder.identifier: return .continueReviewing
        case LibraryAnalysisReminder.identifier: return .libraryAnalysis
        default: return nil
        }
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([])
    }
}
