import XCTest
@testable import CameraTransfer

/// A Photos-like destination for interruption tests: atomic blocks, a hook before each block (a test
/// stops the run there), blocks that fail on demand, and a count of every add per unit.
private final class ScriptedDestination: ImportDestination, @unchecked Sendable {
    let kind: ImportDestinationKind = .photos
    let keepsStagedFiles = false
    let supportsBatch = true
    private let lock = NSLock()
    private var counter = 0
    private(set) var adds: [String: Int] = [:]
    private(set) var calls: [[String]] = []
    /// Called before each block with its unit ids and how many blocks came before.
    var beforeBlock: (([String], Int) -> Void)?
    /// Blocks containing one of these fail (nothing of them is committed).
    var failingUnitIDs: Set<String> = []
    /// Every block fails while this is set.
    var failEverything = false

    var assets: Set<String> = []
    /// Add-only access: the app cannot ask whether an item exists.
    var canRead = true
    /// Blocks are committed and then reported as failed (the app suspended inside the change) while set.
    var commitThenFail = false

    func deliver(_ unit: ImportUnit, stagedFiles: [URL], camera: CameraModel?) async throws -> ImportReceipt {
        let receipts = try await deliverBatch([ImportDeliveryRequest(unit: unit, stagedFiles: stagedFiles, camera: camera)],
                                              willCommit: { _ in })
        return receipts[unit.id] ?? ImportReceipt()
    }

    func deliverBatch(_ batch: [ImportDeliveryRequest],
                      willCommit: @escaping ([String: String]) -> Void) async throws -> [String: ImportReceipt] {
        let ids = batch.map(\.unit.id)
        let index: Int = lock.withLock { calls.append(ids); return calls.count - 1 }
        beforeBlock?(ids, index)
        if failEverything || batch.contains(where: { failingUnitIDs.contains($0.unit.id) }) {
            throw NSError(domain: "PHPhotosErrorDomain", code: 3302, userInfo: [NSLocalizedDescriptionKey: "Invalid resource"])
        }
        var identifiers: [String: String] = [:]
        lock.withLock {
            for id in ids {
                counter += 1
                identifiers[id] = "asset-\(counter)"
            }
        }
        willCommit(identifiers)
        lock.withLock {
            for id in ids { adds[id, default: 0] += 1 }
            assets.formUnion(identifiers.values)
        }
        if commitThenFail {
            throw NSError(domain: "PHPhotosErrorDomain", code: -1, userInfo: [NSLocalizedDescriptionKey: "The operation couldn't be completed"])
        }
        return identifiers.mapValues { ImportReceipt(assetIdentifier: $0, files: []) }
    }

    func assetExists(_ identifier: String) -> Bool? { canRead ? lock.withLock { assets.contains(identifier) } : nil }
}

final class ImportReliabilityPassTests: XCTestCase {
    private var directory: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("reliab-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    private func makeEngine(_ source: ImportSource, _ destination: ImportDestination) -> ImportEngine {
        let engine = ImportEngine(source: source, destination: destination,
                                  journal: ImportJournal(directory: directory.appendingPathComponent("journal")),
                                  ledger: ImportLedger(fileURL: directory.appendingPathComponent("ledger.jsonl")),
                                  log: ImportLog(fileURL: directory.appendingPathComponent("log.txt")),
                                  stagingRoot: directory.appendingPathComponent("staging"), freeSpace: { nil })
        engine.inFlightRecheckDelays = [0.01, 0.01]
        engine.readRetry = .immediate
        engine.readSleep = { _ in }
        engine.appFacts = { ImportAppFacts(inForeground: true, screenLocked: false) }
        return engine
    }

    private func makeSource(_ count: Int) -> InMemoryImportSource {
        var items: [ImportItem] = []
        var files: [String: Data] = [:]
        for index in 0..<count {
            let name = String(format: "IMG_%04d.JPG", index + 1)
            let data = Data(repeating: UInt8(index + 1), count: 200 + index)
            let item = ImportItem(id: "DCIM/100/" + name, filename: name, relativePath: "DCIM/100/" + name, kind: .photo,
                                  size: Int64(data.count), captureDate: Date(timeIntervalSince1970: 1_700_000_000 + Double(index * 5)))
            items.append(item)
            files[item.id] = data
        }
        return InMemoryImportSource(items: items, files: files)
    }

    /// A camera that writes every photo to both card slots: the same file, listed once per slot.
    private func dualSlotSource(_ count: Int) -> InMemoryImportSource {
        var items: [ImportItem] = []
        var files: [String: Data] = [:]
        for index in 0..<count {
            let name = String(format: "DSC%05d.JPG", index + 1)
            let data = Data(repeating: UInt8(index + 1), count: 300 + index)
            for slot in ["SLOT 1", "SLOT 2"] {
                let item = ImportItem(id: slot + "/DCIM/100/" + name, filename: name, relativePath: "DCIM/100/" + name, kind: .photo,
                                      size: Int64(data.count), captureDate: Date(timeIntervalSince1970: 1_700_000_000 + Double(index)))
                items.append(item)
                files[item.id] = data
            }
        }
        return InMemoryImportSource(items: items, files: files)
    }

    // MARK: The same file listed twice, card read and Photos side by side

    func testTheSameFileOnBothSlotsIsAddedOnceWhenReadingAndAddingRunSideBySide() async throws {
        let source = dualSlotSource(3)
        let destination = ScriptedDestination()
        let engine = makeEngine(source, destination)
        let units = ImportPlanner.units(for: source.items, options: ImportOptions())
        XCTAssertEqual(units.count, 6)
        let begun = try engine.begin(units: units, options: ImportOptions())
        let (summary, after) = await engine.run(state: begun, units: units, mode: .pipelined,
                                                isCancelled: { false }, onProgress: { _, _ in })
        XCTAssertEqual(destination.adds.values.reduce(0, +), 3, "each photo once in Photos, not once per slot: \(destination.calls)")
        XCTAssertEqual(summary.imported, 3)
        XCTAssertEqual(summary.skippedAlreadyImported, 3)
        XCTAssertTrue(after.isComplete)
        XCTAssertTrue(after.stagedRecords.isEmpty, "no copy is left behind in staging")
        XCTAssertFalse(FileManager.default.fileExists(atPath: engine.stagingDirectory(for: begun.header.sessionID).path))
    }

    func testTheSecondSlotIsStillAddedWhenPhotosRefusedTheFirst() async throws {
        let source = dualSlotSource(1)
        let destination = ScriptedDestination()
        destination.failingUnitIDs = ["SLOT 1/DCIM/100/DSC00001.JPG"]
        let engine = makeEngine(source, destination)
        let units = ImportPlanner.units(for: source.items, options: ImportOptions())
        let begun = try engine.begin(units: units, options: ImportOptions())
        let (summary, after) = await engine.run(state: begun, units: units, mode: .pipelined,
                                                isCancelled: { false }, onProgress: { _, _ in })
        XCTAssertEqual(destination.adds["SLOT 2/DCIM/100/DSC00001.JPG"], 1, "the photo still reaches Photos once")
        XCTAssertEqual(summary.imported, 1)
        XCTAssertEqual(summary.failed.count, 1)
        XCTAssertEqual(summary.skippedAlreadyImported, 0)
        if case .done = after.status(of: "SLOT 2/DCIM/100/DSC00001.JPG") {} else {
            XCTFail("\(after.status(of: "SLOT 2/DCIM/100/DSC00001.JPG"))")
        }
    }

    // MARK: Stop while a Photos block fails

    func testAStopDuringAFailedBlockAddsNothingMoreOneByOne() async throws {
        let source = makeSource(5)
        let destination = ScriptedDestination()
        let flag = ImportCancelFlag()
        let engine = makeEngine(source, destination)
        engine.batchUnits = 10
        destination.beforeBlock = { ids, index in
            // The first block is slow, so the card stage gets ahead and the next block holds several photos.
            if index == 0 { Thread.sleep(forTimeInterval: 0.3) }
            // iOS ends the background time while Photos works on that block; the block then fails.
            if ids.count > 1 && !flag.isSet {
                flag.stop(.system)
                destination.failEverything = true
            }
        }
        let units = ImportPlanner.units(for: source.items, options: ImportOptions())
        let begun = try engine.begin(units: units, options: ImportOptions())
        let (summary, after) = await engine.run(state: begun, units: units, mode: .pipelined, isCancelled: { flag.isSet },
                                                stopRequest: { flag.stopRequest }, onProgress: { _, _ in })
        let multiIndex = try XCTUnwrap(destination.calls.firstIndex { $0.count > 1 }, "no block of several photos: \(destination.calls)")
        XCTAssertEqual(destination.calls.count, multiIndex + 1, "no single adds after the stop: \(destination.calls)")
        XCTAssertEqual(summary.stopReason, .systemPaused)
        XCTAssertTrue(summary.failed.isEmpty, "nothing is failed by a stop: \(summary.failed)")
        for id in destination.calls[multiIndex] {
            if case .staged = after.status(of: id) {} else { XCTFail("\(id) stays copied and to do: \(after.status(of: id))") }
        }
    }

    // MARK: Interrupted at every point, then resumed

    /// Stops the run at the n-th card read (iOS ending background time), resumes with a new engine on
    /// the same journal (a relaunch), and checks every photo is in Photos exactly once.
    func testAStopAtEveryCardReadThenResumeAddsEachPhotoExactlyOnce() async throws {
        for mode in [ImportPipelineMode.oneAtATime, .pipelined] {
            for stopAt in 1...6 {
                try? FileManager.default.removeItem(at: directory)
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                let source = makeSource(6)
                let destination = ScriptedDestination()
                let flag = ImportCancelFlag()
                var reads = 0
                source.beforeCopy = { _ in
                    reads += 1
                    if reads == stopAt { flag.stop(.system) }
                }
                let units = ImportPlanner.units(for: source.items, options: ImportOptions())
                let first = makeEngine(source, destination)
                let begun = try first.begin(units: units, options: ImportOptions())
                let (summary1, after1) = await first.run(state: begun, units: units, mode: mode, isCancelled: { flag.isSet },
                                                         stopRequest: { flag.stopRequest }, onProgress: { _, _ in })
                let label = "\(mode) stop at read \(stopAt)"
                XCTAssertTrue(summary1.failed.isEmpty, "\(label): \(summary1.failed)")
                if !after1.isComplete {
                    XCTAssertEqual(summary1.stopReason, .systemPaused, label)
                }
                // Relaunch: the journal is read back from storage.
                source.beforeCopy = nil
                let journal = ImportJournal(directory: directory.appendingPathComponent("journal"))
                let reloaded = try XCTUnwrap(journal.load(sessionID: begun.header.sessionID), label)
                let second = makeEngine(source, destination)
                let (summary2, after2) = await second.run(state: reloaded, units: units, mode: mode,
                                                          isCancelled: { false }, onProgress: { _, _ in })
                XCTAssertTrue(after2.isComplete, "\(label): \(after2.remaining(includingFailed: true))")
                XCTAssertNil(summary2.stopReason, label)
                XCTAssertTrue(summary2.failed.isEmpty, "\(label): \(summary2.failed)")
                XCTAssertEqual(Set(destination.adds.keys), Set(units.map(\.id)), label)
                XCTAssertTrue(destination.adds.values.allSatisfy { $0 == 1 }, "\(label): \(destination.adds)")
                XCTAssertEqual(summary1.imported + summary2.imported, 6, label)
            }
        }
    }

    /// Stops the run inside the n-th Photos block (the change fails as the app is suspended), then resumes.
    func testAStopInsideEveryPhotosBlockThenResumeAddsEachPhotoExactlyOnce() async throws {
        for mode in [ImportPipelineMode.oneAtATime, .pipelined] {
            for stopAt in 0..<4 {
                try? FileManager.default.removeItem(at: directory)
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                let source = makeSource(5)
                let destination = ScriptedDestination()
                let flag = ImportCancelFlag()
                destination.beforeBlock = { _, index in
                    if index == stopAt {
                        flag.stop(.system)
                        destination.failEverything = true
                    }
                }
                let units = ImportPlanner.units(for: source.items, options: ImportOptions())
                let first = makeEngine(source, destination)
                first.batchUnits = 2
                let begun = try first.begin(units: units, options: ImportOptions())
                let (summary1, _) = await first.run(state: begun, units: units, mode: mode, isCancelled: { flag.isSet },
                                                    stopRequest: { flag.stopRequest }, onProgress: { _, _ in })
                let label = "\(mode) stop in block \(stopAt)"
                XCTAssertTrue(summary1.failed.isEmpty, "\(label): a stop fails nothing: \(summary1.failed)")
                destination.failEverything = false
                destination.beforeBlock = nil
                let reloaded = try XCTUnwrap(ImportJournal(directory: directory.appendingPathComponent("journal"))
                    .load(sessionID: begun.header.sessionID), label)
                let second = makeEngine(source, destination)
                let (summary2, after2) = await second.run(state: reloaded, units: units, mode: mode,
                                                          isCancelled: { false }, onProgress: { _, _ in })
                XCTAssertTrue(after2.isComplete, "\(label): \(after2.remaining(includingFailed: true))")
                XCTAssertTrue(summary2.failed.isEmpty, "\(label): \(summary2.failed)")
                XCTAssertEqual(Set(destination.adds.keys), Set(units.map(\.id)), label)
                XCTAssertTrue(destination.adds.values.allSatisfy { $0 == 1 }, "\(label): \(destination.adds)")
            }
        }
    }

    // MARK: Committed, yet reported as failed, while the app was being suspended

    func testABlockCommittedAsTheAppWasSuspendedIsNeverAddedTwiceWithAddOnlyAccess() async throws {
        for (mode, canRead) in [(ImportPipelineMode.oneAtATime, false), (.pipelined, false), (.oneAtATime, true), (.pipelined, true)] {
            try? FileManager.default.removeItem(at: directory)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let source = makeSource(4)
            let destination = ScriptedDestination()
            destination.canRead = canRead
            let started = Date()
            let flag = ImportCancelFlag()
            destination.beforeBlock = { _, index in
                if index == 1 {
                    flag.stop(.system)
                    destination.commitThenFail = true
                }
            }
            let units = ImportPlanner.units(for: source.items, options: ImportOptions())
            let first = makeEngine(source, destination)
            first.batchUnits = 2
            let begun = try first.begin(units: units, options: ImportOptions())
            let (summary1, _) = await first.run(state: begun, units: units, mode: mode, isCancelled: { flag.isSet },
                                                stopRequest: { flag.stopRequest }, onProgress: { _, _ in })
            XCTAssertEqual(summary1.stopReason, .systemPaused, "\(mode)")
            destination.commitThenFail = false
            destination.beforeBlock = nil
            let reloaded = try XCTUnwrap(ImportJournal(directory: directory.appendingPathComponent("journal"))
                .load(sessionID: begun.header.sessionID))
            let second = makeEngine(source, destination)
            let (_, after) = await second.run(state: reloaded, units: units, mode: mode, isCancelled: { false }, onProgress: { _, _ in })
            XCTAssertTrue(destination.adds.values.allSatisfy { $0 == 1 }, "\(mode): never a second copy in Photos: \(destination.adds)")
            XCTAssertLessThan(Date().timeIntervalSince(started), 5, "\(mode), can read \(canRead): no waiting on the clock after the interruption")
            // What the app cannot check is said to be maybe in Photos, never added again on its own.
            for id in units.map(\.id) where destination.adds[id] == 1 {
                switch after.status(of: id) {
                case .done: break
                case .failed: XCTAssertTrue(after.mayAlreadyBeInDestination.contains(id), "\(mode) \(id)")
                default: XCTFail("\(mode) \(id): \(after.status(of: id))")
                }
            }
        }
    }

    // MARK: The card leaves for good

    func testACardThatLeavesForGoodWhileReadingAndAddingRunTogetherIsNeverCalledFinished() async throws {
        let source = makeSource(5)
        source.failingIDs = Set(source.items.dropFirst(2).map(\.id))
        let destination = ScriptedDestination()
        let engine = makeEngine(source, destination)
        let units = ImportPlanner.units(for: source.items, options: ImportOptions())
        let begun = try engine.begin(units: units, options: ImportOptions())
        let (summary, after) = await engine.run(state: begun, units: units, mode: .pipelined,
                                                isCancelled: { false }, onProgress: { _, _ in })
        XCTAssertEqual(summary.imported, 2)
        XCTAssertEqual(summary.stopReason, .sourceDisconnected)
        XCTAssertFalse(summary.cardFinished)
        XCTAssertEqual(summary.cardNotCopied, 3)
        XCTAssertEqual(after.remaining(includingFailed: false).count, 3, "left to do, not failed")
        XCTAssertTrue(summary.failed.isEmpty)
        XCTAssertEqual(CardRemovalSafety.verdict(sessions: [after], forCard: source.id), .keep(3))
    }
}
