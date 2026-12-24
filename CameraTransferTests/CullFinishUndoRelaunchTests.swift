import XCTest
@testable import CameraTransfer

/// Undo Finish after the app was reopened: every Favorite in Photos then reads as a heart, including the
/// ones Finish turned on. The saved record says which shots had a heart at Apply, so Undo still turns off
/// the Favorites Finish set and never the owner's own. Synthetic asset ids only.
final class CullFinishUndoRelaunchTests: XCTestCase {
    private let applied = Date(timeIntervalSince1970: 1_800_000_000)
    private var folder: URL!

    override func setUp() {
        super.setUp()
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("CullFinishUndoRelaunch-\(UUID().uuidString)")
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: folder)
        super.tearDown()
    }

    /// "pick" became a Favorite because of Finish; "heart" had a heart in the app at Apply.
    private var record: CullFinishApplyRecord {
        CullFinishApplyRecord(appliedAt: applied, marks: [
            .init(asset: "pick", turnedOnFavorite: true, previousStars: nil, newStars: nil, heartedInApp: false),
            .init(asset: "heart", turnedOnFavorite: true, previousStars: nil, newStars: nil, heartedInApp: true),
        ])
    }

    private let bothOn: [String: (stars: Int, favorite: Bool)] = ["pick": (0, true), "heart": (0, true)]

    func testHeartsSurviveTheFile() {
        let file = CullFinishUndoFile(directory: folder)
        file.save(["s": record])
        let loaded = CullFinishUndoFile(directory: folder).load(now: applied.addingTimeInterval(60))
        XCTAssertEqual(loaded["s"]?.marks.map(\.heartedInApp), [false, true])
    }

    func testAfterRelaunchUndoTurnsOffOnlyWhatFinishTurnedOn() throws {
        let file = CullFinishUndoFile(directory: folder)
        file.save(["s": record])
        let reloaded = try XCTUnwrap(CullFinishUndoFile(directory: folder).load(now: applied.addingTimeInterval(60))["s"])
        // Reopened: both read as hearts (Photos Favorites), read after the Apply; nothing hearted since.
        let keep = CullFinishUndoPlan.heartsToKeep(record: reloaded, hearts: ["pick", "heart"],
                                                   heartsLoadedAt: applied.addingTimeInterval(30), heartedSinceLoad: [])
        let plan = try XCTUnwrap(CullFinishUndoPlan.make(record: reloaded, now: applied.addingTimeInterval(60),
                                                         current: bothOn, keepFavorites: keep))
        XCTAssertEqual(plan.favoritesOff, ["pick"])
        XCTAssertEqual(plan.favoritesKept, 1)
    }

    func testAHeartGivenAfterRelaunchStaysOn() throws {
        let keep = CullFinishUndoPlan.heartsToKeep(record: record, hearts: ["pick", "heart"],
                                                   heartsLoadedAt: applied.addingTimeInterval(30), heartedSinceLoad: ["pick"])
        XCTAssertEqual(keep, ["pick"])
        XCTAssertNil(CullFinishUndoPlan.make(record: record, now: applied.addingTimeInterval(60),
                                             current: bothOn, keepFavorites: keep))
    }

    func testSameRunUsesEveryHeart() {
        // Hearts read before the Apply cannot include what Apply turned on.
        let keep = CullFinishUndoPlan.heartsToKeep(record: record, hearts: ["pick"],
                                                   heartsLoadedAt: applied.addingTimeInterval(-300), heartedSinceLoad: [])
        XCTAssertEqual(keep, ["pick"])
    }

    func testOldRecordWithoutHeartsKeepsEveryHeart() {
        var old = record
        old.marks = old.marks.map { var m = $0; m.heartedInApp = nil; return m }
        let keep = CullFinishUndoPlan.heartsToKeep(record: old, hearts: ["pick", "heart"],
                                                   heartsLoadedAt: applied.addingTimeInterval(30), heartedSinceLoad: [])
        XCTAssertEqual(keep, ["pick", "heart"])
    }

    func testAFavoriteThatWasOnBeforeFinishIsNeverInTheRecord() {
        let changes = CullFinishApplyRecord.markChanges(marks: ["own": CullPhotoMark(stars: 0, favorite: true)],
                                                        current: ["own": (stars: 0, favorite: true)], canRate: false)
        XCTAssertTrue(changes.isEmpty)
    }
}
