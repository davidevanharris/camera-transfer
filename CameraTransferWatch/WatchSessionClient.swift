import Foundation
import WatchConnectivity

/// The watch's end of the link to its iPhone app. Thread-safe: callbacks arrive on arbitrary threads and
/// are handed on through the closures. Nothing here touches the network.
final class WatchSessionClient: NSObject, WCSessionDelegate, @unchecked Sendable {
    private let session: WCSession
    private let onStatus: @Sendable (WatchStatus) -> Void
    private let onEvent: @Sendable (WatchEvent) -> Void
    private let onReachable: @Sendable (Bool) -> Void

    init?(onStatus: @escaping @Sendable (WatchStatus) -> Void,
          onEvent: @escaping @Sendable (WatchEvent) -> Void,
          onReachable: @escaping @Sendable (Bool) -> Void) {
        guard WCSession.isSupported() else { return nil }
        self.session = WCSession.default
        self.onStatus = onStatus
        self.onEvent = onEvent
        self.onReachable = onReachable
        super.init()
        session.delegate = self
        session.activate()
    }

    /// Asks the iPhone app to do something. Calls `completion` with its answer, or nil when it cannot be
    /// reached (a command is never kept for later: an old "end import" must not arrive an hour late).
    func send(_ request: WatchCommandRequest, completion: @escaping @Sendable (WatchCommandReply?) -> Void) {
        guard session.activationState == .activated, session.isReachable,
              let payload = WatchWire.payload(command: request) else {
            completion(nil)
            return
        }
        session.sendMessage(payload, replyHandler: { reply in
            completion(WatchWire.reply(from: reply))
        }, errorHandler: { _ in
            completion(nil)
        })
    }

    // MARK: WCSessionDelegate

    func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {
        // The newest context the phone left while this app was not running.
        if let status = WatchWire.status(from: session.receivedApplicationContext) { onStatus(status) }
        onReachable(session.isReachable)
    }

    func sessionReachabilityDidChange(_ session: WCSession) {
        onReachable(session.isReachable)
    }

    func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) {
        if let status = WatchWire.status(from: applicationContext) { onStatus(status) }
    }

    func session(_ session: WCSession, didReceiveMessage message: [String: Any]) {
        if let status = WatchWire.status(from: message) { onStatus(status) }
    }

    func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any] = [:]) {
        if let event = WatchWire.event(from: userInfo) { onEvent(event) }
    }
}
