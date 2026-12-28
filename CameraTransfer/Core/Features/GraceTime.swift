import UIKit

/// The short background time UIKit gives (`beginBackgroundTask`), ended safely: when iOS says the time is up,
/// the time is handed back at once on the calling thread, before the owner's cleanup runs and even when the
/// owner is gone. iOS ends the app when expired time is not handed back in time. Each time is handed back
/// once: a later `end` of the same identifier (the owner's own end in its cleanup) does nothing.
@MainActor
enum GraceTime {
    /// The system calls (tests replace them).
    static var systemBegin: (String, @escaping () -> Void) -> UIBackgroundTaskIdentifier = { name, handler in
        UIApplication.shared.beginBackgroundTask(withName: name, expirationHandler: handler)
    }
    static var systemEnd: (UIBackgroundTaskIdentifier) -> Void = { UIApplication.shared.endBackgroundTask($0) }

    private static var live = Set<UIBackgroundTaskIdentifier>()

    /// `.invalid` when iOS gives no time. `expired` runs on the main actor after the time was handed back.
    static func begin(_ name: String, expired: @escaping @MainActor () -> Void) -> UIBackgroundTaskIdentifier {
        var identifier = UIBackgroundTaskIdentifier.invalid
        var expiredBeforeBeginReturned = false
        identifier = systemBegin(name) {
            // UIKit calls this on the main thread.
            MainActor.assumeIsolated {
                // Called before `beginBackgroundTask` returned (no identifier yet): handed back below.
                guard identifier != .invalid else {
                    expiredBeforeBeginReturned = true
                    return
                }
                end(identifier)
                expired()
            }
        }
        // The time was already up as it was given (import-engine-05): handed back at once, never kept.
        if expiredBeforeBeginReturned {
            if identifier != .invalid { systemEnd(identifier) }
            expired()
            return .invalid
        }
        if identifier != .invalid { live.insert(identifier) }
        return identifier
    }

    /// Hands the time back; does nothing when it was already handed back or is `.invalid`.
    static func end(_ identifier: UIBackgroundTaskIdentifier) {
        guard identifier != .invalid, live.remove(identifier) != nil else { return }
        systemEnd(identifier)
    }

    /// Times held now (tests).
    static var heldCount: Int { live.count }
}
