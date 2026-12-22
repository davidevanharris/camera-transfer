import XCTest
@testable import CameraTransfer

/// A Photos stand-in for resumes after the app ended inside a change: assets can become visible
/// only some time after the relaunch (Photos committing the ended app's change late), and assets
/// can exist under an identifier the journal does not hold.
final class LateCommitPhotos: ImportDestination {
    struct Asset {
        var names: [String]
        var created: Date?
        var modified: Date
        var visibleAt: Date
    }

    let kind: ImportDestinationKind = .photos
    let keepsStagedFiles = false
    let supportsBatch = true
    var canRead = true
    var failAll: Error?
    private let lock = NSLock()
    private var library: [String: Asset] = [:]
    private(set) var added: [String] = []
    private(set) var existenceReads = 0
    private(set) var findReads = 0
    private var counter = 0

    func put(_ id: String, names: [String], created: Date?, modified: Date = Date(), visibleAfter: TimeInterval = 0) {
        lock.lock(); defer { lock.unlock() }
        library[id] = Asset(names: names.map { $0.uppercased() }, created: created, modified: modified,
                            visibleAt: Date().addingTimeInterval(visibleAfter))
    }

    var assetCount: Int { lock.lock(); defer { lock.unlock() }; return library.count }

    func deliver(_ unit: ImportUnit, stagedFiles: [URL], camera: CameraModel?) async throws -> ImportReceipt {
        let receipts = try await deliverBatch([ImportDeliveryRequest(unit: unit, stagedFiles: stagedFiles, camera: camera)], willCommit: { _ in })
        return receipts[unit.id] ?? ImportReceipt()
    }

    func deliverBatch(_ batch: [ImportDeliveryRequest],
                      willCommit: @escaping ([String: String]) -> Void) async throws -> [String: ImportReceipt] {
        if let failAll { throw failAll }
        var identifiers: [String: String] = [:]
        lock.lock()
        for request in batch {
            counter += 1
            identifiers[request.unit.id] = "new-\(counter)"
        }
        lock.unlock()
        willCommit(identifiers)
        for request in batch {
            put(identifiers[request.unit.id]!, names: request.unit.items.map(\.filename), created: request.unit.primary.captureDate)
            lock.lock(); added.append(request.unit.id); lock.unlock()
        }
        return identifiers.mapValues { ImportReceipt(assetIdentifier: $0, files: [], check: .confirmed) }
    }

    func assetExists(_ identifier: String) -> Bool? {
        existingAssets([identifier]).map { $0.contains(identifier) }
    }

    func existingAssets(_ identifiers: [String]) -> Set<String>? {
        guard canRead else { return nil }
        lock.lock(); defer { lock.unlock() }
        existenceReads += 1
        let now = Date()
        return Set(identifiers.filter { library[$0].map { $0.visibleAt <= now } ?? false })
    }

    func findAdded(_ units: [ImportUnit], since: Date, excluding: Set<String>) -> [String: String]? {
        guard canRead else { return nil }
        lock.lock()
        findReads += 1
        let now = Date()
        let visible = library.filter { $0.value.visibleAt <= now }
        lock.unlock()
        return PhotosAddedFinder.find(units.map { PhotosAddedFinder.Wanted($0) }, since: since, excluding: excluding) { range, since in
            visible.compactMap { id, asset -> PhotosDateRangeReader.Candidate? in
                guard let created = asset.created, range.contains(created) || created >= since else { return nil }
                return PhotosDateRangeReader.Candidate(
                    record: LibraryAssetRecord(id: id, filenames: asset.names,
                                               created: Int64(created.timeIntervalSince1970.rounded(.down)), width: 0, height: 0),
                    modified: asset.modified)
            }
        }
    }
}

final class InFlightResumeTests: XCTestCase {
    private var directory: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("inflight-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    private func makeSource(_ names: [String]) -> InMemoryImportSource {
        var items: [ImportItem] = []
        var files: [String: Data] = [:]
        for (index, name) in names.enumerated() {
            let data = Data(repeating: UInt8(index + 1), count: 300 + index)
            let item = ImportItem(id: "DCIM/100/" + name, filename: name, relativePath: "DCIM/100/" + name,
                                  kind: ImportMediaKind.classify(name) ?? .photo, size: Int64(data.count),
                                  captureDate: Date(timeIntervalSince1970: 1_700_000_000 + Double(index * 10)))
            items.append(item)
            files[item.id] = data
        }
        return InMemoryImportSource(items: items, files: files)
    }

    private var logURL: URL { directory.appendingPathComponent("log.txt") }

    private func makeEngine(_ source: ImportSource, _ destination: ImportDestination,
                            delays: [TimeInterval] = [0.1, 0.15, 0.25]) -> ImportEngine {
        let engine = ImportEngine(source: source, destination: destination,
                                  journal: ImportJournal(directory: directory.appendingPathComponent("journal")),
                                  ledger: ImportLedger(fileURL: directory.appendingPathComponent("ledger.jsonl")),
                                  log: ImportLog(fileURL: logURL),
                                  stagingRoot: directory.appendingPathComponent("staging"),
                                  freeSpace: { nil })
        engine.inFlightRecheckDelays = delays
        return engine
    }

    private func run(_ engine: ImportEngine, _ state: ImportSessionState, _ units: [ImportUnit],
                     mode: ImportPipelineMode = .pipelined, stagedOnly: Bool = false) async -> (ImportRunSummary, ImportSessionState) {
        await engine.run(state: state, units: units, mode: mode, stagedOnly: stagedOnly,
                         isCancelled: { false }, onProgress: { _, _ in })
    }

    private func logText() -> String { (try? String(contentsOf: logURL, encoding: .utf8)) ?? "" }

    /// Journals `ids` as handed to Photos in a change whose outcome is unknown (the app ended).
    private func journalInFlight(_ engine: ImportEngine, _ pairs: [(unit: String, asset: String)]) throws {
        try engine.journal.record(events: pairs.map { .init(unitID: $0.unit, status: .delivering(assetIdentifier: $0.asset)) })
    }

    func testLateCommitIsFoundAndNothingIsAddedTwice() async throws {
        for mode in [ImportPipelineMode.pipelined, .oneAtATime] {
            try? FileManager.default.removeItem(at: directory)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let source = makeSource(["A.JPG", "B.JPG", "C.JPG", "D.JPG"])
            let units = ImportPlanner.units(for: source.items, options: ImportOptions())
            let photos = LateCommitPhotos()
            let engine = makeEngine(source, photos)
            _ = try engine.begin(units: units, options: ImportOptions())
            // The ended app's change held A and B; Photos commits it 0.3 s after the relaunch,
            // after the first two looks.
            try journalInFlight(engine, [(units[0].id, "ended-A"), (units[1].id, "ended-B")])
            photos.put("ended-A", names: ["A.JPG"], created: units[0].primary.captureDate, visibleAfter: 0.3)
            photos.put("ended-B", names: ["B.JPG"], created: units[1].primary.captureDate, visibleAfter: 0.3)
            let reloaded = try XCTUnwrap(engine.journal.load())
            let (summary, final) = await run(makeEngine(source, photos), reloaded, units, mode: mode)
            XCTAssertEqual(photos.added.sorted(), [units[2].id, units[3].id].sorted(), "\(mode): A and B are never added again")
            XCTAssertEqual(photos.assetCount, 4, "\(mode): one asset per unit")
            XCTAssertEqual(final.status(of: units[0].id), .done(assetIdentifier: "ended-A"))
            XCTAssertEqual(final.status(of: units[1].id), .done(assetIdentifier: "ended-B"))
            XCTAssertEqual(summary.imported, 4)
            XCTAssertTrue(final.isComplete)
            XCTAssertTrue(logText().contains("A.JPG was already added before the app ended"), logText())
            XCTAssertTrue(final.verifiedFileIDs.isDisjoint(with: units[0].items.map(\.id) + units[1].items.map(\.id)),
                          "\(mode): found by existence only, never read back: never deletable from the card")
            XCTAssertTrue(final.verifiedFileIDs.isSuperset(of: units[2].items.map(\.id)), "\(mode): read back: deletable")
        }
    }

    func testLostIdentifierIsMatchedByNameAndTime() async throws {
        let source = makeSource(["A.JPG", "B.JPG", "C.JPG"])
        let units = ImportPlanner.units(for: source.items, options: ImportOptions())
        let photos = LateCommitPhotos()
        let engine = makeEngine(source, photos)
        _ = try engine.begin(units: units, options: ImportOptions())
        try journalInFlight(engine, [(units[0].id, "journaled-A")])
        // Photos holds A under another identifier, added during the session.
        photos.put("other-A", names: ["A.JPG"], created: units[0].primary.captureDate)
        // An item of the same name but another capture time is another photo: not taken.
        photos.put("old-B", names: ["B.JPG"], created: units[1].primary.captureDate?.addingTimeInterval(125))
        try engine.journal.record(.init(unitID: units[1].id, status: .delivering(assetIdentifier: "journaled-B")))
        let reloaded = try XCTUnwrap(engine.journal.load())
        let (summary, final) = await run(makeEngine(source, photos), reloaded, units)
        XCTAssertFalse(photos.added.contains(units[0].id), "found by name and time: not added twice")
        XCTAssertEqual(final.status(of: units[0].id), .done(assetIdentifier: "other-A"))
        XCTAssertTrue(logText().contains("A.JPG was already added before the app ended (matched by name and time)"), logText())
        XCTAssertEqual(photos.added.filter { $0 == units[1].id }.count, 1, "same name, other time: another photo, so B is added")
        XCTAssertEqual(summary.imported, 3)
        XCTAssertEqual(photos.findReads, 1, "one read for every unit still in doubt")
    }

    func testAnItemPhotosDatedWhenItWasAddedIsMatchedByNameInsideTheImport() async throws {
        // Like the simulator: Photos found no date it uses in the file and dated the item "now".
        let source = makeSource(["A.JPG", "B.JPG"])
        let units = ImportPlanner.units(for: source.items, options: ImportOptions())
        let photos = LateCommitPhotos()
        let engine = makeEngine(source, photos)
        _ = try engine.begin(units: units, options: ImportOptions())
        try journalInFlight(engine, [(units[0].id, "journaled-A")])
        photos.put("dated-now-A", names: ["A.JPG"], created: Date())
        let reloaded = try XCTUnwrap(engine.journal.load())
        let (_, final) = await run(makeEngine(source, photos), reloaded, units)
        XCTAssertFalse(photos.added.contains(units[0].id))
        XCTAssertEqual(final.status(of: units[0].id), .done(assetIdentifier: "dated-now-A"))
    }

    func testTheSameNameInAnotherFolderIsNotTakenForTheItemInFlight() async throws {
        // Two folders with IMG_0001.JPG: the first was added (recorded), the second was in the
        // ended change, which Photos never committed. Its name matches the first one's asset.
        var items: [ImportItem] = []
        var files: [String: Data] = [:]
        for (index, folder) in ["100", "101"].enumerated() {
            let item = ImportItem(id: "DCIM/\(folder)/IMG_0001.JPG", filename: "IMG_0001.JPG", relativePath: "DCIM/\(folder)/IMG_0001.JPG",
                                  kind: .photo, size: 300, captureDate: Date(timeIntervalSince1970: 1_700_000_000 + Double(index * 60)))
            items.append(item)
            files[item.id] = Data(repeating: UInt8(index + 1), count: 300)
        }
        let source = InMemoryImportSource(items: items, files: files)
        let units = ImportPlanner.units(for: source.items, options: ImportOptions())
        let photos = LateCommitPhotos()
        let engine = makeEngine(source, photos)
        _ = try engine.begin(units: units, options: ImportOptions())
        photos.put("first", names: ["IMG_0001.JPG"], created: Date())
        try engine.journal.record(.init(unitID: units[0].id, status: .done(assetIdentifier: "first")))
        try journalInFlight(engine, [(units[1].id, "never")])
        let reloaded = try XCTUnwrap(engine.journal.load())
        let (_, final) = await run(makeEngine(source, photos), reloaded, units)
        XCTAssertEqual(photos.added, [units[1].id], "the second one is added, not taken for the first one's asset")
        XCTAssertNotEqual(final.status(of: units[1].id), .done(assetIdentifier: "first"))
    }

    func testNeverCommittedIsAddedOnceAfterABoundedWait() async throws {
        let source = makeSource(["A.JPG", "B.JPG"])
        let units = ImportPlanner.units(for: source.items, options: ImportOptions())
        let photos = LateCommitPhotos()
        let engine = makeEngine(source, photos)
        _ = try engine.begin(units: units, options: ImportOptions())
        try journalInFlight(engine, [(units[0].id, "never")])
        let reloaded = try XCTUnwrap(engine.journal.load())
        let started = Date()
        let (summary, final) = await run(makeEngine(source, photos), reloaded, units)
        XCTAssertEqual(photos.added.filter { $0 == units[0].id }.count, 1)
        XCTAssertEqual(summary.imported, 2)
        XCTAssertTrue(final.isComplete)
        XCTAssertLessThan(Date().timeIntervalSince(started), 5, "the wait is bounded")
        XCTAssertEqual(photos.existenceReads, 4, "looked at once and after each of the three pauses, all units together")
    }

    func testStagedUnitsResumedWithoutTheCardWaitForALateCommit() async throws {
        // Like the deep test's kill between the stages: everything staged, the Photos change of the
        // first block in flight when the app ended, resumed without the card.
        let source = makeSource((1...6).map { String(format: "K_%04d.JPG", $0) })
        let units = ImportPlanner.units(for: source.items, options: ImportOptions())
        let photos = LateCommitPhotos()
        photos.failAll = NSError(domain: "Test", code: 1)
        let first = makeEngine(source, photos)
        let state = try first.begin(units: units, options: ImportOptions())
        _ = await run(first, state, units)
        XCTAssertEqual(try XCTUnwrap(first.journal.load()).stagedRecords.count, 6, "all staged")
        let afterFirst = try XCTUnwrap(first.journal.load())
        for index in 3..<6 {
            try first.journal.record(.init(unitID: units[index].id, status: .staged(try XCTUnwrap(afterFirst.stagedRecords[units[index].id]))))
        }
        try journalInFlight(first, (0..<3).map { (units[$0].id, "ended-\($0)") })
        for index in 0..<3 {
            photos.put("ended-\(index)", names: [units[index].primary.filename], created: units[index].primary.captureDate, visibleAfter: 0.35)
        }
        photos.failAll = nil
        let reloaded = try XCTUnwrap(first.journal.load())
        let cardless = StagedOnlyImportSource(id: source.id, displayName: source.displayName)
        let (summary, final) = await run(makeEngine(cardless, photos), reloaded, units, stagedOnly: true)
        XCTAssertEqual(photos.added.sorted(), units[3...].map(\.id).sorted(), "the three in the ended change are not added again")
        XCTAssertEqual(photos.assetCount, 6)
        XCTAssertEqual(summary.imported, 6, "three found in Photos, three added")
        for index in 0..<3 { XCTAssertEqual(final.status(of: units[index].id), .done(assetIdentifier: "ended-\(index)")) }
    }

    func testAddOnlyAccessNeverReAddsAnItemInFlight() async throws {
        let source = makeSource(["A.JPG", "B.JPG"])
        let units = ImportPlanner.units(for: source.items, options: ImportOptions())
        let photos = LateCommitPhotos()
        photos.canRead = false
        let engine = makeEngine(source, photos)
        _ = try engine.begin(units: units, options: ImportOptions())
        try journalInFlight(engine, [(units[0].id, "ended-A")])
        let reloaded = try XCTUnwrap(engine.journal.load())
        let (summary, _) = await run(makeEngine(source, photos), reloaded, units)
        XCTAssertFalse(photos.added.contains(units[0].id))
        XCTAssertTrue(summary.failed.first?.reason.contains("may already be in Photos") == true)
    }

    func testABlockIsJournaledInOneWrite() throws {
        let source = makeSource((1...20).map { String(format: "J_%04d.JPG", $0) })
        let units = ImportPlanner.units(for: source.items, options: ImportOptions())
        let engine = makeEngine(source, LateCommitPhotos())
        _ = try engine.begin(units: units, options: ImportOptions())
        try journalInFlight(engine, units.enumerated().map { ($1.id, "asset-\($0)") })
        let state = try XCTUnwrap(engine.journal.load())
        XCTAssertEqual(state.mayAlreadyBeInDestination.count, 20, "every identifier of the block is journaled")
        for (index, unit) in units.enumerated() {
            XCTAssertEqual(state.status(of: unit.id), .delivering(assetIdentifier: "asset-\(index)"))
        }
    }

    func testFinderMatchesPairsOnlyWithTheirRAW() throws {
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        let since = Date(timeIntervalSince1970: 1_800_000_000)
        func candidate(_ id: String, _ names: [String], created: Date) -> PhotosDateRangeReader.Candidate {
            PhotosDateRangeReader.Candidate(record: LibraryAssetRecord(id: id, filenames: names,
                                                                       created: Int64(created.timeIntervalSince1970), width: 0, height: 0),
                                            modified: since.addingTimeInterval(5))
        }
        var askedRange: ClosedRange<Date>?
        let found = PhotosAddedFinder.find([
            .init(unitID: "pair", names: ["P.JPG", "P.DNG"], captureDate: date),
            .init(unitID: "pairNoRAW", names: ["Q.JPG", "Q.DNG"], captureDate: date),
            .init(unitID: "zoneShift", names: ["Z.JPG"], captureDate: date.addingTimeInterval(3 * 3600)),
            .init(unitID: "otherTime", names: ["T.JPG"], captureDate: date.addingTimeInterval(125))
        ], since: since) { range, _ in
            askedRange = range
            return [candidate("p", ["P.JPG", "P.DNG"], created: date),
                    candidate("q", ["Q.JPG"], created: date),
                    candidate("z", ["Z.JPG"], created: date),
                    candidate("t", ["T.JPG"], created: date)]
        }
        XCTAssertEqual(found, ["pair": "p", "zoneShift": "z"])
        // Photos may report the RAW under another extension (a DNG as .TIF in the simulator).
        let renamed = PhotosAddedFinder.find([.init(unitID: "pair", names: ["R.JPG", "R.DNG"], captureDate: date)], since: since) { _, _ in
            [candidate("r", ["R.JPG", "R.TIF"], created: date)]
        }
        XCTAssertEqual(renamed, ["pair": "r"])
        let range = try XCTUnwrap(askedRange)
        XCTAssertLessThanOrEqual(range.upperBound.timeIntervalSince(range.lowerBound), 3 * 3600 + 30 * 3600 + 1,
                                 "one read bounded by the units' capture times")
    }
}

/// Photos stand-in whose RAW checks are deferred: blocks come back with pairs pending, and the
/// later checks are counted.
final class DeferringPhotos: ImportDestination {
    let kind: ImportDestinationKind = .photos
    let keepsStagedFiles = false
    let supportsBatch = true
    var defersResourceCheck: Bool { true }
    var rawMissing: Set<String> = []
    /// Unit id -> how many times Photos says "not kept" before it confirms (a RAW Photos took in late).
    var notKeptAnswers: [String: Int] = [:]
    /// Units whose check Photos does not answer at all (their id is missing from the answer).
    var silentFor: Set<String> = []
    /// False: this app cannot read Photos (add-only access).
    var canRead = true
    /// Every asset handed out: unit id -> asset identifier (the pairs are in Photos).
    private(set) var assets: [String: String] = [:]
    /// How many units were added, per unit id (never above 1 in a trustworthy import).
    private(set) var addCounts: [String: Int] = [:]
    /// The RAW check does not answer (like the simulator's stalled resource listing).
    var hangs = false
    /// With a count, a RAW check is held back until two more blocks were added since the last check, or
    /// until that many units were handed to Photos (nothing more is coming). It makes the batching a
    /// property of the counts, not of how fast the worker and the import happen to run.
    var holdsChecksUntilAllDelivered: Int?
    private let lock = NSLock()
    private var blocksStorage = 0
    private var confirmCallsStorage: [Int] = []
    private var checkedAtOnceStorage = 0
    private var deliveredUnits = 0
    private var blocksAtLastCheck = 0
    private var counter = 0

    var blocks: Int { lock.lock(); defer { lock.unlock() }; return blocksStorage }
    var confirmCalls: [Int] { lock.lock(); defer { lock.unlock() }; return confirmCallsStorage }
    /// Pairs checked at once (a block of one item is added and checked as before).
    var checkedAtOnce: Int { lock.lock(); defer { lock.unlock() }; return checkedAtOnceStorage }

    func deliver(_ unit: ImportUnit, stagedFiles: [URL], camera: CameraModel?) async throws -> ImportReceipt {
        let receipts = try await deliverBatch([ImportDeliveryRequest(unit: unit, stagedFiles: stagedFiles, camera: camera)], willCommit: { _ in })
        return receipts[unit.id] ?? ImportReceipt()
    }

    func deliverBatch(_ batch: [ImportDeliveryRequest], willCommit: @escaping ([String: String]) -> Void) async throws -> [String: ImportReceipt] {
        try await deliverBatch(batch, willCommit: willCommit, deferringResourceCheck: false)
    }

    func deliverBatch(_ batch: [ImportDeliveryRequest], willCommit: @escaping ([String: String]) -> Void,
                      deferringResourceCheck: Bool) async throws -> [String: ImportReceipt] {
        lock.lock()
        blocksStorage += 1
        deliveredUnits += batch.count
        var identifiers: [String: String] = [:]
        for request in batch {
            counter += 1
            identifiers[request.unit.id] = "asset-\(counter)"
            assets[request.unit.id] = "asset-\(counter)"
            addCounts[request.unit.id, default: 0] += 1
        }
        lock.unlock()
        willCommit(identifiers)
        var receipts: [String: ImportReceipt] = [:]
        for request in batch {
            let pending = deferringResourceCheck && request.unit.isPair
            var receipt = ImportReceipt(assetIdentifier: identifiers[request.unit.id], files: [], check: .confirmed)
            receipt.resourcesPending = pending
            if !pending && request.unit.isPair { lock.lock(); checkedAtOnceStorage += 1; lock.unlock() }
            if !pending && rawMissing.contains(request.unit.id) {
                receipt.check = .notKept(PhotosVerifier.rawMissingReason(nil))
            }
            receipts[request.unit.id] = receipt
        }
        return receipts
    }

    func confirmResources(_ pending: [(request: ImportDeliveryRequest, asset: String)]) async -> (checks: [String: PhotosCheck], seconds: Double) {
        if hangs {
            try? await Task.sleep(nanoseconds: 30_000_000_000)
            return ([:], 30)
        }
        if let total = holdsChecksUntilAllDelivered {
            var waits = 0
            while waits < 20_000 {   // a safety valve (about 20 s): a test that cannot finish fails instead of hanging
                waits += 1
                lock.lock()
                let released = blocksStorage >= blocksAtLastCheck + 2 || deliveredUnits >= total
                if released { blocksAtLastCheck = blocksStorage }
                lock.unlock()
                if released { break }
                try? await Task.sleep(nanoseconds: 1_000_000)
            }
        }
        lock.lock()
        confirmCallsStorage.append(pending.count)
        lock.unlock()
        var checks: [String: PhotosCheck] = [:]
        for item in pending {
            let id = item.request.unit.id
            if silentFor.contains(id) { continue }
            lock.lock()
            let remaining = notKeptAnswers[id] ?? 0
            if remaining > 0 { notKeptAnswers[id] = remaining - 1 }
            lock.unlock()
            checks[id] = rawMissing.contains(id) || remaining > 0
                ? .notKept(PhotosVerifier.rawMissingReason(nil)) : .confirmed
        }
        return (checks, 0)
    }

    /// Units whose asset Photos no longer holds when asked (the pair was not kept at all).
    var goneUnitIDs: Set<String> = []

    func assetExists(_ identifier: String) -> Bool? {
        guard canRead else { return nil }
        lock.lock(); defer { lock.unlock() }
        if goneUnitIDs.contains(where: { assets[$0] == identifier }) { return false }
        return assets.values.contains(identifier)
    }
}

final class DeferredRAWCheckTests: XCTestCase {
    func testPairsAreCountedOnlyAfterTheirRAWIsCheckedAndChecksAreBatched() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("deferred-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        var items: [ImportItem] = []
        var files: [String: Data] = [:]
        for index in 0..<100 {
            for ext in ["JPG", "DNG"] {
                let name = String(format: "P_%04d.\(ext)", index)
                let item = ImportItem(id: "DCIM/100/" + name, filename: name, relativePath: "DCIM/100/" + name,
                                      kind: ImportMediaKind.classify(name) ?? .photo, size: 64,
                                      captureDate: Date(timeIntervalSince1970: 1_700_000_000 + Double(index * 10)))
                items.append(item)
                files[item.id] = Data(repeating: UInt8(index % 250), count: 64)
            }
        }
        let source = InMemoryImportSource(items: items, files: files)
        let photos = DeferringPhotos()
        photos.holdsChecksUntilAllDelivered = 100
        let engine = ImportEngine(source: source, destination: photos,
                                  journal: ImportJournal(directory: directory.appendingPathComponent("journal")),
                                  ledger: ImportLedger(fileURL: directory.appendingPathComponent("ledger.jsonl")),
                                  log: ImportLog(fileURL: directory.appendingPathComponent("log.txt")),
                                  stagingRoot: directory.appendingPathComponent("staging"), freeSpace: { nil })
        let units = ImportPlanner.units(for: source.items, options: ImportOptions())
        XCTAssertEqual(units.count, 100)
        photos.rawMissing = [units[42].id]
        engine.rawRecheckDelay = 0
        let state = try engine.begin(units: units, options: ImportOptions())
        let (summary, final) = await engine.run(state: state, units: units, mode: .pipelined,
                                                isCancelled: { false }, onProgress: { _, _ in })
        XCTAssertEqual(summary.imported, 99, "every pair counted once its RAW was checked")
        XCTAssertTrue(summary.failed.isEmpty, "a RAW Photos keeps saying is missing is not a failure Try Again would answer with a copy")
        XCTAssertEqual(summary.rawUnconfirmed, 1)
        // The pair Photos keeps calling "not kept" is asked about two more times (after a pause, and at the end).
        XCTAssertEqual(photos.confirmCalls.reduce(0, +) + photos.checkedAtOnce, 102, "every pair's RAW was checked, later or at once")
        XCTAssertGreaterThan(photos.confirmCalls.reduce(0, +), 0, "the pipelined stage defers them")
        let batchedCalls = photos.confirmCalls.count - 2
        XCTAssertLessThanOrEqual(batchedCalls, photos.blocks, "checked in batches, never more than once per block")
        // With the checks held until two more blocks were added (or nothing more is coming), the counts decide:
        // one check per two blocks at most, plus the last one.
        XCTAssertLessThanOrEqual(batchedCalls, photos.blocks / 2 + 1, "a check covers a few blocks, not one each")
        if case .inPhotosRAWUnconfirmed = final.status(of: units[42].id) {} else { XCTFail("not kept twice: in Photos, RAW not confirmed") }
        XCTAssertEqual(final.stagedRecords[units[42].id] != nil, true, "its copy is kept")
        XCTAssertEqual(photos.addCounts[units[42].id], 1)
    }

    func testAStuckRAWCheckNeverHoldsTheImportAndIsDoneLater() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("stuck-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        var items: [ImportItem] = []
        var files: [String: Data] = [:]
        for index in 0..<30 {
            for ext in ["JPG", "DNG"] {
                let name = String(format: "S_%04d.\(ext)", index)
                let item = ImportItem(id: "DCIM/100/" + name, filename: name, relativePath: "DCIM/100/" + name,
                                      kind: ImportMediaKind.classify(name) ?? .photo, size: 64,
                                      captureDate: Date(timeIntervalSince1970: 1_700_000_000 + Double(index * 10)))
                items.append(item)
                files[item.id] = Data(repeating: UInt8(index % 250), count: 64)
            }
        }
        let source = InMemoryImportSource(items: items, files: files)
        let photos = DeferringPhotos()
        photos.hangs = true
        func engine(_ source: ImportSource) -> ImportEngine {
            let engine = ImportEngine(source: source, destination: photos,
                                      journal: ImportJournal(directory: directory.appendingPathComponent("journal")),
                                      ledger: ImportLedger(fileURL: directory.appendingPathComponent("ledger.jsonl")),
                                      log: ImportLog(fileURL: directory.appendingPathComponent("log.txt")),
                                      stagingRoot: directory.appendingPathComponent("staging"), freeSpace: { nil })
            engine.rawCheckTimeout = 0.3
            return engine
        }
        let first = engine(source)
        let units = ImportPlanner.units(for: source.items, options: ImportOptions())
        let started = Date()
        let (summary, state) = await first.run(state: try first.begin(units: units, options: ImportOptions()), units: units,
                                               mode: .pipelined, isCancelled: { false }, onProgress: { _, _ in })
        XCTAssertLessThan(Date().timeIntervalSince(started), 10, "the import never waits on a stuck RAW check")
        XCTAssertEqual(summary.rawCheckPending + summary.imported, 30)
        XCTAssertGreaterThan(summary.rawCheckPending, 0)
        XCTAssertTrue(summary.line.contains("RAW check pending"), summary.line)
        XCTAssertTrue(summary.failed.isEmpty)
        XCTAssertEqual(photos.blocks > 0, true)
        for id in state.rawCheckPendingIDs {
            XCTAssertNotNil(state.stagedRecords[id], "its staged copy is kept")
        }
        let pendingFiles = Set(state.rawCheckPendingIDs.flatMap { id in units.first { $0.id == id }?.items.map(\.id) ?? [] })
        XCTAssertTrue(state.verifiedFileIDs.isDisjoint(with: pendingFiles), "never offered for deletion from the card")
        XCTAssertTrue(state.remaining(includingFailed: true).isEmpty, "nothing is added again")

        // Later (after the import, or at the next launch), Photos answers: they are done.
        photos.hangs = false
        let blocksBefore = photos.blocks
        let cardless = StagedOnlyImportSource(id: source.id, displayName: source.displayName)
        let later = engine(cardless)
        let reloaded = try XCTUnwrap(later.journal.load())
        let (again, final) = await later.run(state: reloaded, units: units, mode: .pipelined, stagedOnly: true,
                                             isCancelled: { false }, onProgress: { _, _ in })
        XCTAssertEqual(photos.blocks, blocksBefore, "nothing added to Photos a second time")
        XCTAssertEqual(again.imported, summary.rawCheckPending)
        XCTAssertEqual(again.rawCheckPending, 0)
        XCTAssertTrue(final.rawCheckPendingIDs.isEmpty)
        XCTAssertTrue(final.stagedRecords.isEmpty, "the staged copies go once checked")
    }
}
