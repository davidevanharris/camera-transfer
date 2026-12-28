import XCTest
@testable import CameraTransfer

/// Import History's thumbnails: the cells that appear together share one lookup, off the main thread.
final class HistoryBatchFetcherTests: XCTestCase {
    final class Calls: @unchecked Sendable {
        private let lock = NSLock()
        private var batches: [[String]] = []
        private var onMain: [Bool] = []
        func record(_ ids: [String]) {
            lock.lock(); batches.append(ids.sorted()); onMain.append(Thread.isMainThread); lock.unlock()
        }
        var all: [[String]] { lock.lock(); defer { lock.unlock() }; return batches }
        var anyOnMain: Bool { lock.lock(); defer { lock.unlock() }; return onMain.contains(true) }
    }

    func testCellsThatAppearTogetherShareOneLookupOffTheMainThread() async {
        let calls = Calls()
        let fetcher = HistoryBatchFetcher<String>(windowNanoseconds: 50_000_000) { ids in
            calls.record(ids)
            return Dictionary(uniqueKeysWithValues: ids.filter { $0 != "gone" }.map { ($0, "asset-" + $0) })
        }
        let ids = ["a", "b", "c", "d", "gone"]
        let results = await withTaskGroup(of: (String, String?).self) { group in
            for id in ids { group.addTask { (id, await fetcher.value(for: id)) } }
            var out: [String: String?] = [:]
            for await (id, value) in group { out[id] = value }
            return out
        }
        XCTAssertEqual(calls.all, [ids.sorted()], "one lookup for the whole screen of cells")
        XCTAssertFalse(calls.anyOnMain, "never on the main thread")
        XCTAssertEqual(results["a"] ?? nil, "asset-a")
        XCTAssertNil(results["gone"] ?? nil, "an item no longer in Photos shows the placeholder")

        // Seen before: no new lookup.
        let again = await fetcher.value(for: "b")
        XCTAssertEqual(again, "asset-b")
        XCTAssertEqual(calls.all.count, 1)
    }

    @MainActor
    func testARequestFromTheMainActorStillLooksUpOffIt() async {
        let calls = Calls()
        let fetcher = HistoryBatchFetcher<Int>(windowNanoseconds: 0) { ids in
            calls.record(ids)
            return Dictionary(uniqueKeysWithValues: ids.map { ($0, $0.count) })
        }
        let value = await fetcher.value(for: "abc")
        XCTAssertEqual(value, 3)
        XCTAssertFalse(calls.anyOnMain)
    }
}
