import SwiftUI
import UserNotifications

/// "Review Bursts" on the import's Done notification (`ImportReviewNotification` holds the pure parts).
/// The offer for the last finished import is kept in a small file in Caches, so the button still works
/// when iOS ended the app before the person tapped it. Local only; nothing leaves the device.
enum ImportReviewNotificationCenter {
    private static let lock = NSLock()

    private static var fileURL: URL? {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?
            .appendingPathComponent("import-review-offer.json")
    }

    /// Registers the category with its button and answers the taps. Call before launch ends (a tap on
    /// the button can be what launches the app). Other notifications go on to the overnight reminder's
    /// handler, so they behave exactly as before.
    static func install() {
        guard !SampleMode.isActive else { return }
        let center = UNUserNotificationCenter.current()
        let review = UNNotificationAction(identifier: ImportReviewNotification.reviewActionID,
                                          title: ImportReviewNotification.actionTitle,
                                          options: [.foreground],
                                          icon: UNNotificationActionIcon(systemImageName: "rectangle.stack.badge.minus"))
        let category = UNNotificationCategory(identifier: ImportReviewNotification.categoryID, actions: [review],
                                              intentIdentifiers: [], options: [])
        center.getNotificationCategories { existing in
            var all = existing.filter { $0.identifier != ImportReviewNotification.categoryID }
            all.insert(category)
            center.setNotificationCategories(all)
        }
        center.delegate = ImportNotificationResponder.shared
    }

    /// Keeps the offer of the import that just ended (nil clears an older one).
    static func keep(_ offer: ImportReviewNotification.Offer?) {
        guard let url = fileURL else { return }
        lock.lock()
        defer { lock.unlock() }
        if let offer, let data = try? JSONEncoder().encode(offer) {
            try? data.write(to: url, options: .atomic)
        } else {
            try? FileManager.default.removeItem(at: url)
        }
    }

    /// The kept offer, if any.
    static func keptOffer() -> ImportReviewNotification.Offer? {
        guard let url = fileURL else { return nil }
        lock.lock()
        defer { lock.unlock() }
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(ImportReviewNotification.Offer.self, from: data)
    }

    /// Adds the button to the notification of import `sessionID` when its offer is kept.
    static func attach(to content: UNMutableNotificationContent, sessionID: String) {
        guard let offer = keptOffer(), offer.sessionID == sessionID else { return }
        content.categoryIdentifier = ImportReviewNotification.categoryID
        content.userInfo[ImportReviewNotification.sessionKey] = sessionID
    }
}

/// The notification center's delegate: "Review Bursts" opens the Just Imported cull; everything else is
/// handed to `NightReminderTapHandler` unchanged.
final class ImportNotificationResponder: NSObject, UNUserNotificationCenterDelegate, @unchecked Sendable {
    static let shared = ImportNotificationResponder()

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                withCompletionHandler completionHandler: @escaping () -> Void) {
        let content = response.notification.request.content
        if let route = ImportReviewNotification.route(actionIdentifier: response.actionIdentifier,
                                                      categoryIdentifier: content.categoryIdentifier,
                                                      userInfo: content.userInfo) {
            let assets = ImportReviewNotification.assetIDs(for: route, offer: ImportReviewNotificationCenter.keptOffer())
            Task { @MainActor in ImportReviewRouter.shared.request(assets ?? []) }
            completionHandler()
            return
        }
        NightReminderTapHandler.shared.userNotificationCenter(center, didReceive: response,
                                                              withCompletionHandler: completionHandler)
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        NightReminderTapHandler.shared.userNotificationCenter(center, willPresent: notification,
                                                              withCompletionHandler: completionHandler)
    }
}

/// A "Review Bursts" tap waiting for the root view.
@MainActor
@Observable
final class ImportReviewRouter {
    static let shared = ImportReviewRouter()
    /// The photos to review (empty: the import is unknown, open the Cull tab).
    var pending: [String]?

    func request(_ assetIDs: [String]) {
        pending = assetIDs
    }
}

/// Presents the Just Imported cull over the whole app when "Review Bursts" was tapped. Without read
/// access to Photos (or when the import is no longer known) the Cull tab opens instead, as the finish
/// screen's Review button does.
struct ImportReviewRouteModifier: ViewModifier {
    let app: AppModel
    @State private var session: CullSessionModel?
    private let router = ImportReviewRouter.shared

    func body(content: Content) -> some View {
        content
            .fullScreenCover(isPresented: Binding(get: { session != nil }, set: { if !$0 { session = nil } })) {
                if let session {
                    ImportReviewCover(session: session, onClose: { self.session = nil })
                }
            }
            .onChange(of: router.pending, initial: true) { _, assets in
                guard let assets else { return }
                router.pending = nil
                app.showSettings = false
                if let review = ImportReview.session(assetIDs: assets) {
                    session = review
                } else {
                    app.selectedTab = .cull
                }
            }
    }
}

extension View {
    /// "Review Bursts" from the import notification (hook in `ShellRootModifier`).
    func importReviewRoute(app: AppModel) -> some View {
        modifier(ImportReviewRouteModifier(app: app))
    }
}
