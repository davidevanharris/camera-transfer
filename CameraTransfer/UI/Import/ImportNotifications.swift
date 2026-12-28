import Foundation
import UserNotifications
import UIKit

// F1 notifications (Import spec v2, 2.11): sent only when the app is not in front, local only (no
// network). Lock Screen content is limited to the card, the status, progress and the action needed:
// no album names, no file names. Nothing New gets no notification. Permission is asked in context
// (when the person starts an import the first time), never at launch.

struct ImportNotificationContent: Equatable {
    var title: String
    var body: String
}

enum ImportNotificationWording {
    /// The notification for a status block, or nil when there is none to send (running, Nothing
    /// New, Stopped, a pause the person chose, Preparing).
    static func content(card: String, block: ImportStatusBlock, input: ImportStatusInput) -> ImportNotificationContent? {
        let left = max(0, input.total - input.added)
        let at = "\(input.added.formatted()) of \(input.total.formatted())"
        let safe = "\(ImportCountWording.photos(input.added).capitalizedFirst) \(input.added == 1 ? "is" : "are") in Photos."
        switch block.status {
        case .done:
            // "All originals are copied" only when no photo of any session of this card is only on it.
            let needed = max(input.cardNeeded, input.needCard ?? 0)
            return ImportNotificationContent(title: "\(card): \(block.word)",
                                             body: CardRemovalWording.doneNotification(added: input.newlyAdded, videos: input.newlyAddedVideos,
                                                                                       verdict: needed > 0 ? .keep(needed) : .safe,
                                                                                       notImported: input.notImported,
                                                                                       incompleteListing: input.incompleteListing))
        case .partlyDone:
            return ImportNotificationContent(title: "\(card): \(block.word)",
                                             body: "\(input.added.formatted()) of \(ImportCountWording.photos(input.total)) added. \(input.failed.formatted()) \(input.failed == 1 ? "is" : "are") still on the card. Open the app to try \(input.failed == 1 ? "it" : "them") again.")
        case .paused:
            // The person's own pause needs no notification.
            guard input.pauseCause == .iOS || input.pauseCause == .appClosed || input.pauseCause == .stopped else { return nil }
            return ImportNotificationContent(title: "\(card): \(block.word)",
                                             body: input.pauseCause == .iOS
                                                ? "The import paused at \(at) while the app was in the background. Open the app to continue."
                                                : "The import paused at \(at). Open the app to continue.")
        case .needsYou where input.notRecorded > 0 && input.pauseCause == nil:
            // Everything went in; only the record that keeps them from being imported twice is not saved yet.
            return ImportNotificationContent(title: "\(card): \(block.word)",
                                             body: "\(ImportCountWording.photos(input.newlyAdded).capitalizedFirst) added to Photos. The app could not save its record of them yet. Open the app.")
        case .needsYou where input.pauseCause == nil:
            // The run went to the end (nothing stopped it): the card's list was incomplete, or something
            // could not be checked. Never "stopped".
            return ImportNotificationContent(title: "\(card): \(block.word)",
                                             body: "\(safe) Open the app to see what it needs.")
        case .needsYou:
            switch input.pauseCause {
            case .disconnected?:
                return ImportNotificationContent(title: "\(card): \(block.word)",
                                                 body: "\(NameInText.quoted(card)) was disconnected at \(at). \(safe) Reconnect the card to import the remaining \(left.formatted()).")
            case .storage?:
                return ImportNotificationContent(title: "\(card): \(block.word)",
                                                 body: "This \(DeviceWords.word) is out of space at \(at). \(safe) Free up space, then open the app.")
            default:
                return ImportNotificationContent(title: "\(card): \(block.word)",
                                                 body: "The import stopped at \(at). \(safe) Open the app to see what it needs.")
            }
        case .couldnt:
            return ImportNotificationContent(title: "\(card): \(block.word)", body: "Open the app to try again.")
        case .preparing, .waiting, .running, .nothingNew, .stopped:
            return nil
        }
    }
}

/// Sends local notifications (UNUserNotificationCenter); a protocol so tests can record them.
protocol ImportNotifying: AnyObject {
    func requestPermissionIfNeeded()
    func send(_ content: ImportNotificationContent, id: String, urgent: Bool)
}

final class ImportNotifier: ImportNotifying {
    static let shared = ImportNotifier()

    func requestPermissionIfNeeded() {
        let center = UNUserNotificationCenter.current()
        center.getNotificationSettings { settings in
            guard settings.authorizationStatus == .notDetermined else { return }
            center.requestAuthorization(options: [.alert, .sound]) { granted, _ in
                ImportLog.shared.append("Notifications for imports: \(granted ? "allowed" : "not allowed")")
            }
        }
    }

    func send(_ content: ImportNotificationContent, id: String, urgent: Bool) {
        let note = UNMutableNotificationContent()
        note.title = content.title
        note.body = content.body
        note.sound = .default
        // Time Sensitive needs its capability; without it iOS delivers the notification as Active.
        note.interruptionLevel = urgent ? .timeSensitive : .active
        ImportReviewNotificationCenter.attach(to: note, sessionID: id)
        let request = UNNotificationRequest(identifier: "import-" + id, content: note, trigger: nil)
        UNUserNotificationCenter.current().add(request) { error in
            if let error { ImportLog.shared.append("Notification not sent: \(error.localizedDescription)") }
        }
    }
}
