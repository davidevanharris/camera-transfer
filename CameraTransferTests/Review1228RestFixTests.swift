import XCTest
@testable import CameraTransfer

/// Fixes from the 28 December diff review (rv-rest): a Ricoh leftover JPEG of another shot, Story's video editor
/// project after hand edits, keep-awake owners shared by two jobs, and a Ricoh wake joining an earlier link's
/// discovery. Synthetic data only.
final class Review1228RestFixTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("rv1228-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    private var documents: URL { root.appendingPathComponent("Documents") }
    private func store() -> LibraryStore {
        LibraryStore(documentsURL: documents, indexDirectory: root.appendingPathComponent("idx"))
    }
    private func deliveries(_ name: String = "deliveries.json") -> AppFileDeliveries {
        AppFileDeliveries(fileURL: root.appendingPathComponent("idx/\(name)"), documentsURL: documents)
    }
    private let plan = WirelessPlan(destination: .photos, videosToPhotos: false)

    private func pair(date: Date? = nil) -> WirelessUnit {
        WirelessUnit(primary: RemotePhoto(folder: "DCIM/100RICOH", filename: "R0000001.JPG", date: date),
                     raw: RemotePhoto(folder: "DCIM/100RICOH", filename: "R0000001.DNG", date: date))
    }

    private final class Downloads: @unchecked Sendable {
        let lock = NSLock()
        var names: [String] = []
        var urls: [String: URL] = [:]
        var failRAW = false
        var content = "old"
        /// When set, the JPEG download writes its bytes and then waits here.
        var hold: CheckedContinuation<Void, Never>?
        var holdJPEG = false
        var holding = false
    }

    private func downloader(_ box: Downloads) -> WirelessTransfer.Downloader {
        { photo, url in
            if box.failRAW && photo.filename.hasSuffix(".DNG") { throw URLError(.networkConnectionLost) }
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(box.content.utf8).write(to: url)
            box.lock.lock()
            box.names.append(photo.filename)
            box.urls[photo.filename] = url
            let wait = box.holdJPEG && photo.filename.hasSuffix(".JPG")
            box.lock.unlock()
            if wait {
                await withCheckedContinuation { continuation in
                    box.lock.lock()
                    box.hold = continuation
                    box.holding = true
                    box.lock.unlock()
                }
            }
        }
    }

    private func transfer(_ deliveries: AppFileDeliveries, _ store: LibraryStore) -> WirelessTransfer {
        WirelessTransfer(camera: .ricoh, store: store, deliveries: deliveries, sender: DeferringWirelessPhotos(),
                         reader: FakePhotosReader(), validate: { _, _ in nil })
    }

    private func real(_ url: URL?) -> String? { url?.resolvingSymlinksInPath().standardizedFileURL.path }

    /// The JPEG of a pair is kept from an attempt the app made in an earlier run (the RAW never came): the record
    /// is copied to a new deliveries file, which this run never wrote.
    private func leftoverFromAnEarlierRun(date: Date? = nil) async throws -> (AppFileDeliveries, LibraryStore, URL) {
        let library = store()
        let first = Downloads()
        first.failRAW = true
        _ = await transfer(deliveries(), library).transfer(pair(date: date), plan: plan, download: downloader(first))
        let old = try XCTUnwrap(first.urls["R0000001.JPG"])
        try FileManager.default.copyItem(at: root.appendingPathComponent("idx/deliveries.json"),
                                         to: root.appendingPathComponent("idx/earlier.json"))
        return (deliveries("earlier.json"), library, old)
    }

    // MARK: 1. Ricoh leftover JPEG

    func testANameOnlyLeftoverFromAnEarlierRunIsNeitherDeliveredNorRemoved() async throws {
        let (later, library, old) = try await leftoverFromAnEarlierRun()
        XCTAssertFalse(later.partialPaths().isEmpty, "the earlier attempt's record is there")
        // Numbering was reset: a new shot is R0000001.JPG now.
        let second = Downloads()
        second.content = "new"
        let result = await transfer(later, library).transfer(pair(), plan: plan, download: downloader(second))
        XCTAssertEqual(second.names, ["R0000001.JPG", "R0000001.DNG"], "the camera's file is downloaded again")
        XCTAssertNotEqual(real(result.localFiles.first), real(old), "the old shot is not delivered in its place")
        XCTAssertEqual(try String(contentsOf: old, encoding: .utf8), "old", "the old shot's copy is kept, not removed")
        XCTAssertEqual(try String(contentsOf: try XCTUnwrap(result.localFiles.first), encoding: .utf8), "new")
        XCTAssertFalse(later.partialPaths().contains(try XCTUnwrap(later.relativePath(old))),
                       "without its record it is offered under not added to Photos")
    }

    func testADatedLeftoverFromAnEarlierRunIsStillUsed() async throws {
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        let (later, library, old) = try await leftoverFromAnEarlierRun(date: date)
        let second = Downloads()
        let result = await transfer(later, library).transfer(pair(date: date), plan: plan, download: downloader(second))
        XCTAssertEqual(second.names, ["R0000001.DNG"], "same path and date: the same shot, used again")
        XCTAssertEqual(real(result.localFiles.first), real(old))
    }

    func testIdentityRule() {
        let now = Date(timeIntervalSince1970: 1_000_000)
        XCTAssertTrue(WirelessTransfer.partialIdentityIsCertain(listedDate: now, writtenAt: nil, now: now))
        XCTAssertFalse(WirelessTransfer.partialIdentityIsCertain(listedDate: nil, writtenAt: nil, now: now))
        XCTAssertTrue(WirelessTransfer.partialIdentityIsCertain(listedDate: nil, writtenAt: now.addingTimeInterval(-60), now: now))
        XCTAssertFalse(WirelessTransfer.partialIdentityIsCertain(listedDate: nil,
                                                                 writtenAt: now.addingTimeInterval(-WirelessTransfer.namelessReuseWindow - 1),
                                                                 now: now))
        XCTAssertFalse(WirelessTransfer.partialIdentityIsCertain(listedDate: nil, writtenAt: now.addingTimeInterval(60), now: now),
                       "a clock step back is not certain")
    }

    func testAFileStillDownloadingIsNeverRemovedByAnotherTransfer() async throws {
        let shared = deliveries()
        let library = store()
        let a = Downloads()
        a.holdJPEG = true
        a.content = "a"
        let running = transfer(shared, library), unit = pair(), plan = self.plan, download = downloader(a)
        let first = Task { await running.transfer(unit, plan: plan, download: download) }
        for _ in 0..<2000 {
            a.lock.lock(); let holding = a.holding; a.lock.unlock()
            if holding { break }
            try await Task.sleep(nanoseconds: 2_000_000)
        }
        a.lock.lock(); let inFlight = a.urls["R0000001.JPG"]; a.lock.unlock()
        let aFile = try XCTUnwrap(inFlight, "the first transfer is writing its JPEG")
        let b = Downloads()
        b.content = "b"
        _ = await transfer(shared, library).transfer(pair(), plan: plan, download: downloader(b))
        XCTAssertTrue(FileManager.default.fileExists(atPath: aFile.path), "the file being written was not removed")
        XCTAssertEqual(try String(contentsOf: aFile, encoding: .utf8), "a")
        XCTAssertNotEqual(real(b.urls["R0000001.JPG"]), real(aFile), "the other transfer wrote beside it")
        a.lock.lock(); let hold = a.hold; a.lock.unlock()
        hold?.resume()
        _ = await first.value
    }

    // MARK: 2. Story › Open in Video Editor

    func testAVideoEditorProjectIsReusedOnlyForTheSamePlanAndTransition() {
        func item(_ n: Int) -> StoryItem {
            StoryItem(StoryCandidate(id: n, videoID: "v1", range: VideoTimeRange(start: Double(n) * 5, end: Double(n) * 5 + 4),
                                     kind: .speech, text: "line \(n)", score: 0.5), reason: "sample")
        }
        let plan = StoryPlan(items: [item(0), item(1)], summary: "", source: .builtIn)
        let memo = StoryEditorProjectMemo(id: UUID(), plan: plan, transition: .crossfade)
        XCTAssertEqual(memo.reusable(plan: plan, transition: .crossfade), memo.id)
        var edited = plan
        edited.items.removeLast()
        edited.source = .yourEdit
        XCTAssertNil(memo.reusable(plan: edited, transition: .crossfade), "a hand edit under the same version number")
        XCTAssertNil(memo.reusable(plan: plan, transition: .cut), "another transition")
    }

    // MARK: 3. Keep awake

    @MainActor
    func testTwoJobsOfTheSameKindKeepTheScreenOnUntilBothEnd() {
        var calls: [Bool] = []
        let original = KeepAwake.apply
        let reports = KeepAwake.reportsActivity
        KeepAwake.apply = { calls.append($0) }
        KeepAwake.reportsActivity = false
        defer {
            KeepAwake.end(.storyEdit)
            KeepAwake.apply = original
            KeepAwake.reportsActivity = reports
        }
        KeepAwake.end(.storyEdit)
        let old = KeepAwake.jobOwner("story-transcribe")
        let new = KeepAwake.jobOwner("story-transcribe")
        XCTAssertNotEqual(old, new)
        KeepAwake.begin(.storyEdit, owner: old)
        KeepAwake.begin(.storyEdit, owner: new)
        KeepAwake.end(.storyEdit, owner: old)
        XCTAssertTrue(KeepAwake.active.contains(.storyEdit), "the old story's run ending leaves the new one's on")
        KeepAwake.end(.storyEdit, owner: old)
        XCTAssertTrue(KeepAwake.active.contains(.storyEdit), "ending twice changes nothing")
        KeepAwake.end(.storyEdit, owner: new)
        XCTAssertFalse(KeepAwake.active.contains(.storyEdit))
    }

    // MARK: 4. Ricoh discovery single flight

    @MainActor private final class FlightProbe {
        var runs: [String] = []
        var release: CheckedContinuation<Void, Never>?
    }

    @MainActor
    func testAWakeThatJoinedAFailedDiscoveryRunsItsOwn() async throws {
        let flight = RicohSingleFlight()
        let probe = FlightProbe()
        let earlier = Task { @MainActor in
            try await flight.run {
                probe.runs.append("earlier link")
                await withCheckedContinuation { probe.release = $0 }
                throw RicohBLEError.disconnected
            }
        }
        while probe.release == nil { await Task.yield() }
        let wake = Task { @MainActor in
            try await flight.run { probe.runs.append("wake") }
        }
        for _ in 0..<20 { await Task.yield() }
        XCTAssertEqual(probe.runs, ["earlier link"], "never two at once")
        probe.release?.resume()
        do {
            try await earlier.value
            XCTFail("the earlier link's discovery failed")
        } catch {}
        try await wake.value
        XCTAssertEqual(probe.runs, ["earlier link", "wake"], "the wake's result is its own")
        try await flight.run { probe.runs.append("later") }
        XCTAssertEqual(probe.runs.last, "later")
    }
    // MARK: 5. Burst edits from a newer build (crash audit C4)

    /// A file as a newer build might write it: a stack option and a "Treat as" kind this build does not know.
    private func newerFile(version: Int? = nil) throws -> Data {
        var edits = BurstEdits()
        edits.joinBefore = [CullContentID(rawValue: "j")]
        edits.breakBefore = [CullContentID(rawValue: "b")]
        edits.forceStack = [CullContentID(rawValue: "s")]
        edits.stackOptions = [CullContentID(rawValue: "s"): .keepAll]
        edits.subjectKinds = [CullContentID(rawValue: "k"): SubjectKind.allCases[0]]
        var json = try XCTUnwrap(String(data: try JSONEncoder().encode(edits), encoding: .utf8))
        json = json.replacingOccurrences(of: "\"keepAll\"", with: "\"compositeOnly\"")
        json = json.replacingOccurrences(of: "\"\(SubjectKind.allCases[0].rawValue)\"", with: "\"futureKind\"")
        if let version { json = json.replacingOccurrences(of: "\"version\":1", with: "\"version\":\(version)") }
        return Data(json.utf8)
    }

    func testAnUnknownStackOptionNeverEmptiesTheEditsAndIsWrittenBackUntouched() throws {
        let data = try newerFile()
        XCTAssertTrue(String(decoding: data, as: UTF8.self).contains("compositeOnly"))
        let decoded = try JSONDecoder().decode(BurstEdits.self, from: data)
        XCTAssertEqual(decoded.joinBefore, [CullContentID(rawValue: "j")], "merges survive")
        XCTAssertEqual(decoded.breakBefore, [CullContentID(rawValue: "b")], "splits survive")
        XCTAssertEqual(decoded.forceStack, [CullContentID(rawValue: "s")], "stack marks survive")
        XCTAssertNil(decoded.stackOption(for: [CullContentID(rawValue: "s")]), "an unknown option is not applied")
        let again = String(decoding: try JSONEncoder().encode(decoded), as: UTF8.self)
        XCTAssertTrue(again.contains("compositeOnly"), "written back untouched")
        XCTAssertTrue(again.contains("futureKind"))
        // A choice made here replaces it.
        var edited = decoded
        edited.setStackOption(.resultAndBest, for: [CullContentID(rawValue: "s")])
        let replaced = String(decoding: try JSONEncoder().encode(edited), as: UTF8.self)
        XCTAssertFalse(replaced.contains("compositeOnly"))
        XCTAssertEqual(try JSONDecoder().decode(BurstEdits.self, from: Data(replaced.utf8)).stackOption(for: [CullContentID(rawValue: "s")]),
                       .resultAndBest)
    }

    func testTheStoreNeverSavesOverANewerOrDamagedFile() throws {
        let folder = root.appendingPathComponent("edits", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let newer = try newerFile(version: 2)
        let store = CullBurstEditStore(directory: folder)
        try newer.write(to: store.fileURL)
        XCTAssertEqual(store.edits.joinBefore, [CullContentID(rawValue: "j")])
        var changed = store.edits
        changed.breakBefore.insert(CullContentID(rawValue: "x"))
        store.save(changed)
        XCTAssertEqual(try Data(contentsOf: store.fileURL), newer, "a newer build's file is read, never written over")
        XCTAssertEqual(store.edits.breakBefore.count, 2, "the change is kept for this run")

        let damagedStore = CullBurstEditStore(directory: folder)
        try Data("not json".utf8).write(to: damagedStore.fileURL)
        XCTAssertEqual(damagedStore.edits, BurstEdits())
        let aside = try FileManager.default.contentsOfDirectory(atPath: folder.path).filter { $0.hasPrefix("burst-edits.unreadable-") }
        XCTAssertEqual(aside.count, 1, "the damaged file is set aside, not replaced")

        // An ordinary file round-trips through the store.
        let plain = CullBurstEditStore(directory: root.appendingPathComponent("plain", isDirectory: true))
        var edits = BurstEdits()
        edits.joinBefore = [CullContentID(rawValue: "p")]
        plain.save(edits)
        XCTAssertEqual(CullBurstEditStore(directory: root.appendingPathComponent("plain", isDirectory: true)).edits, edits)
    }
}
