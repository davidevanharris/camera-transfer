import SwiftUI
import UserNotifications

/// The parts of the notification center that launch setup touches: the delegate and the categories. A
/// protocol so tests can check the launch order with a fake (`ImportReviewNotificationTests`).
protocol NotificationCenterPort: AnyObject {
    var delegate: (any UNUserNotificationCenterDelegate)? { get set }
    /// Adds `category`, keeping every other registered category (replaces an older copy of it).
    func mergeCategory(_ category: UNNotificationCategory)
}

/// The real notification center.
final class SystemNotificationCenterPort: NotificationCenterPort {
    private var center: UNUserNotificationCenter { UNUserNotificationCenter.current() }

    var delegate: (any UNUserNotificationCenterDelegate)? {
        get { center.delegate }
        set { center.delegate = newValue }
    }

    func mergeCategory(_ category: UNNotificationCategory) {
        let center = self.center
        center.getNotificationCategories { existing in
            center.setNotificationCategories(ImportReviewNotificationCenter.merged(existing, with: category))
        }
    }
}

/// "Review Bursts" on the import's Done notification (`ImportReviewNotification` holds the pure parts).
/// The offer for the last finished import is kept in a small file in Caches, so the button still works
/// when iOS ended the app before the person tapped it. Local only; nothing leaves the device.
enum ImportReviewNotificationCenter {
    private static let lock = NSLock()

    private static var fileURL: URL? {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?
            .appendingPathComponent("import-review-offer.json")
    }

    /// The category with its one button.
    static var category: UNNotificationCategory {
        let review = UNNotificationAction(identifier: ImportReviewNotification.reviewActionID,
                                          title: ImportReviewNotification.actionTitle,
                                          options: [.foreground],
                                          icon: UNNotificationActionIcon(systemImageName: "rectangle.stack"))
        return UNNotificationCategory(identifier: ImportReviewNotification.categoryID, actions: [review],
                                      intentIdentifiers: [], options: [])
    }

    /// Registers the category with its button and answers the taps. Call before launch ends (a tap on
    /// the button can be what launches the app). Other notifications go on to the delegate that was set
    /// before (the overnight reminder's handler), so they behave exactly as before.
    static func install(on port: NotificationCenterPort = SystemNotificationCenterPort()) {
        if port is SystemNotificationCenterPort, SampleMode.isActive { return }
        port.mergeCategory(category)
        ensureDelegate(on: port)
    }

    /// Makes the responder the delegate again if something set another one after `install` (the root
    /// view calls this when it appears, so the order of launch setup can never leave the wrong one).
    /// The replaced delegate keeps getting every other notification. Safe to call any number of times.
    static func ensureDelegate(on port: NotificationCenterPort = SystemNotificationCenterPort()) {
        if port is SystemNotificationCenterPort, SampleMode.isActive { return }
        let responder = ImportNotificationResponder.shared
        if let current = port.delegate {
            guard current !== responder else { return }
            responder.fallback = current
        }
        port.delegate = responder
    }

    /// `existing` with `category` added; an older category with the same identifier is replaced.
    static func merged(_ existing: Set<UNNotificationCategory>, with category: UNNotificationCategory) -> Set<UNNotificationCategory> {
        var all = existing.filter { $0.identifier != category.identifier }
        all.insert(category)
        return all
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

/// The notification center's delegate: "Review Bursts" opens the Just Imported cull; everything else
/// (the overnight reminder, a plain tap, other notifications) is handed unchanged to `fallback`.
final class ImportNotificationResponder: NSObject, UNUserNotificationCenterDelegate, @unchecked Sendable {
    static let shared = ImportNotificationResponder()

    private let lock = NSLock()
    private var storedFallback: any UNUserNotificationCenterDelegate = NightReminderTapHandler.shared

    /// Where every response that is not "Review Bursts" goes: the delegate that was set before this
    /// one (the overnight reminder's handler). Never this responder itself.
    var fallback: any UNUserNotificationCenterDelegate {
        get {
            lock.lock()
            defer { lock.unlock() }
            return storedFallback
        }
        set {
            guard newValue !== self else { return }
            lock.lock()
            defer { lock.unlock() }
            storedFallback = newValue
        }
    }

    /// What a response does: open the review, or go on to `fallback`.
    enum Decision: Equatable {
        case review(ImportReviewNotification.Route)
        case forward
    }

    static func decision(actionIdentifier: String, categoryIdentifier: String, userInfo: [AnyHashable: Any]) -> Decision {
        if let route = ImportReviewNotification.route(actionIdentifier: actionIdentifier, categoryIdentifier: categoryIdentifier,
                                                      userInfo: userInfo) {
            return .review(route)
        }
        return .forward
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                withCompletionHandler completionHandler: @escaping () -> Void) {
        let content = response.notification.request.content
        switch Self.decision(actionIdentifier: response.actionIdentifier, categoryIdentifier: content.categoryIdentifier,
                             userInfo: content.userInfo) {
        case .review(let route):
            let assets = ImportReviewNotification.assetIDs(for: route, offer: ImportReviewNotificationCenter.keptOffer())
            Task { @MainActor in ImportReviewRouter.shared.request(assets ?? []) }
            completionHandler()
        case .forward:
            let handled: Void? = fallback.userNotificationCenter?(center, didReceive: response,
                                                                  withCompletionHandler: completionHandler)
            if handled == nil { completionHandler() }
        }
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        let handled: Void? = fallback.userNotificationCenter?(center, willPresent: notification,
                                                              withCompletionHandler: completionHandler)
        // Without a handler: what iOS does with no delegate (not shown while the app is in front).
        if handled == nil { completionHandler([]) }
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

/// What the root does with a "Review Bursts" tap. Pure, so it is unit-tested.
enum ImportReviewRouting {
    enum Step: Equatable {
        /// A screen is already presented over the app (the Import screen's own Just Imported review, or
        /// another full-screen task): leave it, never present a second cover over it.
        case leaveAsIs
        /// Open the Cull tab (no read access to Photos, or the import is no longer known).
        case openCullTab
        /// Present the Just Imported cull.
        case present
    }

    static func step(alreadyReviewing: Bool, somethingPresented: Bool, canOpenSession: Bool) -> Step {
        if alreadyReviewing || somethingPresented { return .leaveAsIs }
        return canOpenSession ? .present : .openCullTab
    }
}

/// Presents the Just Imported cull over the whole app when "Review Bursts" was tapped. Without read
/// access to Photos (or when the import is no longer known) the Cull tab opens instead, as the finish
/// screen's Review button does. When the Import screen already shows its own review (or anything else
/// is presented over the app), no second cover is presented.
struct ImportReviewRouteModifier: ViewModifier {
    let app: AppModel
    @State private var session: CullSessionModel?
    @State private var probe = PresentationProbe.Box()
    private let router = ImportReviewRouter.shared

    func body(content: Content) -> some View {
        content
            .background(PresentationProbe(box: probe).frame(width: 0, height: 0).accessibilityHidden(true))
            .fullScreenCover(isPresented: Binding(get: { session != nil }, set: { if !$0 { session = nil } })) {
                if let session {
                    ImportReviewCover(session: session, onClose: { self.session = nil })
                }
            }
            .onAppear { ImportReviewNotificationCenter.ensureDelegate() }
            .onChange(of: router.pending, initial: true) { _, assets in
                guard let assets else { return }
                router.pending = nil
                Task { @MainActor in await open(assets) }
            }
    }

    private func open(_ assets: [String]) async {
        // Sheets the root owns close first, then the cover can go up.
        if app.showSettings || app.showShortcuts || app.showHistory || app.whatsNew != nil {
            app.showSettings = false
            app.showShortcuts = false
            app.showHistory = false
            app.whatsNew = nil
            try? await Task.sleep(nanoseconds: 450_000_000)
        }
        // Unknown (no controller yet, at a cold launch) counts as nothing presented.
        let presented = probe.controller?.presentedViewController != nil
        let canOpen = !assets.isEmpty && PhotoAccess.canReadOwnAssets
        switch ImportReviewRouting.step(alreadyReviewing: session != nil, somethingPresented: presented, canOpenSession: canOpen) {
        case .leaveAsIs:
            ImportLog.shared.append("Review Bursts: a screen was already open over the app, so it was left as it is")
        case .openCullTab:
            app.selectedTab = .cull
        case .present:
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
