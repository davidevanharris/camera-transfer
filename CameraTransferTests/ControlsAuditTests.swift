import SwiftUI
import XCTest
@testable import CameraTransfer

/// Menus and presentations that must not vanish while they are used: the decisions behind them as plain values.
@MainActor
final class ControlsAuditTests: XCTestCase {
    // MARK: Card screen's More menu

    func testRunningImportOffersCullAndEndButNeverDiscard() {
        var state = ImportMoreMenuState()
        state.isImporting = true
        state.canCullWhileImporting = true
        state.canEndImport = true
        state.hasUnfinishedImport = true
        state.hasSource = true
        XCTAssertEqual(state.firstSection, [.cullWhileImporting, .endImport])
    }

    func testRunningImportWithoutACullTabOffersOnlyEnd() {
        var state = ImportMoreMenuState()
        state.isImporting = true
        state.canEndImport = true
        XCTAssertEqual(state.firstSection, [.endImport])
    }

    func testAnUnfinishedImportAtRestOffersEndAndDiscard() {
        var state = ImportMoreMenuState()
        state.canEndImport = true
        state.hasUnfinishedImport = true
        state.hasSource = true
        XCTAssertEqual(state.firstSection, [.endImport, .discardUnfinished])
    }

    func testAnIdleCardOffersTheWaysToStart() {
        var state = ImportMoreMenuState()
        state.hasSource = true
        XCTAssertEqual(state.firstSection, [.selectPhotos, .importOptions, .cullBeforeImporting])
    }

    func testNothingOpenOffersNoImportItems() {
        XCTAssertEqual(ImportMoreMenuState().firstSection, [])
    }

    func testMenuStateChangesOnlyWhenWhatItOffersChanges() {
        var state = ImportMoreMenuState()
        state.hasSource = true
        let same = state
        XCTAssertEqual(state, same)
        var other = state
        other.notAddedCount = 3
        XCTAssertNotEqual(state, other)
    }

    // MARK: Activity controls

    func testOneControlThatAsksFirstIsAButtonNotAMenu() {
        XCTAssertEqual(ActivityControlsLayout.make(askFirst: []), .none)
        XCTAssertEqual(ActivityControlsLayout.make(askFirst: [.endImport]), .button(.endImport))
        XCTAssertEqual(ActivityControlsLayout.make(askFirst: [.endImport, .endImport]), .menu([.endImport, .endImport]))
    }

    func testEveryPillControlThatAsksFirstIsStillConfirmedByTheCaller() {
        // The pill never acts on End Import itself: it asks the caller, which shows the alert.
        var asked = 0
        let actions = ActivityImportActions(pause: {}, resume: {}, askToEnd: { asked += 1 })
        actions.perform(.endImport)
        XCTAssertEqual(asked, 1)
    }

    // MARK: StableMenu

    func testAStableMenuIsRebuiltOnlyWhenItsKeyChanges() {
        let first = StableMenu(key: "a") { Text("x") } label: { Text("y") }
        let again = StableMenu(key: "a") { Text("different content, same key") } label: { Text("y") }
        let changed = StableMenu(key: "b") { Text("x") } label: { Text("y") }
        XCTAssertEqual(first, again)
        XCTAssertNotEqual(first, changed)
    }

    // MARK: Presenting after a menu or sheet has gone

    func testPresentAfterMenuRunsOnceAndNotImmediately() async {
        var runs = 0
        presentAfterMenu { runs += 1 }
        XCTAssertEqual(runs, 0, "the menu is still closing")
        try? await Task.sleep(nanoseconds: MenuTiming.closeDelayNanoseconds + 400_000_000)
        XCTAssertEqual(runs, 1)
    }

    func testASheetNeedsLongerToLeaveThanAMenuNeedsToClose() {
        XCTAssertGreaterThan(SheetTiming.leaveDelayNanoseconds, MenuTiming.closeDelayNanoseconds)
    }

    // MARK: Entry destinations

    func testEntryDestinationsAreDistinct() {
        XCTAssertEqual(Set([CollectionsDestination.best, .print, .wildlife].map(\.id)).count, 3)
        XCTAssertEqual(Set([StoryEntryDestination.story, .search].map(\.id)).count, 2)
    }
}
