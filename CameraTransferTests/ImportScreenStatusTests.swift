import XCTest
@testable import CameraTransfer

/// What the Import screen says: one status at a time, never a success for a run that added
/// nothing, Resume that never silently skips, and honest empty and failed listings.
final class ImportScreenStatusTests: XCTestCase {
    // MARK: One status at a time

    func testRunningImportIsTheOnlyStatus() {
        let input = ImportTopStatus.Input(isImporting: true, hasResult: true, unfinishedForOpenCard: true, hasQueue: true,
                                          otherUnfinished: 2, hasMessage: true, hasClockWarning: true)
        XCTAssertEqual(ImportTopStatus.choose(input), .running)
    }

    func testStatusPriority() {
        XCTAssertEqual(ImportTopStatus.choose(.init(hasResult: true, unfinishedForOpenCard: true, hasMessage: true)), .result)
        XCTAssertEqual(ImportTopStatus.choose(.init(unfinishedForOpenCard: true, otherUnfinished: 1, hasMessage: true)), .unfinished,
                       "the unfinished import of the open card is said once, not again as a message")
        XCTAssertEqual(ImportTopStatus.choose(.init(hasQueue: true, otherUnfinished: 1)), .queue)
        XCTAssertEqual(ImportTopStatus.choose(.init(otherUnfinished: 1, hasMessage: true)), .otherUnfinished)
        XCTAssertEqual(ImportTopStatus.choose(.init(hasMessage: true, hasClockWarning: true)), .message)
        XCTAssertEqual(ImportTopStatus.choose(.init(hasClockWarning: true)), .clockWarning)
        XCTAssertEqual(ImportTopStatus.choose(.init()), .none)
    }

    // MARK: Results: nothing added is never a success

    func testNothingAddedWhileItemsAreStillToDoIsNotASuccess() {
        let status = ImportResultWording.status(ImportRunSummary(), stillToDo: 217, cardConnected: true)
        XCTAssertNotEqual(status.tone, .success)
        XCTAssertFalse(status.showsDestination, "no \"0 went to: Photos\"")
        XCTAssertTrue(status.title.hasPrefix("Nothing was added"), status.title)
        XCTAssertTrue(status.title.contains("217 photos"), status.title)
        XCTAssertTrue(status.next?.contains("Read the card again") == true, status.next ?? "")
    }

    func testNothingAddedCardNotConnectedSaysToConnectIt() {
        let status = ImportResultWording.status(ImportRunSummary(), stillToDo: 3, cardConnected: false)
        XCTAssertEqual(status.tone, .warning)
        XCTAssertEqual(status.next, "Connect the card, then tap Resume.")
    }

    func testStoppedBeforeAnythingWasAdded() {
        var summary = ImportRunSummary()
        summary.stopReason = .userStopped
        let status = ImportResultWording.status(summary, stillToDo: 40, cardConnected: true)
        XCTAssertEqual(status.tone, .warning)
        XCTAssertEqual(status.title, "You stopped the import before anything was added.")
        XCTAssertEqual(status.next, "40 photos still to import. Tap Resume to import them.")
        XCTAssertFalse(status.showsDestination)
    }

    func testDisconnectedBeforeAnythingWasAdded() {
        var summary = ImportRunSummary()
        summary.stopReason = .sourceDisconnected
        let status = ImportResultWording.status(summary, stillToDo: 5, cardConnected: false)
        XCTAssertEqual(status.title, "The card was disconnected before anything was added.")
        XCTAssertEqual(status.next, "5 photos still to import. Connect the card, then tap Resume.")
    }

    func testEverythingAlreadyImportedIsNeutral() {
        var summary = ImportRunSummary()
        summary.skippedAlreadyImported = 12
        let status = ImportResultWording.status(summary, stillToDo: 0, cardConnected: true)
        XCTAssertEqual(status.tone, .neutral)
        XCTAssertEqual(status.title, "Nothing new to import: 12 photos were already imported.")
        XCTAssertFalse(status.showsDestination)
    }

    func testNothingFoundIsNeutral() {
        let status = ImportResultWording.status(ImportRunSummary(), stillToDo: 0, cardConnected: true)
        XCTAssertEqual(status.tone, .neutral)
        XCTAssertEqual(status.title, "Nothing new to import.")
    }

    func testAllFailedSaysTryAgain() {
        var summary = ImportRunSummary()
        summary.failed = [ImportFailure(unitID: "A", name: "A.JPG", reason: "Read error")]
        let status = ImportResultWording.status(summary, stillToDo: 0, cardConnected: true)
        XCTAssertEqual(status.tone, .warning)
        XCTAssertEqual(status.title, "Nothing was added: 1 photo could not be imported.")
        XCTAssertEqual(status.next, "See why below, then tap Try Again.")
    }

    func testLeftOnTheCardWithoutIt() {
        var summary = ImportRunSummary()
        summary.leftOnCard = 2
        let status = ImportResultWording.status(summary, stillToDo: 2, cardConnected: false)
        XCTAssertEqual(status.title, "Nothing was added: 2 photos are still on the card.")
        XCTAssertEqual(status.next, "Connect the card, then tap Resume.")
    }

    func testUnlistedItemsWithTheCardConnectedAreNotCalledADisconnection() {
        var summary = ImportRunSummary()
        summary.leftOnCard = 4
        summary.stopReason = .sourceDisconnected  // what the engine reports for `unlistedStayOnCard`
        XCTAssertFalse(summary.isSuccess)
        let status = ImportResultWording.status(summary, stillToDo: 4, cardConnected: true)
        XCTAssertEqual(status.tone, .warning)
        XCTAssertEqual(status.title, "Nothing was added: the card doesn\u{2019}t show the 4 photos still to import.")
        let away = ImportResultWording.status(summary, stillToDo: 4, cardConnected: false)
        XCTAssertEqual(away.title, "The card was disconnected before anything was added.")
    }

    func testRealImportIsASuccessWithItsDestination() {
        var summary = ImportRunSummary()
        summary.imported = 5
        summary.importedFiles = 5
        let status = ImportResultWording.status(summary, stillToDo: 0, cardConnected: true)
        XCTAssertEqual(status.tone, .success)
        XCTAssertTrue(status.showsDestination)
        XCTAssertEqual(status.title, "5 imported.")
        XCTAssertNil(status.next)
    }

    func testPartialImportWithItemsLeftIsAWarning() {
        var summary = ImportRunSummary()
        summary.imported = 5
        summary.importedFiles = 5
        summary.stopReason = .userStopped
        let status = ImportResultWording.status(summary, stillToDo: 10, cardConnected: false)
        XCTAssertEqual(status.tone, .warning)
        XCTAssertTrue(status.showsDestination)
        XCTAssertEqual(status.next, "10 photos still to import. Connect the card, then tap Resume.")
    }

    // MARK: Resume

    func testResumePlanCountsWhatTheCardShows() {
        let plan = ImportResumePlan.make(remaining: ["A", "B", "C"], available: ["A", "X"])
        XCTAssertEqual(plan, ImportResumePlan(runnable: 1, missing: 2))
        XCTAssertEqual(plan.action(isScanning: false, sourceName: "OM SYSTEM"), .run,
                       "what can be done is done; the rest stays to do")
        XCTAssertEqual(plan.action(isScanning: true, sourceName: "OM SYSTEM"), .waitForListing)
    }

    func testResumeNeverRunsWithNothingToDo() {
        let plan = ImportResumePlan.make(remaining: ["A", "B"], available: [])
        guard case .refuse(let reason) = plan.action(isScanning: false, sourceName: "OM SYSTEM") else {
            return XCTFail("a run that can add nothing must not start")
        }
        XCTAssertTrue(reason.hasPrefix("OM SYSTEM doesn\u{2019}t show the 2 photos still to import."), reason)
        XCTAssertEqual(ImportResumePlan.make(remaining: [], available: []).action(isScanning: false, sourceName: "X"), .run)
    }

    func testUnfinishedWordingWhenTheCardIsConnected() {
        let state = session(remaining: 217)
        let connected = ImportSessionWording.interruptedMessage(state, cardConnected: true)
        XCTAssertEqual(connected, "The import from OM SYSTEM is unfinished. 217 photos are still on the card. Tap Resume to import them.")
        XCTAssertFalse(connected.contains("Connect"), "never \"connect it\" while it is connected")
        let away = ImportSessionWording.interruptedMessage(state)
        XCTAssertEqual(away, "The import from OM SYSTEM is unfinished. 217 photos are still on the card. Connect the card, then tap Resume.")
        XCTAssertFalse(away.contains("still need"))
        XCTAssertTrue(ImportSessionWording.interruptedMessage(session(remaining: 1)).contains("1 photo is still on the card"))
    }

    // MARK: Empty and failed listings

    func testListingThatFailedSaysSoWithTryAgain() {
        let status = ImportEmptyWording.status(sourceName: "OM SYSTEM", listFailure: "The card did not answer.", found: 0, expectedOnCard: 217)
        XCTAssertEqual(status.title, "Couldn\u{2019}t read OM SYSTEM")
        XCTAssertEqual(status.action, .readAgain)
        XCTAssertTrue(status.message?.hasPrefix("The card did not answer.") == true)
    }

    func testEmptyListingWithAnUnfinishedImportIsNotNoPhotosHere() {
        let status = ImportEmptyWording.status(sourceName: "OM SYSTEM", listFailure: nil, found: 0, expectedOnCard: 217)
        XCTAssertEqual(status.title, "OM SYSTEM shows no photos")
        XCTAssertTrue(status.message?.contains("expects 217 photos") == true)
        XCTAssertEqual(status.action, .readAgain)
    }

    func testEmptyCardAndEverythingImported() {
        XCTAssertEqual(ImportEmptyWording.status(sourceName: "SD", listFailure: nil, found: 0, expectedOnCard: 0).title,
                       "No photos or videos found")
        XCTAssertEqual(ImportEmptyWording.status(sourceName: "SD", listFailure: nil, found: 0, expectedOnCard: 0).action, .readAgain)
        let imported = ImportEmptyWording.status(sourceName: "SD", listFailure: nil, found: 40, expectedOnCard: 0)
        XCTAssertEqual(imported.title, "Nothing new to import")
        XCTAssertEqual(imported.action, .showImportedBefore)
    }

    func testListingLineNeverSaysZeroFilesWhileTheCatalogueStarts() {
        XCTAssertEqual(ImportListingWording.line(sourceName: "OM SYSTEM", count: 0), "Reading OM SYSTEM\u{2026}")
        XCTAssertEqual(ImportListingWording.line(sourceName: "OM SYSTEM", count: -40), "Reading OM SYSTEM\u{2026} 40%")
        XCTAssertEqual(ImportListingWording.line(sourceName: "OM SYSTEM", count: 12), "Reading OM SYSTEM\u{2026} 12 files")
    }

    // MARK: Pinned progress and the Import button

    func testPinnedTitleIsShort() {
        XCTAssertEqual(ImportPinnedWording.title(cardFinished: true, done: 298, total: 731), "Adding to Photos, 298 of 731")
        XCTAssertEqual(ImportPinnedWording.title(cardFinished: false, done: 900, total: 731), "Importing, 731 of 731")
        XCTAssertEqual(ImportPinnedWording.timeLine(nil), "Working out the time left\u{2026}")
        XCTAssertEqual(ImportPinnedWording.timeLine(ImportETA(overallLine: "About 14 min left")), "About 14 min left")
    }

    func testDisabledImportButtonSaysWhy() {
        XCTAssertEqual(ImportButtonWording.blockedReason(isImporting: true, wouldQueue: false, isScanning: false, nothingShown: false)?.label,
                       "Importing\u{2026}")
        XCTAssertNil(ImportButtonWording.blockedReason(isImporting: true, wouldQueue: true, isScanning: false, nothingShown: false),
                     "queueing another card stays possible")
        XCTAssertEqual(ImportButtonWording.blockedReason(isImporting: false, wouldQueue: false, isScanning: true, nothingShown: false)?.label,
                       "Reading Card\u{2026}")
        XCTAssertEqual(ImportButtonWording.blockedReason(isImporting: false, wouldQueue: false, isScanning: false, nothingShown: true)?.label,
                       "Nothing to Import")
        XCTAssertNil(ImportButtonWording.blockedReason(isImporting: false, wouldQueue: false, isScanning: false, nothingShown: false))
    }

    // MARK: The importer

    @MainActor
    func testResumeWithACardThatShowsNoneOfTheItemsDoesNotRun() async {
        let model = ImporterModel()
        model.useExtraSource(InMemoryImportSource(id: "card", displayName: "OM SYSTEM", items: [], files: [:]))
        await waitForListing(model)
        XCTAssertNil(model.message, "an empty card is said by the grid, not by a second banner")
        XCTAssertNil(model.listFailure)
        var state = session(remaining: 3)
        state.header.sourceID = "card"
        model.resume(state)
        XCTAssertFalse(model.isImporting, "never a run that ends as \"0 imported\"")
        XCTAssertNil(model.summary)
        XCTAssertTrue(model.resumeNote?.contains("doesn\u{2019}t show the 3 photos") == true, model.resumeNote ?? "")
        XCTAssertEqual(model.pendingResume?.header.sessionID, state.header.sessionID, "Resume stays offered")
    }

    @MainActor
    func testUnreadableCardIsNotShownAsNotConnected() async {
        let model = ImporterModel()
        model.useExtraSource(SampleScanSource(mode: .fails))
        await waitForListing(model)
        XCTAssertNotNil(model.listFailure)
        XCTAssertEqual(model.phase, .browsing, "the card is connected: never the \"Not connected\" screen")
        XCTAssertNil(model.message)
    }

    // MARK: Helpers

    @MainActor
    private func waitForListing(_ model: ImporterModel) async {
        for _ in 0..<200 where model.isScanning {
            try? await Task.sleep(nanoseconds: 20_000_000)
        }
        XCTAssertFalse(model.isScanning)
    }

    private func session(remaining: Int) -> ImportSessionState {
        let ids = (0..<remaining).map { "DCIM/100OMSYS/P\($0).ORF" }
        let header = ImportSessionState.Header(sessionID: "s-\(remaining)", sourceID: "om", sourceName: "OM SYSTEM", options: ImportOptions(),
                                               units: ids.map { [$0] }, unitNames: ids, startedAt: Date(timeIntervalSince1970: 0))
        return ImportSessionState(header: header)
    }
}
