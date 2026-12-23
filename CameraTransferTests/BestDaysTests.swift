import XCTest
@testable import CameraTransfer

/// Best Photos for several days: the queue, the order, what is saved, when a finished day is out of date,
/// how a day's run ends, and the words. Synthetic days and identifiers only.
final class BestDaysTests: XCTestCase {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }
    private let locale = Locale(identifier: "en_US")

    private func key(_ text: String) -> BestDayKey { BestDayKey(text: text)! }

    private func record(_ day: String, count: Int = 100, version: Int = FrameAnalysis.currentVersion,
                        picks: [String] = ["P|a", "P|b"], ranAt: Double = 1_000) -> BestDayRecord {
        BestDayRecord(day: key(day), ranAt: Date(timeIntervalSince1970: ranAt), analysisVersion: version,
                      photoCount: count, picks: picks.map { CullContentID(rawValue: $0) })
    }

    private func tempStore() -> BestDayStore {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("BestDaysTests-\(UUID().uuidString)", isDirectory: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        return BestDayStore(directory: directory)
    }

    // MARK: Day key

    func testDayKeyRoundTripsThroughADate() {
        let date = calendar.date(from: DateComponents(year: 2026, month: 12, day: 20, hour: 15))!
        let day = BestDayKey(date, calendar: calendar)
        XCTAssertEqual(day.text, "2026-12-20")
        XCTAssertEqual(day.date(calendar: calendar), calendar.startOfDay(for: date))
    }

    func testDayKeyRejectsTextThatIsNotADay() {
        XCTAssertNil(BestDayKey(text: "2026-12"))
        XCTAssertNil(BestDayKey(text: "20-12-2026"))
        XCTAssertNil(BestDayKey(text: "2026-1a-20"))
        XCTAssertNotNil(BestDayKey(text: "2026-01-02"))
    }

    func testDayKeysSortByDate() {
        XCTAssertEqual([key("2026-12-20"), key("2025-01-31"), key("2026-02-01")].sorted(),
                       [key("2025-01-31"), key("2026-02-01"), key("2026-12-20")])
    }

    // MARK: Queue

    func testDaysRunOldestFirstWhateverOrderTheyWereTicked() {
        var queue = BestDayQueue()
        queue.add([key("2026-12-20"), key("2026-12-18"), key("2026-12-19"), key("2026-12-18")])
        XCTAssertEqual(queue.entries.map(\.day), [key("2026-12-18"), key("2026-12-19"), key("2026-12-20")])
        XCTAssertEqual(queue.nextWaiting, key("2026-12-18"))
    }

    func testOnlyOneDayRunsAtATime() {
        var queue = BestDayQueue()
        queue.add([key("2026-12-18"), key("2026-12-19")])
        XCTAssertTrue(queue.begin(key("2026-12-18")))
        XCTAssertFalse(queue.begin(key("2026-12-19")))
        XCTAssertEqual(queue.running, key("2026-12-18"))
        XCTAssertEqual(queue.nextWaiting, key("2026-12-19"))
    }

    func testAFinishedDayLeavesTheQueueAndTheNextOneStarts() {
        var queue = BestDayQueue()
        queue.add([key("2026-12-18"), key("2026-12-19")])
        queue.begin(key("2026-12-18"))
        XCTAssertTrue(queue.finish(key("2026-12-18")))
        XCTAssertNil(queue.status(of: key("2026-12-18")))
        XCTAssertNil(queue.running)
        XCTAssertTrue(queue.begin(key("2026-12-19")))
        XCTAssertTrue(queue.finish(key("2026-12-19")))
        XCTAssertTrue(queue.isEmpty)
    }

    func testOnlyTheRunningDayCanFinishOrFail() {
        var queue = BestDayQueue()
        queue.add([key("2026-12-18")])
        XCTAssertFalse(queue.finish(key("2026-12-18")))
        queue.fail(key("2026-12-18"), reason: "x")
        XCTAssertEqual(queue.status(of: key("2026-12-18")), .waiting)
    }

    func testStopStopsTheRunningDayAndLeavesTheRestWaiting() {
        var queue = BestDayQueue()
        queue.add([key("2026-12-18"), key("2026-12-19"), key("2026-12-20")])
        queue.begin(key("2026-12-18"))
        queue.stop(reason: BestDaysWording.stoppedByYou)
        XCTAssertEqual(queue.status(of: key("2026-12-18")), .stopped("Stopped"))
        XCTAssertEqual(queue.status(of: key("2026-12-19")), .waiting)
        XCTAssertEqual(queue.status(of: key("2026-12-20")), .waiting)
        XCTAssertNil(queue.running)
        // A stopped day is not taken up again by itself; the next waiting one is.
        XCTAssertEqual(queue.nextWaiting, key("2026-12-19"))
        XCTAssertEqual(queue.leftToDo.count, 3)
    }

    func testFailedDayKeepsItsReasonAndCanBeRetried() {
        var queue = BestDayQueue()
        queue.add([key("2026-12-18")])
        queue.begin(key("2026-12-18"))
        queue.fail(key("2026-12-18"), reason: BestDaysWording.cannotRead)
        XCTAssertEqual(queue.status(of: key("2026-12-18")), .failed(BestDaysWording.cannotRead))
        XCTAssertNil(queue.nextWaiting)
        queue.retry(key("2026-12-18"))
        XCTAssertEqual(queue.status(of: key("2026-12-18")), .waiting)
    }

    func testResumeMakesStoppedAndFailedDaysWaitAgain() {
        var queue = BestDayQueue(entries: [
            .init(day: key("2026-12-18"), status: .stopped("a")),
            .init(day: key("2026-12-19"), status: .failed("b")),
            .init(day: key("2026-12-20"), status: .waiting),
        ])
        queue.resumeAll()
        XCTAssertEqual(queue.entries.map(\.status), [.waiting, .waiting, .waiting])
        XCTAssertEqual(queue.nextWaiting, key("2026-12-18"))
    }

    func testAWaitingDayCanBeRemovedButNotTheRunningOne() {
        var queue = BestDayQueue()
        queue.add([key("2026-12-18"), key("2026-12-19")])
        queue.begin(key("2026-12-18"))
        XCTAssertFalse(queue.remove(key("2026-12-18")))
        XCTAssertTrue(queue.remove(key("2026-12-19")))
        XCTAssertEqual(queue.entries.map(\.day), [key("2026-12-18")])
        XCTAssertFalse(queue.remove(key("2030-01-01")))
    }

    func testAddingTheRunningDayAgainLeavesItRunning() {
        var queue = BestDayQueue()
        queue.add([key("2026-12-18")])
        queue.begin(key("2026-12-18"))
        queue.add([key("2026-12-18"), key("2026-12-17")])
        XCTAssertEqual(queue.status(of: key("2026-12-18")), .running)
        XCTAssertEqual(queue.entries.count, 2)
        XCTAssertEqual(queue.entries.first?.day, key("2026-12-17"))
    }

    func testAfterTheAppClosedTheRunningDayIsStoppedAndNothingFinishedRestarts() {
        var queue = BestDayQueue()
        queue.add([key("2026-12-18"), key("2026-12-19"), key("2026-12-20")])
        queue.begin(key("2026-12-18"))
        queue.finish(key("2026-12-18"))
        queue.begin(key("2026-12-19"))
        let data = try! JSONEncoder().encode(queue)
        var reopened = try! JSONDecoder().decode(BestDayQueue.self, from: data)
        reopened.restoreAfterRelaunch()
        XCTAssertNil(reopened.status(of: key("2026-12-18")), "a finished day is not queued again")
        XCTAssertEqual(reopened.status(of: key("2026-12-19")), .stopped(BestDaysWording.interrupted))
        XCTAssertEqual(reopened.status(of: key("2026-12-20")), .waiting)
        XCTAssertNil(reopened.running)
        reopened.resumeAll()
        XCTAssertEqual(reopened.nextWaiting, key("2026-12-19"))
    }

    // MARK: Store

    func testStoreRoundTripsRecordsAndQueue() {
        let store = tempStore()
        var queue = BestDayQueue()
        queue.add([key("2026-12-20")])
        let first = record("2026-12-18", count: 240, picks: ["P|one", "V|two"])
        XCTAssertTrue(store.saveRecord(first, queue: queue))
        let read = store.load()
        XCTAssertEqual(read.records, [first])
        XCTAssertEqual(read.queue, queue)
        XCTAssertEqual(read.records.first?.assets, [BestDayRecord.Asset(identifier: "one", isVideo: false),
                                                    BestDayRecord.Asset(identifier: "two", isVideo: true)])
    }

    func testRunningADayAgainReplacesItsRecord() {
        let store = tempStore()
        store.saveRecord(record("2026-12-18", count: 100, picks: ["P|old"]), queue: BestDayQueue())
        store.saveRecord(record("2026-12-19"), queue: BestDayQueue())
        store.saveRecord(record("2026-12-18", count: 120, picks: ["P|new"], ranAt: 2_000), queue: BestDayQueue())
        let records = store.load().records
        XCTAssertEqual(records.map(\.day), [key("2026-12-19"), key("2026-12-18")], "newest day first, one per day")
        XCTAssertEqual(records.last?.picks, [CullContentID(rawValue: "P|new")])
        XCTAssertEqual(records.last?.photoCount, 120)
    }

    func testStatusesWithReasonsSurviveSaving() {
        let store = tempStore()
        let queue = BestDayQueue(entries: [
            .init(day: key("2026-12-18"), status: .stopped("Stopped")),
            .init(day: key("2026-12-19"), status: .failed(BestDaysWording.cannotRead)),
            .init(day: key("2026-12-20"), status: .running),
        ])
        store.saveQueue(queue)
        XCTAssertEqual(store.load().queue, queue)
    }

    func testForgetKeepsTheQueueAndClearRemovesEverything() {
        let store = tempStore()
        var queue = BestDayQueue()
        queue.add([key("2026-12-20")])
        store.saveRecord(record("2026-12-18"), queue: queue)
        store.forgetRecords()
        XCTAssertTrue(store.load().records.isEmpty)
        XCTAssertEqual(store.load().queue, queue)
        store.clear()
        XCTAssertEqual(store.load(), BestDayStore.Contents())
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.fileURL.path))
    }

    func testUnreadableOrNewerFileReadsAsEmpty() throws {
        let store = tempStore()
        try FileManager.default.createDirectory(at: store.fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("not json".utf8).write(to: store.fileURL)
        XCTAssertEqual(store.load(), BestDayStore.Contents())
        var newer = BestDayStore.Contents()
        newer.version = BestDayStore.Contents.currentVersion + 1
        newer.records = [record("2026-12-18")]
        try JSONEncoder().encode(newer).write(to: store.fileURL)
        XCTAssertEqual(store.load(), BestDayStore.Contents())
    }

    func testSavedFileHoldsOnlyDatesCountsAndIdentifiers() throws {
        let store = tempStore()
        store.saveRecord(record("2026-12-18", picks: ["P|ABC/L0/001"]), queue: BestDayQueue())
        let object = try JSONSerialization.jsonObject(with: Data(contentsOf: store.fileURL)) as? [String: Any]
        let saved = (object?["records"] as? [[String: Any]])?.first
        XCTAssertEqual(Set(saved.map { Array($0.keys) } ?? []), ["day", "ranAt", "analysisVersion", "photoCount", "picks"])
        XCTAssertEqual(saved?["day"] as? String, "2026-12-18")
    }

    func testOnlyPhotosPicksAreKeptOnceEach() {
        let ids = ["P|a", "F|CARD.JPG|1|2", "V|b", "P|a"].map { CullContentID(rawValue: $0) }
        XCTAssertEqual(BestDayRecord.photosPicks(ids).map(\.rawValue), ["P|a", "V|b"])
    }

    func testRecordsBeyondTheCapDropTheOnesRunLongestAgo() {
        var records: [BestDayRecord] = []
        for index in 0..<BestDayStore.cap {
            let day = BestDayKey(Date(timeIntervalSince1970: Double(index) * 86_400), calendar: calendar)
            records.append(BestDayRecord(day: day, ranAt: Date(timeIntervalSince1970: Double(10_000 + index)),
                                         analysisVersion: 1, photoCount: 1, picks: []))
        }
        let newest = record("2099-01-01", ranAt: 999_999)
        let merged = BestDayStore.merged(records, adding: newest)
        XCTAssertEqual(merged.count, BestDayStore.cap)
        XCTAssertTrue(merged.contains(newest))
        XCTAssertFalse(merged.contains(records[0]), "the one run longest ago goes")
    }

    // MARK: Freshness and row state

    func testFinishedDayIsUpToDateWithTheSameCountAndVersion() {
        XCTAssertEqual(BestDayFreshness.of(record("2026-12-18", count: 100), currentCount: 100, currentVersion: FrameAnalysis.currentVersion), .upToDate)
        XCTAssertEqual(BestDayFreshness.of(record("2026-12-18", count: 100), currentCount: nil, currentVersion: FrameAnalysis.currentVersion), .upToDate)
    }

    func testMorePhotosSinceTheRunAreCounted() {
        XCTAssertEqual(BestDayFreshness.of(record("2026-12-18", count: 100), currentCount: 112, currentVersion: FrameAnalysis.currentVersion), .newPhotos(12))
    }

    func testFewerPhotosIsNotCalledNew() {
        XCTAssertEqual(BestDayFreshness.of(record("2026-12-18", count: 100), currentCount: 90, currentVersion: FrameAnalysis.currentVersion), .upToDate)
    }

    func testAnotherAnalysisVersionIsOutOfDate() {
        XCTAssertEqual(BestDayFreshness.of(record("2026-12-18", version: 2), currentCount: 100, currentVersion: 3), .analysisChanged)
        // New photos are said first: that is the more useful reason.
        XCTAssertEqual(BestDayFreshness.of(record("2026-12-18", version: 2), currentCount: 105, currentVersion: 3), .newPhotos(5))
    }

    func testRowStatePrefersWhatTheQueueIsDoing() {
        let saved = record("2026-12-18")
        let v = FrameAnalysis.currentVersion
        XCTAssertEqual(BestDayRowState.of(status: nil, record: nil, currentCount: 5, currentVersion: v), .notRun)
        XCTAssertEqual(BestDayRowState.of(status: nil, record: saved, currentCount: 100, currentVersion: v), .done(.upToDate))
        XCTAssertEqual(BestDayRowState.of(status: .running, record: saved, currentCount: 100, currentVersion: v), .running)
        XCTAssertEqual(BestDayRowState.of(status: .waiting, record: saved, currentCount: 100, currentVersion: v), .waiting)
        XCTAssertEqual(BestDayRowState.of(status: .failed("x"), record: nil, currentCount: 1, currentVersion: v), .failed("x"))
        XCTAssertEqual(BestDayRowState.of(status: .stopped("y"), record: nil, currentCount: 1, currentVersion: v), .stopped("y"))
    }

    func testWhichDaysCanBeTicked() {
        XCTAssertTrue(BestDayRowState.notRun.canSelect)
        XCTAssertTrue(BestDayRowState.stopped("x").canSelect)
        XCTAssertTrue(BestDayRowState.failed("x").canSelect)
        XCTAssertFalse(BestDayRowState.waiting.canSelect)
        XCTAssertFalse(BestDayRowState.running.canSelect)
        XCTAssertFalse(BestDayRowState.done(.upToDate).canSelect)
        XCTAssertFalse(BestDayRowState.done(.newPhotos(3)).canSelect)
    }

    // MARK: How a day's run ends

    func testRunCheck() {
        typealias S = BestDayRunCheck.Signals
        XCTAssertEqual(BestDayRunCheck.outcome(S(sessionRunning: true)), .keepWaiting)
        XCTAssertEqual(BestDayRunCheck.outcome(S(settled: true)), .done)
        XCTAssertEqual(BestDayRunCheck.outcome(S(settled: true, analysingVideos: true)), .keepWaiting)
        XCTAssertEqual(BestDayRunCheck.outcome(S(settled: true, sessionRunning: true)), .keepWaiting)
        XCTAssertEqual(BestDayRunCheck.outcome(S(stoppedByUser: true, sessionRunning: true)), .keepWaiting)
        XCTAssertEqual(BestDayRunCheck.outcome(S(stoppedByUser: true)), .stopped)
        XCTAssertEqual(BestDayRunCheck.outcome(S(lostSource: true)), .failed)
    }

    func testABackgroundPauseIsNotTakenAsFinished() {
        let paused = BestDayRunCheck.Signals(settled: true, pausedInBackground: true)
        XCTAssertEqual(BestDayRunCheck.outcome(paused), .keepWaiting)
    }

    // MARK: Words

    func testDayNamesMatchTheAppsDayTitle() {
        XCTAssertEqual(BestDaysWording.dayName(key("2026-12-20"), calendar: calendar, locale: locale), "Dec 20, 2026")
    }

    func testFindButton() {
        XCTAssertEqual(BestDaysWording.findButton([], calendar: calendar, locale: locale), "Find Best Photos")
        XCTAssertEqual(BestDaysWording.findButton([key("2026-12-20")], calendar: calendar, locale: locale), "Find Best Photos for Dec 20, 2026")
        XCTAssertEqual(BestDaysWording.findButton([key("2026-12-17"), key("2026-12-18"), key("2026-12-19"), key("2026-12-20")],
                                                  calendar: calendar, locale: locale), "Find Best Photos for 4 Days")
    }

    func testCountsAndNotes() {
        XCTAssertEqual(BestDaysWording.newPhotos(12), "12 new photos since this was run")
        XCTAssertEqual(BestDaysWording.newPhotos(1), "1 new photo since this was run")
        XCTAssertEqual(BestDaysWording.resumeButton(3), "Resume 3 Days")
        XCTAssertEqual(BestDaysWording.resumeButton(1), "Resume 1 Day")
        XCTAssertEqual(BestDaysWording.forgetTitle(5), "Forget 5 finished days?")
        XCTAssertEqual(BestDaysWording.progress(done: 120, total: 400), "120 of 400 analyzed")
        XCTAssertEqual(BestDaysWording.progress(done: 0, total: 0), "Starting\u{2026}")
        XCTAssertEqual(BestDaysWording.picks(0), "No picks")
        XCTAssertEqual(BestDaysWording.picks(1), "1 pick")
    }

    func testRowDetails() {
        let saved = record("2026-12-18", picks: ["P|a", "P|b", "P|c"])
        XCTAssertEqual(BestDaysWording.detail(.notRun, record: nil, count: 240), "240 photos")
        XCTAssertEqual(BestDaysWording.detail(.waiting, record: nil, count: 240), "Waiting")
        XCTAssertEqual(BestDaysWording.detail(.done(.upToDate), record: saved, count: 100), "3 picks")
        XCTAssertEqual(BestDaysWording.detail(.done(.newPhotos(12)), record: saved, count: 112), "12 new photos since this was run")
        XCTAssertEqual(BestDaysWording.detail(.done(.analysisChanged), record: saved, count: 100), "Best Photos has changed since this was run")
        XCTAssertEqual(BestDaysWording.detail(.stopped(BestDaysWording.interrupted), record: nil, count: 1), "Not finished when the app closed")
        XCTAssertEqual(BestDaysWording.detail(.failed(BestDaysWording.cannotRead), record: nil, count: 1), "Couldn't read this day's photos. Nothing was changed.")
    }

    func testSavedHeaderSaysPicksAndWhenItWasRun() {
        let saved = BestDayRecord(day: key("2026-12-18"), ranAt: calendar.date(from: DateComponents(year: 2026, month: 12, day: 22, hour: 15, minute: 10))!,
                                  analysisVersion: 1, photoCount: 10, picks: [CullContentID(rawValue: "P|a"), CullContentID(rawValue: "P|b")])
        let text = BestDaysWording.savedHeader(saved, calendar: calendar, locale: locale)
        XCTAssertTrue(text.hasPrefix("2 picks \u{00B7} run Dec 22, 2026"), text)
        XCTAssertTrue(text.contains("3:10"), text)
    }

    func testWordsAreSentenceCaseAndShort() {
        for line in [BestDaysWording.footer, BestDaysWording.interrupted, BestDaysWording.cannotRead, BestDaysWording.stoppedOnClose,
                     BestDaysWording.analysisChanged, BestDaysWording.forgetMessage, BestDaysWording.busyFooter] {
            XCTAssertEqual(line.first.map { String($0) }, line.first.map { String($0).uppercased() }, line)
            XCTAssertLessThan(line.count, 160, line)
        }
    }

    // MARK: Sample screen

    @MainActor
    func testSampleShowsEveryState() {
        let runner = BestDaysSamples.runner(now: Date(), calendar: .current)
        let states = runner.days.map { runner.state(of: $0) }
        XCTAssertTrue(states.contains(.running))
        XCTAssertTrue(states.contains(.waiting))
        XCTAssertTrue(states.contains(.done(.upToDate)))
        XCTAssertTrue(states.contains(.done(.newPhotos(12))))
        XCTAssertTrue(states.contains(.done(.analysisChanged)))
        XCTAssertTrue(states.contains(.stopped(BestDaysWording.interrupted)))
        XCTAssertTrue(states.contains(.failed(BestDaysWording.cannotRead)))
        XCTAssertTrue(states.contains(.notRun))
        XCTAssertEqual(runner.runnableSelection.count, 2)
        XCTAssertEqual(BestDaysWording.findButton(runner.runnableSelection), "Find Best Photos for 2 Days")
        XCTAssertTrue(runner.isActive)
        XCTAssertEqual(runner.runningDetail, "120 of 400 analyzed")
    }
}
