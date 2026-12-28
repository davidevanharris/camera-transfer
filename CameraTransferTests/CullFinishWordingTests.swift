import XCTest
@testable import CameraTransfer

/// Finish: greyed out until something is marked, a first line that says what it is for, and no row for a
/// zero count (never "Delete 0 Rejected Photos…").
final class CullFinishWordingTests: XCTestCase {

    // MARK: Button

    func testTheButtonIsDisabledUntilSomethingIsMarked() {
        XCTAssertEqual(CullFinishWording.buttonState(kept: 0, rejected: 0), .disabled)
        XCTAssertEqual(CullFinishWording.accessibilityHint(.disabled), "Not available yet. Mark photos Keep or Reject first.")
    }

    func testTheButtonIsProminentOnlyWithMarks() {
        XCTAssertEqual(CullFinishWording.buttonState(kept: 1, rejected: 0), .prominent)
        XCTAssertEqual(CullFinishWording.buttonState(kept: 0, rejected: 3), .prominent)
        XCTAssertEqual(CullFinishWording.buttonState(kept: 2, rejected: 3, setAside: 4), .prominent)
        XCTAssertEqual(CullFinishWording.accessibilityHint(.prominent), "Applies your Keep and Reject choices.")
    }

    func testLeftoversKeepTheButtonUsableButNotProminent() {
        // Files set aside on the card can only be moved back from Finish.
        XCTAssertEqual(CullFinishWording.buttonState(kept: 0, rejected: 0, setAside: 5), .plain)
        XCTAssertEqual(CullFinishWording.buttonState(kept: 0, rejected: 0, pendingFavorites: 1), .plain)
        XCTAssertFalse(CullFinishWording.isEmpty(kept: 0, rejected: 0, setAside: 5))
        XCTAssertTrue(CullFinishWording.isEmpty(kept: 0, rejected: 0))
    }

    func testOneNameEverywhere() {
        XCTAssertEqual(CullFinishWording.buttonTitle, "Finish\u{2026}")
        XCTAssertEqual(CullFinishWording.sheetTitle, "Finish")
    }

    // MARK: Lead and counts

    func testTheLeadSaysWhatTheSheetIsFor() {
        XCTAssertEqual(CullFinishWording.lead(.photos), "Apply your choices to Photos.")
        XCTAssertEqual(CullFinishWording.lead(.folder), "Import your kept photos and move the rejected ones to a folder.")
        XCTAssertEqual(CullFinishWording.lead(.library), "Import your kept photos and delete the rejected ones.")
    }

    func testTheCountsLineFormatsThousands() {
        XCTAssertEqual(CullFinishWording.countsLine(kept: 12, rejected: 40, notReviewed: 1_948),
                       "12 kept \u{00B7} 40 rejected \u{00B7} 1,948 not reviewed")
        XCTAssertEqual(CullFinishWording.countsLine(kept: 1_200, rejected: 1, notReviewed: 1),
                       "1,200 kept \u{00B7} 1 rejected \u{00B7} 1 not reviewed")
    }

    func testTheCountsLineLeavesOutAZeroNotReviewed() {
        XCTAssertEqual(CullFinishWording.countsLine(kept: 1, rejected: 0, notReviewed: 0), "1 kept \u{00B7} 0 rejected")
    }

    func testTheEmptyState() {
        XCTAssertEqual(CullFinishWording.emptyTitle, "Nothing to finish yet")
        XCTAssertEqual(CullFinishWording.emptyMessage,
                       "Mark photos Keep or Reject first. Then come back here to favorite your kept photos and to move or delete the rejected ones.")
        XCTAssertEqual(CullFinishWording.untouched, "Photos you didn't mark are never touched.")
    }

    // MARK: Which rows appear

    func testNothingMarkedShowsNoRows() {
        XCTAssertEqual(CullFinishWording.photosRows(kept: 0, rejected: 0, albums: true), .init())
        XCTAssertEqual(CullFinishWording.photosRows(kept: 0, rejected: 0, albums: false), .init())
    }

    func testKeptOnlyShowsNoDeleteRow() {
        XCTAssertEqual(CullFinishWording.photosRows(kept: 12, rejected: 0, albums: true),
                       .init(favoriteKeepers: true, applyWithoutDeleting: true, deleteRejects: false))
        XCTAssertEqual(CullFinishWording.applyTitle(kept: 12, rejected: 0, albums: true, rate: true, canRate: false),
                       "Add 12 Keepers to an Album")
    }

    func testRejectedOnlyShowsNoFavoritesSwitch() {
        XCTAssertEqual(CullFinishWording.photosRows(kept: 0, rejected: 40, albums: true),
                       .init(favoriteKeepers: false, applyWithoutDeleting: true, deleteRejects: true))
        XCTAssertEqual(CullFinishWording.applyTitle(kept: 0, rejected: 40, albums: true, rate: true, canRate: true),
                       "Add 40 Rejects to an Album")
        // Without albums, nothing but deleting can be done with rejects.
        XCTAssertEqual(CullFinishWording.photosRows(kept: 0, rejected: 40, albums: false),
                       .init(favoriteKeepers: false, applyWithoutDeleting: false, deleteRejects: true))
    }

    func testBothShowEveryRow() {
        XCTAssertEqual(CullFinishWording.photosRows(kept: 12, rejected: 40, albums: true),
                       .init(favoriteKeepers: true, applyWithoutDeleting: true, deleteRejects: true))
        XCTAssertEqual(CullFinishWording.applyTitle(kept: 12, rejected: 1_040, albums: true, rate: true, canRate: true),
                       "Add 12 Keepers and 1,040 Rejects to Albums")
        XCTAssertEqual(CullFinishWording.applyTitle(kept: 1, rejected: 1, albums: true, rate: false, canRate: false),
                       "Add 1 Keeper and 1 Reject to Albums")
    }

    func testWithoutAlbumsTheStepSetsFavorites() {
        XCTAssertEqual(CullFinishWording.applyTitle(kept: 3, rejected: 2, albums: false, rate: true, canRate: false), "Set Favorites")
        XCTAssertEqual(CullFinishWording.applyTitle(kept: 3, rejected: 2, albums: false, rate: true, canRate: true), "Set Favorites and Stars")
        XCTAssertFalse(CullFinishWording.applyDoesSomething(kept: 3, rejected: 0, pendingFavorites: 0, albums: false, rate: false))
        XCTAssertTrue(CullFinishWording.applyDoesSomething(kept: 3, rejected: 0, pendingFavorites: 0, albums: false, rate: true))
        XCTAssertTrue(CullFinishWording.applyDoesSomething(kept: 0, rejected: 2, pendingFavorites: 0, albums: true, rate: false))
        XCTAssertTrue(CullFinishWording.applyDoesSomething(kept: 0, rejected: 0, pendingFavorites: 1, albums: false, rate: false))
    }

    func testTheFavoritesSwitchSaysToHowMany() {
        XCTAssertEqual(CullFinishWording.favoriteToggleTitle(keepers: 12, canRate: false), "Favorite the Best of 12 Keepers")
        XCTAssertEqual(CullFinishWording.favoriteToggleTitle(keepers: 1_200, canRate: true), "Rate 1,200 Keepers and Favorite the Best")
        XCTAssertEqual(CullFinishWording.favoriteToggleTitle(keepers: 1, canRate: false), "Favorite 1 Keeper")
        XCTAssertEqual(CullFinishWording.favoriteToggleTitle(keepers: 1, canRate: true), "Rate and Favorite 1 Keeper")
    }

    func testTheApplyFooterIsOneShortSentenceAboutTheAlbums() {
        let footer = { (kept: Int, rejected: Int, albums: Bool) in
            CullFinishWording.applyFooter(kept: kept, rejected: rejected, albums: albums, keepersAlbum: "K", rejectsAlbum: "R")
        }
        XCTAssertEqual(footer(2, 3, true), "Keepers go into the album \u{201C}K\u{201D} and rejects into \u{201C}R\u{201D}. Nothing is deleted.")
        XCTAssertEqual(footer(0, 3, true), "Rejects go into the album \u{201C}R\u{201D}. Nothing is deleted.")
        XCTAssertEqual(footer(2, 0, true), "Keepers go into the album \u{201C}K\u{201D}. Nothing is deleted.")
        XCTAssertEqual(footer(2, 3, false), "Nothing is moved or deleted.")
    }

    func testTheDeleteRowCountsAndExplains() {
        XCTAssertEqual(CullFinishWording.deleteTitle(rejected: 40), "Delete 40 Rejects\u{2026}")
        XCTAssertEqual(CullFinishWording.deleteTitle(rejected: 1), "Delete 1 Reject\u{2026}")
        XCTAssertEqual(CullFinishWording.deleteTitle(rejected: 2_000), "Delete 2,000 Rejects\u{2026}")
        XCTAssertEqual(CullFinishWording.deleteFooter(rawPairs: 0),
                       "iOS asks you to confirm, and deleted photos stay in Recently Deleted for about 30 days.")
        XCTAssertTrue(CullFinishWording.deleteFooter(rawPairs: 2).hasSuffix(" A RAW + JPEG shot is deleted whole."))
    }

    func testCardRowsAreSingularAndFormatted() {
        XCTAssertEqual(CullFinishWording.importTitle(kept: 1), "Import 1 Kept Photo to Photos")
        XCTAssertEqual(CullFinishWording.importTitle(kept: 1_500), "Import 1,500 Kept Photos to Photos")
        XCTAssertEqual(CullFinishWording.copyTitle(kept: 2), "Copy 2 Kept Photos to This App")
    }

    // MARK: Review sources (Similar Photos)

    func testSourceTotalsCountEveryDecision() {
        let totals = CullFinishWording.sourceTotals([.keep, .reject, .reject, .undecided, .keep, .undecided, .undecided])
        XCTAssertEqual(totals, CullFinishWording.SourceTotals(kept: 2, rejected: 2, notReviewed: 3))
        XCTAssertEqual(CullFinishWording.sourceTotals([]), CullFinishWording.SourceTotals())
    }

    func testSourceFinishIsDisabledUntilSomethingIsMarked() {
        let none = CullFinishWording.sourceTotals([.undecided, .undecided])
        XCTAssertEqual(CullFinishWording.buttonState(kept: none.kept, rejected: none.rejected), .disabled)
        XCTAssertTrue(CullFinishWording.isEmpty(kept: none.kept, rejected: none.rejected))
        let some = CullFinishWording.sourceTotals([.keep, .undecided])
        XCTAssertEqual(CullFinishWording.buttonState(kept: some.kept, rejected: some.rejected), .prominent)
    }

    func testSourceWordingNeverPromisesADelete() {
        XCTAssertEqual(CullFinishWording.sourceLead(rejected: 3), "Add your rejects to an album in Photos.")
        XCTAssertEqual(CullFinishWording.sourceLead(rejected: 0), "You rejected no photos, so there is nothing to add to an album.")
        XCTAssertTrue(CullFinishWording.sourceUntouched.hasSuffix("Nothing is deleted."))
        for text in [CullFinishWording.sourceEmptyMessage, CullFinishWording.sourceLead(rejected: 1), CullFinishWording.sourceLead(rejected: 0)] {
            XCTAssertFalse(text.lowercased().contains("delete"), text)
        }
    }

    func testSourceAddTitleNamesTheAlbum() {
        XCTAssertEqual(CullFinishWording.addRejectsTitle(rejected: 1, album: "Review Album"), "Add 1 Reject to \u{201C}Review Album\u{201D}")
        XCTAssertEqual(CullFinishWording.addRejectsTitle(rejected: 1_204, album: "Review Album"), "Add 1,204 Rejects to \u{201C}Review Album\u{201D}")
    }

    // MARK: Camera chooser card

    func testTheCameraHeadline() {
        XCTAssertEqual(CullCameraWording.headline(photos: 2_000, cameras: 2), "These 2,000 photos come from 2 cameras")
        XCTAssertEqual(CullCameraWording.headline(photos: 5, cameras: 1), "These 5 photos come from 1 camera")
        XCTAssertEqual(CullCameraWording.headline(photos: 1, cameras: 1), "This photo comes from 1 camera")
    }

    func testTheCameraCardCounts() {
        XCTAssertEqual(CullCameraWording.analyzeTitle(photos: 2_000), "Analyze 2,000 Photos")
        XCTAssertEqual(CullCameraWording.analyzeTitle(photos: 1), "Analyze 1 Photo")
        XCTAssertEqual(CullCameraWording.cameraRow(name: "OM-3", count: 1_204), "OM-3 (1,204)")
        XCTAssertEqual(CullCameraWording.chipAccessibilityLabel(title: "OM-3", count: 1), "OM-3, 1 photo")
        XCTAssertEqual(CullCameraWording.chipAccessibilityLabel(title: "All cameras", count: 2_000), "All cameras, 2,000 photos")
    }
}
