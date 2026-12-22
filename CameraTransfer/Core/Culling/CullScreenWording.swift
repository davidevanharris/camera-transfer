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
        let tail = "To review them too, turn them on in Cull Options."
        switch count {
        case 0: return "Single photos are not shown. \(tail)"
        case 1: return "1 single photo is not shown. \(tail)"
        default: return "\(count.formatted()) single photos are not shown. \(tail)"
        }
    }

    /// An analysis that ended before every photo was done.
    static func stopped(done: Int, total: Int) -> String {
        "Analysis stopped: \(min(done, total).formatted()) of \(total.formatted()) photos analyzed. The list may be incomplete."
    }

    /// While animals and plants are being identified (the bursts are already listed).
    static func identifying(done: Int, total: Int) -> String {
        "Identifying animals and plants\u{2026} \(min(done, total).formatted()) of \(total.formatted())"
    }
}
