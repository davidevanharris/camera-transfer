import XCTest
@testable import CameraTransfer

/// Undo Finish: the record survives iOS ending the app (a small file), expires, and goes after Undo; and
/// Undo leaves the owner's own Favorites and album members alone.
final class CullFinishUndoPersistenceTests: XCTestCase {
    private var folder: URL!
    private let keepers = "Cull – Keepers"
    private let rejects = "Cull – Rejects"

    override func setUp() {
        super.setUp()
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("CullFinishUndoTests-\(UUID().uuidString)")
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: folder)
        super.tearDown()
    }

    private func sample(at date: Date = Date()) -> CullFinishApplyRecord {
        CullFinishApplyRecord(appliedAt: date,
                              albums: [.init(title: rejects, created: true, added: ["r1", "r2"], albumID: "album-1")],
                              marks: [.init(asset: "k1", turnedOnFavorite: true, previousStars: 2, newStars: 5),
                                      .init(asset: "k2", turnedOnFavorite: true, previousStars: nil, newStars: nil)])
    }

    // MARK: File

    func testSaveAndLoadRoundTrip() {
        let file = CullFinishUndoFile(directory: folder)
        let record = sample()
        file.save(["s": record])
        let loaded = CullFinishUndoFile(directory: folder).load(now: record.appliedAt.addingTimeInterval(60))
        XCTAssertEqual(loaded["s"], record)
    }

    func testBackgroundSavesLandInOrder() {
        let file = CullFinishUndoFile(directory: folder)
        let first = sample()
        var second = sample()
        second.albums[0].added = ["r9"]
        file.saveInBackground(["s": first])
        file.saveInBackground(["s": second])
        file.waitForWrites()
        XCTAssertEqual(file.load(now: second.appliedAt)["s"], second)
    }

    func testExpiredRecordsAreDroppedAndTheFileDeleted() {
        let file = CullFinishUndoFile(directory: folder)
        let t0 = Date(timeIntervalSince1970: 2_000_000)
        file.save(["old": sample(at: t0)])
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.fileURL.path))
        XCTAssertTrue(file.load(now: t0.addingTimeInterval(10 * 60)).isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.fileURL.path))
    }

    func testOnlyTheExpiredRecordIsDropped() {
        let file = CullFinishUndoFile(directory: folder)
        let t0 = Date(timeIntervalSince1970: 2_000_000)
        file.save(["old": sample(at: t0), "new": sample(at: t0.addingTimeInterval(9 * 60))])
        let loaded = file.load(now: t0.addingTimeInterval(11 * 60))
        XCTAssertEqual(Array(loaded.keys), ["new"])
        // The file was rewritten without the expired one.
        XCTAssertEqual(Array(file.load(now: t0.addingTimeInterval(11 * 60)).keys), ["new"])
    }

    func testSavingNothingDeletesTheFile() {
        let file = CullFinishUndoFile(directory: folder)
        file.save(["s": sample()])
        file.save([:])
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.fileURL.path))
        XCTAssertTrue(file.load(now: Date()).isEmpty)
    }

    func testAMissingFileReadsAsNothing() {
        XCTAssertTrue(CullFinishUndoFile(directory: folder).load(now: Date()).isEmpty)
    }

    func testAnUnreadableFileReadsAsNothingAndGoes() throws {
        let file = CullFinishUndoFile(directory: folder)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("not json".utf8).write(to: file.fileURL)
        XCTAssertTrue(file.load(now: Date()).isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.fileURL.path))
    }

    func testBadEntriesAreSkippedAndMissingFieldsTolerated() throws {
        let file = CullFinishUndoFile(directory: folder)
        let now = Date()
        let applied = now.timeIntervalSinceReferenceDate - 60
        let json = """
        {"records": {
          "good": {"appliedAt": \(applied),
                   "albums": [{"title": "\(rejects)", "added": ["r1", 7, "r2"]}, {"created": true}],
                   "marks": [{"asset": "k1", "turnedOnFavorite": true}, {"asset": "k2", "previousStars": 9, "newStars": 5},
                             {"turnedOnFavorite": true}]},
          "noDate": {"albums": [{"title": "\(keepers)", "added": ["k1"]}]},
          "wrong": 42
        }, "future": "ignored"}
        """
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data(json.utf8).write(to: file.fileURL)
        let loaded = file.load(now: now)
        XCTAssertEqual(Array(loaded.keys), ["good"])
        let good = try XCTUnwrap(loaded["good"])
        XCTAssertEqual(good.albums, [.init(title: rejects, created: false, added: ["r1", "r2"], albumID: nil)])
        // A rating out of range is not put back; the Favorite still is.
        XCTAssertEqual(good.marks, [.init(asset: "k1", turnedOnFavorite: true, previousStars: nil, newStars: nil),
                                    .init(asset: "k2", turnedOnFavorite: false, previousStars: nil, newStars: nil)])
    }

    // MARK: Store

    func testFileKeyIsStableAndHidesTheSourceName() {
        let key = CullFinishUndoStore.fileKey("photos|Sample Album")
        XCTAssertEqual(key, CullFinishUndoStore.fileKey("photos|Sample Album"))
        XCTAssertNotEqual(key, CullFinishUndoStore.fileKey("photos|Other Album"))
        XCTAssertFalse(key.contains("Sample"))
        XCTAssertEqual(key.count, 32)
    }

    @MainActor
    func testStoreKeepsOneRecordPerSourceAndForgetsAfterUndo() {
        let store = CullFinishUndoStore(file: nil)
        let record = sample()
        store.add(record, for: "a")
        XCTAssertEqual(store.record(for: "a"), record)
        XCTAssertNil(store.record(for: "b"))
        store.set(nil, for: "a")
        XCTAssertNil(store.record(for: "a"))
    }

    @MainActor
    func testStoreHidesAnExpiredRecord() {
        let store = CullFinishUndoStore(file: nil)
        let t0 = Date(timeIntervalSince1970: 2_000_000)
        store.add(sample(at: t0), for: "a")
        XCTAssertNotNil(store.record(for: "a", now: t0.addingTimeInterval(60)))
        XCTAssertNil(store.record(for: "a", now: t0.addingTimeInterval(10 * 60)))
    }

    @MainActor
    func testStoreSavesToTheFileAndANewStoreReadsIt() {
        let file = CullFinishUndoFile(directory: folder)
        let store = CullFinishUndoStore(file: file)
        store.merge([:]) // as after reading an empty file
        let record = sample()
        store.add(record, for: "a")
        file.waitForWrites()
        let relaunched = CullFinishUndoStore(file: file)
        relaunched.merge(file.load(now: Date()))
        XCTAssertEqual(relaunched.record(for: "a"), record)
        // Undo done: the file goes.
        relaunched.set(nil, for: "a")
        file.waitForWrites()
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.fileURL.path))
    }

    @MainActor
    func testAChangeBeforeTheFileIsReadLosesNothingInIt() {
        let file = CullFinishUndoFile(directory: folder)
        let other = sample()
        file.save([CullFinishUndoStore.fileKey("other"): other])
        let store = CullFinishUndoStore(file: file)
        let mine = sample()
        store.add(mine, for: "mine") // the file has not been read yet: not saved yet
        store.merge(file.load(now: Date()))
        file.waitForWrites()
        let saved = file.load(now: Date())
        XCTAssertEqual(saved[CullFinishUndoStore.fileKey("other")], other)
        XCTAssertEqual(saved[CullFinishUndoStore.fileKey("mine")], mine)
    }

    // MARK: Never undoing the owner's own choices

    func testAFavoriteWithAHeartInTheAppStaysOn() {
        let record = sample()
        let plan = CullFinishUndoPlan.make(record: record, now: record.appliedAt,
                                           current: ["k1": (stars: 5, favorite: true), "k2": (stars: 0, favorite: true)],
                                           keepFavorites: ["k1"])
        XCTAssertEqual(plan?.favoritesOff, ["k2"])
        XCTAssertEqual(plan?.favoritesKept, 1)
        // The rating Apply set still goes back.
        XCTAssertEqual(plan?.starRestores, ["k1": 2])
    }

    func testAFavoriteThatWasAlreadyOnIsNeverInTheRecord() {
        // Apply's rule: Favorites only turned on. One already on before Apply is not recorded, so Undo
        // cannot touch it.
        let changes = CullFinishApplyRecord.markChanges(marks: ["a": CullPhotoMark(stars: 5, favorite: true)],
                                                        current: ["a": (stars: 0, favorite: true)], canRate: false)
        XCTAssertTrue(changes.isEmpty)
    }

    func testAPhotoAlreadyInTheAlbumIsNeverTakenOut() {
        let change = CullFinishApplyRecord.albumChange(title: keepers, requested: ["old", "new"], albumExisted: true,
                                                       members: ["old"], found: ["old", "new"])
        let record = CullFinishApplyRecord(appliedAt: Date(), albums: [change!])
        let plan = CullFinishUndoPlan.make(record: record, now: record.appliedAt, current: [:])
        XCTAssertEqual(plan?.albumRemovals.flatMap(\.assets), ["new"])
        // A second Apply sees "new" as a member already and records nothing more for it.
        XCTAssertNil(CullFinishApplyRecord.albumChange(title: keepers, requested: ["old", "new"], albumExisted: true,
                                                       members: ["old", "new"], found: ["old", "new"]))
    }

    func testUndoTakesPhotosOutOfTheAlbumApplyUsed() {
        let record = sample()
        let plan = CullFinishUndoPlan.make(record: record, now: record.appliedAt, current: [:])
        XCTAssertEqual(plan?.albumRemovals.first?.albumID, "album-1")
    }

    func testSummarySaysWhichFavoritesStayed() {
        var outcome = CullFinishUndoOutcome()
        outcome.favoritesTurnedOff = 1
        XCTAssertEqual(CullFinishUndoWording.summary(outcome, albumsMade: [], favoritesKept: 2),
                       "Undone: 1 Favorite turned off. 2 Favorites stay on because they have a heart in this app.")
    }
}
