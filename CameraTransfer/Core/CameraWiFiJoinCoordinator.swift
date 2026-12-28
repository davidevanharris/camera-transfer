import Foundation

// The one place that says whether this device may ask iOS to join a camera's Wi-Fi now. The owner's
// rule: the app never switches Wi-Fi without the person asking in that moment, and the iOS "Unable to
// join the network" alert shows at most once per thing the person did.
// - A join needs a permit: the person's own tap (Connect, Import, Try Again, Start Auto-Transfer), their
//   answer to the "Join and Copy?" question, or (automatic) "Ask before joining" turned off.
// - One join at a time across all cameras.
// - After a failed join (or an Auto-Transfer run that lost the camera) nothing is tried by itself for
//   that camera until the person taps, a join succeeds or the camera is paired again; kept across
//   launches, so a relaunch never tries by itself.

/// Why a join may happen now.
enum CameraWiFiJoinPermit: Equatable, Sendable {
    /// The person tapped something that joins (that tap is the asking).
    case personTapped
    /// The person answered "Join and Copy" or "Join Anyway".
    case promptAnswered
    /// Automatic, allowed only because the person turned "Ask before joining" off.
    case askTurnedOff
}

/// The "failed, do not try again by itself" state per camera, kept in UserDefaults (survives relaunches).
enum CameraWiFiJoinFailures {
    static let key = "cameraWiFiJoinFailedUntilAsked"

    static func isFailed(_ camera: CameraModel, _ defaults: UserDefaults = .standard) -> Bool {
        (defaults.stringArray(forKey: key) ?? []).contains(camera.rawValue)
    }

    static func anyFailed(_ defaults: UserDefaults = .standard) -> Bool {
        !(defaults.stringArray(forKey: key) ?? []).isEmpty
    }

    static func set(_ camera: CameraModel, failed: Bool, _ defaults: UserDefaults = .standard) {
        var names = Set(defaults.stringArray(forKey: key) ?? [])
        if failed { names.insert(camera.rawValue) } else { names.remove(camera.rawValue) }
        defaults.set(names.sorted(), forKey: key)
    }
}

@MainActor
final class CameraWiFiJoinCoordinator {
    static let shared = CameraWiFiJoinCoordinator()

    /// Said when a join is refused because another camera's join is still running.
    static let busyReason = "Another camera is joining its Wi-Fi. Try again when it has finished."
    /// Said when code tried to join without the person's say-so (never expected; nothing is asked of iOS).
    static let noPermitReason = "Not joined: nobody asked to join the camera\u{2019}s Wi-Fi."

    let defaults: UserDefaults
    /// The camera whose join is running (asked of iOS and not answered yet).
    private(set) var joining: CameraModel?
    /// Cameras showing the automatic "Join and Copy?" question, with how to take it back.
    private var openQuestions: [CameraModel: () -> Void] = [:]

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    func isFailedUntilAsked(_ camera: CameraModel) -> Bool {
        CameraWiFiJoinFailures.isFailed(camera, defaults)
    }

    func setFailedUntilAsked(_ camera: CameraModel, _ failed: Bool) {
        CameraWiFiJoinFailures.set(camera, failed: failed, defaults)
    }

    /// Whether an automatic try (the question, or with "Ask" off the join) may even start for `camera`:
    /// never while any camera's join runs, and never while any camera's failure waits for the person.
    func mayTryByItself(_ camera: CameraModel) -> Bool {
        joining == nil && !CameraWiFiJoinFailures.anyFailed(defaults)
    }

    /// Starts a join for `camera`: false (iOS is not asked) without a permit or while another join runs.
    func begin(_ camera: CameraModel, permit: CameraWiFiJoinPermit?) -> Bool {
        guard permit != nil else { return false }
        guard joining == nil || joining == camera else { return false }
        joining = camera
        // One camera is joining: the other cameras' automatic questions are taken back (no race).
        for (other, takeBack) in openQuestions where other != camera { takeBack() }
        openQuestions = openQuestions.filter { $0.key == camera }
        return true
    }

    /// iOS answered: a join clears the failure, a failure records it (kept across launches).
    func finish(_ camera: CameraModel, joined: Bool) {
        if joining == camera { joining = nil }
        setFailedUntilAsked(camera, !joined)
    }

    /// A refused or silent request (`pending`): ends the running join without recording a failure.
    func cancel(_ camera: CameraModel) {
        if joining == camera { joining = nil }
    }

    func questionOpened(_ camera: CameraModel, takeBack: @escaping () -> Void) {
        openQuestions[camera] = takeBack
    }

    func questionClosed(_ camera: CameraModel) {
        openQuestions[camera] = nil
    }
}
