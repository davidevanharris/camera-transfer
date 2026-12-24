import Foundation

/// "All bursts reviewed": what Burst Review shows when Next on the last burst finds no burst to go to.
/// When it shows, its counts and its words, as pure functions so they are tested without a screen.
enum CullBurstsEnd {
    /// The counts the screen shows. Kept and set aside count every photo of the chosen cameras (as Finish does).
    struct Summary: Equatable {
        /// Bursts in the review.
        var bursts: Int
        /// Bursts that still need review (skipped with Next without a decision).
        var notReviewed: Int
        var kept: Int
        /// Photos marked Reject: Finish sets them aside (or deletes them, after a Last Look).
        var setAside: Int
    }

    /// The screen shows when Next found no burst to go to (otherwise Next simply opens that burst).
    static func shows(nextBurst: CullContentID?) -> Bool {
        nextBurst == nil
    }

    // MARK: Words

    /// "All 23 bursts reviewed", "1 burst reviewed"; "End of the bursts" while some still need review.
    static func headline(_ summary: Summary) -> String {
        if summary.notReviewed > 0 || summary.bursts == 0 { return "End of the bursts" }
        if summary.bursts == 1 { return "1 burst reviewed" }
        return "All \(summary.bursts.formatted()) bursts reviewed"
    }

    /// "31 kept · 290 set aside".
    static func countsLine(_ summary: Summary) -> String {
        "\(summary.kept.formatted()) kept \u{00B7} \(summary.setAside.formatted()) set aside"
    }

    /// The headline and the counts on one line: "All 23 bursts reviewed · 31 kept · 290 set aside".
    static func summaryLine(_ summary: Summary) -> String {
        headline(summary) + " \u{00B7} " + countsLine(summary)
    }

    /// "2 bursts still need review." Nil when every burst is reviewed.
    static func detail(_ summary: Summary) -> String? {
        switch summary.notReviewed {
        case ..<1: return nil
        case 1: return "1 burst still needs review."
        default: return "\(summary.notReviewed.formatted()) bursts still need review."
        }
    }

    /// One sentence under the counts: nothing has happened to the photos yet.
    static func footer(_ summary: Summary) -> String {
        summary.kept + summary.setAside > 0
            ? "Nothing is moved or deleted until you finish."
            : "You haven't marked any photos Keep or Reject yet."
    }

    // MARK: Buttons

    static let finishTitle = CullFinishWording.buttonTitle
    static let setAsideTitle = "Look at Set-Aside Photos"
    static let undoTitle = "Undo"
    static let backTitle = "Back to Last Burst"

    /// "Review 2 More Bursts" when some still need review; nil otherwise.
    static func reviewRemainingTitle(_ summary: Summary) -> String? {
        switch summary.notReviewed {
        case ..<1: return nil
        case 1: return "Review 1 More Burst"
        default: return "Review \(summary.notReviewed.formatted()) More Bursts"
        }
    }

    /// "Look at Set-Aside Photos" only when there are some.
    static func showsSetAside(_ summary: Summary) -> Bool {
        summary.setAside > 0
    }

    /// Finish is usable when it has something to do (the Finish button's own rule).
    static func finishEnabled(_ summary: Summary, setAsideOnCard: Int = 0, pendingFavorites: Int = 0) -> Bool {
        CullFinishWording.buttonState(kept: summary.kept, rejected: summary.setAside,
                                      setAside: setAsideOnCard, pendingFavorites: pendingFavorites) != .disabled
    }

    // MARK: Closing

    /// The screen goes away when an undo (from the screen, the Undo message or ⌘Z) brings the last burst back.
    /// Undo makes the latest change an older one (a smaller number) or none; a new change or a redo makes it a
    /// newer one, so the mark that sent you here (recorded in the same moment) never closes the screen.
    /// Changes made while a sheet is open over the screen (Finish clears the history) leave it open.
    static func closesOnHistoryChange(from old: Int?, to new: Int?, sheetOpen: Bool) -> Bool {
        guard !sheetOpen, let old else { return false }
        guard let new else { return true }
        return new < old
    }
}
