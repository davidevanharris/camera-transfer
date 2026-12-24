import XCTest
@testable import CameraTransfer

/// "Review Bursts" on the import's Done notification: identifiers, when the button is offered, and the
/// route a tap takes. Synthetic sessions only.
final class ImportReviewNotificationTests: XCTestCase {

    private let base = Date(timeIntervalSince1970: 1_700_000_000)

    /// One unit per file name, each with a capture time `seconds` after `base`; done units get an asset.
    private func session(_ names: [String], seconds: [Double?], done: Set<Int>? = nil, id: String = "s1") -> ImportSessionState {
        let units = names.map { [$0] }
        let header = ImportSessionState.Header(sessionID: id, sourceID: "card", sourceName: "CARD_A", options: ImportOptions(),
                                               units: units, unitNames: names, startedAt: base,
                                               unitCaptureDates: seconds.map { $0.map { base.addingTimeInterval($0) } })
        var state = ImportSessionState(header: header)
        for (index, name) in names.enumerated() where done?.contains(index) ?? true {
            state.apply(.init(unitID: name, status: .done(assetIdentifier: "asset-\(index)")))
        }
        return state
    }

    // MARK: Identifiers

    func testIdentifiersAndTitle() {
        XCTAssertEqual(ImportReviewNotification.actionTitle, "Review Bursts")
        XCTAssertFalse(ImportReviewNotification.categoryID.isEmpty)
        XCTAssertNotEqual(ImportReviewNotification.categoryID, ImportReviewNotification.reviewActionID)
        XCTAssertNotEqual(ImportReviewNotification.categoryID, NightReminder.identifier)
    }

    // MARK: Offer

    func testDoneImportWithABurstOffersTheButtonWithEveryAddedPhoto() throws {
        // Three frames in one second, then a lone frame a minute later.
        let state = session(["P1010001.JPG", "P1010002.JPG", "P1010003.JPG", "P1010010.JPG"], seconds: [0, 0, 1, 60])
        let offer = try XCTUnwrap(ImportReviewNotification.offer(state: state, isDone: true))
        XCTAssertEqual(offer.sessionID, "s1")
        XCTAssertEqual(offer.assetIDs, ["asset-0", "asset-1", "asset-2", "asset-3"])
        XCTAssertEqual(offer.burstCount, 1)
    }

    func testImportWithoutBurstsHasNoButton() {
        let state = session(["P1010001.JPG", "P1010002.JPG", "P1010003.JPG"], seconds: [0, 120, 600])
        XCTAssertNil(ImportReviewNotification.offer(state: state, isDone: true))
    }

    func testOnlyDoneImportsHaveTheButton() {
        let state = session(["P1010001.JPG", "P1010002.JPG"], seconds: [0, 0])
        XCTAssertNil(ImportReviewNotification.offer(state: state, isDone: false))
    }

    func testNothingInPhotosHasNoButton() {
        let state = session(["P1010001.JPG", "P1010002.JPG"], seconds: [0, 0], done: [])
        XCTAssertNil(ImportReviewNotification.offer(state: state, isDone: true))
    }

    func testVideosNeverMakeABurst() {
        let state = session(["C0001.MP4", "C0002.MP4"], seconds: [0, 0])
        XCTAssertNil(ImportReviewNotification.offer(state: state, isDone: true))
    }

    func testFramesWithoutCaptureTimesNeverMakeABurst() {
        let state = session(["P1010001.JPG", "P1010002.JPG"], seconds: [nil, nil])
        XCTAssertNil(ImportReviewNotification.offer(state: state, isDone: true))
    }

    func testOnlyAddedPhotosAreOffered() throws {
        let state = session(["P1010001.JPG", "P1010002.JPG", "P1010003.JPG"], seconds: [0, 0, 1], done: [0, 1])
        let offer = try XCTUnwrap(ImportReviewNotification.offer(state: state, isDone: true))
        XCTAssertEqual(offer.assetIDs, ["asset-0", "asset-1"])
    }

    func testBurstCountCountsSeparateRuns() {
        let frames = [0.0, 0.2, 0.4, 30, 30.2, 90].enumerated().map { index, time in
            BurstFrame(id: CullContentID(rawValue: "f\(index)"), time: time)
        }
        XCTAssertEqual(ImportReviewNotification.burstCount(frames), 2)
    }

    // MARK: Route

    private let review = ImportReviewNotification.reviewActionID
    private let category = ImportReviewNotification.categoryID
    private let key = ImportReviewNotification.sessionKey

    func testReviewButtonRoutesToItsImport() {
        XCTAssertEqual(ImportReviewNotification.route(actionIdentifier: review, categoryIdentifier: category, userInfo: [key: "s1"]),
                       .reviewBursts(sessionID: "s1"))
    }

    func testPlainTapAndDismissBehaveAsBefore() {
        // UNNotificationDefaultActionIdentifier and UNNotificationDismissActionIdentifier.
        for action in ["com.apple.UNNotificationDefaultActionIdentifier", "com.apple.UNNotificationDismissActionIdentifier"] {
            XCTAssertNil(ImportReviewNotification.route(actionIdentifier: action, categoryIdentifier: category, userInfo: [key: "s1"]))
        }
    }

    func testOtherNotificationsAndMissingSessionAreNotRouted() {
        XCTAssertNil(ImportReviewNotification.route(actionIdentifier: review, categoryIdentifier: "", userInfo: [key: "s1"]))
        XCTAssertNil(ImportReviewNotification.route(actionIdentifier: review, categoryIdentifier: category, userInfo: [:]))
        XCTAssertNil(ImportReviewNotification.route(actionIdentifier: review, categoryIdentifier: category, userInfo: [key: ""]))
    }

    func testAssetsComeFromTheKeptOfferOfThatImportOnly() {
        let offer = ImportReviewNotification.Offer(sessionID: "s1", assetIDs: ["a", "b"], burstCount: 1)
        XCTAssertEqual(ImportReviewNotification.assetIDs(for: .reviewBursts(sessionID: "s1"), offer: offer), ["a", "b"])
        XCTAssertNil(ImportReviewNotification.assetIDs(for: .reviewBursts(sessionID: "s2"), offer: offer),
                     "a newer import replaced the offer: the Cull tab opens instead")
        XCTAssertNil(ImportReviewNotification.assetIDs(for: .reviewBursts(sessionID: "s1"), offer: nil))
    }

    func testOfferSurvivesEncoding() throws {
        let offer = ImportReviewNotification.Offer(sessionID: "s1", assetIDs: ["a"], burstCount: 3)
        let decoded = try JSONDecoder().decode(ImportReviewNotification.Offer.self, from: JSONEncoder().encode(offer))
        XCTAssertEqual(decoded, offer)
    }
}
