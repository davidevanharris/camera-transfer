import Foundation
import Observation
import UIKit

/// Home Screen quick actions and App Shortcuts. Each one lands in `ShellRouter.shared.pending`; the
/// root view hands it to `AppModel.perform(_:)`, which does the routing.
enum ShellQuickAction: String, CaseIterable, Identifiable, Sendable {
    case importCard
    case cullLatest
    case bestOfToday
    case history
    /// Cull's Continue Reviewing list (the overnight analysis' reminder). Not a Home Screen quick action.
    case continueReviewing
    /// The Library Analysis screen (its "ready" notification). Not a Home Screen quick action.
    case libraryAnalysis

    var id: String { rawValue }

    /// The Home Screen quick actions.
    static let homeScreen: [ShellQuickAction] = [.importCard, .cullLatest, .bestOfToday, .history]

    /// UIApplicationShortcutItem type.
    var type: String { "shell." + rawValue }

    init?(type: String) {
        guard type.hasPrefix("shell."), let action = ShellQuickAction(rawValue: String(type.dropFirst("shell.".count))) else {
            return nil
        }
        self = action
    }

    var title: String {
        switch self {
        case .importCard: return "Import Card"
        case .cullLatest: return "Cull Latest"
        case .bestOfToday: return "Best of Today"
        case .history: return "History"
        case .continueReviewing: return "Continue Reviewing"
        case .libraryAnalysis: return "Library Analysis"
        }
    }

    var subtitle: String {
        switch self {
        case .importCard: return "From a card reader or a camera on a cable"
        case .cullLatest: return "The most recent photos"
        case .bestOfToday: return "Today's best frames"
        case .history: return "What happened and where it went"
        case .continueReviewing: return "Culls you have not finished"
        case .libraryAnalysis: return "What your library holds"
        }
    }

    var symbol: String {
        switch self {
        case .importCard: return "sdcard"
        case .cullLatest: return "rectangle.stack.badge.minus"
        case .bestOfToday: return "star"
        case .history: return "clock.arrow.circlepath"
        case .continueReviewing: return "rectangle.stack"
        case .libraryAnalysis: return "chart.bar.xaxis"
        }
    }

    var shortcutItem: UIApplicationShortcutItem {
        UIApplicationShortcutItem(type: type, localizedTitle: title, localizedSubtitle: subtitle,
                                  icon: UIApplicationShortcutIcon(systemImageName: symbol), userInfo: nil)
    }
}

@MainActor
@Observable
final class ShellRouter {
    static let shared = ShellRouter()
    /// The action waiting for the root view (set by a quick action or an App Shortcut).
    var pending: ShellQuickAction?
    /// A quick action arrived in this run: the root view does not put back the tab of the last run
    /// over the one the action opened (at a cold launch the two can run in either order).
    @ObservationIgnored private(set) var routedThisRun = false

    /// Installs the Home Screen quick actions.
    static func installQuickActions() {
        UIApplication.shared.shortcutItems = ShellQuickAction.homeScreen.map(\.shortcutItem)
    }

    /// Returns whether the item was one of ours.
    @discardableResult
    func handle(_ item: UIApplicationShortcutItem) -> Bool {
        guard let action = ShellQuickAction(type: item.type) else { return false }
        request(action)
        return true
    }

    /// Every way into the app that routes (quick actions, App Shortcuts, notification taps) comes here, so
    /// the root view never puts Home back over the screen the action opened, whichever runs first.
    func request(_ action: ShellQuickAction) {
        routedThisRun = true
        pending = action
    }
}

/// Receives quick actions (at launch and while running) for the SwiftUI app.
final class ShellAppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        // Undo is the banner (and ⌘Z), never a shake.
        application.applicationSupportsShakeToEdit = false
        // From launch, so every GPU user (Vision, Core Image) knows when the app has left the screen, not
        // only after some job started watching.
        BackgroundCompute.start()
        // "Review Bursts" on the import's Done notification (after the overnight reminder's handler is set).
        ImportReviewNotificationCenter.install()
        // The Apple Watch link from launch, so a watch message that wakes the app in the background finds
        // its handler (it was set only once a window's root view appeared). After launch returns: the
        // session activates on its own queue and nothing else is made until a watch needs it.
        Task { @MainActor in WatchLink.shared.start() }
        return true
    }

    func application(_ application: UIApplication, configurationForConnecting connectingSceneSession: UISceneSession,
                     options: UIScene.ConnectionOptions) -> UISceneConfiguration {
        if let item = options.shortcutItem {
            MainActor.assumeIsolated { _ = ShellRouter.shared.handle(item) }
        }
        let configuration = UISceneConfiguration(name: nil, sessionRole: connectingSceneSession.role)
        configuration.delegateClass = ShellSceneDelegate.self
        return configuration
    }
}

final class ShellSceneDelegate: NSObject, UIWindowSceneDelegate {
    func windowScene(_ windowScene: UIWindowScene, performActionFor shortcutItem: UIApplicationShortcutItem,
                     completionHandler: @escaping (Bool) -> Void) {
        let handled = MainActor.assumeIsolated { ShellRouter.shared.handle(shortcutItem) }
        completionHandler(handled)
    }
}
