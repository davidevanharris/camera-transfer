import XCTest
@testable import CameraTransfer

// Library Tools first-pass checkpoints: synthetic records only.

final class LibraryToolsCheckpointTests: XCTestCase {
    private let monthStart: Int64 = 1_717_200_000   // 2024-06-01 00:00:00 UTC

    private func makeStore() -> LTIndexStore {
        LTIndexStore(directory: FileManager.default.temporaryDirectory.appendingPathComponent("ltc-\(UUID().uuidString)"))
    }

    private func record(_ index: Int, created: Int64) -> LTAsset {
        LTAsset(id: String(format: "ID-%05d", index), kind: .photo, created: created, width: 4000, height: 3000)
    }

    /// A month of `count` items; every third item shares its second with the one before it.
    private func month(_ count: Int) -> [LTAsset] {
        (0..<count).map { record($0, created: monthStart + Int64($0 / 3) * 2) }
    }

    /// What PhotoKit does: items at or after the lower bound, in date order.
    private func fetch(_ all: [LTAsset], from: Int64?) -> [LTAsset] {
        all.filter { ($0.created ?? 0) >= (from ?? Int64.min) }
    }

    func testKillAndResumeEndsWithEveryRecordOnce() {
        let store = makeStore()
        defer { try? FileManager.default.removeItem(at: store.directory) }
        let all = month(2000)

        // First run: killed after 700 items (no finish, nothing flushed by hand).
        var first = LTMonthWriter(store: store, manifest: LTIndexStore.Manifest(), now: { Date(timeIntervalSince1970: 0) })
        for record in all.prefix(700) { first.add(record) }
        let saved = store.manifest()
        XCTAssertEqual(saved.cursor?.month, "2024-06")
        XCTAssertEqual(saved.counts["2024-06"], 500, "the checkpoint at 500 items is what survives")
        XCTAssertEqual(store.assets("2024-06").count, 500)

        // Second run starts from the saved manifest.
        var second = LTMonthWriter(store: store, manifest: store.manifest(), now: { Date(timeIntervalSince1970: 0) })
        let from = second.resumeFrom
        XCTAssertEqual(from, saved.cursor?.created)
        let refetched = fetch(all, from: from)
        XCTAssertLessThan(refetched.count, all.count, "resumes at the checkpoint, not from the start")
        for record in refetched { second.add(record) }
        second.finish()

        let ids = store.assets("2024-06").map(\.id)
        XCTAssertEqual(ids.count, 2000)
        XCTAssertEqual(Set(ids).count, 2000)
        XCTAssertEqual(Set(ids), Set(all.map(\.id)))
        XCTAssertEqual(second.manifest.counts["2024-06"], 2000)
        XCTAssertNil(second.manifest.cursor)
        XCTAssertEqual(second.manifest.lastMonthDone, "2024-06")
    }

    func testIdenticalCreationDatesAcrossTheCursorAreNotLostOrDoubled() {
        let store = makeStore()
        defer { try? FileManager.default.removeItem(at: store.directory) }
        // 1,200 items all created in the same second; the checkpoint falls inside that second.
        let all = (0..<1200).map { record($0, created: monthStart + 5) }
        var first = LTMonthWriter(store: store, manifest: LTIndexStore.Manifest())
        for record in all.prefix(500) { first.add(record) }
        var second = LTMonthWriter(store: store, manifest: store.manifest())
        for record in fetch(all, from: second.resumeFrom) { second.add(record) }
        second.finish()
        XCTAssertEqual(Set(store.assets("2024-06").map(\.id)), Set(all.map(\.id)))
        XCTAssertEqual(store.assets("2024-06").count, 1200)
    }

    func testCheckpointEveryFiveSecondsWhenSlow() {
        let store = makeStore()
        defer { try? FileManager.default.removeItem(at: store.directory) }
        var clock = Date(timeIntervalSince1970: 1000)
        var writer = LTMonthWriter(store: store, manifest: LTIndexStore.Manifest(), now: { clock })
        let all = month(10)
        for record in all.prefix(3) { writer.add(record) }
        XCTAssertNil(store.manifest().cursor, "nothing saved before 5 seconds or 500 items")
        clock = clock.addingTimeInterval(5)
        writer.add(all[3])
        XCTAssertEqual(store.manifest().counts["2024-06"], 4)
        XCTAssertEqual(store.manifest().cursor?.id, all[3].id)
    }

    func testMonthChangeCompletesTheMonthAndClearsTheCursor() {
        let store = makeStore()
        defer { try? FileManager.default.removeItem(at: store.directory) }
        var writer = LTMonthWriter(store: store, manifest: LTIndexStore.Manifest())
        for index in 0..<600 { writer.add(record(index, created: monthStart + Int64(index))) }
        XCTAssertNotNil(store.manifest().cursor)
        writer.add(record(9000, created: monthStart + 40 * 86_400))   // July
        let manifest = store.manifest()
        XCTAssertNil(manifest.cursor)
        XCTAssertEqual(manifest.lastMonthDone, "2024-06")
        XCTAssertEqual(manifest.counts["2024-06"], 600)
        XCTAssertEqual(writer.resumeFrom, LTShardKey.startOfNextMonth(after: "2024-06"))
    }

    func testStaleCursorWithoutItsMonthFileFallsBack() {
        let store = makeStore()
        defer { try? FileManager.default.removeItem(at: store.directory) }
        var manifest = LTIndexStore.Manifest()
        manifest.counts["2024-06"] = 500
        manifest.cursor = LTResumeCursor(month: "2024-06", created: monthStart + 100, id: "ID-00001")
        let writer = LTMonthWriter(store: store, manifest: manifest)
        XCTAssertNil(writer.manifest.cursor)
        XCTAssertNil(writer.resumeFrom)
    }

    func testOldManifestWithoutCursorStillLoads() throws {
        let store = makeStore()
        defer { try? FileManager.default.removeItem(at: store.directory) }
        try FileManager.default.createDirectory(at: store.directory, withIntermediateDirectories: true)
        let old = #"{"version":1,"complete":false,"undatedDone":false,"lastMonthDone":"2024-05","counts":{"2024-05":42},"updated":null}"#
        try Data(old.utf8).write(to: store.directory.appendingPathComponent("manifest.json"))
        let manifest = store.manifest()
        XCTAssertEqual(manifest.lastMonthDone, "2024-05")
        XCTAssertEqual(manifest.counts["2024-05"], 42)
        XCTAssertNil(manifest.cursor)
        let writer = LTMonthWriter(store: store, manifest: manifest)
        XCTAssertEqual(writer.resumeFrom, LTShardKey.startOfNextMonth(after: "2024-05"))
    }
}
