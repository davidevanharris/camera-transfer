import Foundation

/// The plain sentences the Cull screen uses to say what it is not showing or has not finished. Pure, so the
/// wording is tested without a screen.
enum CullScreenWording {
    static let showAllCameras = "Show all cameras"
    static let showAllBursts = "Show all bursts"
    static let continueAnalysis = "Continue analysis"

    private static func photos(_ count: Int) -> String {
        count == 1 ? "1 photo" : "\(count.formatted()) photos"
    }

    /// "Showing 13 of 2,000 photos from OM-3." nil when every photo is in.
    static func cameraNote(shown: Int, total: Int, cameras: String) -> String? {
        guard total > shown, shown >= 0 else { return nil }
        return "Showing \(shown.formatted()) of \(photos(total)) from \(cameras)."
    }

    /// "Showing 3 of 20 bursts (Needs review)." nil when the filter leaves nothing out.
    static func filterNote(shown: Int, of total: Int, filter: String) -> String? {
        guard total > shown, shown >= 0 else { return nil }
        return "Showing \(shown.formatted()) of \(total.formatted()) \(total == 1 ? "burst" : "bursts") (\(filter))."
    }

    /// The footer of the list while single photos are off.
    static func singlesFooter(count: Int) -> String {
        let tail = "To review them too, turn them on in Cull Settings."
        switch count {
        case 0: return "Single photos are not shown. \(tail)"
        case 1: return "1 single photo is not shown. \(tail)"
        default: return "\(count.formatted()) single photos are not shown. \(tail)"
        }
    }

    /// The button under that footer: shows the single photos of this source.
    static func showSinglesButton(count: Int) -> String {
        count == 1 ? "Show 1 single photo" : "Show \(count.formatted()) single photos"
    }

    /// An analysis that ended before every photo was done.
    static func stopped(done: Int, total: Int) -> String {
        "Analysis stopped: \(min(done, total).formatted()) of \(total.formatted()) photos analyzed. The list may be incomplete."
    }

    /// An analysis that iOS paused when it ended the background time: it continues by itself, nothing failed.
    static func paused(done: Int, total: Int) -> String {
        "Analysis paused at \(min(done, total).formatted()) of \(total.formatted()) photos. It continues when the app is open."
    }

    /// The headline of the review progress, from the real counts. A burst that is not analyzed (or could not be)
    /// is neither "to review" nor reviewed: it never makes the screen say "Every burst is reviewed".
    /// - Parameters:
    ///   - toReview: bursts ready and waiting for your marks.
    ///   - notReady: bursts with photos left unmarked that cannot be reviewed yet (not analyzed, or failed).
    ///   - total: bursts in the list.
    static func reviewHeadline(toReview: Int, notReady: Int, total: Int) -> String {
        guard total > 0 else { return "No bursts to review" }
        func of(_ count: Int) -> String { "\(count.formatted()) of \(total.formatted()) \(total == 1 ? "burst" : "bursts")" }
        if toReview > 0 { return "\(of(toReview)) to review" }
        if notReady > 0 { return "\(of(notReady)) not ready yet" }
        return "Every burst is reviewed"
    }

    /// Bursts counted as reviewed for the progress bar (never below 0).
    static func reviewedCount(toReview: Int, notReady: Int, total: Int) -> Int {
        max(0, total - toReview - notReady)
    }

    /// While animals and plants are being identified (the bursts are already listed).
    static func identifying(done: Int, total: Int) -> String {
        "Identifying animals and plants\u{2026} \(min(done, total).formatted()) of \(total.formatted())"
    }
}

/// When a source's single photos are shown. The Cull Settings switch is the default; a source with no bursts at
/// all shows its single photos by itself (otherwise the list would be empty), and the footer button shows them
/// for the source open now. Pure, so the rule is tested without a session.
enum CullSinglesRule {
    /// - Parameters:
    ///   - preference: the "Show single photos" switch in Cull Settings.
    ///   - forced: a mode built on a session that always shows them (Best Photos, Print Picks).
    ///   - shownForThisSource: shown for the source open now (no bursts, or the footer button).
    static func showsSingles(preference: Bool, forced: Bool, shownForThisSource: Bool) -> Bool {
        preference || forced || shownForThisSource
    }

    /// True when the grouping found photos but not one burst of two or more: every photo is a single.
    static func shouldShowAutomatically(burstSizes: [Int]) -> Bool {
        !burstSizes.isEmpty && burstSizes.allSatisfy { $0 <= 1 }
    }
}
