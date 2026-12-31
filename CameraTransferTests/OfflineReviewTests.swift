import XCTest
import CoreGraphics
import ImageIO
@testable import CameraTransfer

/// Ready for offline review: the order of work, room under the limit, the loader's choice, the store and the
/// preparer with Photos injected. All data is synthetic; the photo library is never read.
@MainActor
final class OfflineReviewTests: XCTestCase {
    private var folder: URL!
    private let locale = Locale(identifier: "en_US")

    override func setUp() {
        super.setUp()
        folder = CullTestSupport.temporaryDirectory()
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: folder)
        super.tearDown()
    }

    /// Photos as the fake sees them: what was asked for, in order, and what each photo gives.
    final class FakePhotos: OfflineReviewPhotos, @unchecked Sendable {
        private let lock = NSLock()
        private var asked: [String] = []
        var outcomes: [String: OfflineCopyOutcome] = [:]
        var bytes = 1000
        /// Runs after each request (on the test's actor), e.g. to change the setting mid-run.
        var after: ((String) -> Void)?

        var requests: [String] { lock.lock(); defer { lock.unlock() }; return asked }

        func makeCopy(of photo: String, at url: URL) async -> OfflineCopyOutcome {
            lock.lock()
            asked.append(photo)
            let outcome = outcomes[photo] ?? .written(bytes: bytes, longEdge: 5000)
            lock.unlock()
            if case .written(let size, _) = outcome {
                try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                try? Data(count: size).write(to: url)
            }
            after?(photo)
            return outcome
        }
    }

    private func session(_ id: String, _ photos: [String], recency: Double = 0, picks: [String] = [], focus: [String] = [],
                         rejected: Set<String> = []) -> OfflineReviewSession {
        OfflineReviewSession(id: id, recency: Date(timeIntervalSince1970: recency), photos: photos, picks: picks,
                             focus: focus, rejected: rejected)
    }

    private func preparer(_ fake: FakePhotos, store: OfflineReviewStore, sessions: [OfflineReviewSession], open: String? = nil,
                          switchOn: Bool = true, online: Bool = true,
                          memoryShort: @escaping () -> Bool = { false }) -> OfflineReviewPreparer {
        let box = SessionsBox(sessions)
        let preparer = OfflineReviewPreparer(store: store, photos: fake, sessions: { box.value }, openSessionID: { open },
                                             switchOn: { switchOn }, isForeground: { true }, memoryShort: memoryShort,
                                             isOnline: { online })
        preparer.retryDelay = .milliseconds(1)
        preparer.estimatedBytes = 1000
        boxes[ObjectIdentifier(preparer)] = box
        return preparer
    }

    final class SessionsBox: @unchecked Sendable {
        var value: [OfflineReviewSession]
        init(_ value: [OfflineReviewSession]) { self.value = value }
    }
    private var boxes: [ObjectIdentifier: SessionsBox] = [:]

    private func run(_ preparer: OfflineReviewPreparer) async {
        preparer.kick()
        await preparer.waitUntilIdle()
    }

    // MARK: The setting

    func testNothingIsAskedForWhileTheSwitchIsOff() async {
        let fake = FakePhotos()
        let store = OfflineReviewStore(folder: folder)
        let prep = preparer(fake, store: store, sessions: [session("a", ["p1", "p2"])], switchOn: false)
        await run(prep)
        XCTAssertEqual(fake.requests, [])
        XCTAssertEqual(prep.statuses["a"]?.state, .needsSwitch)
        XCTAssertEqual(prep.statuses["a"]?.ready, 0)
    }

    func testTheRealCopyMakerAsksNothingWhileTheSwitchIsOff() async {
        let defaults = UserDefaults.standard
        let before = defaults.object(forKey: SettingsKey.cullAllowICloudDownload)
        defaults.set(false, forKey: SettingsKey.cullAllowICloudDownload)
        defer { defaults.set(before, forKey: SettingsKey.cullAllowICloudDownload) }
        // A made-up identifier: with the switch off it is not even looked up.
        let outcome = await PhotosOfflineCopyMaker().makeCopy(of: "synthetic-id", at: folder.appendingPathComponent("x.heic"))
        XCTAssertEqual(outcome, .notGiven)
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.appendingPathComponent("x.heic").path))
    }

    func testTurningTheSwitchOffMidRunStopsAtOnce() async {
        let fake = FakePhotos()
        var on = true
        let store = OfflineReviewStore(folder: folder)
        let only = session("a", ["p1", "p2", "p3"])
        let prep = OfflineReviewPreparer(store: store, photos: fake, sessions: { [only] },
                                         openSessionID: { nil }, switchOn: { on }, isForeground: { true },
                                         memoryShort: { false }, isOnline: { true })
        prep.kick()
        // The first photo is fetched, then the setting goes off.
        while fake.requests.isEmpty { await Task.yield() }
        on = false
        await prep.waitUntilIdle()
        XCTAssertLessThanOrEqual(fake.requests.count, 2)
        XCTAssertEqual(prep.statuses["a"]?.state, .needsSwitch)
    }

    // MARK: Order

    func testTheOpenCullComesFirstThenTheMostRecent() {
        let steps = OfflineReviewPlan.steps(sessions: [session("old", ["o1"], recency: 1),
                                                       session("new", ["n1"], recency: 5),
                                                       session("open", ["x1"], recency: 0)],
                                            openID: "open", ready: [])
        XCTAssertEqual(steps.map(\.photo), ["x1", "n1", "o1"])
    }

    func testWithinACullTheOpenBurstThenPicksThenTheNearestFrames() {
        let photos = (0..<10).map { "p\($0)" }
        let order = OfflineReviewPlan.order(session("a", photos, picks: ["p7", "p2"], focus: ["p5"]))
        XCTAssertEqual(Array(order.prefix(3)), ["p5", "p7", "p2"])
        // Next the frames one away from p5, p7 or p2 (in review order), then two away, and so on.
        XCTAssertEqual(Array(order[3..<8]), ["p1", "p3", "p4", "p6", "p8"])
        XCTAssertEqual(Set(order), Set(photos))
        XCTAssertEqual(order.count, photos.count)
    }

    func testWithoutPicksTheReviewOrderIsKept() {
        XCTAssertEqual(OfflineReviewPlan.order(session("a", ["c", "a", "b"])), ["c", "a", "b"])
    }

    func testRejectedAndReadyPhotosAreLeftOutAndSharedOnesFetchedOnce() {
        let steps = OfflineReviewPlan.steps(sessions: [session("a", ["p1", "p2", "p3"], recency: 2, rejected: ["p2"]),
                                                       session("b", ["p3", "p4"], recency: 1)],
                                            openID: nil, ready: ["p1"])
        XCTAssertEqual(steps, [.init(session: "a", photo: "p3"), .init(session: "b", photo: "p4")])
    }

    func testThePreparerWorksInPlanOrderAndNeverFetchesARejectedPhoto() async {
        let fake = FakePhotos()
        let store = OfflineReviewStore(folder: folder)
        let prep = preparer(fake, store: store,
                            sessions: [session("old", ["o1", "o2"], recency: 1, rejected: ["o2"]),
                                       session("open", ["x1", "x2", "x3"], recency: 0, picks: ["x3"])],
                            open: "open")
        await run(prep)
        XCTAssertEqual(fake.requests, ["x3", "x2", "x1", "o1"])
        XCTAssertEqual(prep.statuses["open"], OfflineReviewStatus(state: .ready, ready: 3, total: 3))
        XCTAssertEqual(prep.statuses["old"], OfflineReviewStatus(state: .ready, ready: 1, total: 1))
    }

    // MARK: Resume

    func testAReadyPhotoIsNeverFetchedAgain() async {
        let fake = FakePhotos()
        let store = OfflineReviewStore(folder: folder)
        let prep = preparer(fake, store: store, sessions: [session("a", ["p1", "p2", "p3"])])
        await run(prep)
        XCTAssertEqual(fake.requests, ["p1", "p2", "p3"])
        // A new launch: the store is read from disk; nothing is fetched again.
        let fake2 = FakePhotos()
        let prep2 = preparer(fake2, store: OfflineReviewStore(folder: folder), sessions: [session("a", ["p1", "p2", "p3", "p4"])])
        await run(prep2)
        XCTAssertEqual(fake2.requests, ["p4"])
    }

    func testAStopMidRunResumesWhereItStopped() async {
        let fake = FakePhotos()
        var short = false
        let store = OfflineReviewStore(folder: folder)
        let prep = preparer(fake, store: store, sessions: [session("a", ["p1", "p2", "p3"])], memoryShort: { short })
        fake.after = { photo in if photo == "p1" { short = true } }
        prep.retryDelay = .seconds(60)
        prep.kick()
        while prep.statuses["a"]?.state != .memoryShort { await Task.yield() }
        // The app left the screen while paused.
        prep.pauseForBackground()
        await prep.waitUntilIdle()
        XCTAssertEqual(fake.requests, ["p1"])
        short = false
        fake.after = nil
        await run(prep)
        XCTAssertEqual(fake.requests, ["p1", "p2", "p3"])
    }

    func testACopyIOSPurgedIsNotReadyAndIsFetchedAgain() async {
        let fake = FakePhotos()
        let store = OfflineReviewStore(folder: folder)
        let prep = preparer(fake, store: store, sessions: [session("a", ["p1", "p2"])])
        await run(prep)
        try? FileManager.default.removeItem(at: store.fileURL(for: "p2"))
        XCTAssertNil(store.copy(for: "p2"))
        await run(prep)
        XCTAssertEqual(fake.requests, ["p1", "p2", "p2"])
        XCTAssertEqual(prep.statuses["a"]?.state, .ready)
    }

    // MARK: Failures

    func testAPhotoPhotosCouldNotGiveIsNotCountedReady() async {
        let fake = FakePhotos()
        fake.outcomes["p2"] = .notGiven
        let store = OfflineReviewStore(folder: folder)
        let prep = preparer(fake, store: store, sessions: [session("a", ["p1", "p2", "p3"])])
        await run(prep)
        XCTAssertEqual(prep.statuses["a"], OfflineReviewStatus(state: .incomplete, ready: 2, total: 3, failed: 1))
        XCTAssertNil(store.copy(for: "p2"))
        XCTAssertEqual(OfflineReviewWording.line(prep.statuses["a"]!, locale: locale),
                       "2 of 3 ready offline. Photos couldn't give 1 photo; they are tried again later")
    }

    func testNoConnectionPausesWithoutCountingAFailure() async {
        let fake = FakePhotos()
        fake.outcomes["p1"] = .notGiven
        let store = OfflineReviewStore(folder: folder)
        let prep = preparer(fake, store: store, sessions: [session("a", ["p1", "p2"])], online: false)
        prep.retryDelay = .seconds(60)
        prep.kick()
        while prep.statuses["a"]?.state != .noConnection { await Task.yield() }
        XCTAssertEqual(prep.statuses["a"]?.failed, 0)
        XCTAssertEqual(prep.statuses["a"]?.ready, 0)
        XCTAssertEqual(fake.requests, ["p1"])
        prep.pauseForBackground()
        await prep.waitUntilIdle()
    }

    func testAPhotoNoLongerInTheLibraryIsLeftOut() async {
        let fake = FakePhotos()
        fake.outcomes["p2"] = .gone
        let store = OfflineReviewStore(folder: folder)
        let prep = preparer(fake, store: store, sessions: [session("a", ["p1", "p2", "p3"])])
        await run(prep)
        XCTAssertEqual(prep.statuses["a"], OfflineReviewStatus(state: .ready, ready: 2, total: 2))
    }

    // MARK: Memory

    func testItPausesWhileTheMemoryGateSaysSoAndGoesOnAfter() async {
        let fake = FakePhotos()
        var calls = 0
        let store = OfflineReviewStore(folder: folder)
        // Short for the first two checks.
        let prep = preparer(fake, store: store, sessions: [session("a", ["p1", "p2"])],
                            memoryShort: { calls += 1; return calls <= 2 })
        await run(prep)
        XCTAssertGreaterThanOrEqual(calls, 3)
        XCTAssertEqual(fake.requests, ["p1", "p2"])
        XCTAssertEqual(prep.statuses["a"]?.state, .ready)
    }

    func testNothingIsFetchedWhileMemoryIsShort() async {
        let fake = FakePhotos()
        let store = OfflineReviewStore(folder: folder)
        let prep = preparer(fake, store: store, sessions: [session("a", ["p1"])], memoryShort: { true })
        prep.retryDelay = .seconds(60)
        prep.kick()
        while prep.statuses["a"]?.state != .memoryShort { await Task.yield() }
        XCTAssertEqual(fake.requests, [])
        prep.pauseForBackground()
        await prep.waitUntilIdle()
        XCTAssertEqual(prep.statuses["a"]?.state, .inBackground)
    }

    // MARK: Room

    func testEvictionTakesTheOldestCullFirstAndNeverTheOneInReview() {
        let held = [OfflineReviewRoom.Held(photo: "open1", bytes: 10, sessions: ["open"]),
                    OfflineReviewRoom.Held(photo: "mid1", bytes: 10, sessions: ["mid"]),
                    OfflineReviewRoom.Held(photo: "old1", bytes: 10, sessions: ["old"]),
                    OfflineReviewRoom.Held(photo: "gone1", bytes: 10, sessions: ["finished"])]
        let rank = ["open": 0, "mid": 1, "old": 2]
        // A photo for "mid" needs 20 bytes under a 40-byte cap: the finished cull's photo, then the oldest's go.
        XCTAssertEqual(OfflineReviewRoom.evictions(held: held, incoming: 20, cap: 40, rank: rank, forRank: 1, protected: ["open"]),
                       ["gone1", "old1"])
        // Room that could only come from the cull in review (or one before): none is made.
        XCTAssertNil(OfflineReviewRoom.evictions(held: held, incoming: 40, cap: 40, rank: rank, forRank: 1, protected: ["open"]))
        // The open cull is protected even when it is not first.
        XCTAssertNil(OfflineReviewRoom.evictions(held: held, incoming: 40, cap: 40, rank: ["open": 3, "mid": 0, "old": 1],
                                                 forRank: 0, protected: ["open"]))
        XCTAssertEqual(OfflineReviewRoom.evictions(held: held, incoming: 0, cap: 40, rank: rank, forRank: 0, protected: []), [])
    }

    func testTheLimitStopsTheWorkWithoutTouchingTheCullInReview() async {
        let fake = FakePhotos()
        // Room for three copies.
        let store = OfflineReviewStore(folder: folder, cap: 3000)
        let prep = preparer(fake, store: store,
                            sessions: [session("open", ["x1", "x2"], recency: 0), session("other", ["o1", "o2", "o3"], recency: 9)],
                            open: "open")
        await run(prep)
        XCTAssertEqual(fake.requests, ["x1", "x2", "o1"])
        XCTAssertNotNil(store.copy(for: "x1"))
        XCTAssertNotNil(store.copy(for: "x2"))
        XCTAssertEqual(prep.statuses["open"]?.state, .ready)
        XCTAssertEqual(prep.statuses["other"], OfflineReviewStatus(state: .storageFull, ready: 1, total: 3))
        XCTAssertLessThanOrEqual(store.usedBytes, store.cap)
    }

    func testANewerCullTakesRoomFromAnOlderOne() async {
        let fake = FakePhotos()
        let store = OfflineReviewStore(folder: folder, cap: 2000)
        let box = SessionsBox([session("old", ["o1", "o2"], recency: 1)])
        let prep = OfflineReviewPreparer(store: store, photos: fake, sessions: { box.value }, openSessionID: { nil },
                                         switchOn: { true }, isForeground: { true }, memoryShort: { false }, isOnline: { true })
        prep.estimatedBytes = 1000
        await run(prep)
        XCTAssertEqual(store.readyPhotos(), ["o1", "o2"])
        box.value = [session("old", ["o1", "o2"], recency: 1), session("new", ["n1"], recency: 5)]
        await run(prep)
        XCTAssertNotNil(store.copy(for: "n1"))
        XCTAssertEqual(store.readyPhotos().count, 2)
        XCTAssertEqual(prep.statuses["new"]?.state, .ready)
    }

    // MARK: Finishing

    func testCopiesGoWhenTheReviewFinishesOrTheCullIsRemoved() async {
        let fake = FakePhotos()
        let store = OfflineReviewStore(folder: folder)
        let box = SessionsBox([session("a", ["p1", "shared"], recency: 2), session("b", ["shared", "b1"], recency: 1)])
        let prep = OfflineReviewPreparer(store: store, photos: fake, sessions: { box.value }, openSessionID: { nil },
                                         switchOn: { true }, isForeground: { true }, memoryShort: { false }, isOnline: { true })
        await run(prep)
        let p1 = store.fileURL(for: "p1"), shared = store.fileURL(for: "shared")
        XCTAssertTrue(FileManager.default.fileExists(atPath: p1.path))
        // "a" is finished (it leaves the list).
        box.value = [session("b", ["shared", "b1"], recency: 1)]
        await run(prep)
        XCTAssertFalse(FileManager.default.fileExists(atPath: p1.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: shared.path), "still wanted by b")
        XCTAssertNil(prep.statuses["a"])
        box.value = []
        await run(prep)
        XCTAssertEqual(store.readyPhotos(), [])
        XCTAssertEqual(store.usedBytes, 0)
    }

    func testCopiesGoEvenWhileTheSwitchIsOff() async {
        let fake = FakePhotos()
        let store = OfflineReviewStore(folder: folder)
        await run(preparer(fake, store: store, sessions: [session("a", ["p1"])]))
        await run(preparer(fake, store: store, sessions: [], switchOn: false))
        XCTAssertEqual(store.readyPhotos(), [])
    }

    // MARK: The loader

    func testTheLoaderPrefersTheCopyOnlyWhenTheLocalPictureIsSmall() {
        // The small local preview of an original in iCloud.
        XCTAssertTrue(OfflineReviewLoader.prefersCopy(localLongEdge: 1024, wanted: 5000, photoLongEdge: 6000, copyLongEdge: 5000))
        // Nothing local at all.
        XCTAssertTrue(OfflineReviewLoader.prefersCopy(localLongEdge: nil, wanted: 5000, photoLongEdge: 6000, copyLongEdge: 5000))
        // The original is on this device: Photos' own picture is used.
        XCTAssertFalse(OfflineReviewLoader.prefersCopy(localLongEdge: 5000, wanted: 5000, photoLongEdge: 6000, copyLongEdge: 5000))
        // A small photo, given whole.
        XCTAssertFalse(OfflineReviewLoader.prefersCopy(localLongEdge: 3000, wanted: 5000, photoLongEdge: 3000, copyLongEdge: 3000))
        // A neighbour's reduced copy asked at 2048 px.
        XCTAssertFalse(OfflineReviewLoader.prefersCopy(localLongEdge: 2048, wanted: 2048, photoLongEdge: 6000, copyLongEdge: 5000))
        // No copy.
        XCTAssertFalse(OfflineReviewLoader.prefersCopy(localLongEdge: 512, wanted: 5000, photoLongEdge: 6000, copyLongEdge: 0))
    }

    func testTheCopyIsAsLargeAsTheReviewShows() {
        XCTAssertEqual(OfflineReviewLive.longEdge, CullImageCache.displaySize)
    }

    func testACopyIsWrittenAsAnImageAtItsFullSize() throws {
        let width = 600, height = 400
        let context = try XCTUnwrap(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                              space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        for x in stride(from: 0, to: width, by: 10) {
            context.setFillColor(CGColor(red: CGFloat(x) / CGFloat(width), green: 0.3, blue: 0.6, alpha: 1))
            context.fill(CGRect(x: x, y: 0, width: 5, height: height))
        }
        let image = try XCTUnwrap(context.makeImage())
        let url = folder.appendingPathComponent("copy.heic")
        let bytes = try XCTUnwrap(PhotosOfflineCopyMaker.write(image, to: url))
        XCTAssertGreaterThan(bytes, 0)
        let source = try XCTUnwrap(CGImageSourceCreateWithURL(url as CFURL, nil))
        let properties = try XCTUnwrap(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])
        XCTAssertEqual(properties[kCGImagePropertyPixelWidth] as? Int, width)
        XCTAssertEqual(properties[kCGImagePropertyPixelHeight] as? Int, height)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), ["copy.heic"], "no part file left")
    }

    // MARK: Words

    func testTheStatusLines() {
        func line(_ state: OfflineReviewStatus.State, _ ready: Int, _ total: Int, failed: Int = 0) -> String {
            OfflineReviewWording.line(OfflineReviewStatus(state: state, ready: ready, total: total, failed: failed),
                                      cap: 4 * 1024 * 1024 * 1024, locale: locale)
        }
        XCTAssertEqual(line(.ready, 1903, 1903), "Ready offline: all 1,903 photos")
        XCTAssertEqual(line(.working, 412, 1903), "Getting full-size photos: 412 of 1,903")
        XCTAssertEqual(line(.noConnection, 412, 1903), "Paused: no connection. 412 of 1,903 ready offline")
        XCTAssertEqual(line(.needsSwitch, 0, 10), "Not ready offline: needs Let Photos Download iCloud Originals")
        XCTAssertTrue(line(.storageFull, 5, 10).hasPrefix("5 of 10 ready offline. The "))
        XCTAssertTrue(line(.storageFull, 5, 10).hasSuffix(" limit is reached"))
        XCTAssertEqual(OfflineReviewWording.kind(.ready), .done)
        XCTAssertEqual(OfflineReviewWording.kind(.needsSwitch), .needsYou)
        for state in [OfflineReviewStatus.State.ready, .working, .waiting, .needsSwitch, .noConnection, .memoryShort,
                      .inBackground, .storageFull, .incomplete] {
            let text = line(state, 1, 2, failed: 1)
            XCTAssertFalse(text.lowercased().contains("set aside"))
            XCTAssertEqual(text.first.map { String($0) }, text.first.map { String($0).uppercased() }, text)
        }
    }

    func testStatusIsWaitingForACullNotReachedYet() {
        let status = OfflineReviewPreparer.status(of: session("b", ["p1", "p2"]), ready: ["p1"], failed: [], working: "a", pause: nil)
        XCTAssertEqual(status, OfflineReviewStatus(state: .waiting, ready: 1, total: 2))
    }
}

extension OfflineReviewTests {
    func testTheSettingsFooterSaysWhatTheSwitchNowDoes() {
        let text = OfflineReviewWording.settingsFooter(used: 0, cap: 4 * 1024 * 1024 * 1024)
        XCTAssertTrue(text.contains("offline"))
        XCTAssertTrue(text.contains("storage"))
        XCTAssertTrue(text.contains("data"))
        XCTAssertTrue(text.contains("Photos (not this app)"))
        XCTAssertFalse(text.contains("(now"))
        XCTAssertTrue(OfflineReviewWording.settingsFooter(used: 5_000_000).contains("(now "))
    }
}
