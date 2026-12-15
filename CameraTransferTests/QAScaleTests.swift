import XCTest
@testable import CameraTransfer

/// Peak footprint shared between the measured work and the sampling thread.
final class QAMemorySampler: @unchecked Sendable {
    let lock = NSLock()
    var peak = 0.0
    var running = true
}

/// Scale and performance on synthetic records (qa-deep workflow only): the Library Tools index at
/// 5,000 / 10,000 / 20,000 items, an import journal of 50,000 lines, and History with 2,000 sessions.
/// Times and memory print as QA|scale|… lines; growth above 1.6 (time ratio over size ratio, in
/// log-log terms) is flagged as superlinear by tools/qa-deep/summarize.py.
final class QAScaleTests: XCTestCase {
    override func setUp() async throws {
        try QA.requireDeep()
        executionTimeAllowance = 900
    }

    /// Highest footprint seen while `body` runs (sampled every 20 ms on another thread).
    private func peakMemory<T>(_ body: () throws -> T) rethrows -> (value: T, seconds: Double, peakMB: Double, baseMB: Double) {
        let sampler = QAMemorySampler()
        let base = QA.footprintMB()
        let thread = Thread {
            while true {
                sampler.lock.lock()
                let running = sampler.running
                sampler.peak = max(sampler.peak, QA.footprintMB())
                sampler.lock.unlock()
                if !running { break }
                Thread.sleep(forTimeInterval: 0.02)
            }
        }
        thread.start()
        let start = Date()
        let value = try body()
        let seconds = Date().timeIntervalSince(start)
        sampler.lock.lock()
        sampler.running = false
        let peak = max(sampler.peak, QA.footprintMB())
        sampler.lock.unlock()
        return (value, seconds, peak, base)
    }

    // MARK: Library Tools index with 20,000 records

    private func makeStore(items: Int, seed: UInt64) throws -> (LTIndexStore, URL) {
        let folder = try QA.temporaryFolder("lt-scale-\(items)")
        let store = LTIndexStore(directory: folder)
        var rng = QARandom(state: seed)
        let start: Int64 = 1_700_000_000
        var byMonth: [String: [LTAsset]] = [:]
        var printsByMonth: [String: [String: Data]] = [:]
        var previousPrint: [UInt8] = []
        for index in 0..<items {
            // Bursts: 8 shots 2 s apart, then a gap; spread over about two years.
            let created = start + Int64(index / 8) * 3_600 * 2 + Int64(index % 8) * 2
            let id = "QA-\(index)/L0/001"
            let isRAWPair = index % 10 == 0
            let asset = LTAsset(id: id, kind: index % 50 == 49 ? .video : .photo, created: index % 400 == 0 ? nil : created,
                                width: 6000, height: 4000, duration: index % 50 == 49 ? 12 : 0, favorite: index % 30 == 0,
                                hasLocation: index % 3 == 0, name: String(format: "IMG_%05d.JPG", index),
                                rawName: isRAWPair ? String(format: "IMG_%05d.DNG", index) : nil, bytes: 8_000_000)
            let month = LTShardKey.key(for: asset.created)
            byMonth[month, default: []].append(asset)
            // Look-alikes within a burst: a near copy of the previous print.
            var print: [UInt8]
            if index % 8 != 0, !previousPrint.isEmpty {
                print = previousPrint
                for _ in 0..<8 { print[Int.random(in: 0..<print.count, using: &rng)] = UInt8.random(in: 0...255, using: &rng) }
            } else {
                print = (0..<768).map { _ in UInt8.random(in: 0...255, using: &rng) }
            }
            previousPrint = print
            printsByMonth[month, default: [:]][id] = Data(print)
        }
        var manifest = LTIndexStore.Manifest()
        for (month, assets) in byMonth {
            store.saveAssets(assets, month: month)
            store.savePrints(printsByMonth[month] ?? [:], month: month)
            manifest.counts[month] = assets.count
        }
        manifest.complete = true
        manifest.undatedDone = true
        store.saveManifest(manifest)
        return (store, folder)
    }

    func testLibraryIndexScansStayBoundedUpTo20000Items() throws {
        var sizes: [Double] = [], similarTimes: [Double] = [], checkTimes: [Double] = []
        for items in [5_000, 10_000, 20_000] {
            let (store, folder) = try makeStore(items: items, seed: 42)
            defer { try? FileManager.default.removeItem(at: folder) }
            XCTAssertEqual(store.manifest().total, items)
            let similar = try peakMemory { try LTDuplicateScan.run(scope: .whole, settings: LTDuplicateSettings(), store: store) }
            let check = try peakMemory { () throws -> LTHealthReport in
                try LTHealthScan.accumulate(store: store, now: 1_800_000_000).report(cameras: [:], onlyInApp: [])
            }
            sizes.append(Double(items))
            similarTimes.append(similar.seconds)
            checkTimes.append(check.seconds)
            QA.emit("scale", "libraryIndex", [("items", items), ("similarSeconds", String(format: "%.3f", similar.seconds)),
                                              ("groups", similar.value.groups.count), ("compared", similar.value.compared),
                                              ("similarPeakMB", String(format: "%.1f", similar.peakMB)),
                                              ("similarGrowthMB", String(format: "%.1f", similar.peakMB - similar.baseMB)),
                                              ("checkSeconds", String(format: "%.3f", check.seconds)),
                                              ("checkGrowthMB", String(format: "%.1f", check.peakMB - check.baseMB))])
            // Bounded memory: one month at a time is held; 20,000 records must not need hundreds of MB.
            XCTAssertLessThan(similar.peakMB - similar.baseMB, 300, "Similar Photos scan memory at \(items) items")
        }
        QA.emit("scale", "libraryIndexGrowth", [("similar", String(format: "%.2f", QA.growth(sizes: sizes, seconds: similarTimes))),
                                                ("check", String(format: "%.2f", QA.growth(sizes: sizes, seconds: checkTimes)))])
    }

    // MARK: Journal with 50,000 lines

    private func writeJournal(lines: Int, into directory: URL) throws -> String {
        let sessionID = "qa-scale-\(lines)"
        let units = lines / 2
        let header = ImportSessionState.Header(sessionID: sessionID, sourceID: "folder::/qa", sourceName: "QA CARD", options: ImportOptions(),
                                               units: (0..<units).map { ["DCIM/100QA/IMG_\($0).JPG", "DCIM/100QA/IMG_\($0).DNG"] },
                                               unitNames: (0..<units).map { "IMG_\($0)" }, startedAt: Date(timeIntervalSince1970: 1_780_000_000))
        let journal = ImportJournal(directory: directory)
        try journal.begin(header)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        var data = Data()
        data.reserveCapacity(lines * 400)
        for index in 0..<units {
            let unitID = "DCIM/100QA/IMG_\(index).JPG+DCIM/100QA/IMG_\(index).DNG"
            let jpeg = ImportItem(id: "DCIM/100QA/IMG_\(index).JPG", filename: "IMG_\(index).JPG", relativePath: "DCIM/100QA/IMG_\(index).JPG",
                                  kind: .photo, size: 4_000_000, captureDate: Date(timeIntervalSince1970: 1_780_000_000 + Double(index)))
            let raw = ImportItem(id: "DCIM/100QA/IMG_\(index).DNG", filename: "IMG_\(index).DNG", relativePath: "DCIM/100QA/IMG_\(index).DNG",
                                 kind: .raw, size: 25_000_000, captureDate: Date(timeIntervalSince1970: 1_780_000_000 + Double(index)))
            let staged = StagedUnitRecord(files: [StagedFileRecord(item: jpeg, stagedPath: "\(index)/a.JPG", sha256: nil),
                                                  StagedFileRecord(item: raw, stagedPath: "\(index)/a.DNG", sha256: nil)])
            data.append(try encoder.encode(ImportSessionState.Event(unitID: unitID, status: .staged(staged))))
            data.append(0x0A)
            data.append(try encoder.encode(ImportSessionState.Event(unitID: unitID, status: .done(assetIdentifier: "QA-\(index)/L0/001"))))
            data.append(0x0A)
        }
        let folder = directory.appendingPathComponent(ImportJournal.folderName(sessionID), isDirectory: true)
        try data.write(to: folder.appendingPathComponent("events.jsonl"))
        return sessionID
    }

    func testJournalOf50000LinesParsesInLinearTime() throws {
        var sizes: [Double] = [], times: [Double] = []
        for lines in [12_500, 25_000, 50_000] {
            let directory = try QA.temporaryFolder("journal-\(lines)")
            defer { try? FileManager.default.removeItem(at: directory) }
            let sessionID = try writeJournal(lines: lines, into: directory)
            let journal = ImportJournal(directory: directory)
            let measured = peakMemory { journal.load(sessionID: sessionID) }
            let state = try XCTUnwrap(measured.value)
            XCTAssertTrue(state.isComplete)
            XCTAssertEqual(state.stagedRecords.count, 0)
            XCTAssertEqual(state.doneFileRecords.count, lines, "every done file is remembered (two files per unit)")
            let remaining = QA.time { state.remaining(includingFailed: true).count }
            sizes.append(Double(lines))
            times.append(measured.seconds)
            QA.emit("scale", "journal", [("lines", lines), ("parseSeconds", String(format: "%.3f", measured.seconds)),
                                         ("peakGrowthMB", String(format: "%.1f", measured.peakMB - measured.baseMB)),
                                         ("remainingSeconds", String(format: "%.4f", remaining.1))])
        }
        let growth = QA.growth(sizes: sizes, seconds: times)
        QA.emit("scale", "journalGrowth", [("growth", String(format: "%.2f", growth))])
        XCTAssertLessThan(times.last ?? 0, 60, "a 50,000-line journal parses in under a minute")
    }

    // MARK: History with 2,000 sessions

    private func historyEntries(_ count: Int) -> [ImportHistoryEntry] {
        (0..<count).map { index in
            let start = Date(timeIntervalSince1970: 1_700_000_000 + Double(index) * 7_200)
            var entry = ImportHistoryEntry(id: "qa-\(index)", sourceName: index % 3 == 0 ? "OM-3 card" : (index % 3 == 1 ? "GR IV (Wi-Fi)" : "QA CARD"),
                                           startedAt: start, endedAt: start.addingTimeInterval(600),
                                           outcome: index % 17 == 0 ? .finishedWithProblems : .finished,
                                           destination: "Photos library, album \u{201C}QA\u{201D}", imported: 120, alreadyImported: 4,
                                           notImported: index % 17 == 0 ? 2 : 0, remaining: 0, cause: nil,
                                           problems: index % 17 == 0 ? [ImportHistoryEntry.Problem(name: "IMG_1.JPG", reason: "synthetic")] : [])
            entry.origin = index % 3 == 1 ? "download" : nil
            entry.summaryLine = "120 photos added to Photos"
            return entry
        }
    }

    func testHistoryWith2000SessionsBuildsItsListQuickly() throws {
        var sizes: [Double] = [], times: [Double] = []
        for count in [500, 1_000, 2_000] {
            let entries = historyEntries(count)
            let (days, seconds) = QA.time { () -> Int in
                let filtered = HistoryTimeline.filter(entries, kind: .all)
                let found = HistoryTimeline.search(filtered, query: "")
                return HistoryTimeline.group(found).count
            }
            let (hits, searchSeconds) = QA.time { HistoryTimeline.search(entries, query: "OM-3").count }
            sizes.append(Double(count))
            times.append(seconds)
            QA.emit("scale", "history", [("sessions", count), ("days", days), ("buildSeconds", String(format: "%.4f", seconds)),
                                         ("searchSeconds", String(format: "%.4f", searchSeconds)), ("hits", hits)])
        }
        QA.emit("scale", "historyGrowth", [("growth", String(format: "%.2f", QA.growth(sizes: sizes, seconds: times)))])
        XCTAssertLessThan(times.last ?? 0, 2, "the History list model for 2,000 sessions builds in under 2 s")
        // What is kept on disk: the store keeps the newest `limit` sessions.
        let url = try QA.temporaryFolder("history").appendingPathComponent("import-history.json")
        let store = ImportHistoryStore(fileURL: url)
        for entry in historyEntries(60) { store.record(entry) }
        QA.emit("scale", "historyStore", [("recorded", 60), ("kept", store.entries().count), ("limit", ImportHistoryStore.limit)])
    }
}
