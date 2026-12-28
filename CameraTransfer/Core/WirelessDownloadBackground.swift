import Foundation
import UIKit
import UserNotifications

/// Keeps a Wi-Fi download going when the person leaves the app, as far as iOS allows.
///
/// - Always: a short grace period (`beginBackgroundTask`) so the file in flight can finish. When it
///   runs out and no continued task keeps the app running, `onPause` stops the download cleanly.
/// - iOS/iPadOS 26 and later: a continued processing task (`BackgroundWork`, kind `.wirelessCatchUp`)
///   with the system's progress UI. Its end in the background (the person's Stop, or the system)
///   also pauses cleanly. The camera's Wi-Fi may still go away (see `LeaveAppPolicy`); the view
///   model then pauses on the lost connection instead of failing file after file.
///
/// The download's own Live Activity and activity pill stay with the view model: this job's
/// `BackgroundWork` reports to neither. While its continued task holds the download, the Live Activity
/// is held back (iOS shows its own indicator), so only one shows.
@MainActor
final class WirelessDownloadBackground {
    private let grace = BackgroundTaskBox()
    private let work: BackgroundWork?
    /// Stop the download cleanly now; it resumes when the app is back.
    var onPause: (() -> Void)?

    /// `work` nil: no continued task (before iOS 26, or in tests).
    init(work: BackgroundWork?) {
        self.work = work
        work?.activityCenter = nil
        work?.liveActivity = nil
        grace.onExpire = { [weak self] in self?.graceEnded() }
        work?.onPause = { [weak self] in self?.onPause?() }
        work?.onSurfaceChange = { surface in
            LiveActivityKeepAwake.setHeld(.wirelessDownload, surface == .system)
        }
        // With a continued task to come, the download's Live Activity waits from the start (KeepAwake
        // starts the download before this job begins), so it does not flash up and go.
        if work != nil { LiveActivityKeepAwake.setHeld(.wirelessDownload, true) }
    }

    convenience init() {
        self.init(work: BackgroundWork.defaultScheduler().map { BackgroundWork(kind: .wirelessCatchUp, scheduler: $0) })
    }

    /// A continued task is keeping the app running: one the system launched. One only submitted (not launched
    /// yet, or refused) keeps nothing running, so when the grace period ends the download pauses.
    var continuedTaskActive: Bool { work?.holdsContinuedTask ?? false }

    /// When the person starts a download (the app is in front).
    func begin(name: String, title: String, subtitle: String) {
        // Keeps `BackgroundCompute.isBackground` current, which the lost-connection pause reads.
        BackgroundCompute.start()
        grace.begin(name)
        // Held before the work begins, so the Live Activity that `KeepAwake` started goes at once.
        if work != nil { LiveActivityKeepAwake.setHeld(.wirelessDownload, true) }
        work?.begin(title: title, subtitle: subtitle)
    }

    /// Items done of the run, plus the share of the file in flight.
    func report(done: Int, total: Int, fileFraction: Double, subtitle: String?) {
        guard let work, total > 0 else { return }
        let file = fileFraction.isFinite ? min(1, max(0, fileFraction)) : 0
        let fraction = (Double(max(0, min(done, total))) + file) / Double(total)
        work.report(fraction: fraction, title: "Downloading \(min(done + 1, total)) of \(total)", subtitle: subtitle,
                    done: max(0, min(done, total)), total: total)
    }

    func finish(_ outcome: BackgroundWorkOutcome) {
        grace.end()
        work?.finish(outcome)
    }

    /// The grace period's end (tests call it directly).
    func graceEnded() {
        if LeaveAppPolicy.pauseWhenGraceEnds(continuedTaskActive: continuedTaskActive) { onPause?() }
    }

    /// A local notification when a download ends in the background, only if the person already
    /// allowed notifications (never asks).
    static func notifyIfAllowed(_ content: ImportNotificationContent?, id: String) {
        guard let content else { return }
        UNUserNotificationCenter.current().getNotificationSettings { settings in
            guard LeaveAppPolicy.mayNotify(settings.authorizationStatus) else { return }
            let note = UNMutableNotificationContent()
            note.title = content.title
            note.body = content.body
            note.sound = .default
            let request = UNNotificationRequest(identifier: "wifi-download-" + id, content: note, trigger: nil)
            UNUserNotificationCenter.current().add(request) { error in
                if let error { ImportLog.shared.append("Notification not sent: \(error.localizedDescription)") }
            }
        }
    }
}
