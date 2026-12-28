import Foundation

/// Finish: the last step of culling, which does in Photos (or on the card) what you marked. The button's
/// state and the sheet's words and rows, as pure functions so they are tested without a screen.
enum CullFinishWording {
    /// The one name of the step, on the button and the sheet.
    static let buttonTitle = "Finish\u{2026}"
    static let sheetTitle = "Finish"

    // MARK: Button

    enum ButtonState: Equatable {
        /// Nothing to finish yet: greyed out, with a hint that says why.
        case disabled
        /// Something is left from earlier (files set aside on the card, Favorites Photos didn't take), but no
        /// marks: usable, not the screen's main action.
        case plain
        /// There are Keep or Reject marks to apply: the screen's main action.
        case prominent
    }

    /// - Parameters:
    ///   - setAside: files waiting in the card's set-aside folder (they can be moved back from Finish).
    ///   - pendingFavorites: hearts Photos didn't take yet (Finish writes them).
    static func buttonState(kept: Int, rejected: Int, setAside: Int = 0, pendingFavorites: Int = 0) -> ButtonState {
        if kept > 0 || rejected > 0 { return .prominent }
        if setAside > 0 || pendingFavorites > 0 { return .plain }
        return .disabled
    }

    static func accessibilityHint(_ state: ButtonState) -> String {
        state == .disabled
            ? "Not available yet. Mark photos Keep or Reject first."
            : "Applies your Keep and Reject choices."
    }

    // MARK: Sheet

    /// The sheet's first line: what it is for. A card or folder sheet names "kept photos" and "rejected
    /// photos", as its buttons do ("Import 6 Kept Photos to Photos"); the Photos sheet says Keepers and Rejects.
    static func lead(_ kind: CullSourceKind?) -> String {
        switch kind {
        case .photos?, nil: return "Apply your choices to Photos."
        case .folder?: return "Import your kept photos and move the rejected ones to a folder."
        case .library?: return "Import your kept photos and delete the rejected ones."
        }
    }

    /// "12 kept · 40 rejected · 1,948 not reviewed". A zero "not reviewed" is left out.
    static func countsLine(kept: Int, rejected: Int, notReviewed: Int) -> String {
        countsParts(kept: kept, rejected: rejected, notReviewed: notReviewed).joined(separator: " \u{00B7} ")
    }

    /// The same counts as parts, so a narrow screen breaks the line between them ("3 / not reviewed" was
    /// split on the iPhone 17e).
    static func countsParts(kept: Int, rejected: Int, notReviewed: Int) -> [String] {
        var parts = ["\(kept.formatted()) kept", "\(rejected.formatted()) rejected"]
        if notReviewed > 0 { parts.append("\(notReviewed.formatted()) not reviewed") }
        return parts
    }

    static let untouched = "Photos you didn't mark are never touched."

    /// Nothing marked and nothing left from earlier: the sheet shows only the empty state.
    static func isEmpty(kept: Int, rejected: Int, setAside: Int = 0, pendingFavorites: Int = 0) -> Bool {
        buttonState(kept: kept, rejected: rejected, setAside: setAside, pendingFavorites: pendingFavorites) == .disabled
    }

    static let emptyTitle = "Nothing to finish yet"
    static let emptyMessage = "Mark photos Keep or Reject first. Then come back here to favorite your kept photos and to move or delete the rejected ones."

    // MARK: Photos rows

    /// Which rows the Photos sheet shows. No row for a zero count.
    struct PhotosRows: Equatable {
        /// The Favorites (and stars) switch for the keepers.
        var favoriteKeepers = false
        /// "Add … to Albums" / "Set Favorites": the step that deletes nothing.
        var applyWithoutDeleting = false
        /// "Delete N Rejects…".
        var deleteRejects = false
    }

    static func photosRows(kept: Int, rejected: Int, pendingFavorites: Int = 0, albums: Bool) -> PhotosRows {
        PhotosRows(favoriteKeepers: kept > 0,
                   applyWithoutDeleting: kept > 0 || pendingFavorites > 0 || (albums && rejected > 0),
                   deleteRejects: rejected > 0)
    }

    /// Whether the step that deletes nothing would change anything (otherwise its row is greyed out).
    static func applyDoesSomething(kept: Int, rejected: Int, pendingFavorites: Int, albums: Bool, rate: Bool) -> Bool {
        pendingFavorites > 0 || (albums && (kept > 0 || rejected > 0)) || (rate && kept > 0)
    }

    static let sectionWithoutDeleting = "Without deleting"
    static let sectionDelete = "Or delete the rejects"

    /// The keepers' switch: what it will do and to how many.
    static func favoriteToggleTitle(keepers: Int, canRate: Bool) -> String {
        if keepers == 1 { return canRate ? "Rate and Favorite 1 Keeper" : "Favorite 1 Keeper" }
        let count = keepers.formatted()
        return canRate ? "Rate \(count) Keepers and Favorite the Best" : "Favorite the Best of \(count) Keepers"
    }

    /// The step that deletes nothing, named for what it does.
    static func applyTitle(kept: Int, rejected: Int, albums: Bool, rate: Bool, canRate: Bool) -> String {
        if albums && (kept > 0 || rejected > 0) {
            switch (kept > 0, rejected > 0) {
            case (true, true): return "Add \(keepersNoun(kept)) and \(rejectsNoun(rejected)) to Albums"
            case (true, false): return "Add \(keepersNoun(kept)) to an Album"
            default: return "Add \(rejectsNoun(rejected)) to an Album"
            }
        }
        return rate && canRate && kept > 0 ? "Set Favorites and Stars" : "Set Favorites"
    }

    /// One sentence under that step.
    static func applyFooter(kept: Int, rejected: Int, albums: Bool, keepersAlbum: String, rejectsAlbum: String) -> String {
        guard albums && (kept > 0 || rejected > 0) else { return "Nothing is moved or deleted." }
        let keepers = "\u{201C}\(keepersAlbum)\u{201D}"
        let rejects = "\u{201C}\(rejectsAlbum)\u{201D}"
        switch (kept > 0, rejected > 0) {
        case (true, true): return "Keepers go into the album \(keepers) and rejects into \(rejects). Nothing is deleted."
        case (true, false): return "Keepers go into the album \(keepers). Nothing is deleted."
        default: return "Rejects go into the album \(rejects). Nothing is deleted."
        }
    }

    /// "Delete 40 Rejects…". Never asked for zero (the row is hidden).
    static func deleteTitle(rejected: Int) -> String {
        "Delete \(rejectsNoun(rejected))\u{2026}"
    }

    /// One sentence, and one more when RAW + JPEG shots are among the rejects.
    static func deleteFooter(rawPairs: Int) -> String {
        let base = "iOS asks you to confirm, and deleted photos stay in Recently Deleted for about 30 days."
        return rawPairs > 0 ? base + " A RAW + JPEG shot is deleted whole." : base
    }

    private static func keepersNoun(_ count: Int) -> String {
        count == 1 ? "1 Keeper" : "\(count.formatted()) Keepers"
    }

    private static func rejectsNoun(_ count: Int) -> String {
        count == 1 ? "1 Reject" : "\(count.formatted()) Rejects"
    }

    // MARK: Review sources (Similar Photos)

    /// Kept, rejected and not reviewed across every group of a review source (`LTReviewSource`).
    struct SourceTotals: Equatable {
        var kept = 0
        var rejected = 0
        var notReviewed = 0
    }

    static func sourceTotals(_ decisions: [LTDecision]) -> SourceTotals {
        decisions.reduce(into: SourceTotals()) { totals, decision in
            switch decision {
            case .keep: totals.kept += 1
            case .reject: totals.rejected += 1
            case .undecided: totals.notReviewed += 1
            }
        }
    }

    /// The first line of a review source's Finish sheet. Only rejects can go anywhere (an album).
    static func sourceLead(rejected: Int) -> String {
        rejected > 0 ? "Add your rejects to an album in Photos." : "You rejected no photos, so there is nothing to add to an album."
    }

    static let sourceUntouched = "Keep and Reject are marks in this app. Adding to an album changes only album membership in Photos. Nothing is deleted."

    static let sourceEmptyMessage = "Mark photos Keep or Reject first. Then come back here to add your rejects to an album."

    /// "Add 3 Rejects to “Review Album”".
    static func addRejectsTitle(rejected: Int, album: String) -> String {
        "Add \(rejectsNoun(rejected)) to \u{201C}\(album)\u{201D}"
    }

    // MARK: Card and folder rows

    /// "Import 12 Kept Photos to Photos".
    static func importTitle(kept: Int) -> String {
        "Import \(photosNoun(kept, adjective: "Kept")) to Photos"
    }

    /// "Copy 12 Kept Photos to This App".
    static func copyTitle(kept: Int) -> String {
        "Copy \(photosNoun(kept, adjective: "Kept")) to This App"
    }

    private static func photosNoun(_ count: Int, adjective: String) -> String {
        count == 1 ? "1 \(adjective) Photo" : "\(count.formatted()) \(adjective) Photos"
    }
}

/// The camera chooser card's words (a source that mixes cameras).
enum CullCameraWording {
    /// "These 2,000 photos come from 2 cameras".
    static func headline(photos: Int, cameras: Int) -> String {
        let source = photos == 1 ? "This photo comes" : "These \(photos.formatted()) photos come"
        return "\(source) from \(cameras.formatted()) \(cameras == 1 ? "camera" : "cameras")"
    }

    /// "Analyze 2,000 Photos".
    static func analyzeTitle(photos: Int) -> String {
        photos == 1 ? "Analyze 1 Photo" : "Analyze \(photos.formatted()) Photos"
    }

    /// A chip or menu row: "OM-3 (1,204)".
    static func cameraRow(name: String, count: Int) -> String {
        "\(name) (\(count.formatted()))"
    }

    /// VoiceOver for a chip: "OM-3, 1 photo".
    static func chipAccessibilityLabel(title: String, count: Int) -> String {
        "\(title), \(count == 1 ? "1 photo" : "\(count.formatted()) photos")"
    }
}
