import Foundation
import AVFAudio
import CallKit

// Joining a camera's Wi-Fi takes this device off its usual Wi-Fi (a Wi-Fi-only iPad loses the internet
// until it finishes). The app never does that by itself without the person's say-so in that moment, and
// it warns first when the Wi-Fi seems to be in use for a call. Pure rules and words here (unit-tested in
// `CameraWiFiJoinGateTests`); `CameraWiFiUsageProbe` reads the two on-device signals.

/// Who wants to join the camera's Wi-Fi.
enum CameraWiFiJoinRequester: Equatable, Sendable {
    /// The person tapped Connect, Import, Start Auto-Transfer or Join and Copy: that is asking.
    case person
    /// Auto-Transfer starting by itself (app opened, camera switched on).
    case automatic
}

/// What can honestly be told on this device about the Wi-Fi being in use. It cannot tell whether other
/// apps use the network in general; only a call in progress or another app's sound.
struct CameraWiFiUsage: Equatable, Sendable {
    /// A call that has not ended (phone, FaceTime, and meeting apps that report through CallKit).
    var callActive: Bool
    /// Another app is playing or recording sound.
    var otherAudio: Bool

    var seemsBusy: Bool { callActive || otherAudio }

    static let idle = CameraWiFiUsage(callActive: false, otherAudio: false)
}

enum CameraWiFiJoinDecision: Equatable, Sendable {
    /// Join now.
    case allow
    /// Ask first (non-modal): "Join and Copy" / "Not Now".
    case ask
    /// Ask first with the warning, waiting as the main choice: "Wait" / "Join Anyway".
    case askWithWarning
}

/// Why Auto-Transfer would start by itself.
enum CameraWiFiAutoTrigger: Equatable, Sendable {
    case appOpened
    case cameraWoke
}

enum CameraWiFiJoinGate {
    /// "Ask before joining the camera's Wi-Fi" (on by default).
    static let askBeforeJoiningKey = "askBeforeJoiningCameraWiFi"

    static func askBeforeJoining(_ defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: askBeforeJoiningKey) as? Bool ?? true
    }

    /// - A call or other sound: always ask, with the warning (even when the person tapped Connect).
    /// - The person asked: join.
    /// - Automatic: ask, unless the person turned "Ask before joining" off (the only way an automatic
    ///   join happens without a question). With another camera ready too, ask anyway: the person picks
    ///   one, the app never joins two at once.
    static func decide(requester: CameraWiFiJoinRequester, usage: CameraWiFiUsage, askBeforeJoining: Bool,
                       otherCameraReady: Bool = false) -> CameraWiFiJoinDecision {
        if usage.seemsBusy { return .askWithWarning }
        if requester == .person { return .allow }
        return askBeforeJoining || otherCameraReady ? .ask : .allow
    }

    /// After "Not Now" (or "Wait"), Auto-Transfer does not ask again by itself until the person asks or
    /// the camera is next switched on: no nagging each time the app opens.
    static func mayAskByItself(declined: Bool, trigger: CameraWiFiAutoTrigger) -> Bool {
        !declined || trigger == .cameraWoke
    }

    /// Whether Auto-Transfer may try (ask about, or with "Ask" off, start) a join by itself at all.
    /// - failedUntilAsked: a join failed since the person last asked. Each failed join makes iOS show
    ///   "Unable to join the network", and that alert itself makes the app inactive and active again,
    ///   which used to start the next attempt: so after a failure nothing is tried again by itself, not
    ///   even when the camera wakes, until the person taps.
    /// - onScreen: the Import tab is on show; never from another tab or screen.
    static func mayTryByItself(trigger: CameraWiFiAutoTrigger, declined: Bool, failedUntilAsked: Bool, onScreen: Bool) -> Bool {
        guard !failedUntilAsked, onScreen else { return false }
        return mayAskByItself(declined: declined, trigger: trigger)
    }

    /// Within one tap: ask iOS to join again only after a failure iOS showed no alert for (`pending`),
    /// and at most `maxRequests` requests. Every other failure waits for the person's Try Again.
    static func asksAgain(afterFailure reason: String, attempt: Int, maxRequests: Int = 2) -> Bool {
        HotspotJoiner.isSilentFailure(reason) && attempt < maxRequests
    }

    /// The camera row and card after a failed join: quiet, with one button.
    static let failedMessage = "Couldn\u{2019}t join the camera\u{2019}s Wi-Fi."
    static let tryAgain = "Try Again"

    // MARK: Words

    struct Prompt: Equatable {
        var message: String
        /// The main (prominent) button.
        var primary: String
        var secondary: String
        /// The main button joins (true) or waits (false).
        var primaryJoins: Bool
    }

    /// - Parameters:
    ///   - device: "iPhone" or "iPad" (`DeviceWords.word`).
    static func prompt(decision: CameraWiFiJoinDecision, camera: String, device: String, usage: CameraWiFiUsage) -> Prompt? {
        switch decision {
        case .allow:
            return nil
        case .ask:
            return Prompt(message: "\(camera) is ready. Join its Wi-Fi to copy new photos? \(offline(device))",
                          primary: "Join and Copy", secondary: "Not Now", primaryJoins: true)
        case .askWithWarning:
            let lead = usage.callActive
                ? "You seem to be on a call. Joining the camera\u{2019}s Wi-Fi would cut the call\u{2019}s internet."
                : "Another app is playing or recording sound, maybe a call. Joining the camera\u{2019}s Wi-Fi could cut its internet."
            return Prompt(message: lead + " " + offline(device), primary: "Wait", secondary: "Join Anyway", primaryJoins: false)
        }
    }

    /// An iPad (usually Wi-Fi only) loses the internet; an iPhone may still have mobile data.
    static func offline(_ device: String) -> String {
        device == "iPad"
            ? "This iPad will be off the internet until it finishes."
            : "This iPhone will be off your Wi-Fi until it finishes."
    }
}

/// Reads the two signals on this device. No permission is needed and nothing goes over the network.
@MainActor
enum CameraWiFiUsageProbe {
    private static let callObserver = CXCallObserver()

    static func current() -> CameraWiFiUsage {
        let session = AVAudioSession.sharedInstance()
        return CameraWiFiUsage(callActive: callObserver.calls.contains { !$0.hasEnded },
                               otherAudio: session.isOtherAudioPlaying || session.secondaryAudioShouldBeSilencedHint)
    }
}
