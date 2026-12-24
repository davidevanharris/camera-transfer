import XCTest
@testable import CameraTransfer

/// The Photos index of a large library (crash report: an allocation failure in `LibraryIndexStore.update`).
/// Saving and reading the index held the whole library several times at once (the records, a JSON tree of
/// every value, the file's bytes); now a batch at a time, with the same file and the same records.
final class LibraryIndexMemoryTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("LibraryIndexMemory-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: folder)
    }

    /// A synthetic library: ids shaped like Photos' local identifiers, HEIC/JPG names, every fifth a
    /// RAW+JPEG pair, some with no date or size.
    static func library(_ count: Int) -> [LibraryAssetRecord] {
        (0..<count).map { i in
            let id = String(format: "%08X-%04X-4%03X-8%03X-%012X/L0/001", i, i % 65_536, i % 4_096, (i * 7) % 4_096, i * 31)
            var names = [String(format: "IMG_%04d.%@", i % 10_000, i % 3 == 0 ? "JPG" : "HEIC")]
            if i % 5 == 0 { names.append(String(format: "_DSC%04d.ARW", i % 10_000)) }
            return LibraryAssetRecord(id: id, filenames: names,
                                      created: i % 97 == 0 ? nil : 1_600_000_000 + Int64(i) * 17,
                                      width: i % 89 == 0 ? 0 : 6_000, height: i % 89 == 0 ? 0 : 4_000)
        }
    }

    private static let awkward: [LibraryAssetRecord] = [
        LibraryAssetRecord(id: "a,b]\"c{", filenames: ["QUOTE\"D.JPG", "BACK\\SLASH.ARW", "[]{},.HEIC"], created: -5, width: 1, height: 2),
        LibraryAssetRecord(id: "ÜNÏCODE/✓", filenames: [], created: nil, width: 0, height: 0),
        LibraryAssetRecord(id: "tab\tnewline\n", filenames: ["É.JPG"], created: Int64.max, width: Int.max, height: Int.min),
    ]

    // MARK: Same results

    /// A plain `JSONEncoder` does not fix the order of an object's keys (on newer systems it differs from one
    /// encode to the next, same length, different bytes), so the bytes are compared with a sorted-keys
    /// `JSONEncoder` for the whole array, and the values with a plain one's.
    func testTheFileIsByteForByteWhatJSONEncoderWrites() throws {
        let sorted = JSONEncoder()
        sorted.outputFormatting = [.sortedKeys]
        for count in [0, 1, 2, 7, 10, 11, 25] {
            let records = Self.awkward + Self.library(count)
            for batch in [1, 3, 10, 2_000] {
                var written = Data()
                try LibraryIndexFile.write(records, batchSize: batch) { written.append($0) }
                let label = "\(records.count) records, batches of \(batch)"
                XCTAssertEqual(written, try sorted.encode(records), label)
                XCTAssertEqual(try Self.jsonValue(written), try Self.jsonValue(JSONEncoder().encode(records)), label)
                XCTAssertEqual(try JSONDecoder().decode([LibraryAssetRecord].self, from: written), records, label)
            }
        }
        let empty = folder.appendingPathComponent("empty.json")
        try LibraryIndexFile.write([], to: empty)
        XCTAssertEqual(try Data(contentsOf: empty), try JSONEncoder().encode([LibraryAssetRecord]()))
    }

    /// The JSON value of `data` (objects compare by their keys and values, not their order).
    private static func jsonValue(_ data: Data) throws -> NSArray {
        try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? NSArray)
    }

    func testReadingInBatchesGivesTheSameRecordsAsJSONDecoder() throws {
        for count in [0, 1, 2, 9, 10, 11, 31] {
            let records = Self.awkward + Self.library(count)
            let compact = try JSONEncoder().encode(records)
            let pretty: Data = try {
                let encoder = JSONEncoder()
                encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
                return try encoder.encode(records)
            }()
            for data in [compact, pretty] {
                for batch in [1, 2, 10, 2_000] {
                    XCTAssertEqual(try LibraryIndexFile.read(data, batchSize: batch), records, "\(records.count) records, batches of \(batch)")
                }
            }
        }
        XCTAssertThrowsError(try LibraryIndexFile.read(Data("{\"id\":1}".utf8)))
        XCTAssertThrowsError(try LibraryIndexFile.read(Data("[{\"id\":\"a\"".utf8)))
        XCTAssertThrowsError(try LibraryIndexFile.read(Data("[{\"id\":\"a\",\"filenames\":[]}]".utf8)), "a record missing fields")
    }

    /// A file written by the earlier app (one `JSONEncoder` pass) reads the same, and the store's own
    /// save and read give back what was saved.
    func testTheStoreReadsAnOldFileAndItsOwnTheSame() throws {
        let records = Self.awkward + Self.library(4_321)
        try JSONEncoder().encode(records).write(to: folder.appendingPathComponent("records.json"))
        XCTAssertEqual(LibraryIndexStore(directory: folder).records(), records)

        let other = folder.appendingPathComponent("other", isDirectory: true)
        LibraryIndexStore(directory: other).save(records, token: nil)
        let sorted = JSONEncoder()
        sorted.outputFormatting = [.sortedKeys]
        XCTAssertEqual(try Data(contentsOf: other.appendingPathComponent("records.json")), try sorted.encode(records))
        XCTAssertEqual(LibraryIndexStore(directory: other).records(), records)
        // Saving again replaces the file.
        LibraryIndexStore(directory: other).save(Array(records.prefix(3)), token: nil)
        XCTAssertEqual(LibraryIndexStore(directory: other).records(), Array(records.prefix(3)))
        let leftovers = try FileManager.default.contentsOfDirectory(atPath: other.path).filter { $0.hasSuffix(".partial") }
        XCTAssertEqual(leftovers, [])
    }

    // MARK: Bounded by batch (always on, deterministic)

    /// The writer never encodes more than one batch at a time: 10,000 records in batches of 500 go out as the
    /// opening bracket, 20 pieces and the closing bracket, and no piece holds more than its batch.
    func testTheWriterHandsOutOneBatchAtATime() throws {
        let records = Self.library(10_000)
        var pieces: [Int] = []
        try LibraryIndexFile.write(records, batchSize: 500) { pieces.append($0.count) }
        XCTAssertEqual(pieces.count, 22)
        XCTAssertEqual(pieces.first, 1)
        XCTAssertEqual(pieces.last, 1)
        let whole = try JSONEncoder().encode(records).count
        XCTAssertEqual(pieces.reduce(0, +), whole)
        let oneBatch = try JSONEncoder().encode(Array(records.prefix(500))).count
        for piece in pieces.dropFirst().dropLast() {
            // A batch's own bytes, give or take the brackets and a comma, and the ids' widths.
            XCTAssertLessThan(piece, oneBatch * 2)
        }
        XCTAssertLessThan(pieces.max() ?? 0, whole / 10)
    }

    /// The reader decodes one batch at a time: 10,000 records in batches of 500 are 20 decodes of 500.
    func testTheReaderDecodesOneBatchAtATime() throws {
        let records = Self.library(10_000)
        let data = try JSONEncoder().encode(records)
        var batches: [(records: Int, bytes: Int)] = []
        let read = try LibraryIndexFile.read(data, batchSize: 500) { batches.append(($0, $1)) }
        XCTAssertEqual(read, records)
        XCTAssertEqual(batches.count, 20)
        XCTAssertTrue(batches.allSatisfy { $0.records == 500 })
        XCTAssertLessThan(batches.map(\.bytes).max() ?? 0, data.count / 10)
        // 10,001: the last batch holds the one left over.
        var last = 0
        _ = try LibraryIndexFile.read(try JSONEncoder().encode(Self.library(10_001)), batchSize: 500) { count, _ in last = count }
        XCTAssertEqual(last, 1)
    }

    // MARK: Never a half file

    /// A file cut short (the app ended while an old version wrote it in place, or a disk error) is refused at
    /// every length, never read as fewer records: the store then rebuilds the index from Photos.
    func testAFileCutShortIsRefusedAtEveryLength() throws {
        let data = try JSONEncoder().encode(Self.awkward + Self.library(4))
        for length in 0..<data.count {
            XCTAssertThrowsError(try LibraryIndexFile.read(data.prefix(length), batchSize: 2), "cut at \(length) of \(data.count)")
        }
        XCTAssertEqual(try LibraryIndexFile.read(data, batchSize: 2).count, 7)
        // A cut file on disk: the store reads no records (and so rebuilds), never part of them.
        try data.prefix(data.count / 2).write(to: folder.appendingPathComponent("records.json"))
        XCTAssertEqual(LibraryIndexStore(directory: folder).records(), [])
    }

    /// What `JSONDecoder` refuses for the whole array is refused in batches too. The batched reader is strict
    /// JSON: a trailing comma ("[a,]") is refused, though newer systems' `JSONDecoder` accepts it.
    func testMalformedArraysAreRefusedAsJSONDecoderWould() throws {
        let one = String(decoding: try JSONEncoder().encode(Self.awkward[1]), as: UTF8.self)
        for text in ["[\(one),]", "[,\(one)]", "[\(one),,\(one)]", "[\(one)] x", "[\(one)]]", "[\(one)}", "\(one)"] {
            XCTAssertThrowsError(try LibraryIndexFile.read(Data(text.utf8), batchSize: 1), text)
            if text != "[\(one),]" {
                XCTAssertThrowsError(try JSONDecoder().decode([LibraryAssetRecord].self, from: Data(text.utf8)), "JSONDecoder: \(text)")
            }
        }
        XCTAssertEqual(try LibraryIndexFile.read(Data(" [ \(one) , \(one) ] \n".utf8), batchSize: 1).count, 2)
        XCTAssertEqual(try LibraryIndexFile.read(Data("[]".utf8)), [])
    }

    /// A temporary file left by a write that never finished is removed by the next write, and never read.
    func testATemporaryFileLeftByAnEarlierWriteIsRemoved() throws {
        let url = folder.appendingPathComponent("records.json")
        let leftover = folder.appendingPathComponent(".records.json.LEFT\(LibraryIndexFile.partialSuffix)")
        try Data("[{\"id\":".utf8).write(to: leftover)
        let unrelated = folder.appendingPathComponent("token.data")
        try Data([1, 2, 3]).write(to: unrelated)
        try LibraryIndexFile.write(Self.awkward, to: url)
        XCTAssertFalse(FileManager.default.fileExists(atPath: leftover.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: unrelated.path), "other files stay")
        XCTAssertEqual(LibraryIndexFile.read(from: url), Self.awkward)
        // Saving over an existing index leaves only the index and the other file.
        try LibraryIndexFile.write(Array(Self.awkward.prefix(1)), to: url)
        XCTAssertEqual(Set(try FileManager.default.contentsOfDirectory(atPath: folder.path)), ["records.json", "token.data"])
        XCTAssertEqual(LibraryIndexFile.read(from: url), Array(Self.awkward.prefix(1)))
    }

    /// Writing into a folder that does not exist fails and leaves nothing behind.
    func testAFailedWriteLeavesNoFile() {
        let missing = folder.appendingPathComponent("missing", isDirectory: true).appendingPathComponent("records.json")
        XCTAssertThrowsError(try LibraryIndexFile.write(Self.awkward, to: missing))
        XCTAssertFalse(FileManager.default.fileExists(atPath: missing.deletingLastPathComponent().path))
    }

    // MARK: Memory

    private struct Measured { let label: String; let count: Int; let megabytes: Double }

    /// Peak of live heap bytes (MB) above where it was, while `body` runs.
    private func peakAbove(_ body: () throws -> Void) rethrows -> Double {
        let sampler = HeapSampler()
        let baseline = sampler.current
        sampler.start()
        try body()
        return max(0, sampler.stop() - baseline)
    }

    /// The memory used beyond the records themselves while the store saves and reads a library of 500,000
    /// items: before, encoding it whole took hundreds of MB more (the crash); now a batch at a time.
    /// Heavy (a few seconds and several hundred MB on a hosted Mac, and the heap is sampled on a timer), so it
    /// runs only when asked: `LIBRARY_INDEX_MEMORY_LARGE=1`. The always-on checks are the batch tests below.
    func testSavingAndReadingALargeLibraryUsesBoundedExtraMemory() throws {
        guard ProcessInfo.processInfo.environment["LIBRARY_INDEX_MEMORY_LARGE"] != nil
                || ProcessInfo.processInfo.environment["LIBRARY_INDEX_MEASURE"] != nil else {
            throw XCTSkip("heavy memory check: set LIBRARY_INDEX_MEMORY_LARGE=1")
        }
        let count = 500_000
        var records: [LibraryAssetRecord]? = Self.library(count)
        let store = LibraryIndexStore(directory: folder)
        let saving = peakAbove { store.save(records!, token: nil) }
        records = nil

        var read: [LibraryAssetRecord] = []
        let sampler = HeapSampler()
        let baseline = sampler.current
        sampler.start()
        read = LibraryIndexStore(directory: folder).records()
        let held = sampler.current - baseline
        let reading = max(0, sampler.stop() - baseline - max(0, held))
        XCTAssertEqual(read.count, count)
        print("LibraryIndexMemory: save extra \(Int(saving)) MB, read extra above the records \(Int(reading)) MB (records held \(Int(held)) MB), \(count) items")
        XCTAssertLessThan(saving, 80, "saving 500,000 items stays within a bounded extra amount")
        XCTAssertLessThan(reading, 80, "reading 500,000 items stays within a bounded extra amount")
    }

    /// Numbers for the report: old way (one JSONEncoder / JSONDecoder pass) and the batched way, at 50,000,
    /// 200,000 and 500,000 items. Run on its own (`-only-testing`); it asserts only that the batched way
    /// does not grow with the library.
    func testMeasureOldAndBatchedAtThreeSizes() throws {
        guard ProcessInfo.processInfo.environment["LIBRARY_INDEX_MEASURE"] != nil
                || UserDefaults.standard.bool(forKey: "LibraryIndexMeasure") else {
            throw XCTSkip("measurement only: set LIBRARY_INDEX_MEASURE")
        }
        var results: [Measured] = []
        for count in [50_000, 200_000, 500_000] {
            let url = folder.appendingPathComponent("records-\(count).json")
            var records: [LibraryAssetRecord]? = Self.library(count)
            results.append(Measured(label: "old save (JSONEncoder whole + write)", count: count, megabytes: try peakAbove {
                try JSONEncoder().encode(records!).write(to: url, options: .atomic)
            }))
            results.append(Measured(label: "new save (batched)", count: count, megabytes: try peakAbove {
                try LibraryIndexFile.write(records!, to: url)
            }))
            results.append(Measured(label: "merge (incremental update, 1% changed)", count: count, megabytes: peakAbove {
                let changed = Array(records!.suffix(count / 100))
                let deleted = Set(records!.prefix(count / 200).map(\.id))
                _ = LibraryIndexMerge.merge(existing: records!, deleted: deleted, updated: changed)
            }))
            let size = Double((try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int) ?? 0) / 1_048_576
            records = nil
            var held: [LibraryAssetRecord] = []
            let old = try peakAbove {
                let data = try Data(contentsOf: url, options: .mappedIfSafe)
                held = try JSONDecoder().decode([LibraryAssetRecord].self, from: data)
            }
            held = []
            let recordsOnly = peakAbove { held = Self.library(count) }
            held = []
            let new = peakAbove { held = LibraryIndexFile.read(from: url) ?? [] }
            XCTAssertEqual(held.count, count)
            held = []
            results.append(Measured(label: "records themselves", count: count, megabytes: recordsOnly))
            results.append(Measured(label: "old read (JSONDecoder whole)", count: count, megabytes: old))
            results.append(Measured(label: "new read (batched)", count: count, megabytes: new))
            print("LibraryIndexMemory: file of \(count) items is \(Int(size)) MB")
        }
        for result in results {
            print("LibraryIndexMemory: \(result.count) items, \(result.label): \(Int(result.megabytes)) MB")
        }
        let newSaves = results.filter { $0.label.hasPrefix("new save") }.map(\.megabytes)
        XCTAssertLessThan(newSaves.max() ?? 0, 80)
    }
}

/// Samples the live heap (malloc's bytes in use, all zones) every 5 ms and keeps the peak, in MB. Unlike the
/// process footprint, freed memory that malloc keeps for reuse does not count, so measurements one after
/// another in one test do not hide each other.
final class HeapSampler: @unchecked Sendable {
    private let lock = NSLock()
    private var peak: Double = 0
    private var running = false

    var current: Double { HeapSampler.liveMB() }

    func start() {
        lock.lock(); running = true; peak = HeapSampler.liveMB(); lock.unlock()
        let thread = Thread { [weak self] in
            while let self, self.isRunning {
                let now = HeapSampler.liveMB()
                self.lock.lock(); self.peak = max(self.peak, now); self.lock.unlock()
                Thread.sleep(forTimeInterval: 0.005)
            }
        }
        thread.start()
    }

    private var isRunning: Bool { lock.lock(); defer { lock.unlock() }; return running }

    func stop() -> Double {
        let last = HeapSampler.liveMB()
        lock.lock(); running = false; peak = max(peak, last); let result = peak; lock.unlock()
        return result
    }

    static func liveMB() -> Double {
        var stats = malloc_statistics_t()
        malloc_zone_statistics(nil, &stats)
        return Double(stats.size_in_use) / 1_048_576
    }
}
