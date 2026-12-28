import Foundation
import NetworkExtension

enum HotspotJoinResult: Equatable {
    case joined
    /// Joining automatically did not work; the user must join manually in Settings > Wi-Fi.
    case failed(String)
}

/// Joins the camera's Wi-Fi with NEHotspotConfiguration (needs the Hotspot Configuration entitlement).
/// Any failure (including a missing entitlement) is reported, never thrown, so the UI can fall back
/// to manual joining.
///
/// iOS can call back without an error even when the join failed (it shows "Unable to join the
/// network" itself, for example when the network is not there). Callers that know the camera's
/// address pass `isOnNetwork`, and the join then counts only once this device has an address on
/// the camera's network. (Reading the current network's name would need another entitlement.)
enum HotspotJoiner {
    /// The reason given when the user tapped Cancel on iOS's join prompt (no point retrying).
    static let cancelledReason = "Joining was cancelled."
    /// iOS said the password is wrong.
    static let rejectedPasswordReason = "iOS rejected the Wi-Fi password."
    /// iOS joined nothing although it reported no error.
    static let notJoinedReason = "iOS could not join it. The network may not be on yet."
    /// iOS turned the request down because another one was still running (it did not try to join).
    static let pendingReason = "iOS was still busy with an earlier join."
    /// iOS did not answer the join request at all.
    static let noAnswerReason = "iOS did not finish joining it in time."

    /// The camera's network stays joined while the app is in the background (not join-once) only where
    /// a download can really go on there (iOS 26: a continued task). iOS drops a join-once network 15 s
    /// after the app leaves the screen, and when the app is ended or crashes, so iOS never rejoins the
    /// camera by itself later; before iOS 26 the background time is only a short grace period anyway.
    @MainActor static var keepsNetworkInBackground: Bool { joinsToLast(continuedTaskAvailable: BackgroundWork.defaultScheduler() != nil) }

    /// Join to last (not join-once) only when a continued task can keep a download going in the background.
    static func joinsToLast(continuedTaskAvailable: Bool) -> Bool { continuedTaskAvailable }

    /// How long iOS gets to answer the join request.
    static let applyTimeout: TimeInterval = 30
    /// How long to wait for an address on the camera's network after iOS accepted the request.
    static let verifyTimeout: TimeInterval = 15

    /// `isOnNetwork`: true once this device is on the camera's network (nil: trust iOS's answer).
    @MainActor
    static func join(ssid: String, passphrase: String?, isOnNetwork: (@MainActor () -> Bool)? = nil) async -> HotspotJoinResult {
        let configuration: NEHotspotConfiguration
        if let passphrase, !passphrase.isEmpty {
            configuration = NEHotspotConfiguration(ssid: ssid, passphrase: passphrase, isWEP: false)
        } else {
            configuration = NEHotspotConfiguration(ssid: ssid)
        }
        // Kept while the app is in the background (a download can go on); CameraNetworkKeeper
        // forgets it when the app is done with the camera. Never pin BSSID or channel.
        configuration.joinOnce = !keepsNetworkInBackground
        return await join(apply: { await apply(configuration) },
                          isOnNetwork: isOnNetwork,
                          sleep: { try await Task.sleep(nanoseconds: UInt64($0 * 1_000_000_000)) })
    }

    /// The join logic with iOS replaced by closures (unit tested). `apply` returns nil when iOS gave
    /// no answer in time, otherwise iOS's error or `.some(nil)` for none.
    @MainActor
    static func join(apply: () async -> Error??,
                     isOnNetwork: (@MainActor () -> Bool)?,
                     sleep: (TimeInterval) async throws -> Void,
                     verifyTimeout: TimeInterval = HotspotJoiner.verifyTimeout) async -> HotspotJoinResult {
        guard let answer = await apply() else { return .failed(noAnswerReason) }
        let accepted = interpret(answer)
        guard accepted == .joined, let isOnNetwork else { return accepted }
        // Accepted: wait until this device really has an address on the camera's network.
        var waited: TimeInterval = 0
        while true {
            if isOnNetwork() { return .joined }
            if waited >= verifyTimeout { return .failed(notJoinedReason) }
            do { try await sleep(1) } catch { return .failed(cancelledReason) }
            waited += 1
        }
    }

    /// A failure iOS reports only to the app, without its own alert, where asking again can help.
    /// Only `pending`: iOS refused the request outright because an earlier one was still running, so
    /// it never tried to join and showed nothing. Every other failure is treated as possibly alerted:
    /// a "success" without joining (iOS shows "Unable to join the network"), no answer in time, and
    /// unknown errors (the app cannot tell whether an alert was shown). Cancel and a rejected password
    /// are silent too, but asking again changes nothing.
    static func isSilentFailure(_ reason: String) -> Bool {
        reason == pendingReason
    }

    /// What iOS's answer to the join request means (before checking the current network).
    static func interpret(_ error: Error?) -> HotspotJoinResult {
        guard let error else { return .joined }
        let nsError = error as NSError
        if nsError.domain == NEHotspotConfigurationErrorDomain {
            switch nsError.code {
            case NEHotspotConfigurationError.alreadyAssociated.rawValue:
                return .joined
            case NEHotspotConfigurationError.userDenied.rawValue:
                return .failed(cancelledReason)
            case NEHotspotConfigurationError.invalidWPAPassphrase.rawValue:
                return .failed(rejectedPasswordReason)
            case NEHotspotConfigurationError.pending.rawValue:
                return .failed(pendingReason)
            default:
                break
            }
        }
        return .failed("Automatic joining is not available (\(nsError.localizedDescription)).")
    }

    /// Asks iOS to join; nil when it gives no answer within `applyTimeout`.
    @MainActor
    private static func apply(_ configuration: NEHotspotConfiguration) async -> Error?? {
        let once = ResumeOnce<Error??>()
        return await withCheckedContinuation { (continuation: CheckedContinuation<Error??, Never>) in
            once.set(continuation)
            NEHotspotConfigurationManager.shared.apply(configuration) { error in
                once.resume(.some(error))
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + applyTimeout) {
                once.resume(nil)
            }
        }
    }
}

/// Resumes a continuation exactly once, whichever of several callbacks comes first.
final class ResumeOnce<T>: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<T, Never>?

    func set(_ continuation: CheckedContinuation<T, Never>) {
        lock.lock(); defer { lock.unlock() }
        self.continuation = continuation
    }

    func resume(_ value: T) {
        lock.lock()
        let pending = continuation
        continuation = nil
        lock.unlock()
        pending?.resume(returning: value)
    }
}
