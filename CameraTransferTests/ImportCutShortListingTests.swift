import XCTest
@testable import CameraTransfer

/// A camera whose list of files was cut short (it came back slowly after the app was away) is not a card
/// that "no longer shows these photos": the import screen must not say they were not found, or that the
/// card may have been formatted.
@MainActor
final class ImportCutShortListingTests: XCTestCase {
    private func session(sourceID: String) -> ImportSessionState {
        let ids = ["DCIM/100MSDCF/DSC00001.ARW", "DCIM/100MSDCF/DSC00002.ARW"]
        let header = ImportSessionState.Header(sessionID: "cut-short", sourceID: sourceID, sourceName: "CARD_A",
                                               options: ImportOptions(), units: ids.map { [$0] }, unitNames: ids,
                                               startedAt: Date(timeIntervalSince1970: 0), sourceVolume: nil, unitBytes: [10, 10])
        return ImportSessionState(header: header)
    }

    func testACutShortListingIsNotACardThatShowsNoneOfThePhotos() async {
        let model = ImporterModel()
        let source = InMemoryImportSource(id: "card", displayName: "CARD_A", items: [], files: [:])
        source.incompleteListingPercent = 0
        model.useExtraSource(source)
        await model.untilIdle()
        let state = session(sourceID: "card")
        XCTAssertFalse(model.cardShowsNoneOf(state), "the list was cut short: nothing is known to be missing")
        model.pendingResume = state
        let input = model.statusInput
        XCTAssertNotEqual(input.pauseCause, .notListed)
        XCTAssertFalse(input.cardShowsNone)
        let block = ImportStatusWording.block(input)
        XCTAssertFalse(block?.title.contains("not found") ?? false, "\(String(describing: block?.title))")
        XCTAssertFalse(block?.sentences.contains(CardRemovalWording.cardShowsNone) ?? false)
    }

    func testACompleteListingThatShowsNoneStillSaysSo() async {
        let model = ImporterModel()
        let source = InMemoryImportSource(id: "card", displayName: "CARD_A", items: [], files: [:])
        model.useExtraSource(source)
        await model.untilIdle()
        XCTAssertTrue(model.cardShowsNoneOf(session(sourceID: "card")), "a card read to the end that lacks them")
    }
}
