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

    /// Waits before each join attempt: the access point takes a few seconds to appear after the
    /// Wi-Fi-on request, and each failed attempt shows an iOS alert, so there are only three.
    static let joinDelays: [TimeInterval] = [3, 8, 12]

    func run() async throws {
        progress("Turning on the camera's Wi-Fi over Bluetooth…")
        let credentials = try await wake()
        guard let passphrase = credentials.passphrase else {
            throw RicohConnectError.manualJoinRequired(
                ssid: credentials.ssid, passphrase: nil,
                reason: RicohWiFiConnect.passwordUnreadableReason)
        }
        var lastReason = ""
        for (index, delay) in RicohWiFiConnect.joinDelays.enumerated() {
            progress("Waiting for the camera's Wi-Fi to come up…")
            try await sleep(delay)
            let attempt = index + 1
            progress(attempt == 1 ? "Joining \u{201C}\(credentials.ssid)\u{201D}…"
                                  : "Joining \u{201C}\(credentials.ssid)\u{201D} again (try \(attempt) of \(RicohWiFiConnect.joinDelays.count))…")
            switch await join(credentials.ssid, passphrase) {
            case .joined:
                log("Joined the camera's Wi-Fi (try \(attempt))")
                progress("Waiting for the camera to answer…")
                try await reach()
                return
            case .failed(let reason):
                log("Wi-Fi join try \(attempt) failed: \(reason)")
                lastReason = reason
            }
            // Cancelled on iOS's prompt or a wrong password: trying again changes nothing.
            if lastReason == HotspotJoiner.cancelledReason || lastReason == HotspotJoiner.rejectedPasswordReason { break }
        }
        throw RicohConnectError.manualJoinRequired(ssid: credentials.ssid, passphrase: passphrase,
                                                   reason: RicohWiFiConnect.joinFailedReason(lastReason))
    }

    static let passwordUnreadableReason = "The camera's Wi-Fi password could not be read over Bluetooth. Join it in Settings › Wi-Fi with the password shown on the camera's Wi-Fi information screen."

    /// Why the join failed and what to do, in short plain words.
    static func joinFailedReason(_ detail: String) -> String {
        let fix = "Turn off any VPN on this device and make sure no other phone or tablet is on the camera's Wi-Fi, then tap Connect again. If the network is not in Settings › Wi-Fi, the camera's Wi-Fi is off: wake the camera and check that Action Mode is on (setup menu › Wireless Communication)."
        return detail.isEmpty ? fix : "\(detail) \(fix)"
    }
}
