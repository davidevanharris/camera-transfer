import XCTest
@testable import CameraTransfer

/// Round three, item B: after an import the button is Done, reviewing the photos just added is the
/// second choice, and videos are never called photos.
final class ImportDoneWordingTests: XCTestCase {
    private func done(added: Int, videos: Int = 0, rawPending: Int = 0) -> ImportStatusInput {
        var input = ImportStatusInput(cardName: "Card A")
        input.stage = .ended
        input.total = added
        input.added = added
        input.newlyAdded = added - rawPending
        input.newlyAddedVideos = videos
        input.rawCheckPending = rawPending
        return input
    }

    func testDoneIsTheButtonAndReviewIsSecond() throws {
        let block = try XCTUnwrap(ImportStatusWording.block(done(added: 732)))
        XCTAssertEqual(block.status, .done)
        XCTAssertEqual(block.button, .done)
        XCTAssertFalse(ImportSlotAction.done.isSecondary, "Done is the primary button of a finished import")
        XCTAssertEqual(block.secondaryButton, .review(photos: 732))
        XCTAssertEqual(ImportSlotAction.review(photos: 732).label, "Review 732 Photos")
        XCTAssertEqual(ImportSlotAction.review(photos: 1).label, "Review 1 Photo")
    }

    func testVideosAreCountedAsVideos() throws {
        let mixed = try XCTUnwrap(ImportStatusWording.block(done(added: 52, videos: 12)))
        XCTAssertEqual(mixed.title, "40 photos and 12 videos added")
        XCTAssertEqual(mixed.secondaryButton, .review(photos: 40), "only photos are reviewed")

        let videosOnly = try XCTUnwrap(ImportStatusWording.block(done(added: 3, videos: 3)))
        XCTAssertEqual(videosOnly.title, "3 videos added")
        XCTAssertEqual(videosOnly.button, .done)
        XCTAssertNil(videosOnly.secondaryButton, "no review button for a video-only import")
    }

    func testPendingRAWCheckComesBeforeReview() throws {
        let block = try XCTUnwrap(ImportStatusWording.block(done(added: 10, rawPending: 2)))
        XCTAssertEqual(block.button, .done)
        XCTAssertEqual(block.secondaryButton, .checkRAWs(pairs: 2))
    }

    func testNotificationCountsVideos() {
        XCTAssertEqual(CardRemovalWording.doneNotification(added: 52, videos: 12, verdict: .keep(1)),
                       "40 photos and 12 videos added to Photos. Keep the card: 1 photo is only on it.")
        XCTAssertEqual(CardRemovalWording.doneNotification(added: 2, videos: 2, verdict: .safe),
                       "2 videos added to Photos. " + CardRemovalWording.copiedLine)
    }

    func testImportButtonsNameVideos() {
        XCTAssertEqual(ImportButtonWording.label(verb: "Import", count: 46, videos: 6, more: false), "Import 40 Photos and 6 Videos")
        XCTAssertEqual(ImportButtonWording.label(verb: "Queue", count: 2, videos: 2, more: true), "Queue 2 Videos\u{2026}")
        XCTAssertEqual(ImportButtonWording.label(verb: "Import", count: 46, more: false), "Import 46 Photos")
        XCTAssertEqual(ImportRootAction.choose(isImporting: false, resumable: nil, newPhotos: 46, newVideos: 6)?.label,
                       "Import 40 Photos and 6 Videos")
        XCTAssertEqual(ImportRootAction.choose(isImporting: false, resumable: nil, newPhotos: 1, newVideos: 1)?.label, "Import 1 Video")
    }

    @MainActor
    func testReviewWithoutReadAccessOpensTheCullTabInstead() {
        XCTAssertNil(ImportReview.session(assetIDs: ["a"], canRead: false), "add-only access cannot show the photos")
        XCTAssertNil(ImportReview.session(assetIDs: [], canRead: true))
    }
}
