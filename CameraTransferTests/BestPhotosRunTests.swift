import XCTest
@testable import CameraTransfer

final class BestPhotosRunTests: XCTestCase {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }
    private let locale = Locale(identifier: "en_US")
    private let utc = TimeZone(identifier: "UTC")!

    private func day(_ month: Int, _ day: Int, year: Int = 2030) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day))!
    }

    private func tempStore() -> BestPhotosRunStore {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("BestPhotosRunTests-\(UUID().uuidString)", isDirectory: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        return BestPhotosRunStore(directory: directory)
    }

    private func defaults() -> UserDefaults {
        let name = "BestPhotosRunTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return defaults
    }

    private func makeRun(created: Double = 1_000, state: BestPhotosRun.State = .analysing) -> BestPhotosRun {
        BestPhotosRun(created: Date(timeIntervalSince1970: created), start: day(12, 5), end: day(12, 19), amount: 80, state: state)
    }

    private func id(_ name: String) -> CullContentID { CullContentID(rawValue: "P|\(name)") }

    // MARK: Store

    func testSavedRunComesBackWithEverythingInIt() {
        let store = tempStore()
        var baseline = FavoriteBaseline()
        baseline.observe([id("a"), id("b")]) { $0 == self.id("a") }
        var log = FavoriteSessionLog()
        log.observe(id("a"), isFavorite: true)
        log.observe(id("b"), isFavorite: false)
        log.observe(id("b"), isFavorite: true)
        var saved = makeRun(state: .finished)
        saved.picks = [id("b"), id("a")]
        saved.baseline = baseline
        saved.log = log
        saved.albumName = "Best Photos Favorites, Dec 17"
        saved.albumHandled = [id("b")]
        saved.newFavoriteCount = 1
        saved.title = "Costa Rica"
        XCTAssertTrue(store.save(saved))
        let loaded = store.loadAll()
        XCTAssertEqual(loaded, [saved])
        XCTAssertEqual(loaded.first?.picks, [id("b"), id("a")], "the order of the picks is kept")
        XCTAssertEqual(loaded.first?.baseline.favorites, [id("a")])
        let split = loaded.first!.log.split(picks: loaded.first!.picks, current: [id("a"), id("b")])
        XCTAssertEqual(split.newFavorites, [id("b")], "the same new-favorites session goes on")
        XCTAssertEqual(split.earlierFavorites, [id("a")])
    }

    func testSavingAgainReplacesTheRecord() {
        let store = tempStore()
        var saved = makeRun()
        store.save(saved)
        saved.done = 4_212
        saved.total = 11_070
        store.save(saved)
        XCTAssertEqual(store.loadAll().count, 1)
        XCTAssertEqual(store.load(id: saved.id)?.done, 4_212)
    }

    func testNewestFirst() {
        let store = tempStore()
        let old = makeRun(created: 100)
        let new = makeRun(created: 900)
        let middle = makeRun(created: 500)
        [old, new, middle].forEach { store.save($0) }
        XCTAssertEqual(store.loadAll().map(\.id), [new.id, middle.id, old.id])
    }

    func testOnlyTwentyRunsAreKeptAndTheOldestGoes() {
        let store = tempStore()
        var all: [BestPhotosRun] = []
        for index in 0..<25 {
            let next = makeRun(created: Double(1_000 + index))
            all.append(next)
            store.save(next)
        }
        let kept = store.loadAll()
        XCTAssertEqual(kept.count, BestPhotosRun.cap)
        XCTAssertEqual(BestPhotosRun.cap, 20)
        XCTAssertEqual(kept.first?.id, all.last?.id)
        XCTAssertEqual(kept.last?.id, all[5].id, "the five oldest records were dropped")
        XCTAssertNil(store.load(id: all[0].id))
    }

    func testCorruptedFilesAreIgnored() throws {
        let store = tempStore()
        let good = makeRun()
        store.save(good)
        try Data("not json at all".utf8).write(to: store.directory.appendingPathComponent("\(UUID().uuidString).json"))
        try Data("{\"id\":1}".utf8).write(to: store.directory.appendingPathComponent("broken.json"))
        try Data().write(to: store.directory.appendingPathComponent("\(UUID().uuidString).json"))
        XCTAssertEqual(store.loadAll(), [good])
    }

    func testARecordThatMakesNoSenseIsNotKept() {
        let store = tempStore()
        var bad = makeRun()
        bad.end = bad.start.addingTimeInterval(-1)
        XCTAssertFalse(store.save(bad))
        bad = makeRun()
        bad.amount = 0
        XCTAssertFalse(store.save(bad))
        XCTAssertTrue(store.loadAll().isEmpty)
    }

    func testAFileUnderAnotherNameIsIgnored() throws {
        let store = tempStore()
        let saved = makeRun()
        store.save(saved)
        let source = store.directory.appendingPathComponent("\(saved.id.uuidString).json")
        try FileManager.default.copyItem(at: source, to: store.directory.appendingPathComponent("copy.json"))
        XCTAssertEqual(store.loadAll().count, 1)
    }

    func testRemovingARunDeletesOnlyItsRecord() {
        let store = tempStore()
        let first = makeRun(created: 1)
        let second = makeRun(created: 2)
        store.save(first)
        store.save(second)
        store.remove(id: first.id)
        XCTAssertEqual(store.loadAll().map(\.id), [second.id])
        store.remove(id: UUID())
        XCTAssertEqual(store.loadAll().count, 1, "an unknown run changes nothing")
    }

    func testMissingDirectoryIsAnEmptyList() {
        XCTAssertTrue(tempStore().loadAll().isEmpty)
    }

    // MARK: Migration

    func testAnUnfinishedRequestBecomesAnUnfinishedRun() {
        let store = tempStore()
        let settings = defaults()
        BestPhotosUnfinished(start: day(3, 4), end: day(3, 11), amount: 40).save(to: settings)
        let migrated = store.migrateUnfinished(from: settings, now: Date(timeIntervalSince1970: 5))
        XCTAssertEqual(migrated?.state, .analysing)
        XCTAssertEqual(migrated?.start, day(3, 4))
        XCTAssertEqual(migrated?.end, day(3, 11))
        XCTAssertEqual(migrated?.amount, 40)
        XCTAssertEqual(store.loadAll().count, 1)
        XCTAssertNil(BestPhotosUnfinished.load(from: settings), "the old record is not used afterwards")
    }

    func testMigrationHappensOnce() {
        let store = tempStore()
        let settings = defaults()
        BestPhotosUnfinished(start: day(3, 4), end: day(3, 11), amount: 40).save(to: settings)
        XCTAssertNotNil(store.migrateUnfinished(from: settings))
        XCTAssertNil(store.migrateUnfinished(from: settings))
        XCTAssertEqual(store.loadAll().count, 1)
    }

    func testNothingToMigrate() {
        let store = tempStore()
        XCTAssertNil(store.migrateUnfinished(from: defaults()))
        XCTAssertTrue(store.loadAll().isEmpty)
    }

    func testNonsenseOldRecordIsNotMigrated() {
        let store = tempStore()
        let settings = defaults()
        BestPhotosUnfinished(start: day(3, 11), end: day(3, 4), amount: 40).save(to: settings)
        XCTAssertNil(store.migrateUnfinished(from: settings))
        XCTAssertTrue(store.loadAll().isEmpty)
    }

    // MARK: Photos that are gone

    func testPhotosNoLongerInTheLibraryAreSkipped() {
        let saved = [id("a"), id("b"), id("c"), id("d")]
        let result = BestPhotosRunPicks.resolve(saved) { $0 != self.id("b") && $0 != self.id("d") }
        XCTAssertEqual(result.shown, [id("a"), id("c")])
        XCTAssertEqual(result.missing, 2)
    }

    func testEverythingStillThereMissesNothing() {
        let result = BestPhotosRunPicks.resolve([id("a"), id("b")]) { _ in true }
        XCTAssertEqual(result.shown, [id("a"), id("b")])
        XCTAssertEqual(result.missing, 0)
        XCTAssertNil(BestPhotosRunWording.missing(0))
    }

    // MARK: Wording

    private func line(_ run: BestPhotosRun) -> String {
        BestPhotosRunWording.line(run, calendar: calendar, locale: locale, timeZone: utc)
    }

    func testFinishedRunRow() {
        var finished = makeRun(state: .finished)
        finished.picks = (0..<62).map { id("p\($0)") }
        finished.newFavoriteCount = 14
        XCTAssertEqual(line(finished), "Dec 5 \u{2013} 18 \u{00B7} About 80 new \u{00B7} 62 picks \u{00B7} 14 new favorites")
    }

    func testFinishedRunWithoutNewFavoritesOrWithOnePick() {
        var finished = makeRun(state: .finished)
        finished.picks = [id("p")]
        XCTAssertEqual(line(finished), "Dec 5 \u{2013} 18 \u{00B7} About 80 new \u{00B7} 1 pick")
        finished.newFavoriteCount = 1
        XCTAssertEqual(line(finished), "Dec 5 \u{2013} 18 \u{00B7} About 80 new \u{00B7} 1 pick \u{00B7} 1 new favorite")
    }

    func testUnfinishedRunRow() {
        var unfinished = makeRun()
        unfinished.done = 4_212
        unfinished.total = 11_070
        XCTAssertEqual(line(unfinished), "Dec 5 \u{2013} 18 \u{00B7} not finished \u{00B7} 4,212 of 11,070 analyzed")
    }

    func testUnfinishedRunWithNoCountsYet() {
        XCTAssertEqual(line(makeRun()), "Dec 5 \u{2013} 18 \u{00B7} not finished")
    }

    func testDatesAcrossMonthsYearsAndOneDay() {
        func dates(_ start: Date, _ end: Date) -> String {
            BestPhotosRunWording.dates(start: start, end: end, calendar: calendar, locale: locale, timeZone: utc)
        }
        XCTAssertEqual(dates(day(11, 28), day(12, 4)), "Nov 28 \u{2013} Dec 3")
        XCTAssertEqual(dates(day(12, 28), day(1, 4, year: 2031)), "Dec 28, 2030 \u{2013} Jan 3, 2031")
        XCTAssertEqual(dates(day(12, 5), day(12, 6)), "Dec 5")
    }

    func testRemovalWordingSaysNothingInPhotosIsDeleted() {
        XCTAssertTrue(BestPhotosRunWording.removeMessage.contains("Nothing in Photos is deleted"))
        XCTAssertFalse(BestPhotosRunWording.removeTitle.lowercased().contains("delete"))
        XCTAssertFalse(BestPhotosRunWording.removeButton.lowercased().contains("delete"))
        XCTAssertEqual(BestPhotosRunWording.sectionTitle, "Recent Runs")
    }

    func testMissingPhotosLine() {
        XCTAssertEqual(BestPhotosRunWording.missing(3), "3 photos are no longer in the library")
        XCTAssertEqual(BestPhotosRunWording.missing(1), "1 photo is no longer in the library")
    }

    func testAccessibilityStartsWithTheName() {
        var named = makeRun()
        named.title = "Costa Rica"
        XCTAssertTrue(BestPhotosRunWording.accessibility(named, calendar: calendar, locale: locale, timeZone: utc).hasPrefix("Costa Rica. Dec 5"))
    }

    func testTitlesAreCleaned() {
        XCTAssertNil(BestPhotosRun.cleanTitle("   "))
        XCTAssertEqual(BestPhotosRun.cleanTitle("  Trip  "), "Trip")
        XCTAssertEqual(BestPhotosRun.cleanTitle(String(repeating: "x", count: 200))?.count, BestPhotosRun.maxTitleLength)
    }

    // MARK: Cells

    func testTileKeyIgnoresEverythingButWhatIsDrawn() {
        let a = BestPhotosTileKey(id: id("a"), side: 84, earlierFavorite: false)
        XCTAssertEqual(a, BestPhotosTileKey(id: id("a"), side: 84, earlierFavorite: false))
        XCTAssertNotEqual(a, BestPhotosTileKey(id: id("a"), side: 84, earlierFavorite: true))
        XCTAssertNotEqual(a, BestPhotosTileKey(id: id("a"), side: 180, earlierFavorite: false))
        XCTAssertNotEqual(a, BestPhotosTileKey(id: id("b"), side: 84, earlierFavorite: false))
    }

    func testDayKeyChangesWithItsOwnPhotosOnly() {
        let day = BestPhotosPlan.Day(date: self.day(12, 5), ids: [id("a"), id("b")])
        let key = BestPhotosDayKey(day: day, earlier: [id("a")], reason: "Sharp")
        XCTAssertEqual(key, BestPhotosDayKey(day: day, earlier: [id("a")], reason: "Sharp"))
        XCTAssertNotEqual(key, BestPhotosDayKey(day: day, earlier: [], reason: "Sharp"))
        XCTAssertNotEqual(key, BestPhotosDayKey(day: BestPhotosPlan.Day(date: day.date, ids: [id("b"), id("a")]), earlier: [id("a")], reason: "Sharp"))
        XCTAssertNotEqual(key, BestPhotosDayKey(day: day, earlier: [id("a")], reason: nil))
    }
}
