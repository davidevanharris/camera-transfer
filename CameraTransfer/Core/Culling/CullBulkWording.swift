import Foundation

/// Words for the per-burst bulk action, with its numbers, so it never reads as "everything".
enum CullBulkWording {
    /// "Accept: Keep 3, Reject 9"; "Suggestions Accepted" when there is nothing left to change.
    /// "Accept: Keep 2 + your 1, Reject 8" when you already kept a frame yourself: it stays kept, and
    /// the numbers add up to the burst.
    static func acceptTitle(_ counts: (keep: Int, reject: Int), yours: Int = 0) -> String {
        if counts.keep == 0 && counts.reject == 0 { return "Suggestions Accepted" }
        var parts: [String] = []
        if counts.keep > 0 { parts.append("Keep \(counts.keep)" + (yours > 0 ? " + your \(yours)" : "")) }
        else if yours > 0 { parts.append("Keep your \(yours)") }
        if counts.reject > 0 { parts.append("Reject \(counts.reject)") }
        return "Accept: " + parts.joined(separator: ", ")
    }

    /// The Accept button's title: no counts until every frame of the burst is analysed, because the
    /// suggestions are not final yet.
    static func acceptButtonTitle(_ counts: (keep: Int, reject: Int), isReady: Bool, yours: Int = 0) -> String {
        isReady ? acceptTitle(counts, yours: yours) : "Analyzing\u{2026}"
    }

    /// The button shown once you kept a frame of a burst yourself: "Reject the Other 9".
    static func keepOnlyTitle(rest: Int) -> String {
        rest == 1 ? "Reject the Other Photo" : "Reject the Other \(rest)"
    }

    /// Read aloud: "Keep your 2 kept photos and reject the other 9".
    static func keepOnlyAccessibilityLabel(kept: Int, rest: Int) -> String {
        let mine = kept == 1 ? "Keep your 1 kept photo" : "Keep your \(kept) kept photos"
        return mine + " and reject the other \(rest == 1 ? "photo" : "\(rest)")"
    }

    /// The Undo message: "Kept 2, rejected the other 9".
    static func keepOnlyDone(kept: Int, rest: Int) -> String {
        "Kept \(kept), rejected the other \(rest)"
    }
}

/// The second sentence of an action's result when some items failed: how many, and that they are unchanged.
/// The per-item reasons follow as details.
enum CullOutcomeWording {
    /// "2 could not be deleted and are still there."
    static func notDone(_ count: Int, _ pastVerb: String, safe: String) -> String? {
        guard count > 0 else { return nil }
        return "\(count) could not be \(pastVerb) and \(count == 1 ? "is" : "are") \(safe)."
    }

    /// "Deleted 3 shots." plus the not-done sentence when there is one.
    static func line(_ done: String, notDone: String?) -> String {
        [done + ".", notDone].compactMap { $0 }.joined(separator: " ")
    }
}
