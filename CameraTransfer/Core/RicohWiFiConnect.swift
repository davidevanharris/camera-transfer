import Foundation

/// The Ricoh GR's Wi-Fi connection over Bluetooth, step by step: ask the camera to turn its Wi-Fi on
/// (and read the network name and password), join that network, then wait for the camera to answer.
/// The camera, iOS and the clock are closures, so the order, retries and messages are unit tested
/// with a fake camera.
@MainActor
struct RicohWiFiConnect {
    /// Turns the camera's Wi-Fi on over Bluetooth and returns its network name and password.
    var wake: () async throws -> (ssid: String, passphrase: String?)
    /// Asks iOS to join the network (and checks that it did).
    var join: (_ ssid: String, _ passphrase: String) async -> HotspotJoinResult
    /// Waits until the camera answers on its network.
    var reach: () async throws -> Void
    var sleep: (TimeInterval) async throws -> Void
    /// The step now running, in the user's words.
    var progress: (String) -> Void
    var log: (String) -> Void

    /// Wait after the camera reports its Wi-Fi on (read back over Bluetooth, inside `wake`) before
    /// the one join: the access point takes a few seconds to appear.
    static let joinDelay: TimeInterval = 3
    /// At most this many join requests per tap. A failed join can make iOS show its own "Unable to
    /// join the network" alert, so the app asks once; only a request iOS turned down without trying
    /// (see `HotspotJoiner.isSilentFailure`) is asked again, once.
    static let maxJoinRequests = 2

    func run() async throws {
        progress("Turning on the camera's Wi-Fi over Bluetooth…")
        let credentials = try await wake()
        guard let passphrase = credentials.passphrase else {
            throw RicohConnectError.manualJoinRequired(
                ssid: credentials.ssid, passphrase: nil,
                reason: RicohWiFiConnect.passwordUnreadableReason)
        }
        progress("Waiting for the camera's Wi-Fi to come up…")
        try await sleep(RicohWiFiConnect.joinDelay)
        var lastReason = ""
        for attempt in 1...RicohWiFiConnect.maxJoinRequests {
            progress("Joining \u{201C}\(credentials.ssid)\u{201D}…")
            switch await join(credentials.ssid, passphrase) {
            case .joined:
                log("Joined the camera's Wi-Fi (request \(attempt))")
                progress("Waiting for the camera to answer…")
                try await reach()
                return
            case .failed(let reason):
                log("Wi-Fi join request \(attempt) failed: \(reason)")
                lastReason = reason
            }
            // Anything iOS may have shown an alert for is not asked again: the user taps Try Again.
            guard HotspotJoiner.isSilentFailure(lastReason), attempt < RicohWiFiConnect.maxJoinRequests else { break }
            try await sleep(RicohWiFiConnect.joinDelay)
        }
        throw RicohConnectError.manualJoinRequired(ssid: credentials.ssid, passphrase: passphrase,
                                                   reason: RicohWiFiConnect.joinFailedReason(lastReason))
    }

    static let passwordUnreadableReason = "The camera's Wi-Fi password could not be read over Bluetooth. Join it in Settings › Wi-Fi with the password shown on the camera's Wi-Fi information screen."

    /// Why the join failed and what to do, in short plain words.
    static func joinFailedReason(_ detail: String) -> String {
        let fix = "Turn off any VPN on this device and make sure no other phone or tablet is on the camera's Wi-Fi, then tap Try Again. If the network is not in Settings › Wi-Fi, the camera's Wi-Fi is off: wake the camera and check that Action Mode is on (setup menu › Wireless Communication)."
        return detail.isEmpty ? fix : "\(detail) \(fix)"
    }
}
