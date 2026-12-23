import Foundation

/// Live Activities for work that only tells `KeepAwake` it runs (no `BackgroundWork`): Wi-Fi downloads
/// from a camera. Imports, culling analysis and the other `BackgroundWork` jobs get theirs from
/// `BackgroundWork` itself, so the reasons they use here are ignored (no second activity).
///
/// `KeepAwake.begin/end` start and end it. The download can add counts and an outcome with
/// `report(_:done:total:phase:)` and `finish(_:outcome:)`; without them the activity shows the title and
/// is removed when the download ends.
///
/// One indicator per job: while a continued task holds the download (iOS shows its own indicator and the
/// app cannot hide it), the reason is "held" and no activity shows; the latest progress is kept so the
/// activity can start if the continued task ends while the app is open (JobStatusRules.surface).
@MainActor
enum LiveActivityKeepAwake {
    /// Makes the activity for a reason (tests replace it; nil in unit tests by default).
    static var make: @MainActor (KeepAwake.Reason) -> ImportLiveActivity? = { _ in
        ImportLiveActivity.makeDefault(kind: .wireless)
    }

    private(set) static var activities: [KeepAwake.Reason: ImportLiveActivity] = [:]
    /// Reasons whose job a continued task holds: no activity of their own.
    private(set) static var held: Set<KeepAwake.Reason> = []
    /// Running reasons (began, not ended) with their latest progress, shown or not.
    private(set) static var running: [KeepAwake.Reason: LiveActivityProgress] = [:]

    /// Reasons that get an activity here, with its title. Imports, culling, Story Edit and other
    /// `BackgroundWork` jobs have their own; the Sony receiver waits rather than progresses; clip finding
    /// is short. A table, so a reason added elsewhere never breaks this file (it simply gets none).
    static let titles: [KeepAwake.Reason: String] = [
        .wirelessDownload: "Downloading from camera",
    ]

    static func title(for reason: KeepAwake.Reason) -> String? { titles[reason] }

    static func began(_ reason: KeepAwake.Reason) {
        guard running[reason] == nil, let title = title(for: reason) else { return }
        running[reason] = LiveActivityProgress(title: title)
        show(reason)
    }

    static func report(_ reason: KeepAwake.Reason, done: Int, total: Int, phase: String? = nil) {
        guard var progress = running[reason] else { return }
        progress.done = done
        progress.total = total
        progress.fraction = nil
        if let phase { progress.phase = phase }
        progress.state = .running
        running[reason] = progress
        activities[reason]?.report(done: done, total: total, phase: phase)
    }

    /// A continued task holds (true) or no longer holds (false) the reason's job: the activity goes away
    /// at once, or starts with the latest progress.
    static func setHeld(_ reason: KeepAwake.Reason, _ isHeld: Bool) {
        if isHeld {
            held.insert(reason)
            guard let activity = activities.removeValue(forKey: reason) else { return }
            activity.end(activity.current ?? LiveActivityProgress(title: title(for: reason) ?? ""), dismissAfter: 0)
        } else {
            held.remove(reason)
            show(reason)
        }
    }

    private static func show(_ reason: KeepAwake.Reason) {
        guard !held.contains(reason), activities[reason] == nil, let progress = running[reason],
              let activity = make(reason) else { return }
        activities[reason] = activity
        activity.start(progress)
    }

    /// Ends with the job's outcome (shown for a while); a later `KeepAwake.end` then has nothing to do.
    static func finish(_ reason: KeepAwake.Reason, outcome: BackgroundWorkOutcome) {
        running.removeValue(forKey: reason)
        activities.removeValue(forKey: reason)?.finish(outcome)
    }

    /// The job ended without saying how: remove the activity at once rather than guess.
    static func ended(_ reason: KeepAwake.Reason) {
        running.removeValue(forKey: reason)
        guard let activity = activities.removeValue(forKey: reason) else { return }
        var final = activity.current ?? LiveActivityProgress(title: title(for: reason) ?? "")
        final.state = .stopped
        final.phase = "Ended"
        final.secondsRemaining = nil
        activity.end(final, dismissAfter: 0)
    }
}
