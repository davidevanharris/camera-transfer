import XCTest
@testable import CameraTransfer

/// Undo Finish: the record keeps exactly what one Apply changed, and Undo reverses only that.
final class CullFinishUndoTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_000_000)
    private let keepers = "Cull – Keepers"
    private let rejects = "Cull – Rejects"

    // MARK: Album step

    func testAnAlbumThatExistedRecordsOnlyTheNewMembers() {
        let change = CullFinishApplyRecord.albumChange(title: keepers, requested: ["a", "b", "c"], albumExisted: true,
                                                       members: ["b"], found: ["a", "b", "c"])
        XCTAssertEqual(change, .init(title: keepers, created: false, added: ["a", "c"]))
    }

    func testANewAlbumIsRecordedAsMade() {
        let change = CullFinishApplyRecord.albumChange(title: rejects, requested: ["a"], albumExisted: false,
                                                       members: [], found: ["a"])
        XCTAssertEqual(change, .init(title: rejects, created: true, added: ["a"]))
    }

    func testNothingAskedOrNothingNewRecordsNothing() {
        XCTAssertNil(CullFinishApplyRecord.albumChange(title: keepers, requested: [], albumExisted: false, members: [], found: []))
        XCTAssertNil(CullFinishApplyRecord.albumChange(title: keepers, requested: ["a", "b"], albumExisted: true,
                                                       members: ["a", "b"], found: ["a", "b"]))
    }

    func testAssetsPhotosDoesNotHaveAndDuplicatesAreLeftOut() {
        let change = CullFinishApplyRecord.albumChange(title: keepers, requested: ["a", "gone", "a"], albumExisted: true,
                                                       members: [], found: ["a"])
        XCTAssertEqual(change?.added, ["a"])
    }

    // MARK: Marks step

    func testAFavoriteAlreadyOnIsNotRecorded() {
        let changes = CullFinishApplyRecord.markChanges(
            marks: ["fav": CullPhotoMark(stars: 5, favorite: true), "new": CullPhotoMark(stars: 5, favorite: true)],
            current: ["fav": (stars: 0, favorite: true), "new": (stars: 0, favorite: false)], canRate: false)
        XCTAssertEqual(changes, [.init(asset: "new", turnedOnFavorite: true, previousStars: nil, newStars: nil)])
    }

    func testRatingsRecordTheRatingBefore() {
        let changes = CullFinishApplyRecord.markChanges(
            marks: ["a": CullPhotoMark(stars: 4, favorite: false), "b": CullPhotoMark(stars: 4, favorite: false)],
            current: ["a": (stars: 2, favorite: false), "b": (stars: 5, favorite: false)], canRate: true)
        XCTAssertEqual(changes, [.init(asset: "a", turnedOnFavorite: false, previousStars: 2, newStars: 4)])
    }

    func testAssetsMissingFromPhotosAreNotRecorded() {
        let changes = CullFinishApplyRecord.markChanges(marks: ["gone": CullPhotoMark(stars: 5, favorite: true)],
                                                        current: [:], canRate: true)
        XCTAssertTrue(changes.isEmpty)
    }

    // MARK: Reverse plan

    private func record(at date: Date? = nil) -> CullFinishApplyRecord {
        CullFinishApplyRecord(appliedAt: date ?? t0,
                              albums: [.init(title: rejects, created: true, added: ["r1", "r2"]),
                                       .init(title: keepers, created: false, added: ["k1"])],
                              marks: [.init(asset: "k1", turnedOnFavorite: true, previousStars: 1, newStars: 5),
                                      .init(asset: "k2", turnedOnFavorite: true, previousStars: nil, newStars: nil)])
    }

    func testUndoRemovesOnlyWhatApplyAddedAndTurnsOffOnlyItsFavorites() {
        let plan = CullFinishUndoPlan.make(record: record(), now: t0.addingTimeInterval(60),
                                           current: ["k1": (stars: 5, favorite: true), "k2": (stars: 0, favorite: true)])
        XCTAssertEqual(plan?.albumRemovals, [.init(title: rejects, assets: ["r1", "r2"]), .init(title: keepers, assets: ["k1"])])
        XCTAssertEqual(plan?.favoritesOff, ["k1", "k2"])
        XCTAssertEqual(plan?.starRestores, ["k1": 1])
        XCTAssertEqual(plan?.albumsMade, [rejects])
    }

    func testChangesTheUserMadeSinceStay() {
        // k1's rating changed by hand and its Favorite turned off by hand; k2 no longer in Photos.
        let plan = CullFinishUndoPlan.make(record: record(), now: t0.addingTimeInterval(60),
                                           current: ["k1": (stars: 3, favorite: false)])
        XCTAssertEqual(plan?.favoritesOff, [])
        XCTAssertEqual(plan?.starRestores, [:])
        XCTAssertEqual(plan?.albumRemovals.count, 2)
    }

    func testAnExpiredRecordCannotBeUndone() {
        let r = record()
        XCTAssertTrue(r.canUndo(now: t0.addingTimeInterval(9 * 60 + 59)))
        XCTAssertFalse(r.canUndo(now: t0.addingTimeInterval(10 * 60)))
        XCTAssertNil(CullFinishUndoPlan.make(record: r, now: t0.addingTimeInterval(11 * 60),
                                             current: ["k1": (stars: 5, favorite: true)]))
        XCTAssertEqual(r.minutesLeft(now: t0.addingTimeInterval(30)), 10)
        XCTAssertEqual(r.minutesLeft(now: t0.addingTimeInterval(9 * 60 + 30)), 1)
        XCTAssertEqual(r.minutesLeft(now: t0.addingTimeInterval(20 * 60)), 0)
    }

    func testAnEmptyRecordOffersNoUndo() {
        let empty = CullFinishApplyRecord(appliedAt: t0)
        XCTAssertTrue(empty.isEmpty)
        XCTAssertFalse(empty.canUndo(now: t0))
        // Only an album made, nothing added: nothing to undo.
        let madeOnly = CullFinishApplyRecord(appliedAt: t0, albums: [.init(title: keepers, created: true, added: [])])
        XCTAssertFalse(madeOnly.canUndo(now: t0))
    }

    // MARK: Partial failure

    func testAPartlyFailedApplyKeepsTheStepThatWorked() {
        // Rejects album worked, keepers album threw, marks never ran: only the rejects step is in the record.
        var r = CullFinishApplyRecord(appliedAt: t0)
        if let change = CullFinishApplyRecord.albumChange(title: rejects, requested: ["r1"], albumExisted: true,
                                                          members: [], found: ["r1"]) { r.albums.append(change) }
        let plan = CullFinishUndoPlan.make(record: r, now: t0, current: [:])
        XCTAssertEqual(plan?.albumRemovals, [.init(title: rejects, assets: ["r1"])])
        XCTAssertEqual(plan?.favoritesOff, [])
    }

    func testAPartlyFailedUndoLeavesOnlyTheFailedStepsToTryAgain() {
        var outcome = CullFinishUndoOutcome()
        outcome.removed = [rejects: 2]
        outcome.failedAlbums = [keepers]
        outcome.favoritesFailed = true
        outcome.ratingsRestored = 1
        let left = outcome.remaining(of: record())
        XCTAssertEqual(left?.albums.map(\.title), [keepers])
        XCTAssertEqual(left?.marks, [.init(asset: "k1", turnedOnFavorite: true, previousStars: nil, newStars: nil),
                                     .init(asset: "k2", turnedOnFavorite: true, previousStars: nil, newStars: nil)])
        XCTAssertEqual(left?.appliedAt, t0)
    }

    func testAFullUndoLeavesNothing() {
        var outcome = CullFinishUndoOutcome()
        outcome.removed = [rejects: 2, keepers: 1]
        XCTAssertNil(outcome.remaining(of: record()))
    }

    // MARK: Two Applies

    func testASecondApplyInTimeIsUndoneTogether() {
        let first = record()
        let second = CullFinishApplyRecord(appliedAt: t0.addingTimeInterval(120),
                                           albums: [.init(title: keepers, created: false, added: ["k9"])])
        let both = CullFinishApplyRecord.combine(first, second)
        XCTAssertEqual(both.albums.count, 3)
        XCTAssertEqual(both.marks.count, 2)
        XCTAssertEqual(both.appliedAt, second.appliedAt)
        let late = CullFinishApplyRecord(appliedAt: t0.addingTimeInterval(15 * 60), albums: second.albums)
        XCTAssertEqual(CullFinishApplyRecord.combine(first, late), late)
    }

    // MARK: Wording

    func testSummarySaysWhatWasUndoneAndThatTheMadeAlbumStays() {
        var outcome = CullFinishUndoOutcome()
        outcome.removed = [keepers: 12]
        outcome.favoritesTurnedOff = 3
        XCTAssertEqual(CullFinishUndoWording.summary(outcome, albumsMade: [keepers]),
                       "Undone: 12 taken out of \u{201C}\(keepers)\u{201D}; 3 Favorites turned off. The album \u{201C}\(keepers)\u{201D} stays in Photos; delete it there if you like.")
    }

    func testSummaryOfAPartlyFailedUndoSaysTryAgain() {
        var outcome = CullFinishUndoOutcome()
        outcome.favoritesTurnedOff = 1
        outcome.failedAlbums = [rejects]
        XCTAssertEqual(CullFinishUndoWording.summary(outcome, albumsMade: [rejects]),
                       "Undone: 1 Favorite turned off. Some changes were not undone; tap Undo to try again.")
    }

    func testExplanationCountsMinutes() {
        XCTAssertTrue(CullFinishUndoWording.explanation(minutesLeft: 1).hasPrefix("For 1 more minute:"))
        XCTAssertTrue(CullFinishUndoWording.explanation(minutesLeft: 7).hasPrefix("For 7 more minutes:"))
    }
}
