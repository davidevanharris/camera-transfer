import Foundation

/// Live Activities for work that only tells `KeepAwake` it runs (no `BackgroundWork`): Wi-Fi downloads
/// from a camera. Imports, culling analysis and the other `BackgroundWork` jobs get theirs from
/// `BackgroundWork` itself, so the reasons they use here are ignored (no second activity).
///
/// `KeepAwake.begin/end` start and end it. The download can add counts and an outcome with
/// `report(_:done:total:phase:)` and `finish(_:outcome:)`; without them the activity shows the title and
/// is removed when the download ends.
@MainActor
enum LiveActivityKeepAwake {
    /// Makes the activity for a reason (tests replace it; nil in unit tests by default).
    static var make: @MainActor (KeepAwake.Reason) -> ImportLiveActivity? = { _ in
        ImportLiveActivity.makeDefault(kind: .wireless)
    }

    private(set) static var activities: [KeepAwake.Reason: ImportLiveActivity] = [:]

    /// Reasons that get an activity here, with its title. Imports, culling, Story Edit and other
    /// `BackgroundWork` jobs have their own; the Sony receiver waits rather than progresses; clip finding
    /// is short. A table, so a reason added elsewhere never breaks this file (it simply gets none).
    static let titles: [KeepAwake.Reason: String] = [
        .wirelessDownload: "Downloading from camera",
    ]

    static func title(for reason: KeepAwake.Reason) -> String? { titles[reason] }

    static func began(_ reason: KeepAwake.Reason) {
        guard activities[reason] == nil, let title = title(for: reason), let activity = make(reason) else { return }
        activities[reason] = activity
        activity.start(LiveActivityProgress(title: title))
    }

    static func report(_ reason: KeepAwake.Reason, done: Int, total: Int, phase: String? = nil) {
        activities[reason]?.report(done: done, total: total, phase: phase)
    }

    /// Ends with the job's outcome (shown for a while); a later `KeepAwake.end` then has nothing to do.
    static func finish(_ reason: KeepAwake.Reason, outcome: BackgroundWorkOutcome) {
        activities.removeValue(forKey: reason)?.finish(outcome)
    }

    /// The job ended without saying how: remove the activity at once rather than guess.
    static func ended(_ reason: KeepAwake.Reason) {
        guard let activity = activities.removeValue(forKey: reason) else { return }
        var final = activity.current ?? LiveActivityProgress(title: title(for: reason) ?? "")
        final.state = .stopped
        final.phase = "Ended"
        final.secondsRemaining = nil
        activity.end(final, dismissAfter: 0)
    }
}
