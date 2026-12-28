import XCTest
@testable import CameraTransfer

/// Phone landscape and iPad layout decisions added after the side-rail redesign (`CompactHeightLayout`).
final class LandscapeLayoutTests: XCTestCase {
    // MARK: Tab bar on pushed Import pages

    func testTabBarStepsAsideOnlyOnAPhoneOnItsSide() {
        // iPhone 17 Pro on its side: compact width and height.
        XCTAssertTrue(CompactHeightLayout.hidesTabBarOnPushedPage(compactHeight: true, compactWidth: true))
        // Portrait phone: the tab bar stays.
        XCTAssertFalse(CompactHeightLayout.hidesTabBarOnPushedPage(compactHeight: false, compactWidth: true))
        // Pro Max on its side (regular width, the list beside the page) and iPad: the tab bar stays.
        XCTAssertFalse(CompactHeightLayout.hidesTabBarOnPushedPage(compactHeight: true, compactWidth: false))
        XCTAssertFalse(CompactHeightLayout.hidesTabBarOnPushedPage(compactHeight: false, compactWidth: false))
    }

    // MARK: Sheets with a photo over their settings

    func testSheetPreviewTakesLessThanHalfOfAPhoneOnItsSide() {
        let width = CompactHeightLayout.sheetPreviewWidth(containerWidth: 874)
        XCTAssertEqual(width, 393)
        XCTAssertLessThanOrEqual(width, 874 / 2)
        // The smallest phone on its side keeps the minimum, still at most half.
        XCTAssertEqual(CompactHeightLayout.sheetPreviewWidth(containerWidth: 667), 300)
        XCTAssertEqual(CompactHeightLayout.sheetPreviewWidth(containerWidth: 400), 200)
        XCTAssertEqual(CompactHeightLayout.sheetPreviewWidth(containerWidth: 0), 0)
    }

    func testSheetPreviewBesideGivesTheBurstVideoPreviewMoreRoom() {
        // Before: a 220 point preview stacked over the settings, full width, in a 350 point tall sheet.
        let stacked = CompactHeightLayout.fitted(boxWidth: 874, boxHeight: 220, aspect: 1.5)
        let beside = CompactHeightLayout.fitted(boxWidth: CompactHeightLayout.sheetPreviewWidth(containerWidth: 874),
                                                boxHeight: 350, aspect: 1.5)
        XCTAssertGreaterThan(beside.width * beside.height, stacked.width * stacked.height)
    }

    // MARK: Import on a portrait iPad

    func testPortraitIPadWithTheListBesideTheCardPinsTheStatusInsteadOfAColumn() {
        // iPad Air 11 portrait, the Import list open beside the card: about 520 points for the card. A 320 point
        // status column left the photos a strip two thumbnails wide.
        let narrow = ImportScreenLayout.make(width: 520, regularWidth: true, short: false, accessibilityText: false,
                                             hasStatus: true, hasPhotos: true)
        XCTAssertEqual(narrow.status, .pinnedTop)
        XCTAssertTrue(narrow.buttonInBottomSlot)
        // Wide enough for both (landscape iPad, a 13-inch iPad in portrait): the column stays.
        let wide = ImportScreenLayout.make(width: 712, regularWidth: true, short: false, accessibilityText: false,
                                           hasStatus: true, hasPhotos: true)
        XCTAssertEqual(wide.status, .sideColumn)
        // A phone on its side keeps its column at any width it has.
        let phone = ImportScreenLayout.make(width: 600, regularWidth: false, short: true, accessibilityText: false,
                                            hasStatus: true, hasPhotos: true)
        XCTAssertEqual(phone.status, .sideColumn)
        // Before the width is known, nothing changes.
        let unknown = ImportScreenLayout.make(width: 0, regularWidth: true, short: false, accessibilityText: false,
                                              hasStatus: true, hasPhotos: true)
        XCTAssertEqual(unknown.status, .sideColumn)
    }

    // MARK: A cull's list of bursts

    func testCullListActionsGoInTheTopBarOnlyOnAPhoneOnItsSide() {
        XCTAssertTrue(CompactHeightLayout.cullListActionsInTopBar(compactHeight: true))
        XCTAssertFalse(CompactHeightLayout.cullListActionsInTopBar(compactHeight: false))
    }

    // MARK: Photos Near This One

    func testNearbyToolsStandInAColumnOnlyOnAPhoneOnItsSide() {
        XCTAssertTrue(CompactHeightLayout.nearbyToolsInColumn(compactHeight: true))
        XCTAssertFalse(CompactHeightLayout.nearbyToolsInColumn(compactHeight: false))
    }

    // MARK: Photo editor rail

    func testEditorRailHistogramIsShorterOnAPhoneOnItsSide() {
        XCTAssertEqual(CompactHeightLayout.inspectorHistogramHeight(compactHeight: false), 110)
        // A rail about 330 points tall: the histogram takes under a fifth of it.
        XCTAssertLessThan(CompactHeightLayout.inspectorHistogramHeight(compactHeight: true), 330 / 5)
    }

    // MARK: Compare 2 chips

    func testCompareChipDropsItsWordInAPhonesLandscapePane() {
        // A phone on its side: (874 - 297 rail) / 2 ≈ 288 points a pane, less the chip's insets.
        XCTAssertFalse(CompactHeightLayout.compareChipShowsDecisionWord(paneWidth: 272, hasSteps: true))
        // Pane A has no Previous / Next: its word still fits.
        XCTAssertTrue(CompactHeightLayout.compareChipShowsDecisionWord(paneWidth: 272, hasSteps: false))
        // An iPad pane, and a portrait phone's full-width stacked panes, keep the word.
        XCTAssertTrue(CompactHeightLayout.compareChipShowsDecisionWord(paneWidth: 580, hasSteps: true))
        XCTAssertTrue(CompactHeightLayout.compareChipShowsDecisionWord(paneWidth: 386, hasSteps: true))
    }

    // MARK: Second pass

    func testBurstListGetsABottomMarginOnlyWithoutItsBottomBar() {
        XCTAssertEqual(CompactHeightLayout.cullListBottomMargin(actionsInTopBar: true), 56)
        XCTAssertEqual(CompactHeightLayout.cullListBottomMargin(actionsInTopBar: false), 0)
    }

    func testActivityRingMovesIntoTheSideMarginOnlyWhereThereIsOne() {
        // iPhone 17 Pro on its side: 62 points beside the edge.
        XCTAssertTrue(CompactHeightLayout.activityRingInSideMargin(compactHeight: true, trailingSafeArea: 62))
        // iPhone SE on its side: no margin.
        XCTAssertFalse(CompactHeightLayout.activityRingInSideMargin(compactHeight: true, trailingSafeArea: 0))
        // Upright: the ring stays where it was.
        XCTAssertFalse(CompactHeightLayout.activityRingInSideMargin(compactHeight: false, trailingSafeArea: 62))
    }

    func testStoryPlayerColumnFillsTheHeightButLeavesTheToolsAColumn() {
        // iPhone 17 Pro on its side: about 842 by 300 under the bar. 16:9 over 248 points is 441 wide.
        XCTAssertEqual(CompactHeightLayout.storyPlayerColumnWidth(containerWidth: 842, height: 300), 248 * 16 / 9, accuracy: 0.01)
        // Taller: capped at 58% of the width.
        XCTAssertEqual(CompactHeightLayout.storyPlayerColumnWidth(containerWidth: 842, height: 600), 842 * 0.58, accuracy: 0.01)
        XCTAssertEqual(CompactHeightLayout.storyPlayerColumnWidth(containerWidth: 842, height: 20), 0)
    }

    func testPhotoEditorToolColumnNarrowsOnAnUprightIPad() {
        XCTAssertEqual(CompactHeightLayout.photoEditorInspectorWidth(workspaceWidth: 820, workspaceHeight: 1100, accessibilitySize: false), 280)
        XCTAssertEqual(CompactHeightLayout.photoEditorInspectorWidth(workspaceWidth: 1180, workspaceHeight: 760, accessibilitySize: false), 340)
        XCTAssertEqual(CompactHeightLayout.photoEditorInspectorWidth(workspaceWidth: 820, workspaceHeight: 1100, accessibilitySize: true), 360)
        XCTAssertEqual(CompactHeightLayout.photoEditorInspectorWidth(workspaceWidth: 1180, workspaceHeight: 760, accessibilitySize: true), 420)
    }

    func testStoryEditorSideBySideOnPhonesAndIPadsOnTheirSide() {
        XCTAssertTrue(CompactHeightLayout.storyEditorSideBySide(compactHeight: true, width: 874, height: 360))
        XCTAssertTrue(CompactHeightLayout.storyEditorSideBySide(compactHeight: false, width: 1180, height: 760))
        XCTAssertFalse(CompactHeightLayout.storyEditorSideBySide(compactHeight: false, width: 820, height: 1100))
        XCTAssertFalse(CompactHeightLayout.storyEditorSideBySide(compactHeight: false, width: 402, height: 780))
    }
}
