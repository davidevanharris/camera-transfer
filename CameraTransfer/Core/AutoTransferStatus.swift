import Foundation

// Pure rules and wording for Auto-Transfer (unit-tested in `AutoTransferStatusTests`): what state it is
// in, the one sentence for each state, when it may start by itself, how it makes way for the person's
// own Connect or Import, and where its photos go.

/// Why a run of Auto-Transfer ended (kept as data; the words come from `AutoTransferWording`).
enum AutoTransferStopReason: Equatable, Sendable {
    /// The person tapped Stop.
    case byYou
    /// It made way for the person's own Connect or Import.
    case forYou
    /// The app went to the background (it goes on when the app is back).
    case background
    /// Auto-Transfer was turned off.
    case turnedOff
}

/// Why a run could not go on.
enum AutoTransferFailure: Equatable, Sendable {
    /// The camera could not be reached at the start.
    case unreachable(String)
    /// The camera stopped answering during the run.
    case lost(String)

    /// The camera's own words, for the details line and the log.
    var detail: String {
        switch self {
        case .unreachable(let text), .lost(let text): return text
        }
    }
}

/// What the person asked for when Auto-Transfer had to make way.
enum AutoTransferYieldPurpose: Equatable, Sendable {
    case connect
    case importPhotos
}

/// How Auto-Transfer makes way: never in the middle of a file.
enum AutoTransferYieldRule {
    enum Action: Equatable {
        /// Nothing is being copied (connecting, listing, waiting between checks): stop at once.
        case stopNow
        /// A file is being copied: let it finish (checked and saved), then stop.
        case afterCurrentFile
    }

    static func action(fileInFlight: Bool) -> Action {
        fileInFlight ? .afterCurrentFile : .stopNow
    }
}

/// When Auto-Transfer may start by itself (app opened, camera switched on). Pure.
enum AutoTransferStartRule {
    /// - Parameters:
    ///   - cameraReady: the camera can be reached without the person (Ricoh paired, DJI paired, others always).
    ///   - userHasCamera: the person's own connection is open or opening, or their import runs: the camera is
    ///     theirs for this visit and Auto-Transfer waits.
    static func mayStartByItself(mode: AutoTransferMode, cameraReady: Bool, userHasCamera: Bool) -> Bool {
        mode != .manual && cameraReady && !userHasCamera
    }
}

/// Where Auto-Transfer's photos go: the destination chosen on the camera page. Until a person who used
/// the app before this choice existed has answered, it keeps adding to Photos as it always did.
enum AutoTransferDestination {
    static func resolve(_ resolution: WirelessDestination.Resolution) -> WirelessDestination {
        resolution.needsAsk ? .photos : resolution.destination
    }

    /// The destination a run would use now, read without settling a new install's choice (safe while
    /// drawing a view).
    static func peek(_ defaults: UserDefaults = .standard) -> WirelessDestination {
        let chosen = defaults.bool(forKey: WirelessDestination.chosenKey)
        return resolve(WirelessDestination.resolve(chosen: chosen,
                                                   storedAddToPhotos: WirelessDestination.storedAddToPhotos(defaults),
                                                   isExistingUser: chosen ? true : WirelessDestination.isExistingUser(defaults)))
    }
}

/// The battery choice behind the Off / On picker. The stored `AutoTransferMode` stays as it was (Off, or
/// On with a threshold); the picker shows On / Off and the threshold as its own row.
enum AutoTransferChoice {
    /// The thresholds offered, lowest first.
    static let thresholds: [Int] = [25, 75, 90]
    /// Remembers the threshold while Auto-Transfer is off, so On brings it back.
    static let lastOnModeKey = "autoTransferLastOnMode"

    static func mode(forThreshold threshold: Int) -> AutoTransferMode {
        switch threshold {
        case 90: return .batterySaver
        case 25: return .gonnaChargeSoon
        default: return .standard
        }
    }

    /// The mode for On, using the threshold the person had last (75% when none).
    static func onMode(lastOn: AutoTransferMode?) -> AutoTransferMode {
        guard let lastOn, lastOn != .manual else { return .standard }
        return lastOn
    }

    static func thresholdLabel(_ threshold: Int) -> String { "\(threshold)%" }

    /// The line under the threshold row.
    static func thresholdNote(_ threshold: Int) -> String {
        "Both the phone and the camera need more than \(threshold)% battery. A charging phone always counts."
    }
}

/// The state Auto-Transfer is in, as the person sees it.
enum AutoTransferState: Equatable {
    case off
    /// On, not running: it starts when the app opens or the camera is switched on.
    case waitingForCamera
    /// On, but the person has the camera (their own connection or import) for now.
    case pausedForYou
    case connecting
    case retrying
    /// Copying new JPEGs. Counts are for this app session.
    case working(destination: WirelessDestination, addedToPhotos: Int, keptInApp: Int)
    /// Finishing the file in flight, then making way for the person.
    case stoppingForYou(AutoTransferYieldPurpose)
    /// Held back by the battery rule (the reason is the policy's own sentence).
    case paused(String)
    case couldnt(AutoTransferFailure)
    case stopped(AutoTransferStopReason)
}

/// Turns the coordinator's facts into one `AutoTransferState`, then into words. Pure.
enum AutoTransferWording {
    struct Facts: Equatable {
        var mode: AutoTransferMode
        var isRunning: Bool
        var phase: AutoTransferCoordinator.Phase
        var yielding: AutoTransferYieldPurpose?
        var userHasCamera: Bool
        var destination: WirelessDestination
        var addedToPhotos: Int
        var keptInApp: Int
    }

    static func state(_ facts: Facts) -> AutoTransferState {
        if facts.mode == .manual { return .off }
        if facts.isRunning {
            if let purpose = facts.yielding { return .stoppingForYou(purpose) }
            switch facts.phase {
            case .connecting, .idle: return .connecting
            case .retrying: return .retrying
            case .polling, .transferring:
                return .working(destination: facts.destination, addedToPhotos: facts.addedToPhotos, keptInApp: facts.keptInApp)
            case .paused(let reason): return .paused(reason)
            case .failed(let failure): return .couldnt(failure)
            case .stopped(let reason): return .stopped(reason)
            }
        }
        if facts.userHasCamera { return .pausedForYou }
        switch facts.phase {
        case .paused(let reason): return .paused(reason)
        case .failed(let failure): return .couldnt(failure)
        case .stopped(.forYou): return .waitingForCamera
        case .stopped(.turnedOff): return .waitingForCamera
        case .stopped(let reason): return .stopped(reason)
        case .idle, .connecting, .retrying, .polling, .transferring: return .waitingForCamera
        }
    }

    /// The one sentence for the state (the Auto-Transfer card).
    static func sentence(_ state: AutoTransferState) -> String {
        switch state {
        case .off:
            return "Off. New photos stay on the camera until you import them."
        case .waitingForCamera:
            return "Waiting for the camera to switch on."
        case .pausedForYou:
            return "Paused while you\u{2019}re connected to the camera."
        case .connecting:
            return "Connecting to the camera\u{2026}"
        case .retrying:
            return "The camera isn\u{2019}t answering. Trying again\u{2026}"
        case .working(let destination, let added, let kept):
            let verb = destination == .photos ? "Adding new JPEGs to Photos" : "Copying new JPEGs into this app"
            return verb + " \u{00B7} " + counts(destination: destination, addedToPhotos: added, keptInApp: kept)
        case .stoppingForYou(.connect):
            return "Stopping after the current photo, then connecting."
        case .stoppingForYou(.importPhotos):
            return "Stopping after the current photo, then importing."
        case .paused(let reason):
            return reason
        case .couldnt(.unreachable):
            return CameraWiFiJoinGate.failedMessage
        case .couldnt(.lost):
            return "Lost the camera. Photos already received are kept. Tap Try Again to go on."
        case .stopped(.byYou):
            return "Stopped. It starts again the next time you open the app."
        case .stopped(.background):
            return "Paused while the app was in the background. It goes on when you come back."
        case .stopped(.forYou), .stopped(.turnedOff):
            return "Waiting for the camera to switch on."
        }
    }

    /// "3 added" / "2 copied" / "3 added to Photos, 2 kept in this app".
    static func counts(destination: WirelessDestination, addedToPhotos: Int, keptInApp: Int) -> String {
        if addedToPhotos > 0 && keptInApp > 0 {
            return "\(addedToPhotos) added to Photos, \(keptInApp) kept in this app"
        }
        return destination == .photos ? "\(addedToPhotos) added" : "\(keptInApp) copied"
    }

    /// A short label for lists and the camera page's header; nil when there is nothing to say.
    static func shortLabel(_ state: AutoTransferState) -> String? {
        switch state {
        case .off: return nil
        case .waitingForCamera: return "Auto-Transfer waiting"
        case .pausedForYou, .paused: return "Auto-Transfer paused"
        case .connecting, .retrying, .working, .stoppingForYou: return "Auto-Transfer running"
        case .couldnt(.unreachable): return CameraWiFiJoinGate.failedMessage
        case .couldnt: return "Auto-Transfer couldn\u{2019}t connect"
        case .stopped(.background): return "Auto-Transfer paused"
        case .stopped: return "Auto-Transfer stopped"
        }
    }

    /// What the header adds after the connection ("Connected · Auto-Transfer paused"): only when it is
    /// held back by the battery. Running shows as the connection itself; off or waiting adds nothing.
    static func headerSuffix(_ state: AutoTransferState) -> String? {
        if case .paused = state { return shortLabel(state) }
        return nil
    }

    /// What Auto-Transfer does, with where its photos go (under the Off / On picker).
    static func summary(mode: AutoTransferMode, destination: WirelessDestination) -> String {
        guard mode != .manual else { return sentence(.off) }
        switch destination {
        case .photos:
            return "Adds each new JPEG to Photos while this app is open and the camera is on. RAW files and videos stay on the camera."
        case .appOnly:
            return "Copies each new JPEG into this app (not Photos), as chosen on the camera page, while this app is open and the camera is on. RAW files and videos stay on the camera."
        }
    }

    /// The line on the camera page while Auto-Transfer has the camera. `actionTitle` is nil while it is
    /// already making way.
    static func banner(yielding: AutoTransferYieldPurpose?, userConnected: Bool) -> (message: String, actionTitle: String?) {
        if let yielding {
            return (sentence(.stoppingForYou(yielding)), nil)
        }
        let next = userConnected ? "Import" : "Connect"
        return ("Auto-Transfer is using the camera. \(next) stops it after the current photo.", "Stop Auto-Transfer")
    }
}
