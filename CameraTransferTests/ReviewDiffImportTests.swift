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

}
