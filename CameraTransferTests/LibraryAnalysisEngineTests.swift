import XCTest
import SQLite3
@testable import CameraTransfer

// Library Analysis engine: chunked runs, resume after the app is stopped at any point, incremental reruns,
// failing photos, damaged state files, and pausing on heat, Low Power Mode, memory warnings and Pause. No
// PhotoKit, Vision or Core ML: the library, the photo reader, the device conditions and the clock are fakes.

// MARK: - Fakes

final class LAFakeLibrary: LALibrary, @unchecked Sendable {
    private let lock = NSLock()
    private var byYear: [Int: [LAAssetStub]] = [:]
    var accessValue: LAAccess = .full

    init(_ stubs: [LAAssetStub] = []) {
        set(stubs)
    }

    func set(_ stubs: [LAAssetStub]) {
        var grouped: [Int: [LAAssetStub]] = [:]
        for stub in stubs { grouped[stub.year(calendar: LATestCalendar.utc), default: []].append(stub) }
        lock.lock()
        byYear = grouped
        lock.unlock()
    }

    var all: [LAAssetStub] {
        lock.lock()
        defer { lock.unlock() }
        return byYear.values.flatMap { $0 }
    }

    func access() -> LAAccess { accessValue }

    func years() async -> [LAYearCount] {
        lock.lock()
        defer { lock.unlock() }
        return byYear.keys.sorted { lhs, rhs in
            if lhs == 0 { return false }
            if rhs == 0 { return true }
            return lhs > rhs
        }.map { LAYearCount(year: $0, count: byYear[$0]?.count ?? 0) }
    }

    func stubs(year: Int) async -> [LAAssetStub] {
        lock.lock()
        defer { lock.unlock() }
        return (byYear[year] ?? []).sorted { ($0.created ?? 0) > ($1.created ?? 0) }
    }
}

enum LATestCalendar {
    static let utc: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC") ?? .current
        return calendar
    }()
}

final class LAFakeAnalyzer: LAAnalyzing, @unchecked Sendable {
    private let lock = NSLock()
    private(set) var calls: [String] = []
    private(set) var releases = 0
    var failing: Set<String> = []
    /// Never returns (ignores cancellation) until `stopHanging`.
    var hanging: Set<String> = []
    private var released = false
    /// Called before analysing (tests stop the run from here to stop "mid-chunk").
    var beforeAnalyse: (String) -> Void = { _ in }

    func analyze(_ stub: LAAssetStub) async throws -> LARecord {
        lock.lock()
        calls.append(stub.id)
        lock.unlock()
        beforeAnalyse(stub.id)
        if hanging.contains(stub.id) {
            while !isReleased { try? await Task.sleep(nanoseconds: 5_000_000) }
            throw CancellationError()
        }
        if failing.contains(stub.id) { throw LAReadError.missing }
        var record = LARecord(stub: stub)
        record.exif = LAExif(make: "Sony", model: "ILCE-7M4", lens: "FE 24-70mm F2.8 GM II", focalLength: 35, focalLength35: 35)
        record.pixels.aesthetics = 0.7
        return record
    }

    var isReleased: Bool { lock.lock(); defer { lock.unlock() }; return released }
    func stopHanging() { lock.lock(); released = true; lock.unlock() }

    func releaseMemory() {
        lock.lock()
        releases += 1
        lock.unlock()
    }

    func count(_ id: String) -> Int {
        lock.lock()
        defer { lock.unlock() }
        return calls.filter { $0 == id }.count
    }
}

final class LAFakeConditions: LAConditions, @unchecked Sendable {
    var thermal: NightConditions.Thermal = .nominal
    var lowPower = false
    var isBackground = false
    var memoryWarning: TimeInterval?
    func secondsSinceMemoryWarning() -> TimeInterval? { memoryWarning }
}

/// A clock whose seconds are milliseconds, so time budgets run out quickly.
struct LAFakeClock: LAClock {
    func now() -> Date { Date(timeIntervalSince1970: 1_800_000_000) }
    func sleep(_ seconds: TimeInterval) async {
        try? await Task.sleep(nanoseconds: UInt64(max(0, seconds) * 1_000_000))
    }
}

/// Photos spread over years: `perYear` per year for each year in `years`.
func laStubs(years: [Int], perYear: Int, prefix: String = "p") -> [LAAssetStub] {
    var result: [LAAssetStub] = []
    for year in years {
        let start = LATestCalendar.utc.date(from: DateComponents(year: year, month: 3, day: 1))!.timeIntervalSince1970
        for index in 0..<perYear {
            result.append(LAAssetStub(id: "\(prefix)\(year)-\(index)", modified: 100, created: start + Double(index) * 3600,
                                      pixelWidth: 6000, pixelHeight: 4000))
        }
    }
    return result
}

class LibraryAnalysisTestCase: XCTestCase {
    var directory: URL!

    override func setUp() {
        super.setUp()
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("LibraryAnalysisTests-" + UUID().uuidString)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: directory)
        super.tearDown()
    }

    /// A new empty folder (for loops that need a clean start each time).
    func resetDirectory() {
        try? FileManager.default.removeItem(at: directory)
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("LibraryAnalysisTests-" + UUID().uuidString)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    /// A fresh engine on the test folder (new store objects each time, as after a relaunch).
    /// `budget`: the per-photo time limit in fake seconds, which the fake clock turns into milliseconds. By default
    /// out of reach: with 20 (20 ms) a loaded Mac could time out a photo before the fake analysis even started, so
    /// counts of analyser calls and failed photos came out wrong. Tests of the time limit itself pass a small one.
    func makeEngine(_ library: LALibrary, _ analyzer: LAAnalyzing, conditions: LAConditions = LAFakeConditions(),
                    chunk: Int = 5, budget: TimeInterval = 100_000) -> LibraryAnalysisEngine {
        let engine = LibraryAnalysisEngine(library: library, analyzer: analyzer, store: LibraryAnalysisStore(directory: directory),
                                           runStore: LibraryAnalysisRunStore(directory: directory), conditions: conditions,
                                           clock: LAFakeClock())
        engine.calendar = LATestCalendar.utc
        engine.chunkSize = chunk
        engine.assetBudget = budget
        return engine
    }

    var store: LibraryAnalysisStore { LibraryAnalysisStore(directory: directory) }
    var runStore: LibraryAnalysisRunStore { LibraryAnalysisRunStore(directory: directory) }
}

// MARK: - Engine

final class LibraryAnalysisEngineTests: LibraryAnalysisTestCase {
    func testRunsEveryPhotoNewestYearFirstAndFinishes() async {
        let library = LAFakeLibrary(laStubs(years: [2023, 2025, 2024], perYear: 4))
        let analyzer = LAFakeAnalyzer()
        let engine = makeEngine(library, analyzer)
        var updates: [LAProgress] = []
        engine.onProgress = { updates.append($0) }
        let outcome = await engine.run(stop: LAStopFlag())
        XCTAssertEqual(outcome, .finished)
        XCTAssertEqual(analyzer.calls.count, 12)
        XCTAssertEqual(analyzer.calls.prefix(4).allSatisfy { $0.hasPrefix("p2025") }, true, "newest year first")
        XCTAssertEqual(analyzer.calls.suffix(4).allSatisfy { $0.hasPrefix("p2023") }, true)
        let state = runStore.load()
        XCTAssertEqual(state.phase, .finished)
        XCTAssertEqual(state.total, 12)
        XCTAssertEqual(state.yearsDone, [2025, 2024, 2023])
        XCTAssertEqual(store.counts().analysed, 12)
        XCTAssertEqual(updates.last?.analysed, 12)
        XCTAssertEqual(updates.last?.total, 12)
    }

    func testResumeAfterAStopAtEveryChunkBoundary() async {
        let stubs = laStubs(years: [2024, 2025], perYear: 12)
        for boundary in stride(from: 5, through: 20, by: 5) {
            resetDirectory()
            let library = LAFakeLibrary(stubs)
            let analyzer = LAFakeAnalyzer()
            let first = makeEngine(library, analyzer)
            let stop = LAStopFlag()
            var analysedBeforeStop = 0
            first.afterChunk = { _ in
                if analyzer.calls.count >= boundary {
                    analysedBeforeStop = analyzer.calls.count
                    stop.expire()
                }
            }
            let outcome = await first.run(stop: stop)
            XCTAssertEqual(outcome, .paused(.expired), "boundary \(boundary)")
            XCTAssertEqual(runStore.load().phase, .paused)
            // Relaunch: new store objects on the same files.
            let second = makeEngine(library, analyzer)
            let resumed = await second.run(stop: LAStopFlag())
            XCTAssertEqual(resumed, .finished, "boundary \(boundary)")
            XCTAssertEqual(analyzer.calls.count, 24, "no photo analysed twice (stopped after \(analysedBeforeStop))")
            XCTAssertEqual(Set(analyzer.calls).count, 24)
            XCTAssertEqual(store.counts().analysed, 24)
        }
    }

    func testResumeAfterAStopInTheMiddleOfAChunkAtEveryPhoto() async {
        let stubs = laStubs(years: [2025], perYear: 11)
        for position in 0..<11 {
            resetDirectory()
            let library = LAFakeLibrary(stubs)
            let analyzer = LAFakeAnalyzer()
            let victim = library.all.sorted { ($0.created ?? 0) > ($1.created ?? 0) }[position].id
            analyzer.hanging = [victim]
            let first = makeEngine(library, analyzer, chunk: 4)
            first.assetBudget = 100_000
            // The app stops while the victim is being read: its row stays "started".
            let task = Task { await first.run(stop: LAStopFlag()) }
            while analyzer.count(victim) == 0 { try? await Task.sleep(nanoseconds: 1_000_000) }
            task.cancel()
            _ = await task.value
            analyzer.stopHanging()
            XCTAssertEqual(store.key(for: victim)?.status, .pending, "position \(position)")
            XCTAssertEqual(store.key(for: victim)?.attempts, 0, "a clean stop is not counted against the photo")
            // Relaunch: the victim is tried once more and everything finishes.
            let retry = LAFakeAnalyzer()
            let second = makeEngine(library, retry, chunk: 4)
            let outcome = await second.run(stop: LAStopFlag())
            XCTAssertEqual(outcome, .finished, "position \(position)")
            XCTAssertEqual(retry.count(victim), 1)
            XCTAssertEqual(retry.calls.count, 11 - position, "only what was not finished is read again")
            XCTAssertEqual(store.key(for: victim)?.status, .done)
            XCTAssertEqual(store.counts().analysed, 11)
        }
    }

    func testAPhotoThatStopsTheAppTwiceIsSkippedForGood() async {
        let library = LAFakeLibrary(laStubs(years: [2025], perYear: 3))
        let victim = "p2025-2" // newest, read first
        // The app is killed while the photo is read, twice: only the "started" marks are left.
        let stub = library.all.first { $0.id == victim }!
        store.markStarted(stub)
        store.markStarted(stub)
        XCTAssertEqual(store.key(for: victim)?.attempts, 2)
        let analyzer = LAFakeAnalyzer()
        let outcome = await makeEngine(library, analyzer).run(stop: LAStopFlag())
        XCTAssertEqual(outcome, .finished)
        XCTAssertEqual(analyzer.count(victim), 0, "never tried a third time")
        XCTAssertEqual(store.key(for: victim)?.status, .failed)
        XCTAssertEqual(store.counts().failed, 1)
        XCTAssertEqual(store.counts().analysed, 3)
    }

    func testCleanStopsByIOSNeverMakeTheAnalysisGiveUpOnAPhoto() async {
        let library = LAFakeLibrary(laStubs(years: [2025], perYear: 3))
        let victim = "p2025-2"
        for stop in 0..<3 {
            let analyzer = LAFakeAnalyzer()
            analyzer.hanging = [victim]
            let engine = makeEngine(library, analyzer)
            engine.assetBudget = 100_000
            let task = Task { await engine.run(stop: LAStopFlag()) }
            var waited = 0
            while analyzer.count(victim) == 0 && waited < 3_000 {
                try? await Task.sleep(nanoseconds: 1_000_000)
                waited += 1
            }
            if analyzer.count(victim) == 0 {
                XCTFail("given up on the photo after \(stop) clean stops")
                task.cancel()
                _ = await task.value
                return
            }
            task.cancel()
            _ = await task.value
            analyzer.stopHanging()
        }
        XCTAssertEqual(store.key(for: victim)?.attempts, 0)
        let analyzer = LAFakeAnalyzer()
        let outcome = await makeEngine(library, analyzer).run(stop: LAStopFlag())
        XCTAssertEqual(outcome, .finished)
        XCTAssertEqual(analyzer.count(victim), 1, "read again after three background stops, not given up")
        XCTAssertEqual(store.key(for: victim)?.status, .done)
    }

    func testFailingAndSlowPhotosNeverStallTheRun() async {
        let library = LAFakeLibrary(laStubs(years: [2025], perYear: 8))
        let analyzer = LAFakeAnalyzer()
        analyzer.failing = ["p2025-1", "p2025-5"]
        analyzer.hanging = ["p2025-3"]
        defer { analyzer.stopHanging() }
        let engine = makeEngine(library, analyzer, budget: 20) // 20 ms with the fake clock: the slow photo times out
        let outcome = await engine.run(stop: LAStopFlag())
        XCTAssertEqual(outcome, .finished)
        XCTAssertEqual(store.counts().failed, 3)
        XCTAssertEqual(store.counts().analysed, 8)
        XCTAssertEqual(store.key(for: "p2025-3")?.status, .failed, "too slow counts as failed")
        // A rerun does not try them again.
        let again = LAFakeAnalyzer()
        _ = await makeEngine(library, again).run(stop: LAStopFlag())
        XCTAssertEqual(again.calls, [])
    }

    func testIncrementalRerunReadsOnlyNewAndChangedPhotosAndDropsDeletedOnes() async {
        var stubs = laStubs(years: [2024, 2025], perYear: 5)
        let library = LAFakeLibrary(stubs)
        _ = await makeEngine(library, LAFakeAnalyzer()).run(stop: LAStopFlag())
        XCTAssertEqual(store.counts().analysed, 10)

        // Changed (edited), favorited (no new analysis), deleted, and one new photo.
        let changed = stubs.firstIndex { $0.id == "p2025-0" }!
        stubs[changed].modified = 200
        let favorited = stubs.firstIndex { $0.id == "p2024-1" }!
        stubs[favorited].favorite = true
        stubs.removeAll { $0.id == "p2024-4" }
        stubs.append(LAAssetStub(id: "new-1", modified: 1, created: stubs[0].created! + 60))
        library.set(stubs)

        let analyzer = LAFakeAnalyzer()
        let outcome = await makeEngine(library, analyzer).run(stop: LAStopFlag())
        XCTAssertEqual(outcome, .finished)
        XCTAssertEqual(Set(analyzer.calls), ["p2025-0", "new-1"])
        XCTAssertNil(store.key(for: "p2024-4"), "a deleted photo drops out")
        XCTAssertEqual(store.key(for: "p2024-1")?.favorite, true)
        XCTAssertEqual(store.key(for: "p2025-0")?.modified, 200)
        XCTAssertEqual(store.counts().analysed, 10)
    }

    func testAPhotoMovedToAnotherYearIsFiledThereOnce() async {
        var stubs = laStubs(years: [2024, 2025], perYear: 2)
        let library = LAFakeLibrary(stubs)
        _ = await makeEngine(library, LAFakeAnalyzer()).run(stop: LAStopFlag())
        let index = stubs.firstIndex { $0.id == "p2024-0" }!
        stubs[index].created = LATestCalendar.utc.date(from: DateComponents(year: 2025, month: 6, day: 1))!.timeIntervalSince1970
        stubs[index].modified = 300
        library.set(stubs)
        _ = await makeEngine(library, LAFakeAnalyzer()).run(stop: LAStopFlag())
        XCTAssertEqual(store.counts().rows, 4)
        XCTAssertEqual(store.key(for: "p2024-0")?.modified, 300)
    }

    func testAYearRemovedFromTheLibraryDropsOut() async {
        let library = LAFakeLibrary(laStubs(years: [2020, 2025], perYear: 2))
        _ = await makeEngine(library, LAFakeAnalyzer()).run(stop: LAStopFlag())
        library.set(laStubs(years: [2025], perYear: 2))
        _ = await makeEngine(library, LAFakeAnalyzer()).run(stop: LAStopFlag())
        XCTAssertEqual(store.counts().rows, 2)
    }

    // MARK: Pausing

    func testHeatPausesBeforeAnyPhoto() async {
        let conditions = LAFakeConditions()
        conditions.thermal = .serious
        let analyzer = LAFakeAnalyzer()
        let outcome = await makeEngine(LAFakeLibrary(laStubs(years: [2025], perYear: 3)), analyzer, conditions: conditions)
            .run(stop: LAStopFlag())
        XCTAssertEqual(outcome, .paused(.hot))
        XCTAssertEqual(analyzer.calls, [])
        conditions.thermal = .critical
        XCTAssertEqual(LAPlanner.pauseReason(userPaused: false, expired: false, conditions: conditions), .hot)
        conditions.thermal = .fair
        XCTAssertNil(LAPlanner.pauseReason(userPaused: false, expired: false, conditions: conditions))
    }

    func testHeatBetweenChunksPausesAndSavesState() async {
        let conditions = LAFakeConditions()
        let analyzer = LAFakeAnalyzer()
        let engine = makeEngine(LAFakeLibrary(laStubs(years: [2025], perYear: 12)), analyzer, conditions: conditions)
        engine.afterChunk = { _ in conditions.thermal = .serious }
        let outcome = await engine.run(stop: LAStopFlag())
        XCTAssertEqual(outcome, .paused(.hot))
        XCTAssertEqual(analyzer.calls.count, 5, "stops after the chunk in flight")
        let state = runStore.load()
        XCTAssertEqual(state.phase, .paused)
        XCTAssertEqual(state.pauseReason, .hot)
        XCTAssertEqual(store.counts().analysed, 5)
    }

    func testLowPowerModePausesOnlyInTheBackground() async {
        let conditions = LAFakeConditions()
        conditions.lowPower = true
        conditions.isBackground = true
        let library = LAFakeLibrary(laStubs(years: [2025], perYear: 3))
        let outcome = await makeEngine(library, LAFakeAnalyzer(), conditions: conditions).run(stop: LAStopFlag())
        XCTAssertEqual(outcome, .paused(.lowPower))
        conditions.isBackground = false
        let foreground = await makeEngine(library, LAFakeAnalyzer(), conditions: conditions).run(stop: LAStopFlag())
        XCTAssertEqual(foreground, .finished, "in front, the person chose to run it")
    }

    func testUserPauseStopsAfterThePhotoInFlightAndKeepsTheReason() async {
        let analyzer = LAFakeAnalyzer()
        let stop = LAStopFlag()
        analyzer.beforeAnalyse = { id in if id == "p2025-7" { stop.pauseByUser() } }
        let engine = makeEngine(LAFakeLibrary(laStubs(years: [2025], perYear: 10)), analyzer)
        let outcome = await engine.run(stop: stop)
        XCTAssertEqual(outcome, .paused(.user))
        XCTAssertEqual(analyzer.calls.count, 3)
        XCTAssertEqual(store.counts().analysed, 3, "the photo in flight is saved")
        XCTAssertEqual(runStore.load().pauseReason, .user)
    }

    func testMemoryWarningHalvesTheChunkAndReleasesModels() async {
        let conditions = LAFakeConditions()
        conditions.memoryWarning = 3
        let analyzer = LAFakeAnalyzer()
        let engine = makeEngine(LAFakeLibrary(laStubs(years: [2025], perYear: 30)), analyzer, conditions: conditions, chunk: 10)
        var boundaries: [Int] = []
        engine.afterChunk = { boundaries.append($0) }
        _ = await engine.run(stop: LAStopFlag())
        XCTAssertEqual(analyzer.releases, 1, "one warning, released once")
        XCTAssertEqual(boundaries.first, 5, "the first chunk is half size")
        XCTAssertEqual(store.counts().analysed, 30)
        XCTAssertEqual(LAPlanner.nextChunkSize(current: 200, freshWarning: true), 100)
        XCTAssertEqual(LAPlanner.nextChunkSize(current: 30, freshWarning: true), LAPlanner.minChunkSize)
        XCTAssertEqual(LAPlanner.nextChunkSize(current: 100, freshWarning: false), 125)
        XCTAssertEqual(LAPlanner.nextChunkSize(current: 200, freshWarning: false), 200)
    }

    func testNoPhotosAccessPausesWithoutReading() async {
        let library = LAFakeLibrary(laStubs(years: [2025], perYear: 3))
        library.accessValue = .none
        let analyzer = LAFakeAnalyzer()
        let outcome = await makeEngine(library, analyzer).run(stop: LAStopFlag())
        XCTAssertEqual(outcome, .paused(.noAccess))
        XCTAssertEqual(analyzer.calls, [])
    }

    func testLimitedAccessAnalysesWhatIsVisible() async {
        let library = LAFakeLibrary(laStubs(years: [2025], perYear: 3))
        library.accessValue = .limited
        let outcome = await makeEngine(library, LAFakeAnalyzer()).run(stop: LAStopFlag())
        XCTAssertEqual(outcome, .finished)
    }

    func testSelectedPhotosAccessKeepsResultsForTheRestOfTheLibrary() async {
        let stubs = laStubs(years: [2024, 2025], perYear: 5)
        let library = LAFakeLibrary(stubs)
        _ = await makeEngine(library, LAFakeAnalyzer()).run(stop: LAStopFlag())
        XCTAssertEqual(store.counts().analysed, 10)
        // Access changed to "Selected Photos" with one photo picked: the other nine are out of sight, not gone.
        library.set(Array(stubs.prefix(1)))
        library.accessValue = .limited
        _ = await makeEngine(library, LAFakeAnalyzer()).run(stop: LAStopFlag())
        XCTAssertEqual(store.counts().rows, 10)
        library.set([])
        _ = await makeEngine(library, LAFakeAnalyzer()).run(stop: LAStopFlag())
        XCTAssertEqual(store.counts().rows, 10, "no photos picked must not delete every result")
    }

    // MARK: Planner and budget

    func testPlannerSortsNewestFirstAndSkipsDone() {
        let stubs = laStubs(years: [2025], perYear: 4)
        var stored: [String: LAStoredKey] = [:]
        stored["p2025-0"] = LAStoredKey(modified: 100, favorite: false, status: .done, attempts: 1)
        stored["p2025-1"] = LAStoredKey(modified: 100, favorite: true, status: .done, attempts: 1)
        stored["p2025-2"] = LAStoredKey(modified: 100, favorite: false, status: .pending, attempts: 1)
        stored["p2025-3"] = LAStoredKey(modified: 100, favorite: false, status: .pending, attempts: 2)
        let plan = LAPlanner.plan(stubs: stubs, stored: stored)
        XCTAssertEqual(plan.todo.map(\.id), ["p2025-2"])
        XCTAssertEqual(plan.giveUp.map(\.id), ["p2025-3"])
        XCTAssertEqual(plan.favoriteChanges.map(\.id), ["p2025-1"])
        XCTAssertEqual(plan.unchanged, 2)
        XCTAssertEqual(LAPlanner.chunks(count: 450, size: 200), [0..<200, 200..<400, 400..<450])
        XCTAssertEqual(LAPlanner.chunks(count: 0, size: 200), [])
    }

    func testBudgetEndsASlowOperationWithoutWaitingForIt() async {
        let start = Date()
        let outcome = await LABudget.run(seconds: 30, clock: LAFakeClock()) { () async throws -> Int in
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            return 1
        }
        guard case .timedOut = outcome else { return XCTFail("expected a time-out") }
        XCTAssertLessThan(Date().timeIntervalSince(start), 2)
        let quick = await LABudget.run(seconds: 30, clock: LAFakeClock()) { () async throws -> Int in 7 }
        guard case .value(7) = quick else { return XCTFail("expected the value") }
    }

    // MARK: Damaged and old files

    func testDamagedStoreFileIsSetAsideAndAFreshOneStarts() throws {
        try Data("this is not a database at all, just some text that fills the header".utf8)
            .write(to: directory.appendingPathComponent(LibraryAnalysisStore.fileName))
        let store = LibraryAnalysisStore(directory: directory)
        XCTAssertEqual(store.setAside.count, 1)
        store.save(LARecord(stub: LAAssetStub(id: "a", modified: 1, created: 0)))
        XCTAssertEqual(store.key(for: "a")?.status, .done)
        XCTAssertTrue(FileManager.default.fileExists(atPath: store.setAside[0].path), "set aside, not deleted")
    }

    func testStoreFromAnotherSchemaVersionIsSetAside() throws {
        do {
            let old = LibraryAnalysisStore(directory: directory)
            old.save(LARecord(stub: LAAssetStub(id: "old", modified: 1, created: 0)))
        }
        // Mark it as written by a newer version.
        var handle: OpaquePointer?
        XCTAssertEqual(sqlite3_open(directory.appendingPathComponent(LibraryAnalysisStore.fileName).path, &handle), SQLITE_OK)
        sqlite3_exec(handle, "PRAGMA user_version = 99", nil, nil, nil)
        sqlite3_close(handle)
        let store = LibraryAnalysisStore(directory: directory)
        XCTAssertEqual(store.setAside.count, 1)
        XCTAssertNil(store.key(for: "old"), "starts clean")
    }

    func testStoreSurvivesReopening() {
        let first = LibraryAnalysisStore(directory: directory)
        var record = LARecord(stub: LAAssetStub(id: "x", modified: 5, created: 1_700_000_000, favorite: true, burstID: "b",
                                                subtypes: [.livePhoto], pixelWidth: 4000, pixelHeight: 3000))
        record.exif = LAExif(make: "Canon", model: "Canon EOS R6", lens: "RF24-105mm F4 L IS USM", focalLength: 50,
                             focalLength35: nil, fNumber: 4, exposureTime: 0.004, iso: 400, hour: 9, cropFactor: 1)
        record.pixels = LAPixelResult(aesthetics: 0.8, source: .vision, isUtility: false,
                                      slide: LASlideMeasure(side: .left, calmFraction: 0.5, tone: .dark, subjectStrength: 0.7))
        record.slideScore = 0.66
        first.save(record)
        let second = LibraryAnalysisStore(directory: directory)
        XCTAssertEqual(second.record("x"), record)
    }

    func testDamagedRunFileIsSetAsideAndOldSchemaStartsFresh() throws {
        let file = directory.appendingPathComponent("run.json")
        try Data("{ not json".utf8).write(to: file)
        let runStore = LibraryAnalysisRunStore(directory: directory)
        XCTAssertEqual(runStore.load().phase, .idle)
        XCTAssertEqual(runStore.setAside.count, 1)
        var future = LARunState()
        future.schema = 99
        future.phase = .running
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        try encoder.encode(future).write(to: file)
        XCTAssertEqual(runStore.load().phase, .idle)
        // A good file round-trips.
        var state = LARunState()
        state.phase = .paused
        state.pauseReason = .hot
        state.total = 42
        runStore.save(state)
        XCTAssertEqual(LibraryAnalysisRunStore(directory: directory).load(), state)
    }

    func testRunIsUsableAfterTheStoreFileWasDamaged() async throws {
        let library = LAFakeLibrary(laStubs(years: [2025], perYear: 4))
        _ = await makeEngine(library, LAFakeAnalyzer()).run(stop: LAStopFlag())
        let file = directory.appendingPathComponent(LibraryAnalysisStore.fileName)
        for suffix in ["-wal", "-shm"] { try? FileManager.default.removeItem(atPath: file.path + suffix) }
        try Data(repeating: 0x41, count: 8192).write(to: file)
        let analyzer = LAFakeAnalyzer()
        let outcome = await makeEngine(library, analyzer).run(stop: LAStopFlag())
        XCTAssertEqual(outcome, .finished)
        XCTAssertEqual(analyzer.calls.count, 4, "starts again cleanly")
    }
}


/// The statistics read the store a page at a time and leave it free while they work (a heart tap on the
/// main thread waited for the whole read on a large library).
final class LibraryAnalysisStorePagingTests: LibraryAnalysisTestCase {
    private func done(_ id: String, make: String?, created: Double?) -> LARecord {
        var record = LARecord(stub: LAAssetStub(id: id, modified: 1, created: created), status: .done)
        record.exif.make = make
        return record
    }

    func testEveryFinishedRowComesOnceInCameraOrderAcrossPages() {
        let store = self.store
        let records = [done("e", make: "Zed", created: 5), done("a", make: nil, created: nil), done("c", make: "Acme", created: 2),
                       done("b", make: "Acme", created: 1), done("d", make: "Acme", created: 2)]
        for record in records { store.save(record, calendar: LATestCalendar.utc) }
        var seen: [String] = []
        store.enumerateDone(pageSize: 2) { seen.append($0.stub.id) }
        XCTAssertEqual(seen, ["a", "b", "c", "d", "e"])
    }

    func testTheStoreIsFreeWhileTheStatisticsWork() {
        let store = self.store
        for index in 0..<3 { store.save(done("p\(index)", make: "Acme", created: Double(index)), calendar: LATestCalendar.utc) }
        var waited = false
        store.enumerateDone { _ in
            guard !waited else { return }
            waited = true
            let answered = DispatchSemaphore(value: 0)
            DispatchQueue.global().async {
                _ = store.counts()
                answered.signal()
            }
            XCTAssertEqual(answered.wait(timeout: .now() + 2), .success, "another caller waited for the whole read")
        }
        XCTAssertTrue(waited)
    }
}
