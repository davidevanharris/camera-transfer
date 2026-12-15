import XCTest
@testable import CameraTransfer

/// History undo for Adjust Capture Time and Match Locations (synthetic ids, dates and coordinates only).
final class MetadataChangeUndoTests: XCTestCase {
    private var directory: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("metachg-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    private let base = Date(timeIntervalSince1970: 1_765_000_000)

    private func timeRecord(_ ids: [String], shiftSeconds: TimeInterval = 3600, minutes: Int = 60) -> MetadataChangeRecord {
        MetadataChangeRecord(id: "r-time", sessionID: "s1", kind: .captureTime, appliedAt: base, shiftMinutes: minutes,
                             dateChanges: ids.enumerated().map { index, id in
                                 let previous = base.addingTimeInterval(TimeInterval(index * 60))
                                 return .init(assetID: id, previous: previous, applied: previous.addingTimeInterval(shiftSeconds))
                             })
    }

    private func locationRecord(_ ids: [String]) -> MetadataChangeRecord {
        MetadataChangeRecord(id: "r-loc", sessionID: "s1", kind: .location, appliedAt: base,
                             locationChanges: ids.map { .init(assetID: $0, latitude: 12.3456, longitude: -45.6789) })
    }

    // MARK: Capture time

    func testRestoresPreviousDatesForExactlyThePhotosTheChangeMoved() {
        let record = timeRecord(["a", "b", "c"])
        var current: [String: MetadataAssetState] = [:]
        for change in record.dateChanges { current[change.assetID] = MetadataAssetState(creationDate: change.applied) }
        // A photo that was never part of the change.
        current["other"] = MetadataAssetState(creationDate: base)
        let plan = MetadataUndoPlanner.plan(for: record, current: current)
        XCTAssertEqual(plan.restoreCount, 3)
        XCTAssertEqual(Set(plan.restoreDates.keys), ["a", "b", "c"])
        for change in record.dateChanges { XCTAssertEqual(plan.restoreDates[change.assetID], change.previous) }
        XCTAssertTrue(plan.clearLocations.isEmpty)
        XCTAssertEqual(plan.missing, 0)
    }

    func testAPhotoThatIsGoneIsSkippedAndCounted() {
        let record = timeRecord(["a", "b", "c"])
        var current: [String: MetadataAssetState] = [:]
        for change in record.dateChanges where change.assetID != "b" { current[change.assetID] = MetadataAssetState(creationDate: change.applied) }
        let plan = MetadataUndoPlanner.plan(for: record, current: current)
        XCTAssertEqual(plan.restoreCount, 2)
        XCTAssertEqual(plan.missing, 1)
        XCTAssertNil(plan.restoreDates["b"])
        XCTAssertEqual(MetadataUndoPlanner.skippedSentence(plan), "1 is no longer in Photos, so it stays as it is.")
        XCTAssertEqual(MetadataUndoPlanner.outcomeText(kind: .captureTime, restored: 2, plan: plan),
                       "Restored capture time on 2 photos. 1 is no longer in Photos, so it stays as it is.")
    }

    func testADateChangedSinceIsLeftAlone() {
        let record = timeRecord(["a", "b"])
        var current: [String: MetadataAssetState] = [:]
        current["a"] = MetadataAssetState(creationDate: record.dateChanges[0].applied.addingTimeInterval(0.4))   // rounding
        current["b"] = MetadataAssetState(creationDate: record.dateChanges[1].applied.addingTimeInterval(7200))  // edited later
        let plan = MetadataUndoPlanner.plan(for: record, current: current)
        XCTAssertEqual(Set(plan.restoreDates.keys), ["a"])
        XCTAssertEqual(plan.changedSince, 1)
    }

    func testAPhotoWithoutADateNowIsNotRestored() {
        let record = timeRecord(["a"])
        let plan = MetadataUndoPlanner.plan(for: record, current: ["a": MetadataAssetState(creationDate: nil)])
        XCTAssertEqual(plan.restoreCount, 0)
        XCTAssertEqual(plan.changedSince, 1)
    }

    // MARK: Location

    func testClearsOnlyLocationsThisChangeAddedAndOnlyIfTheyAreStillThere() {
        let record = locationRecord(["a", "b", "c", "d"])
        let current: [String: MetadataAssetState] = [
            "a": MetadataAssetState(latitude: 12.3456, longitude: -45.6789),             // still what was added
            "b": MetadataAssetState(latitude: 12.3456000004, longitude: -45.6789000003), // same within a metre
            "c": MetadataAssetState(latitude: 48.0, longitude: 2.0),                      // a different location now
            "d": MetadataAssetState(),                                                    // location already removed
            "unrelated": MetadataAssetState(latitude: 12.3456, longitude: -45.6789),      // not part of this change
        ]
        let plan = MetadataUndoPlanner.plan(for: record, current: current)
        XCTAssertEqual(Set(plan.clearLocations), ["a", "b"])
        XCTAssertFalse(plan.clearLocations.contains("unrelated"))
        XCTAssertEqual(plan.changedSince, 1)
        XCTAssertEqual(plan.alreadyClear, 1)
        XCTAssertTrue(plan.restoreDates.isEmpty)
    }

    func testLocationUndoCountsPhotosThatAreGone() {
        let record = locationRecord(["a", "b"])
        let plan = MetadataUndoPlanner.plan(for: record, current: ["a": MetadataAssetState(latitude: 12.3456, longitude: -45.6789)])
        XCTAssertEqual(plan.clearLocations, ["a"])
        XCTAssertEqual(plan.missing, 1)
    }

    // MARK: Words

    func testConfirmationNamesTheCount() {
        XCTAssertEqual(MetadataUndoPlanner.confirmationTitle(kind: .captureTime, count: 46), "Restore capture time on 46 photos?")
        XCTAssertEqual(MetadataUndoPlanner.confirmationTitle(kind: .captureTime, count: 1), "Restore capture time on 1 photo?")
        XCTAssertEqual(MetadataUndoPlanner.confirmationTitle(kind: .location, count: 3), "Remove the location added to 3 photos?")
        XCTAssertEqual(MetadataUndoPlanner.confirmButton(kind: .captureTime, count: 46), "Restore 46 Photos")
        XCTAssertEqual(MetadataUndoPlanner.confirmButton(kind: .location, count: 1), "Remove 1 Location")
    }

    func testTheConfirmationMessageNeverPromisesMoreThanItDoes() {
        var plan = MetadataUndoPlanner.Plan()
        plan.missing = 2
        plan.changedSince = 1
        let text = MetadataUndoPlanner.confirmationMessage(kind: .location, plan: plan)
        XCTAssertTrue(text.contains("only the locations this change added"))
        XCTAssertTrue(text.contains("2 are no longer in Photos and 1 changed since"))
        XCTAssertFalse(text.lowercased().contains("never changes a photo"))
    }

    func testTitlesOfRecords() {
        XCTAssertEqual(timeRecord(["a", "b"]).title, "Shifted the capture time of 2 photos by +1 hour")
        XCTAssertEqual(locationRecord(["a"]).title, "Added a location to 1 photo")
    }

    // MARK: Store

    func testRecordsPersistAndAreFoundByImport() {
        let url = directory.appendingPathComponent("metadata-changes.json")
        let store = MetadataChangeStore(fileURL: url)
        store.record(timeRecord(["a", "b"]))
        var other = locationRecord(["z"])
        other.id = "r-other"
        other.sessionID = "s2"
        other.appliedAt = base.addingTimeInterval(10)
        store.record(other)
        let again = MetadataChangeStore(fileURL: url)
        XCTAssertEqual(again.records().map(\.id), ["r-other", "r-time"])
        XCTAssertEqual(again.records(forSession: "s1").map(\.id), ["r-time"])
        let restored = again.records(forSession: "s1")[0]
        XCTAssertEqual(restored.dateChanges.count, 2)
        for (a, b) in zip(restored.dateChanges, timeRecord(["a", "b"]).dateChanges) {
            XCTAssertEqual(a.assetID, b.assetID)
            XCTAssertEqual(a.previous.timeIntervalSince1970, b.previous.timeIntervalSince1970, accuracy: 0.001)
            XCTAssertEqual(a.applied.timeIntervalSince1970, b.applied.timeIntervalSince1970, accuracy: 0.001)
        }
    }

    func testMarkingUndoneStopsTheOffer() {
        let store = MetadataChangeStore(fileURL: directory.appendingPathComponent("metadata-changes.json"))
        store.record(timeRecord(["a"]))
        XCTAssertTrue(store.records()[0].canUndo)
        store.markUndone(id: "r-time", summary: "Restored capture time on 1 photo.", at: base)
        let record = store.records()[0]
        XCTAssertFalse(record.canUndo)
        XCTAssertEqual(record.undoneAt, base)
        XCTAssertEqual(record.undoSummary, "Restored capture time on 1 photo.")
    }

    func testUnreadableRecordsStayInTheFileAndAFileThatIsNotAListIsNeverOverwritten() throws {
        let url = directory.appendingPathComponent("metadata-changes.json")
        let store = MetadataChangeStore(fileURL: url)
        store.record(timeRecord(["a"]))
        var objects = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [[String: Any]] ?? []
        objects.append(["kind": "aKindOfANewerBuild", "id": "future"])
        try JSONSerialization.data(withJSONObject: objects).write(to: url)
        store.record(locationRecord(["z"]))
        let raw = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [[String: Any]] ?? []
        XCTAssertEqual(raw.count, 3)
        XCTAssertTrue(raw.contains { ($0["id"] as? String) == "future" })

        let broken = directory.appendingPathComponent("broken.json")
        try Data("not json".utf8).write(to: broken)
        let brokenStore = MetadataChangeStore(fileURL: broken)
        brokenStore.record(timeRecord(["a"]))
        XCTAssertEqual(try String(contentsOf: broken, encoding: .utf8), "not json")
    }

    func testTheStoreKeepsOnlyTheNewestRecords() {
        let store = MetadataChangeStore(fileURL: directory.appendingPathComponent("metadata-changes.json"))
        for index in 0..<(MetadataChangeStore.limit + 5) {
            var record = timeRecord(["a"])
            record.id = "r\(index)"
            record.appliedAt = base.addingTimeInterval(TimeInterval(index))
            store.record(record)
        }
        XCTAssertEqual(store.records().count, MetadataChangeStore.limit)
        XCTAssertEqual(store.records().first?.id, "r\(MetadataChangeStore.limit + 4)")
    }
}
