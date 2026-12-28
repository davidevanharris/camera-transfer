import Foundation
import UserNotifications

// What happens to an import or a Wi-Fi download when the person leaves the app, and what the screen
// says about it. Pure, so every case is unit-tested; the screens and the background helpers only ask.
//
// What iOS allows (see the branch notes for sources):
// - iOS/iPadOS 26 and later: a continued processing task, started from the person's tap while the app
//   is in front, keeps the app running in the background with the system's own progress UI. The
//   person (or the system, under load) can stop it; the app then pauses cleanly and resumes later.
// - Before iOS 26: only a short grace period (beginBackgroundTask), enough to finish the file in
//   flight. Then the work pauses cleanly and continues when the app is back in front.
// - Wi-Fi from a camera: the app joins the camera's network as a "join once" network, which iOS
//   leaves when the app stays in the background for more than about 15 seconds or the device sleeps.
//   A continued task keeps the app running, but whether iOS then keeps that network is not documented,
//   so the screen never promises that a Wi-Fi download keeps going.
enum LeaveAppPolicy {
    enum Path: Equatable, Sendable {
        /// Card, cable or Files import (read the card, then add to Photos).
        case cardImport
        /// Download from a camera over the camera's own Wi-Fi.
        case wirelessDownload
    }

    enum Mode: Equatable, Sendable {
        /// The work keeps going in the background (continued task; no network needed).
        case keepsGoing
        /// The app keeps running, but the camera's Wi-Fi may go away; then the download pauses.
        case mayPause
        /// Only a short grace period: the file in flight finishes, then the work pauses.
        case pausesSoon
    }

    /// Continued processing tasks exist from iOS/iPadOS 26.
    static func continuedTaskAvailable(osMajorVersion: Int) -> Bool { osMajorVersion >= 26 }

    /// This device's answer.
    static var continuedTaskAvailableHere: Bool {
        if #available(iOS 26.0, *) { return true }
        return false
    }

    /// `continuedTask`: a continued processing task is held for this run right now (launched by the
    /// system, not only asked for). `sourceMayPause`: the source is read through ImageCaptureCore (a
    /// camera or card on a cable), whose session iOS may close while the app is away; card reading then
    /// waits for the app (`ImportAwayPolicy`), so "keeps going" would not be true.
    static func mode(_ path: Path, continuedTask: Bool, sourceMayPause: Bool = false) -> Mode {
        guard continuedTask else { return .pausesSoon }
        switch path {
        case .cardImport: return sourceMayPause ? .mayPause : .keepsGoing
        case .wirelessDownload: return .mayPause
        }
    }

    /// The one line a running import or download shows about leaving the app.
    static func line(_ path: Path, mode: Mode) -> String {
        switch (path, mode) {
        case (.cardImport, .keepsGoing):
            return "You can leave the app. The import keeps going."
        case (.cardImport, .mayPause):
            return "If you leave the app, the import may pause. It continues when you come back."
        case (.cardImport, .pausesSoon):
            return "If you leave the app, the import pauses. It continues when you come back."
        case (.wirelessDownload, .keepsGoing), (.wirelessDownload, .mayPause):
            return "If you leave the app, the download may pause. Come back to continue."
        case (.wirelessDownload, .pausesSoon):
            return "If you leave the app, the download pauses soon. Come back to continue."
        }
    }

    /// The line for this device.
    static func line(_ path: Path) -> String {
        line(path, mode: mode(path, continuedTask: continuedTaskAvailableHere))
    }

    // MARK: Wi-Fi errors in the background

    /// A file failed because the camera's Wi-Fi went away while the app was in the background: that is
    /// iOS leaving the network, not a bad file. The download pauses (the file stays new on the camera,
    /// nothing is marked failed) instead of trying every remaining file against a network that is gone.
    static func pausesInsteadOfFailing(connectionLost: Bool, appInBackground: Bool) -> Bool {
        connectionLost && appInBackground
    }

    /// A grace period (beginBackgroundTask) ran out. The work pauses unless a continued task still
    /// keeps the app running; that task's own end pauses it later if needed.
    static func pauseWhenGraceEnds(continuedTaskActive: Bool) -> Bool { !continuedTaskActive }

    // MARK: Notifications

    /// Notifications are sent only when the person already allowed them; this never asks.
    static func mayNotify(_ status: UNAuthorizationStatus) -> Bool {
        switch status {
        case .authorized, .provisional, .ephemeral: return true
        case .denied, .notDetermined: return false
        @unknown default: return false
        }
    }

    /// The notification for a Wi-Fi download that ended while the app was in the background, or nil
    /// (in front: the screen says it). No file or album names: it can show on the Lock Screen.
    /// `copied`: items whose files are in Photos or kept in this app. Never says "done" unless every
    /// requested item was copied.
    static func wirelessNotification(camera: String, appInBackground: Bool, paused: Bool, cancelledByPerson: Bool,
                                     requested: Int, copied: Int, failed: Int, waiting: Int) -> ImportNotificationContent? {
        guard appInBackground, !cancelledByPerson, requested > 0 else { return nil }
        let done = min(max(0, copied), requested)
        let count = "\(done.formatted()) of \(requested.formatted())"
        if paused {
            return ImportNotificationContent(title: "\(camera): Paused",
                                             body: "The download paused at \(count) when iOS stopped it in the background. Open the app to continue.")
        }
        if done == requested && failed == 0 && waiting == 0 {
            return ImportNotificationContent(title: "\(camera): Done",
                                             body: "\(PhotosWording.items(done).capitalizedFirst) copied.")
        }
        return ImportNotificationContent(title: "\(camera): Needs You",
                                         body: "\(count) copied. Open the app to see what is left.")
    }
}
