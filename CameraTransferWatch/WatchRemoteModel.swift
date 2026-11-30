import Foundation
import UIKit
import Observation
import WatchConnectivity

/// Watch side of the remote. It only relays: every button sends a `RemoteCommand` to the iPhone,
/// which drives the camera and answers with a `RemoteSnapshot`.
@MainActor
@Observable
final class WatchRemoteModel: NSObject, WCSessionDelegate {
    private(set) var snapshot = RemoteSnapshot(camera: .sony, statusText: "Open Camera Transfer on your iPhone")
    private(set) var preview: UIImage?
    private(set) var phoneReachable = false
    private(set) var lastError: String?
    private(set) var isSending = false

    var previewEnabled = true {
        didSet { send(.setWatchPreview(previewEnabled)) }
    }

    override init() {
        super.init()
        if WCSession.isSupported() {
            let session = WCSession.default
            session.delegate = self
            session.activate()
        }
    }

    func send(_ command: RemoteCommand) {
        let session = WCSession.default
        guard session.activationState == .activated else {
            lastError = "Still connecting to your iPhone."
            return
        }
        guard session.isReachable else {
            lastError = "iPhone not reachable. Open Camera Transfer on your iPhone and keep it nearby."
            return
        }
        isSending = true
        session.sendMessage(RemoteWire.message(for: command), replyHandler: { reply in
            let snapshot = RemoteWire.snapshot(from: reply)
            let error = reply[RemoteWire.errorKey] as? String
            Task { @MainActor in
                self.isSending = false
                if let snapshot { self.snapshot = snapshot }
                self.lastError = error
            }
        }, errorHandler: { error in
            let text = error.localizedDescription
            Task { @MainActor in
                self.isSending = false
                self.lastError = text
            }
        })
    }

    func onAppear() {
        send(.requestSnapshot)
        send(.setWatchPreview(previewEnabled))
    }

    func onDisappear() {
        send(.setWatchPreview(false))
    }

    // MARK: WCSessionDelegate

    nonisolated func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {
        let reachable = session.isReachable
        let context = RemoteWire.snapshot(from: session.receivedApplicationContext)
        Task { @MainActor in
            self.phoneReachable = reachable
            if let context { self.snapshot = context }
            if reachable { self.onAppear() }
        }
    }

    nonisolated func sessionReachabilityDidChange(_ session: WCSession) {
        let reachable = session.isReachable
        Task { @MainActor in
            self.phoneReachable = reachable
            if reachable {
                self.lastError = nil
                self.onAppear()
            }
        }
    }

    nonisolated func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) {
        let snapshot = RemoteWire.snapshot(from: applicationContext)
        Task { @MainActor in
            if let snapshot { self.snapshot = snapshot }
        }
    }

    nonisolated func session(_ session: WCSession, didReceiveMessage message: [String: Any]) {
        let snapshot = RemoteWire.snapshot(from: message)
        let jpeg = message[RemoteWire.previewKey] as? Data
        Task { @MainActor in
            if let snapshot { self.snapshot = snapshot }
            if let jpeg, let image = UIImage(data: jpeg) { self.preview = image }
        }
    }
}
