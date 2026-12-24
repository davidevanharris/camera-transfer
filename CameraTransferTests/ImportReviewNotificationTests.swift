import XCTest
import UserNotifications
@testable import CameraTransfer

/// "Review Bursts" on the import's Done notification: identifiers, when the button is offered, and the
/// route a tap takes. Synthetic sessions only.
final class ImportReviewNotificationTests: XCTestCase {

    private let base = Date(timeIntervalSince1970: 1_700_000_000)

    /// One unit per file name, each with a capture time `seconds` after `base`; done units get an asset.
    private func session(_ names: [String], seconds: [Double?], done: Set<Int>? = nil, id: String = "s1",
                         fileIDs: [String]? = nil) -> ImportSessionState {
        let ids = fileIDs ?? names
        let units = ids.map { [$0] }
        let header = ImportSessionState.Header(sessionID: id, sourceID: "card", sourceName: "CARD_A", options: ImportOptions(),
                                               units: units, unitNames: names, startedAt: base,
                                               unitCaptureDates: seconds.map { $0.map { base.addingTimeInterval($0) } })
        var state = ImportSessionState(header: header)
        for (index, unitID) in ids.enumerated() where done?.contains(index) ?? true {
            state.apply(.init(unitID: unitID, status: .done(assetIdentifier: "asset-\(index)")))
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
    // MARK: Offer: more cases

    func testDeviceFileIDsUseTheUnitNamesForKindAndCounter() throws {
        // A camera connected by cable lists files by its own numeric ids, not by file name.
        let state = session(["P1010001.JPG + P1010001.ORF", "P1010002.JPG + P1010002.ORF"], seconds: [0, 0.5],
                            fileIDs: ["1001", "1002"])
        let offer = try XCTUnwrap(ImportReviewNotification.offer(state: state, isDone: true))
        XCTAssertEqual(offer.burstCount, 1)
        XCTAssertEqual(offer.assetIDs, ["asset-0", "asset-1"])
    }

    func testDeviceVideosByNameNeverMakeABurst() {
        let state = session(["C0001.MP4", "C0002.MP4"], seconds: [0, 0], fileIDs: ["7", "8"])
        XCTAssertNil(ImportReviewNotification.offer(state: state, isDone: true))
    }

    func testEmptyImportHasNoButton() {
        XCTAssertNil(ImportReviewNotification.offer(state: session([], seconds: []), isDone: true))
    }

    func testRecordWithoutCaptureDatesHasNoButton() {
        let header = ImportSessionState.Header(sessionID: "s1", sourceID: "card", sourceName: "CARD_A", options: ImportOptions(),
                                               units: [["P1010001.JPG"], ["P1010002.JPG"]],
                                               unitNames: ["P1010001.JPG", "P1010002.JPG"], startedAt: base)
        var state = ImportSessionState(header: header)
        state.apply(.init(unitID: "P1010001.JPG", status: .done(assetIdentifier: "a")))
        state.apply(.init(unitID: "P1010002.JPG", status: .done(assetIdentifier: "b")))
        XCTAssertNil(ImportReviewNotification.offer(state: state, isDone: true))
    }

    func testDoneWithoutAnAssetIdentifierIsNotOffered() throws {
        // Saved to Files (no Photos asset): never part of the review.
        let header = ImportSessionState.Header(sessionID: "s1", sourceID: "card", sourceName: "CARD_A", options: ImportOptions(),
                                               units: [["A1.JPG"], ["A2.JPG"], ["A3.JPG"]], unitNames: ["A1.JPG", "A2.JPG", "A3.JPG"],
                                               startedAt: base, unitCaptureDates: [base, base, base])
        var state = ImportSessionState(header: header)
        state.apply(.init(unitID: "A1.JPG", status: .done(assetIdentifier: nil)))
        state.apply(.init(unitID: "A2.JPG", status: .done(assetIdentifier: "b")))
        state.apply(.init(unitID: "A3.JPG", status: .done(assetIdentifier: "c")))
        let offer = try XCTUnwrap(ImportReviewNotification.offer(state: state, isDone: true))
        XCTAssertEqual(offer.assetIDs, ["b", "c"])
    }

    // MARK: Delegate and categories at launch (fake notification center)

    private final class FakeCenter: NotificationCenterPort {
        var delegate: (any UNUserNotificationCenterDelegate)?
        var categories: Set<UNNotificationCategory> = []
        var mergeCalls = 0
        func mergeCategory(_ category: UNNotificationCategory) {
            mergeCalls += 1
            categories = ImportReviewNotificationCenter.merged(categories, with: category)
        }
    }

    private final class OtherDelegate: NSObject, UNUserNotificationCenterDelegate {}

    private var responder: ImportNotificationResponder { ImportNotificationResponder.shared }

    override func tearDown() {
        // The responder is shared: put back the fallback the app uses.
        responder.fallback = NightReminderTapHandler.shared
        super.tearDown()
    }

    /// The app's order: `NightAnalysis.registerAtLaunch()` (App init) sets the overnight handler, then the
    /// app delegate's launch installs the responder, which hands everything else to that handler.
    func testLaunchOrderLeavesTheResponderWithTheOvernightHandlerBehindIt() {
        let center = FakeCenter()
        center.delegate = NightReminderTapHandler.shared
        ImportReviewNotificationCenter.install(on: center)
        XCTAssertTrue(center.delegate === responder)
        XCTAssertTrue(responder.fallback === NightReminderTapHandler.shared)
    }

    /// Reversed order: the overnight handler is set after the install. The root view's check puts the
    /// responder back, still forwarding to the overnight handler.
    func testReversedOrderIsRepairedWhenTheRootAppears() {
        let center = FakeCenter()
        ImportReviewNotificationCenter.install(on: center)
        center.delegate = NightReminderTapHandler.shared
        ImportReviewNotificationCenter.ensureDelegate(on: center)
        XCTAssertTrue(center.delegate === responder)
        XCTAssertTrue(responder.fallback === NightReminderTapHandler.shared)
    }

    func testInstallWithNoDelegateStillForwardsToTheOvernightHandler() {
        let center = FakeCenter()
        ImportReviewNotificationCenter.install(on: center)
        XCTAssertTrue(center.delegate === responder)
        XCTAssertTrue(responder.fallback === NightReminderTapHandler.shared)
    }

    func testInstallingTwiceNeverForwardsToItself() {
        let center = FakeCenter()
        center.delegate = NightReminderTapHandler.shared
        ImportReviewNotificationCenter.install(on: center)
        ImportReviewNotificationCenter.install(on: center)
        ImportReviewNotificationCenter.ensureDelegate(on: center)
        XCTAssertTrue(center.delegate === responder)
        XCTAssertFalse(responder.fallback === responder, "forwarding to itself would loop")
        XCTAssertTrue(responder.fallback === NightReminderTapHandler.shared)
        responder.fallback = responder
        XCTAssertTrue(responder.fallback === NightReminderTapHandler.shared, "the responder refuses itself as fallback")
    }

    func testAnotherDelegateSetLaterKeepsGettingItsNotifications() {
        let center = FakeCenter()
        ImportReviewNotificationCenter.install(on: center)
        let other = OtherDelegate()
        center.delegate = other
        ImportReviewNotificationCenter.ensureDelegate(on: center)
        XCTAssertTrue(center.delegate === responder)
        XCTAssertTrue(responder.fallback === other)
    }

    func testCategoriesKeepOthersAndHoldOneCopyOfOurs() {
        let center = FakeCenter()
        let other = UNNotificationCategory(identifier: "other.category", actions: [], intentIdentifiers: [], options: [])
        let stale = UNNotificationCategory(identifier: ImportReviewNotification.categoryID, actions: [], intentIdentifiers: [], options: [])
        center.categories = [other, stale]
        ImportReviewNotificationCenter.install(on: center)
        ImportReviewNotificationCenter.install(on: center)
        XCTAssertEqual(center.categories.count, 2)
        XCTAssertTrue(center.categories.contains { $0.identifier == "other.category" })
        let ours = center.categories.filter { $0.identifier == ImportReviewNotification.categoryID }
        XCTAssertEqual(ours.count, 1)
        XCTAssertEqual(ours.first?.actions.map(\.identifier), [ImportReviewNotification.reviewActionID])
        XCTAssertEqual(ours.first?.actions.first?.title, "Review Bursts")
        XCTAssertTrue(ours.first?.actions.first?.options.contains(.foreground) ?? false)
    }

    /// The overnight reminder has no category and its own identifier: its tap (and every plain tap) goes
    /// on to the overnight handler, which opens Continue Reviewing as before.
    func testOvernightReminderTapIsForwarded() {
        let plainTap = "com.apple.UNNotificationDefaultActionIdentifier"
        XCTAssertEqual(ImportNotificationResponder.decision(actionIdentifier: plainTap, categoryIdentifier: "", userInfo: [:]), .forward)
        XCTAssertEqual(ImportNotificationResponder.decision(actionIdentifier: plainTap, categoryIdentifier: ImportReviewNotification.categoryID,
                                                            userInfo: [ImportReviewNotification.sessionKey: "s1"]), .forward)
        XCTAssertEqual(ImportNotificationResponder.decision(actionIdentifier: ImportReviewNotification.reviewActionID,
                                                            categoryIdentifier: ImportReviewNotification.categoryID,
                                                            userInfo: [ImportReviewNotification.sessionKey: "s1"]),
                       .review(.reviewBursts(sessionID: "s1")))
    }

    // MARK: Root routing

    func testImportScreenAlreadyReviewingGetsNoSecondCover() {
        XCTAssertEqual(ImportReviewRouting.step(alreadyReviewing: false, somethingPresented: true, canOpenSession: true), .leaveAsIs)
        XCTAssertEqual(ImportReviewRouting.step(alreadyReviewing: true, somethingPresented: false, canOpenSession: true), .leaveAsIs)
        XCTAssertEqual(ImportReviewRouting.step(alreadyReviewing: false, somethingPresented: false, canOpenSession: true), .present)
        XCTAssertEqual(ImportReviewRouting.step(alreadyReviewing: false, somethingPresented: false, canOpenSession: false), .openCullTab)
    }
}
