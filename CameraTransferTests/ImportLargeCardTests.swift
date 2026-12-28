import XCTest
@testable import CameraTransfer

/// A card with 50,000 files: listing, planning, the "already imported" pass, the status of a journal of
/// that size and the card-removal counts stay linear (nothing quadratic on the main thread).
final class ImportLargeCardTests: XCTestCase {
    static func items(_ count: Int) -> [ImportItem] {
        var items: [ImportItem] = []
        items.reserveCapacity(count)
        for index in 0..<count {
            let shot = index / 2
            let folder = 100 + shot / 9_999
            let stem = String(format: "DSC%05d", shot % 9_999 + 1)
            let raw = index % 2 == 1
            let name = stem + (raw ? ".ARW" : ".JPG")
            let path = "DCIM/\(folder)MSDCF/" + name
            items.append(ImportItem(id: path, filename: name, relativePath: path, kind: raw ? .raw : .photo,
                                    size: Int64(1_000 + index), captureDate: Date(timeIntervalSince1970: 1_700_000_000 + Double(index / 2))))
        }
        return items
    }

    private func measure(_ label: String, _ budget: TimeInterval, _ body: () -> Void) {
        let start = ProcessInfo.processInfo.systemUptime
        body()
        let seconds = ProcessInfo.processInfo.systemUptime - start
        print("LARGECARD \(label): \(String(format: "%.3f", seconds)) s")
        XCTAssertLessThan(seconds, budget, label)
    }

    func testFiftyThousandFilesArePlannedAndCountedInLinearTime() throws {
        let all = Self.items(50_000)
        var units: [ImportUnit] = []
        measure("ordered", 5) { _ = ImportPlanner.ordered(all) }
        measure("units", 5) { units = ImportPlanner.units(for: all, options: ImportOptions()) }
        XCTAssertEqual(units.count, 25_000, "RAW+JPEG pairs")
        // Scanned in batches of 300 (one per catalogue pass), as the reading screen does.
        measure("scan batches", 20) {
            var accumulator = ImportScanAccumulator()
            for start in stride(from: 0, to: all.count, by: 300) {
                accumulator.add(Array(all[start..<min(all.count, start + 300)]))
            }
            XCTAssertEqual(accumulator.items.count, all.count)
        }
        var state = ImportSessionState(header: .init(sessionID: "big", sourceID: "card", sourceName: "CARD",
                                                     options: ImportOptions(), units: units.map { $0.items.map(\.id) },
                                                     unitNames: units.map(\.name), startedAt: Date()))
        measure("journal apply", 5) {
            for (index, unit) in units.enumerated() where index % 2 == 0 {
                state.apply(.init(unitID: unit.id, status: .done(assetIdentifier: "a\(index)")))
            }
        }
        measure("remaining + verdict + not in any import", 5) {
            _ = state.remaining(includingFailed: true)
            _ = state.stagedPendingIDs
            _ = state.rawUnconfirmedIDs
            _ = CardRemovalSafety.verdict(sessions: [state], forCard: "card")
            _ = CardRemovalSafety.filesNotInAnyImport(listed: all, sessions: [state], forCard: "card", reasons: [:])
        }
    }

    @MainActor
    func testFiftyThousandFilesFoundInBatchesKeepTheScreenResponsive() async throws {
        let all = Self.items(50_000)
        let model = ImporterModel()
        let start = ProcessInfo.processInfo.systemUptime
        var worst: TimeInterval = 0
        for begin in stride(from: 0, to: all.count, by: 1_000) {
            let one = ProcessInfo.processInfo.systemUptime
            model.addScanned(Array(all[begin..<min(all.count, begin + 1_000)]))
            worst = max(worst, ProcessInfo.processInfo.systemUptime - one)
        }
        model.flushScanned()
        let seconds = ProcessInfo.processInfo.systemUptime - start
        print("LARGECARD addScanned x50: \(String(format: "%.3f", seconds)) s, worst batch \(String(format: "%.3f", worst)) s, passes \(model.scanApplyCount)")
        XCTAssertEqual(model.items.count, all.count)
        XCTAssertLessThan(worst, 2, "one batch of found files must not hold the screen for long")
        XCTAssertLessThanOrEqual(model.scanApplyCount, 10, "50 batches found in quick succession are not 50 passes over the whole list")
    }
}

/// Odd files on a card: empty, the same name in two folders.
final class ImportOddFilesTests: XCTestCase {
    private var directory: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("odd-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    private func engine(_ source: ImportSource, _ destination: ImportDestination) -> ImportEngine {
        let engine = ImportEngine(source: source, destination: destination,
                                  journal: ImportJournal(directory: directory.appendingPathComponent("journal")),
                                  ledger: ImportLedger(fileURL: directory.appendingPathComponent("ledger.jsonl")),
                                  log: ImportLog(fileURL: directory.appendingPathComponent("log.txt")),
                                  stagingRoot: directory.appendingPathComponent("staging"), freeSpace: { nil })
        engine.readRetry = .immediate
        engine.readSleep = { _ in }
        engine.sleep = { _ in }
        engine.appFacts = { ImportAppFacts(inForeground: true, screenLocked: false) }
        return engine
    }

    func testAnEmptyFileOnTheCardSaysSoAndTheRestIsImported() async throws {
        let empty = ImportItem(id: "DCIM/100/IMG_0001.JPG", filename: "IMG_0001.JPG", relativePath: "DCIM/100/IMG_0001.JPG",
                               kind: .photo, size: 0, captureDate: nil)
        let good = ImportItem(id: "DCIM/100/IMG_0002.JPG", filename: "IMG_0002.JPG", relativePath: "DCIM/100/IMG_0002.JPG",
                              kind: .photo, size: 3, captureDate: Date(timeIntervalSince1970: 1_700_000_000))
        let source = InMemoryImportSource(items: [empty, good], files: [empty.id: Data(), good.id: Data([1, 2, 3])])
        let destination = FolderImportDestination(kind: .appFolder, root: directory.appendingPathComponent("out"))
        let run = engine(source, destination)
        let units = ImportPlanner.units(for: source.items, options: ImportOptions())
        let (summary, _) = await run.run(state: try run.begin(units: units, options: ImportOptions()), units: units,
                                         isCancelled: { false }, onProgress: { _, _ in })
        XCTAssertEqual(summary.imported, 1)
        let reason = try XCTUnwrap(summary.failed.first?.reason)
        XCTAssertFalse(reason.contains("0 bytes instead of 0"), reason)
        XCTAssertTrue(reason.contains("empty on the card"), reason)
    }

    func testTheSameNameInTwoFoldersIsTwoPhotosAndNeitherHidesTheOther() async throws {
        // Two cameras (or a counter reset) wrote IMG_0001 in two folders at the same second. (Same name, size
        // and second in two folders is taken as one file written twice, as a camera's backup slot does.)
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        let a = ImportItem(id: "DCIM/100CANON/IMG_0001.JPG", filename: "IMG_0001.JPG", relativePath: "DCIM/100CANON/IMG_0001.JPG",
                           kind: .photo, size: 4, captureDate: date)
        let b = ImportItem(id: "DCIM/101CANON/IMG_0001.JPG", filename: "IMG_0001.JPG", relativePath: "DCIM/101CANON/IMG_0001.JPG",
                           kind: .photo, size: 5, captureDate: date)
        let rawA = ImportItem(id: "DCIM/100CANON/IMG_0001.CR3", filename: "IMG_0001.CR3", relativePath: "DCIM/100CANON/IMG_0001.CR3",
                              kind: .raw, size: 9, captureDate: date)
        let source = InMemoryImportSource(items: [a, b, rawA], files: [a.id: Data([1, 1, 1, 1]), b.id: Data([2, 2, 2, 2]),
                                                                      rawA.id: Data(repeating: 3, count: 9)])
        source.files[b.id] = Data([2, 2, 2, 2, 2])
        let units = ImportPlanner.units(for: source.items, options: ImportOptions())
        XCTAssertEqual(units.count, 2)
        XCTAssertEqual(Set(units.map { $0.items.count }), [1, 2], "the RAW pairs only with the JPEG of its own folder")
        let destination = FolderImportDestination(kind: .appFolder, root: directory.appendingPathComponent("out"))
        let run = engine(source, destination)
        let (summary, final) = await run.run(state: try run.begin(units: units, options: ImportOptions()), units: units,
                                             isCancelled: { false }, onProgress: { _, _ in })
        XCTAssertEqual(summary.imported, 2, "\(summary.failed)")
        XCTAssertTrue(final.isComplete)
        let written = try FileManager.default.subpathsOfDirectory(atPath: directory.appendingPathComponent("out").path)
            .filter { $0.hasSuffix(".JPG") }
        XCTAssertEqual(written.count, 2, "neither copy replaced the other: \(written)")
    }

    func testAPairWhoseRAWFailsIsNeverHalfImportedAndTryAgainAddsItWhole() async throws {
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        let jpeg = ImportItem(id: "DCIM/100/P_0001.JPG", filename: "P_0001.JPG", relativePath: "DCIM/100/P_0001.JPG",
                              kind: .photo, size: 4, captureDate: date)
        let raw = ImportItem(id: "DCIM/100/P_0001.RAF", filename: "P_0001.RAF", relativePath: "DCIM/100/P_0001.RAF",
                             kind: .raw, size: 8, captureDate: date)
        let source = InMemoryImportSource(items: [jpeg, raw], files: [jpeg.id: Data([1, 2, 3, 4]), raw.id: Data(repeating: 9, count: 8)])
        source.errorsByID[raw.id] = NSError(domain: NSCocoaErrorDomain, code: NSFileReadUnknownError)
        let out = directory.appendingPathComponent("out")
        let destination = FolderImportDestination(kind: .appFolder, root: out)
        let run = engine(source, destination)
        let units = ImportPlanner.units(for: source.items, options: ImportOptions())
        XCTAssertEqual(units.count, 1)
        let (first, after) = await run.run(state: try run.begin(units: units, options: ImportOptions()), units: units,
                                           isCancelled: { false }, onProgress: { _, _ in })
        XCTAssertEqual(first.imported, 0)
        XCTAssertEqual(first.failed.count, 1)
        let none = (try? FileManager.default.subpathsOfDirectory(atPath: out.path))?.filter { $0.hasSuffix(".JPG") || $0.hasSuffix(".RAF") } ?? []
        XCTAssertTrue(none.isEmpty, "never the JPEG without its RAW: \(none)")
        source.errorsByID = [:]
        let (retry, final) = await run.run(state: after, units: units, includeFailed: true, isCancelled: { false }, onProgress: { _, _ in })
        XCTAssertEqual(retry.imported, 1)
        XCTAssertTrue(final.isComplete)
        let both = try FileManager.default.subpathsOfDirectory(atPath: out.path).filter { $0.hasSuffix(".JPG") || $0.hasSuffix(".RAF") }
        XCTAssertEqual(both.count, 2, "\(both)")
    }
}
