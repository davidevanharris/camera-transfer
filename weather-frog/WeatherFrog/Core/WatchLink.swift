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

    /// `again` is for a watch app that asks or has just been installed: the system does not deliver a context that
    /// is the same as the last one, so a time stamp makes it a new one. (The watch ignores the stamp.)
    private func flush(again: Bool = false) {
        let session = WCSession.default
        guard session.activationState == .activated, session.isPaired, session.isWatchAppInstalled,
              var latest else { return }
        if again { latest["sentAt"] = Date().timeIntervalSince1970 }
        // Fails quietly when there is no watch: the phone app works the same without one.
        try? session.updateApplicationContext(latest)
    }

    func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {
        DispatchQueue.main.async { self.flush() }
    }

    func sessionWatchStateDidChange(_ session: WCSession) {
        DispatchQueue.main.async { self.flush(again: true) }
    }

    /// The watch app asks for the place when it opens with none: share it again.
    func session(_ session: WCSession, didReceiveMessage message: [String: Any]) {
        DispatchQueue.main.async { self.flush(again: true) }
    }

    /// The same request when the watch waits for an answer: reply with the place straight away.
    func session(_ session: WCSession, didReceiveMessage message: [String: Any], replyHandler: @escaping ([String: Any]) -> Void) {
        DispatchQueue.main.async {
            replyHandler(self.latest ?? [:])
            self.flush(again: true)
        }
    }

    func sessionDidBecomeInactive(_ session: WCSession) {}

    func sessionDidDeactivate(_ session: WCSession) {
        // Switching to another watch: start again so the new one gets the place too.
        session.activate()
    }
}
