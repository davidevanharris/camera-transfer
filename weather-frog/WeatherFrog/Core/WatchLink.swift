import Foundation
import WatchConnectivity

/// Tells a paired Apple Watch which place the phone shows, and in which units, so the watch app can
/// show the same forecast. Only the place name, rounded coordinates and units are sent; nothing else.
final class WatchLink: NSObject, WCSessionDelegate {
    static let shared = WatchLink()

    /// The latest context, kept until the session is ready. Only touched on the main thread.
    private var latest: [String: Any]?

    func start() {
        guard WCSession.isSupported() else { return }
        let session = WCSession.default
        if session.delegate == nil {
            session.delegate = self
            session.activate()
        }
    }

    /// Call on the main thread.
    func send(_ context: WatchPlaceContext) {
        guard WCSession.isSupported() else { return }
        latest = context.dictionary
        start()
        flush()
    }

    private func flush() {
        let session = WCSession.default
        guard session.activationState == .activated, session.isPaired, session.isWatchAppInstalled,
              let latest else { return }
        // Fails quietly when there is no watch: the phone app works the same without one.
        try? session.updateApplicationContext(latest)
    }

    func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {
        DispatchQueue.main.async { self.flush() }
    }

    func sessionWatchStateDidChange(_ session: WCSession) {
        DispatchQueue.main.async { self.flush() }
    }

    /// The watch app asks for the place when it opens with none: share it again.
    func session(_ session: WCSession, didReceiveMessage message: [String: Any]) {
        DispatchQueue.main.async { self.flush() }
    }

    func sessionDidBecomeInactive(_ session: WCSession) {}

    func sessionDidDeactivate(_ session: WCSession) {
        // Switching to another watch: start again so the new one gets the place too.
        session.activate()
    }
}
