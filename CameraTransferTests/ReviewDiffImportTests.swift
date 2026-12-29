import XCTest
@testable import CameraTransfer

/// Follow-ups from the review of the day's import changes (rv-import): the old card import's records read while
/// the phone was locked, Undo and changes held while the metadata file could not be read or written, and the
/// launch sweep meeting a name this run writes again.
final class ReviewDiffImportTests: XCTestCase {
    private var root: URL!
    private let fm = FileManager.default

    override func setUpWithError() throws {
        root = fm.temporaryDirectory.appendingPathComponent("ReviewDiffImportTests-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: root.path)
        try? fm.removeItem(at: root)
    }

    // MARK: Old card import records

    private final class Reads: @unchecked Sendable {
        private let lock = NSLock()
        private var count = 0
        var locked = true
        func next() -> Int { lock.withLock { count += 1; return count } }
        var total: Int { lock.withLock { count } }
    }

    func testAnUnreadableOldCardRecordIsReadAgainNotKeptEmpty() throws {
        let reads = Reads()
        let key = "DCIM/100OLYMP/P1.ORF|1000|1700000000"
        let target = CardImportHistory(camera: CameraModel.allCases[0], directory: nil).fileURL
        let cache = LegacyCardImportCache(directory: nil, readFile: { url in
            _ = reads.next()
            guard url == target else { return .missing }
            return reads.locked ? .unreadable : .data(try! JSONEncoder().encode([key]))
        })
        XCTAssertTrue(cache.provider().keys.isEmpty, "the phone is locked: nothing could be read")
        reads.locked = false
        XCTAssertEqual(cache.provider().keys, [key], "read again once it can be read")
        let afterSecond = reads.total
        XCTAssertEqual(cache.provider().keys, [key])
        XCTAssertEqual(reads.total, afterSecond, "a complete read is kept for the run")
    }

    // MARK: Metadata changes

    private func change(_ id: String, at seconds: TimeInterval) -> MetadataChangeRecord {
        MetadataChangeRecord(id: id, sessionID: "s1", kind: .location, appliedAt: Date(timeIntervalSince1970: seconds),
                             locationChanges: [.init(assetID: "a-\(id)", latitude: 1, longitude: 2)])
    }

    func testAnUndoMadeWhileTheFileCannotBeReadIsKept() throws {
        let url = root.appendingPathComponent("metadata-changes.json")
        let store = MetadataChangeStore(fileURL: url)
        store.record(change("r1", at: 1_800_000_000))
        try fm.setAttributes([.posixPermissions: 0], ofItemAtPath: url.path)
        defer { try? fm.setAttributes([.posixPermissions: 0o644], ofItemAtPath: url.path) }
        guard (try? Data(contentsOf: url)) == nil else { throw XCTSkip("this file system lets the file be read") }

        store.markUndone(id: "r1", summary: "Removed the location from 1 photo.")

        try fm.setAttributes([.posixPermissions: 0o644], ofItemAtPath: url.path)
        XCTAssertNotNil(store.records().first?.undoneAt)
        let reopened = MetadataChangeStore(fileURL: url).records()
        XCTAssertEqual(reopened.map(\.id), ["r1"])
        XCTAssertNotNil(reopened.first?.undoneAt, "written once the file reads again: Undo is not offered again")
        XCTAssertEqual(reopened.first?.undoSummary, "Removed the location from 1 photo.")
    }

    func testAChangeWhoseSaveFailedIsKeptAndWrittenLater() throws {
        let folder = root.appendingPathComponent("Importer", isDirectory: true)
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent("metadata-changes.json")
        let store = MetadataChangeStore(fileURL: url)
        store.record(change("r1", at: 1_800_000_000))
        // The file reads, and no new file can be written beside it (a full device behaves the same way).
        try fm.setAttributes([.posixPermissions: 0o555], ofItemAtPath: folder.path)
        defer { try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.path) }
        let probe = folder.appendingPathComponent("probe")
        if (try? Data([1]).write(to: probe, options: .atomic)) != nil {
            try? fm.removeItem(at: probe)
            throw XCTSkip("this file system lets the folder be written")
        }

        store.record(change("r2", at: 1_800_000_100))
        store.markUndone(id: "r1", summary: "Restored")
        XCTAssertEqual(Set(store.records().map(\.id)), ["r1", "r2"], "kept in memory")

        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.path)
        store.record(change("r3", at: 1_800_000_200))
        let reopened = MetadataChangeStore(fileURL: url).records()
        XCTAssertEqual(reopened.map(\.id), ["r3", "r2", "r1"], "the change whose save failed is written with the next one")
        XCTAssertNotNil(reopened.first { $0.id == "r1" }?.undoneAt, "and so is the undo")
    }

    // MARK: Launch sweep

    private func write(_ path: String, _ text: String) throws -> URL {
        let url = root.appendingPathComponent(path)
        try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url, options: .atomic)
        return url
    }

    /// An earlier run's file, then "this run" begins.
    private func earlierRun(_ path: String) throws -> Date {
        _ = try write(path, "earlier")
        Thread.sleep(forTimeInterval: 0.05)
        let launched = Date()
        Thread.sleep(forTimeInterval: 0.05)
        return launched
    }

    func testAFileThisRunWritesUnderTheSameNameDuringTheSweepStays() throws {
        let path = "Photo Edit Pair Files/IMG_0001.ORF"
        let launched = try earlierRun(path)
        let report = TemporaryFileSweeper.sweep(folder: root, madeBefore: launched, afterCheck: { url in
            // This run saves the same name again between the check and the removal (an atomic replace).
            try? Data("this run".utf8).write(to: url, options: .atomic)
        })
        XCTAssertEqual(try String(contentsOf: root.appendingPathComponent(path), encoding: .utf8), "this run")
        XCTAssertEqual(report.removedItems, 0)
    }

    func testAFileThisRunAddsToInPlaceDuringTheSweepStays() throws {
        let path = "Sightings/Sightings-csv-2026-12-28.csv"
        let launched = try earlierRun(path)
        TemporaryFileSweeper.sweep(folder: root, madeBefore: launched, afterCheck: { url in
            guard let handle = try? FileHandle(forWritingTo: url) else { return }
            handle.seekToEndOfFile()
            handle.write(Data(" and this run".utf8))
            try? handle.close()
        })
        XCTAssertEqual(try String(contentsOf: root.appendingPathComponent(path), encoding: .utf8), "earlier and this run",
                       "back under its own name")
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: root.appendingPathComponent("Sightings").path).count, 1)
    }

    func testAFolderThisRunAddsToDuringTheSweepStays() throws {
        let job = "CullImport-\(UUID().uuidString)"
        let launched = try earlierRun("\(job)/0/IMG_0001.JPG")
        TemporaryFileSweeper.sweep(folder: root, madeBefore: launched, afterCheck: { url in
            try? Data("new".utf8).write(to: url.appendingPathComponent("0/IMG_0002.JPG"))
        })
        XCTAssertTrue(fm.fileExists(atPath: root.appendingPathComponent("\(job)/0/IMG_0002.JPG").path))
    }

    func testAnEarlierRunsFileIsStillRemovedAndSoIsOneLeftAside() throws {
        _ = try write("BurstVideos/Burst 2026-12-27.mov", "old")
        _ = try write("\(TemporaryFileSweeper.asidePrefix)\(UUID().uuidString)-Composite-x/Composite.jpg", "old")
        _ = try write("LivePhotos/\(TemporaryFileSweeper.asidePrefix)\(UUID().uuidString)-abc/IMG.MOV", "old")
        _ = try write(".sweep-not-a-uuid", "someone else's")
        Thread.sleep(forTimeInterval: 0.05)
        let report = TemporaryFileSweeper.sweep(folder: root, madeBefore: Date())
        XCTAssertEqual(report.removedItems, 3)
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: root.appendingPathComponent("BurstVideos").path), [])
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: root.appendingPathComponent("LivePhotos").path), [])
        XCTAssertEqual(Set(try fm.contentsOfDirectory(atPath: root.path)), ["BurstVideos", "LivePhotos", ".sweep-not-a-uuid"])
    }
}
