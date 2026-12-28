import XCTest
@testable import CameraTransfer

/// A Photos-like destination: atomic blocks, identifiers handed out before commit, optional delay
/// and failures, and a configurable answer to "does this asset exist?".
final class FakeBatchDestination: ImportDestination {
    let kind: ImportDestinationKind = .photos
    let keepsStagedFiles = false
    let supportsBatch = true
    var blocks: [[String]] = []
    var delivered: [String] = []
    var failingUnitIDs: Set<String> = []
    /// Throws this for every block (e.g. Photos access turned off).
    var failAll: Error?
    var delayNanoseconds: UInt64 = 0
    var existsAnswer: Bool? = false
    var missingStagedFile = false
    private var counter = 0

    func deliver(_ unit: ImportUnit, stagedFiles: [URL], camera: CameraModel?) async throws -> ImportReceipt {
        let receipts = try await deliverBatch([ImportDeliveryRequest(unit: unit, stagedFiles: stagedFiles, camera: camera)], willCommit: { _ in })
        return receipts[unit.id] ?? ImportReceipt()
    }

    func deliverBatch(_ batch: [ImportDeliveryRequest],
                      willCommit: @escaping ([String: String]) -> Void) async throws -> [String: ImportReceipt] {
        if delayNanoseconds > 0 { try? await Task.sleep(nanoseconds: delayNanoseconds) }
        if let failAll { throw failAll }
        // Atomic like a Photos change block: one bad item fails the whole block.
        if batch.contains(where: { failingUnitIDs.contains($0.unit.id) }) {
            throw NSError(domain: "PHPhotosErrorDomain", code: 3302, userInfo: [NSLocalizedDescriptionKey: "Invalid resource"])
        }
        for request in batch {
            for file in request.stagedFiles where !FileManager.default.fileExists(atPath: file.path) {
                missingStagedFile = true
            }
        }
        var identifiers: [String: String] = [:]
        for request in batch {
            counter += 1
            identifiers[request.unit.id] = "asset-\(counter)"
        }
        willCommit(identifiers)
        blocks.append(batch.map(\.unit.id))
        delivered.append(contentsOf: batch.map(\.unit.id))
        return identifiers.mapValues { ImportReceipt(assetIdentifier: $0, files: []) }
    }

    func assetExists(_ identifier: String) -> Bool? { existsAnswer }
}

final class ImportPipelineTests: XCTestCase {
    private var directory: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("pipeline-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    private func makeSource(_ names: [String]) -> InMemoryImportSource {
        var items: [ImportItem] = []
        var files: [String: Data] = [:]
        for (index, name) in names.enumerated() {
            let data = Data(repeating: UInt8(index + 1), count: 200 + index)
            let item = ImportItem(id: "DCIM/100/" + name, filename: name, relativePath: "DCIM/100/" + name,
                                  kind: ImportMediaKind.classify(name) ?? .photo, size: Int64(data.count),
                                  captureDate: Date(timeIntervalSince1970: 1_700_000_000 + Double(index * 10)))
            items.append(item)
            files[item.id] = data
        }
        return InMemoryImportSource(items: items, files: files)
    }

    private func makeEngine(_ source: ImportSource, _ destination: ImportDestination, free: Int64? = nil) -> ImportEngine {
        let engine = ImportEngine(source: source, destination: destination,
                                  journal: ImportJournal(directory: directory.appendingPathComponent("journal")),
                                  ledger: ImportLedger(fileURL: directory.appendingPathComponent("ledger.jsonl")),
                                  log: ImportLog(fileURL: directory.appendingPathComponent("log.txt")),
                                  stagingRoot: directory.appendingPathComponent("staging"),
                                  freeSpace: { free })
        // A change the app ended in is looked for again briefly (seconds in the app).
        engine.inFlightRecheckDelays = [0.01, 0.01]
        return engine
    }

    private func run(_ engine: ImportEngine, _ state: ImportSessionState, _ units: [ImportUnit],
                     mode: ImportPipelineMode = .pipelined, reserve: Int64 = 0, stagedOnly: Bool = false,
                     includeFailed: Bool = false,
                     cancel: @escaping () -> Bool = { false },
                     request: @escaping () -> ImportStopRequest? = { nil },
                     cardFinished: @escaping () -> Void = {}) async -> (ImportRunSummary, ImportSessionState) {
        await engine.run(state: state, units: units, includeFailed: includeFailed, mode: mode, reserve: reserve,
                         stagedOnly: stagedOnly, isCancelled: cancel, stopRequest: request,
                         onProgress: { _, _ in }, onCardFinished: cardFinished)
    }

    private func stagingFiles() -> [String] {
        let root = directory.appendingPathComponent("staging")
        let enumerator = FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.isRegularFileKey])
        var result: [String] = []
        while let url = enumerator?.nextObject() as? URL {
            if (try? url.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true { result.append(url.lastPathComponent) }
        }
        return result.sorted()
    }

    // MARK: Pure parts

    func testTimingsAggregateAndLine() {
        var timings = ImportTimings()
        XCTAssertTrue(timings.isEmpty)
        XCTAssertEqual(timings.line, "")
        timings.addCardRead(bytes: 96_000_000, seconds: 0.5)
        timings.addCardRead(bytes: 96_000_000, seconds: 1.5)
        timings.addPhotosBlock(items: 20, seconds: 6)
        timings.addPhotosBlock(items: 5, seconds: 4.5)
        timings.duplicateCheckSeconds = 180
        XCTAssertEqual(timings.cardFiles, 2)
        XCTAssertEqual(timings.cardBytesPerSecond ?? 0, 96_000_000, accuracy: 1)
        XCTAssertEqual(timings.photosSecondsPerItem ?? 0, 0.42, accuracy: 0.0001)
        XCTAssertEqual(timings.line, "Card read 96 MB/s \u{00B7} Photos 0.42 s per item \u{00B7} duplicate check 3 min")

        var other = ImportTimings()
        other.addPhotosBlock(items: 25, seconds: 10.5)
        other.wallSeconds = 30
        timings.merge(other)
        XCTAssertEqual(timings.photosItems, 50)
        XCTAssertEqual(timings.photosBlocks, 3)
        XCTAssertEqual(timings.wallSeconds, 30)
        XCTAssertTrue(timings.logLine.contains("50 items in 3 blocks"))

        let data = try? JSONEncoder().encode(timings)
        XCTAssertEqual(data.flatMap { try? JSONDecoder().decode(ImportTimings.self, from: $0) }, timings, "survives the history file")
    }

    func testEstimateRounding() {
        XCTAssertEqual(ImportDurationText.estimate(20), "less than a minute")
        XCTAssertEqual(ImportDurationText.estimate(50), "about 1 min")
        XCTAssertEqual(ImportDurationText.estimate(6 * 60 + 20), "about 6 min")
        XCTAssertEqual(ImportDurationText.estimate(14 * 60), "about 15 min")
        XCTAssertEqual(ImportDurationText.estimate(41 * 60), "about 40 min")
        XCTAssertEqual(ImportDurationText.estimate(59 * 60), "about 1 h")
        XCTAssertEqual(ImportDurationText.estimate(83 * 60), "about 1 h 20 min")
        XCTAssertEqual(ImportDurationText.estimate(2 * 3600 + 120), "about 2 h")
        XCTAssertEqual(ImportDurationText.speed(bytesPerSecond: 96_400_000), "96 MB/s")
        XCTAssertEqual(ImportDurationText.speed(bytesPerSecond: 4_200_000), "4.2 MB/s")
        XCTAssertEqual(ImportDurationText.short(0.42), "0.4 s")
        XCTAssertEqual(ImportDurationText.short(3700), "1 h 2 min")
    }

    func testRateMeterUsesRecentWindowAndRestarts() {
        var meter = ImportRateMeter(window: 10, smoothing: 1)
        let start = Date(timeIntervalSince1970: 0)
        meter.add(0, at: start)
        XCTAssertNil(meter.rate)
        for second in 1...30 {
            // 10 units/s for 20 s, then 100 units/s.
            let value = second <= 20 ? Double(second * 10) : 200 + Double((second - 20) * 100)
            meter.add(value, at: start.addingTimeInterval(Double(second)))
        }
        XCTAssertGreaterThan(meter.rate ?? 0, 80, "the old slow part has left the window (the average is 40)")
        meter.add(5, at: start.addingTimeInterval(31))
        XCTAssertNil(meter.rate, "a total that goes down restarts the meter")
    }

    func testEstimatorHiddenUntilEnoughDataThenSeparateLines() {
        var estimator = ImportETAEstimator()
        let start = Date(timeIntervalSince1970: 1000)
        func input(_ second: Int) -> ImportETAEstimator.Input {
            // Card: 100 MB/s of 36 GB. Photos: 2 items/s of 2,650 (each 10 MB).
            ImportETAEstimator.Input(cardBytesDone: Int64(second) * 100_000_000, cardBytesTotal: 36_000_000_000,
                                     cardFinished: false,
                                     photosItemsDone: second * 2, photosItemsTotal: 2650,
                                     photosBytesDone: Int64(second) * 20_000_000, photosBytesTotal: 26_500_000_000,
                                     pipelined: true)
        }
        let first = estimator.update(input(0), now: start)
        XCTAssertNil(first?.cardLine, "nothing before there is data")
        XCTAssertNil(first?.overallLine)
        var published = 0
        var last: ImportETA?
        for tick in 1...60 {
            let now = start.addingTimeInterval(Double(tick) * 0.25)
            if let eta = estimator.update(input(tick / 4), now: now) {
                published += 1
                last = eta
                if Double(tick) * 0.25 < 10 { XCTAssertNil(eta.overallLine, "hidden for the first 10 seconds") }
            }
        }
        XCTAssertLessThanOrEqual(published, 16, "at most once a second")
        let eta = try? XCTUnwrap(last)
        XCTAssertTrue(eta?.speed?.hasSuffix("MB/s") == true)
        // Card: 36 GB - 1.5 GB at 100 MB/s = 345 s -> about 6 min.
        XCTAssertEqual(eta?.cardLine, "Off the card in about 6 min")
        // Photos: (2650 - 30) items at 2/s = 1310 s -> about 20 min.
        XCTAssertEqual(eta?.photosLine, "In Photos in about 20 min")
        XCTAssertEqual(eta?.overallLine, "About 20 min left")
    }

    func testEstimatorPhotosNeverBeforeCard() {
        var estimator = ImportETAEstimator()
        let start = Date(timeIntervalSince1970: 0)
        var eta: ImportETA?
        for second in 0...20 {
            // Photos very fast (but only what is staged), card slow.
            let input = ImportETAEstimator.Input(cardBytesDone: Int64(second) * 1_000_000, cardBytesTotal: 1_000_000_000,
                                                 cardFinished: false, photosItemsDone: second * 50, photosItemsTotal: 5000,
                                                 photosBytesDone: Int64(second) * 1_000_000, photosBytesTotal: 1_000_000_000,
                                                 pipelined: true)
            eta = estimator.update(input, now: start.addingTimeInterval(Double(second))) ?? eta
        }
        XCTAssertNotNil(eta?.cardSecondsLeft)
        XCTAssertGreaterThanOrEqual(eta?.photosSecondsLeft ?? 0, eta?.cardSecondsLeft ?? .infinity)
    }

    func testStopReasonsAreClassified() {
        XCTAssertNil(ImportStopReason.resolve(cancelled: false, request: nil, stopCause: nil), "ran through: no reason")
        XCTAssertEqual(ImportStopReason.resolve(cancelled: true, request: .user, stopCause: nil), .userStopped)
        XCTAssertEqual(ImportStopReason.resolve(cancelled: true, request: .system, stopCause: nil), .systemPaused)
        XCTAssertEqual(ImportStopReason.resolve(cancelled: false, request: nil, stopCause: .sourceDisconnected), .sourceDisconnected)
        XCTAssertEqual(ImportStopReason.resolve(cancelled: false, request: nil, stopCause: .storageFull(needed: 1, free: 0)), .storageFull)
        XCTAssertEqual(ImportStopReason.resolve(cancelled: false, request: nil, stopCause: .photosPermission), .photosAccess)
        XCTAssertEqual(ImportStopReason.resolve(cancelled: false, request: nil, stopCause: .folderAccessLost), .folderAccess)
        XCTAssertEqual(ImportStopReason.resolve(cancelled: false, request: nil, stopCause: .suspended), .systemPaused)
        XCTAssertEqual(ImportStopReason.resolve(cancelled: true, request: nil, stopCause: nil), .interrupted, "never silent")
        XCTAssertEqual(ImportStopReason.userStopped.sentence, "Stopped: you tapped Stop.")
        XCTAssertEqual(ImportStopReason.systemPaused.sentence, "Paused: iOS ended background time; continues when you return.")
        XCTAssertEqual(ImportStopReason.sourceDisconnected.sentence, "Stopped: the card was disconnected.")
        XCTAssertTrue(ImportStopReason.systemPaused.resumesAutomatically)
        XCTAssertFalse(ImportStopReason.userStopped.resumesAutomatically)
        XCTAssertFalse(ImportStopReason.sourceDisconnected.resumesAutomatically)

        var summary = ImportRunSummary()
        summary.imported = 7
        summary.cancelled = true
        summary.stopReason = .userStopped
        XCTAssertEqual(summary.line, "7 imported. Stopped: you tapped Stop.")
    }

    func testPipelineChoiceAndReserve() {
        XCTAssertEqual(ImportPipelinePlan.reserve(capacity: 256_000_000_000), 25_600_000_000, "10 % of the device")
        XCTAssertEqual(ImportPipelinePlan.reserve(capacity: 32_000_000_000), ImportPipelinePlan.minimumReserve, "at least 5 GB")
        let roomy = ImportPipelinePlan.choose(largestUnit: 60_000_000, free: 100_000_000_000, capacity: 256_000_000_000)
        XCTAssertEqual(roomy.mode, .pipelined)
        XCTAssertNil(roomy.reason)
        let tight = ImportPipelinePlan.choose(largestUnit: 60_000_000, free: 6_000_000_000, capacity: 128_000_000_000)
        XCTAssertEqual(tight.mode, .oneAtATime)
        XCTAssertTrue(tight.reason?.contains("one at a time") == true)
        XCTAssertEqual(ImportPipelinePlan.choose(largestUnit: 1, free: nil, capacity: nil).mode, .pipelined)

        XCTAssertFalse(ImportPipelinePlan.shouldWait(size: 100, free: 10, reserve: 50, queuedUnits: 0),
                       "with nothing queued for Photos, waiting would never end")
        XCTAssertTrue(ImportPipelinePlan.shouldWait(size: 100, free: 220, reserve: 50, queuedUnits: 3))
        XCTAssertFalse(ImportPipelinePlan.shouldWait(size: 100, free: 1000, reserve: 50, queuedUnits: 3))
    }

    // MARK: Pipeline engine

    func testPipelineImportsEverythingOnceInOrderAndCleansStaging() async throws {
        let source = makeSource(["A.JPG", "A.ORF", "B.JPG", "C.JPG", "D.MP4"])
        let destination = FakeBatchDestination()
        let engine = makeEngine(source, destination)
        let units = ImportPlanner.units(for: source.items, options: ImportOptions())
        var cardDone = false
        let state = try engine.begin(units: units, options: ImportOptions())
        let (summary, final) = await run(engine, state, units, cardFinished: { cardDone = true })
        XCTAssertEqual(summary.imported, 4)
        XCTAssertEqual(destination.delivered, units.map(\.id), "capture order kept")
        XCTAssertEqual(Set(destination.delivered).count, destination.delivered.count, "nothing added twice")
        XCTAssertFalse(destination.missingStagedFile)
        XCTAssertTrue(cardDone)
        XCTAssertTrue(summary.cardFinished)
        XCTAssertEqual(summary.mode, .pipelined)
        XCTAssertNil(summary.stopReason)
        XCTAssertTrue(final.isComplete)
        XCTAssertEqual(engine.ledger.entries().count, 5)
        XCTAssertEqual(stagingFiles(), [], "staged copies go once Photos confirmed them")
        XCTAssertEqual(summary.timings.cardFiles, 5)
        XCTAssertEqual(summary.timings.photosItems, 4)
        XCTAssertGreaterThan(summary.timings.cardBytes, 0)
        XCTAssertTrue(source.copyCount.values.allSatisfy { $0 == 1 }, "each file read once")
    }

    func testSlowPhotosGetsBlocksOfSeveralItems() async throws {
        let source = makeSource((1...12).map { "P\($0).JPG" })
        let destination = FakeBatchDestination()
        destination.delayNanoseconds = 80_000_000
        let engine = makeEngine(source, destination)
        engine.batchUnits = 5
        let units = ImportPlanner.units(for: source.items, options: ImportOptions())
        let (summary, _) = await run(engine, try engine.begin(units: units, options: ImportOptions()), units)
        XCTAssertEqual(summary.imported, 12)
        XCTAssertLessThan(destination.blocks.count, 12, "several items per Photos change block")
        XCTAssertTrue(destination.blocks.allSatisfy { $0.count <= 5 }, "blocks are bounded")
        XCTAssertEqual(destination.blocks.flatMap { $0 }, units.map(\.id))
    }

    func testStagingIsBoundedByTheReserve() async throws {
        let source = makeSource((1...6).map { "P\($0).JPG" })
        let destination = FakeBatchDestination()
        destination.delayNanoseconds = 30_000_000
        // Free space just above the reserve: card reading waits for Photos before staging more.
        let free: Int64 = 1_000_000_000
        let engine = makeEngine(source, destination, free: free)
        let units = ImportPlanner.units(for: source.items, options: ImportOptions())
        let (summary, _) = await run(engine, try engine.begin(units: units, options: ImportOptions()), units, reserve: free - 300)
        XCTAssertEqual(summary.imported, 6)
        XCTAssertTrue(destination.blocks.allSatisfy { $0.count == 1 }, "never more than one staged item waiting")
        XCTAssertGreaterThan(summary.timings.cardWaitingSeconds, 0)
    }

    func testFailedBlockFallsBackToSingleItemsAndKeepsTheStagedFile() async throws {
        let source = makeSource((1...6).map { "P\($0).JPG" })
        let destination = FakeBatchDestination()
        destination.delayNanoseconds = 40_000_000
        destination.failingUnitIDs = ["DCIM/100/P4.JPG"]
        let engine = makeEngine(source, destination)
        let units = ImportPlanner.units(for: source.items, options: ImportOptions())
        let (summary, final) = await run(engine, try engine.begin(units: units, options: ImportOptions()), units)
        XCTAssertEqual(summary.imported, 5, "the other items of the failed block still go in")
        XCTAssertEqual(summary.failed.map(\.name), ["P4.JPG"], "the failure is attributed to its own item")
        XCTAssertEqual(summary.failed.first?.cause, .photosUnsupported)
        XCTAssertEqual(stagingFiles(), ["P4.JPG"], "a Photos failure keeps the copied file")
        XCTAssertNotNil(final.stagedRecords["DCIM/100/P4.JPG"])

        // Try Again without the card: the staged copy is used.
        destination.failingUnitIDs = []
        let cardless = StagedOnlyImportSource(id: source.id, displayName: source.displayName)
        let retryEngine = makeEngine(cardless, destination)
        let staged = final.stagedRecords.values.map(\.unit)
        let (retry, after) = await run(retryEngine, final, staged, stagedOnly: true, includeFailed: true)
        XCTAssertEqual(retry.imported, 1)
        XCTAssertTrue(after.isComplete)
        XCTAssertEqual(source.copyCount["DCIM/100/P4.JPG"], 1, "not read from the card again")
        XCTAssertEqual(stagingFiles(), [])
    }

    func testResumeAfterKillWhenStagedAddsWithoutTheCard() async throws {
        let source = makeSource(["A.JPG", "B.JPG", "C.JPG"])
        let destination = FakeBatchDestination()
        let engine = makeEngine(source, destination)
        let units = ImportPlanner.units(for: source.items, options: ImportOptions())
        let state = try engine.begin(units: units, options: ImportOptions())
        // Photos refuses everything (as if the app was killed before adding), slowly enough that card
        // reading has copied all three first: all three end up staged.
        destination.failAll = NSError(domain: "PHPhotosErrorDomain", code: 3311)
        destination.delayNanoseconds = 300_000_000
        let (first, _) = await run(engine, state, units)
        XCTAssertEqual(first.imported, 0)
        XCTAssertEqual(first.stopReason, .photosAccess)

        // A fresh engine after relaunch, card not connected.
        destination.failAll = nil
        let reloaded = try XCTUnwrap(engine.journal.load())
        XCTAssertEqual(reloaded.stagedPendingIDs.count, 3, "the journal knows the staged files")
        let cardless = StagedOnlyImportSource(id: source.id, displayName: source.displayName)
        let resumed = makeEngine(cardless, destination)
        let (second, final) = await run(resumed, reloaded, reloaded.stagedRecords.values.map(\.unit), stagedOnly: true)
        XCTAssertEqual(second.imported, 3)
        XCTAssertTrue(final.isComplete)
        XCTAssertEqual(destination.delivered.count, 3)
        XCTAssertTrue(source.copyCount.values.allSatisfy { $0 == 1 }, "the card was read once")
        XCTAssertEqual(second.leftOnCard, 0)
    }

    func testStagedOnlyLeavesUncopiedUnitsOnTheCard() async throws {
        let source = makeSource(["A.JPG", "B.JPG"])
        let destination = FakeBatchDestination()
        let engine = makeEngine(source, destination)
        let units = ImportPlanner.units(for: source.items, options: ImportOptions())
        let state = try engine.begin(units: units, options: ImportOptions())
        let cardless = StagedOnlyImportSource(id: source.id, displayName: source.displayName)
        let (summary, final) = await run(makeEngine(cardless, destination), state, units, stagedOnly: true)
        XCTAssertEqual(summary.imported, 0)
        XCTAssertEqual(summary.leftOnCard, 2)
        XCTAssertEqual(final.remaining(includingFailed: false).count, 2, "still to do once the card is back")
        XCTAssertTrue(summary.failed.isEmpty)
    }

    func testResumeAfterKillInsideThePhotosChange() async throws {
        let source = makeSource(["A.JPG", "B.JPG", "C.JPG"])
        let units = ImportPlanner.units(for: source.items, options: ImportOptions())
        for answer in [true, false, nil] as [Bool?] {
            try? FileManager.default.removeItem(at: directory)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let destination = FakeBatchDestination()
            destination.existsAnswer = answer
            let engine = makeEngine(source, destination)
            let state = try engine.begin(units: units, options: ImportOptions())
            // Killed after Photos was handed the change for A (identifier recorded) but before "done".
            try engine.journal.record(.init(unitID: units[0].id, status: .delivering(assetIdentifier: "asset-A")))
            let reloaded = try XCTUnwrap(engine.journal.load())
            let (summary, final) = await run(makeEngine(source, destination), reloaded, units)
            switch answer {
            case true?:
                XCTAssertFalse(destination.delivered.contains(units[0].id), "already in Photos: not added twice")
                XCTAssertEqual(final.status(of: units[0].id), .done(assetIdentifier: "asset-A"))
                XCTAssertEqual(summary.imported, 3)
            case false?:
                XCTAssertEqual(destination.delivered.filter { $0 == units[0].id }.count, 1, "never committed: added once now")
                XCTAssertTrue(final.isComplete)
            case nil:
                XCTAssertFalse(destination.delivered.contains(units[0].id), "can't tell: never risk a duplicate")
                XCTAssertEqual(summary.failed.first?.name, "A.JPG")
                XCTAssertTrue(summary.failed.first?.reason.contains("may already be in Photos") == true)
            }
        }
    }

    func testResumeAfterKillMidCopyRecopiesOnlyThatUnit() async throws {
        let source = makeSource(["A.JPG", "B.JPG"])
        let destination = FakeBatchDestination()
        let engine = makeEngine(source, destination)
        let units = ImportPlanner.units(for: source.items, options: ImportOptions())
        let state = try engine.begin(units: units, options: ImportOptions())
        // A was done; B was being copied (a partial file, no "staged" line).
        try engine.journal.record(.init(unitID: units[0].id, status: .done(assetIdentifier: "x")))
        let partial = engine.stagingDirectory(for: state.header.sessionID).appendingPathComponent("1/.B.JPG.part")
        try FileManager.default.createDirectory(at: partial.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data([1, 2]).write(to: partial)
        let reloaded = try XCTUnwrap(engine.journal.load())
        let (summary, final) = await run(makeEngine(source, destination), reloaded, units)
        XCTAssertEqual(summary.imported, 1)
        XCTAssertEqual(destination.delivered, [units[1].id])
        XCTAssertNil(source.copyCount[units[0].id], "a finished unit is never copied again")
        XCTAssertTrue(final.isComplete)
        XCTAssertEqual(stagingFiles(), [])
    }

    func testDeleteFromCardNeedsAChecksumMatchingASecondRead() async throws {
        let source = makeSource(["A.JPG", "B.JPG"])
        source.unstableIDs = ["DCIM/100/B.JPG"]
        let destination = FakeBatchDestination()
        let engine = makeEngine(source, destination)
        var options = ImportOptions()
        options.deleteAfterImport = true
        let units = ImportPlanner.units(for: source.items, options: options)
        let (summary, final) = await run(engine, try engine.begin(units: units, options: options), units)
        XCTAssertEqual(summary.imported, 1)
        XCTAssertEqual(source.copyCount["DCIM/100/A.JPG"], 2, "read twice to verify")
        XCTAssertEqual(summary.failed.first?.name, "B.JPG", "a file that reads differently is not trusted")
        XCTAssertEqual(final.verifiedFileIDs, ["DCIM/100/A.JPG"])
        XCTAssertGreaterThan(summary.timings.verifyBytes, 0)
        destination.existsAnswer = true  // still in Photos when deleting from the card
        let report = await engine.deleteVerified(state: final, items: source.items)
        XCTAssertEqual(report.deleted, ["DCIM/100/A.JPG"])
        XCTAssertNotNil(source.files["DCIM/100/B.JPG"])
    }

    func testStagedButNotInPhotosIsNeverDeletable() async throws {
        let source = makeSource(["A.JPG"])
        let destination = FakeBatchDestination()
        destination.failAll = NSError(domain: "PHPhotosErrorDomain", code: 3302)
        let engine = makeEngine(source, destination)
        var options = ImportOptions()
        options.deleteAfterImport = true
        let units = ImportPlanner.units(for: source.items, options: options)
        let (_, final) = await run(engine, try engine.begin(units: units, options: options), units)
        XCTAssertNotNil(final.stagedRecords[units[0].id]?.files.first?.sha256, "staged and verified")
        XCTAssertTrue(final.verifiedFileIDs.isEmpty, "but not in Photos: never offered for deletion")
    }

    // MARK: Stops

    func testUserStopSaysSoAndLeavesTheRestToDo() async throws {
        let source = makeSource(["A.JPG", "B.JPG", "C.JPG", "D.JPG"])
        let destination = FakeBatchDestination()
        let engine = makeEngine(source, destination)
        let units = ImportPlanner.units(for: source.items, options: ImportOptions())
        let flag = ImportCancelFlag()
        source.beforeCopy = { item in if item.filename == "C.JPG" { flag.stop(.user) } }
        let (summary, final) = await run(engine, try engine.begin(units: units, options: ImportOptions()), units,
                                         mode: .oneAtATime, cancel: { flag.isSet }, request: { flag.stopRequest })
        XCTAssertEqual(summary.imported, 2)
        XCTAssertEqual(summary.stopReason, .userStopped)
        XCTAssertTrue(summary.line.hasSuffix("Stopped: you tapped Stop."))
        XCTAssertEqual(final.remaining(includingFailed: false).count, 2)
    }

    func testSystemPauseSaysItContinuesLater() async throws {
        let source = makeSource(["A.JPG", "B.JPG", "C.JPG"])
        let engine = makeEngine(source, FakeBatchDestination())
        let units = ImportPlanner.units(for: source.items, options: ImportOptions())
        let flag = ImportCancelFlag()
        source.beforeCopy = { item in if item.filename == "B.JPG" { flag.stop(.system) } }
        let (summary, _) = await run(engine, try engine.begin(units: units, options: ImportOptions()), units,
                                     cancel: { flag.isSet }, request: { flag.stopRequest })
        XCTAssertEqual(summary.stopReason, .systemPaused)
        XCTAssertTrue(summary.stopReason?.resumesAutomatically == true)
        let entry = ImportHistoryEntry(state: try XCTUnwrap(engine.journal.load()), summary: summary, destination: "Photos")
        XCTAssertEqual(entry.stopReason, .systemPaused)
        XCTAssertEqual(entry.headline, "Paused after \(PhotosWording.items(summary.imported))")
    }

    func testDisconnectedCardStopsReadingButStagedFilesStillGoToPhotos() async throws {
        let source = makeSource(["A.JPG", "B.JPG", "C.JPG", "D.JPG", "E.JPG"])
        source.failingIDs = ["DCIM/100/C.JPG", "DCIM/100/D.JPG", "DCIM/100/E.JPG"]
        let destination = FakeBatchDestination()
        let engine = makeEngine(source, destination)
        let units = ImportPlanner.units(for: source.items, options: ImportOptions())
        let (summary, final) = await run(engine, try engine.begin(units: units, options: ImportOptions()), units)
        XCTAssertEqual(summary.imported, 2)
        XCTAssertEqual(summary.stopReason, .sourceDisconnected)
        XCTAssertFalse(summary.cardFinished, "never claims the card is done when it is not")
        XCTAssertEqual(final.remaining(includingFailed: false).count, 3)
    }

    func testAnUnrequestedCancellationIsNotReportedAsYourStop() async throws {
        let source = makeSource(["A.JPG", "B.JPG", "C.JPG"])
        source.cancelledIDs = ["DCIM/100/B.JPG"]
        let destination = FakeBatchDestination()
        let engine = makeEngine(source, destination)
        let units = ImportPlanner.units(for: source.items, options: ImportOptions())
        let (summary, final) = await run(engine, try engine.begin(units: units, options: ImportOptions()), units)
        XCTAssertEqual(summary.imported, 2, "the import carries on")
        XCTAssertNil(summary.stopReason)
        XCTAssertFalse(summary.cancelled)
        XCTAssertEqual(summary.leftByDisconnect.first?.cause, .sourceDisconnected)
        XCTAssertTrue(summary.failed.isEmpty, "left to do, not failed")
        XCTAssertEqual(final.remaining(includingFailed: false), [units[1].id], "left to do for Resume")
    }

    func testPhotosAccessLostStopsBothStagesAndKeepsStagedFiles() async throws {
        let source = makeSource(["A.JPG", "B.JPG"])
        let destination = FakeBatchDestination()
        destination.failAll = PhotoExportError.accessDenied
        let engine = makeEngine(source, destination)
        let units = ImportPlanner.units(for: source.items, options: ImportOptions())
        let (summary, final) = await run(engine, try engine.begin(units: units, options: ImportOptions()), units, mode: .oneAtATime)
        XCTAssertEqual(summary.stopReason, .photosAccess)
        XCTAssertEqual(summary.imported, 0)
        XCTAssertNil(source.copyCount["DCIM/100/B.JPG"], "stopped before reading more")
        XCTAssertEqual(final.stagedPendingIDs, [units[0].id], "the copied file waits for Resume")
    }

    func testLedgerIndexIsCachedAndKeptCurrent() throws {
        let ledger = ImportLedger(fileURL: directory.appendingPathComponent("ledger.jsonl"))
        let item = ImportItem(id: "a", filename: "A.JPG", relativePath: "A.JPG", kind: .photo, size: 10,
                              captureDate: Date(timeIntervalSince1970: 100))
        XCTAssertNil(ledger.provider().importedReason(for: item))
        try ledger.append([ImportLedger.Entry(identity: item.identity, importedAt: Date(), destination: .photos, assetIdentifier: "x")])
        XCTAssertEqual(ledger.provider().importedReason(for: item), .importedByImporter)
        XCTAssertEqual(ImportLedger(fileURL: ledger.fileURL).provider().importedReason(for: item), .importedByImporter)
    }

    func testDeleteConfirmationNamesCountsAndBothFilesOfPairs() {
        let items = [
            ImportItem(id: "1", filename: "P1.JPG", relativePath: "P1.JPG", kind: .photo, size: 1),
            ImportItem(id: "2", filename: "P1.ORF", relativePath: "P1.ORF", kind: .raw, size: 1),
            ImportItem(id: "3", filename: "V.MP4", relativePath: "V.MP4", kind: .video, size: 1)
        ]
        let text = ImportDeleteWording.message(items, cardName: "SD card")
        XCTAssertTrue(text.hasPrefix("3 files (1 RAW, 1 JPEG, 1 other"))
        XCTAssertTrue(text.contains("both the RAW and the JPEG file are deleted"))
        XCTAssertTrue(text.contains("cannot be undone"))
    }
}
