import Foundation

/// What an import does when the card stops answering, or Photos refuses a change, while the app is not
/// in front or the phone is locked. Pure, so every rule is unit-tested.
///
/// Why: a camera or card read through ImageCaptureCore can lose its session, or vanish from the device
/// list, while the app is in the background, and come back a few seconds after the app is in front
/// again. That is iOS, not a card that is gone. Before this rule three such failures in a row ended
/// card reading for the whole run ("N photos are only on the card"), and the photos already copied
/// were finished without the rest.
enum ImportAwayPolicy {
    /// After the app is back in front, a source that went away while it was not gets this long to
    /// answer again before a failure counts as a real disconnect.
    static let returnGrace: TimeInterval = 45
    /// The pause before the next try once the app is in front again (the device list and the camera's
    /// session come back a moment after the app does).
    static let retryPause: TimeInterval = 3
    /// How often a waiting stage looks whether the app is back.
    static let pollInterval: TimeInterval = 1

    /// The app is not in front, or the phone is locked.
    static func isAway(_ facts: ImportAppFacts) -> Bool {
        facts.inForeground == false || facts.screenLocked == true
    }

    /// Seconds since the app came back to the front after being left (nil: away now, or not left
    /// since the app started).
    static func secondsSinceReturn(_ facts: ImportAppFacts, now: Date) -> TimeInterval? {
        guard !isAway(facts), let back = facts.returnedAt else { return nil }
        return max(0, now.timeIntervalSince(back))
    }

    /// A failure of the source itself (gone, session closed, access lost, or a file the listing no
    /// longer has because the listing was made again while the app was away), not of one file.
    static func isSourceTrouble(_ cause: ImportFailureCause, unknownItem: Bool) -> Bool {
        switch cause {
        case .sourceDisconnected, .folderAccessLost, .suspended: return true
        case .readError: return unknownItem
        default: return false
        }
    }

    /// Card reading waits (the photo stays to do, nothing is marked failed, card reading does not end)
    /// and tries the same photo again once the app is in front. Only for trouble with the source, and
    /// only while the app is away or has been back for less than `returnGrace`.
    static func holdsCardRead(_ cause: ImportFailureCause, unknownItem: Bool, facts: ImportAppFacts, now: Date) -> Bool {
        guard isSourceTrouble(cause, unknownItem: unknownItem) else { return false }
        if isAway(facts) { return true }
        guard let back = secondsSinceReturn(facts, now: now) else { return false }
        return back < returnGrace
    }

    /// Adding to Photos waits (the copy stays here and to do, never marked failed) while the phone is
    /// locked, for the errors a locked library can give. A real refusal (format, access, space) still
    /// counts.
    static func holdsDelivery(_ cause: ImportFailureCause, facts: ImportAppFacts) -> Bool {
        guard facts.screenLocked == true else { return false }
        switch cause {
        case .photosBusy, .unknown, .duplicateCheckFailed, .suspended: return true
        default: return false
        }
    }

    /// While a stage waits: keep waiting, or try again now.
    enum Wait: Equatable {
        case keepWaiting
        case tryAgain(after: TimeInterval)
    }

    static func waitDecision(_ facts: ImportAppFacts) -> Wait {
        isAway(facts) ? .keepWaiting : .tryAgain(after: retryPause)
    }

    /// A held Photos change waits only for the phone to be unlocked (Photos may work in the background).
    static func deliveryMayTryAgain(_ facts: ImportAppFacts) -> Bool {
        facts.screenLocked != true
    }
}

/// What the app does with an import that iOS paused, when the app is in front again. Pure.
enum ImportReturnPlan: Equatable {
    /// Read the card again, then continue from it.
    case resumeFromSource
    /// The source is a camera or card that iOS drops while the app is away: give it a moment to come
    /// back before doing anything that would leave its photos behind.
    case waitForSource
    /// Add the photos already copied here; the rest waits for the card (and continues by itself when
    /// it is back).
    case addCopiedOnly
    /// Nothing to do now; Resume stays offered.
    case nothing

    /// Seconds a camera or card dropped by iOS is waited for after the app is back.
    static let sourceWait: TimeInterval = 15

    static func decide(sourcePresent: Bool, sourceComesBack: Bool, waited: TimeInterval,
                       hasCopiedToAdd: Bool) -> ImportReturnPlan {
        if sourcePresent { return .resumeFromSource }
        if sourceComesBack && waited < sourceWait { return .waitForSource }
        return hasCopiedToAdd ? .addCopiedOnly : .nothing
    }
}
