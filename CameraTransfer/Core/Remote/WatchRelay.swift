import Foundation
import WatchConnectivity

/// iPhone side of the Apple Watch remote. The Watch never talks to a camera itself: it sends
/// `RemoteCommand`s here, the iPhone runs them through `RemoteSession`, and replies with a snapshot.
final class WatchRelay: NSObject, WCSessionDelegate, @unchecked Sendable {
    static let shared = WatchRelay()

    private let lock = NSLock()
    private var lastSnapshot: Data?

    private var session: WCSession? {
        WCSession.isSupported() ? WCSession.default : nil
    }

    /// Call once at launch.
    func activate() {
        guard let session else { return }
        session.delegate = self
        session.activate()
    }

    /// Sends the snapshot if it changed. Uses a live message when the Watch app is open,
    /// and the application context otherwise so the Watch shows the latest state when it next opens.
    func publish(_ snapshot: RemoteSnapshot) {
        guard let session, session.activationState == .activated, let data = RemoteWire.encode(snapshot) else { return }
        lock.lock()
        let changed = data != lastSnapshot
        if changed { lastSnapshot = data }
        lock.unlock()
        guard changed else { return }
        #if os(iOS)
        guard session.isPaired, session.isWatchAppInstalled else { return }
        #endif
        if session.isReachable {
            session.sendMessage([RemoteWire.snapshotKey: data], replyHandler: nil, errorHandler: nil)
        }
        try? session.updateApplicationContext([RemoteWire.snapshotKey: data])
    }

    func sendPreview(_ jpeg: Data) {
        guard let session, session.activationState == .activated, session.isReachable else { return }
        session.sendMessage([RemoteWire.previewKey: jpeg], replyHandler: nil, errorHandler: nil)
    }

    // MARK: WCSessionDelegate

    func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {}

    func sessionDidBecomeInactive(_ session: WCSession) {}

    func sessionDidDeactivate(_ session: WCSession) {
        // Required after switching to a different Apple Watch.
        session.activate()
    }

    func session(_ session: WCSession, didReceiveMessage message: [String: Any]) {
        handle(message, reply: nil)
    }

    func session(_ session: WCSession, didReceiveMessage message: [String: Any], replyHandler: @escaping ([String: Any]) -> Void) {
        handle(message, reply: replyHandler)
    }

    private func handle(_ message: [String: Any], reply: (([String: Any]) -> Void)?) {
        guard let command = RemoteWire.command(from: message) else {
            reply?([RemoteWire.errorKey: "Unknown request"])
            return
        }
        // WCSession reply handlers may be called from any thread.
        Task { @MainActor in
            let remote = RemoteSession.shared
            await remote.perform(command)
            if let data = RemoteWire.encode(remote.snapshot) {
                reply?([RemoteWire.snapshotKey: data])
            } else {
                reply?([:])
            }
        }
    }
}
