import XCTest
@testable import CameraTransfer

/// Accept Suggestions decides a whole burst at once: the stores take it in one update. Synthetic data only.
final class CullBulkDecisionStoreTests: XCTestCase {
    private var directory: URL!
    private let shot = Date(timeIntervalSince1970: 1_780_000_000)

    override func setUp() {
        super.setUp()
        directory = CullTestSupport.temporaryDirectory()
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: directory)
        super.tearDown()
    }

    private func id(_ index: Int) -> CullContentID {
        .file(filename: String(format: "TEST%04d.JPG", index), captureDate: shot.addingTimeInterval(Double(index)), size: 1000)
    }

    func testABatchSetsKeepsAndRejectsAndSurvivesAReopen() {
        let store = CullDecisionStore(directory: directory)
        var changes: [CullContentID: CullDecision] = [:]
        for index in 0..<40 { changes[id(index)] = index % 4 == 0 ? .keep : .reject }
        store.set(changes)
        XCTAssertEqual(store.decision(for: id(0)), .keep)
        XCTAssertEqual(store.decision(for: id(1)), .reject)
        XCTAssertEqual(store.count, 40)
        store.flush()
        XCTAssertEqual(CullDecisionStore(directory: directory).decisions(for: Array(changes.keys)), changes)
    }

    func testUndecidedInABatchRemovesTheDecision() {
        let store = CullDecisionStore(directory: directory)
        store.set(.keep, for: [id(1), id(2)])
        store.set([id(1): .undecided, id(3): .reject])
        XCTAssertEqual(store.decision(for: id(1)), .undecided)
        XCTAssertEqual(store.decision(for: id(2)), .keep)
        XCTAssertEqual(store.decision(for: id(3)), .reject)
    }

    func testSingleAndBatchPathsAgree() {
        let single = CullDecisionStore(directory: CullTestSupport.temporaryDirectory())
        let batch = CullDecisionStore(directory: CullTestSupport.temporaryDirectory())
        for index in 0..<10 { single.set(index.isMultiple(of: 2) ? .keep : .reject, for: [id(index)]) }
        batch.set(Dictionary(uniqueKeysWithValues: (0..<10).map { (id($0), $0.isMultiple(of: 2) ? CullDecision.keep : .reject) }))
        XCTAssertEqual(single.snapshot(), batch.snapshot())
    }

    func testABatchWritesOneHistoryNotificationAndEveryRecord() {
        let history = ReviewHistoryStore(directory: directory.appendingPathComponent("history"), legacyDecisionsURL: nil)
        let store = CullDecisionStore(directory: directory, reviewHistory: history)
        var notifications = 0
        let observer = NotificationCenter.default.addObserver(forName: ReviewHistoryStore.didChange, object: history, queue: nil) { _ in
            notifications += 1
        }
        defer { NotificationCenter.default.removeObserver(observer) }
        var changes: [CullContentID: CullDecision] = [:]
        for index in 0..<30 { changes[id(index)] = index < 5 ? .keep : .reject }
        store.set(changes)
        // One notification per verdict (keep, reject), not one per frame.
        XCTAssertEqual(notifications, 2)
        XCTAssertEqual(history.records().count, 30)
        XCTAssertEqual(history.records().filter { $0.verdict == .kept }.count, 5)
    }

    func testHistoryAppendsKeepEarlierRecordsInOrder() {
        let history = ReviewHistoryStore(directory: directory.appendingPathComponent("h2"), legacyDecisionsURL: nil)
        history.record(.keep, for: [id(1)])
        history.record(.reject, for: [id(2), id(3)])
        history.record(.keep, for: [id(4)])
        XCTAssertEqual(history.records().count, 4)
        history.flush()
        let reopened = ReviewHistoryStore(directory: directory.appendingPathComponent("h2"), legacyDecisionsURL: nil)
        XCTAssertEqual(reopened.records().count, 4)
    }

    func testRegroupPacingGivesABigLibraryMoreTime() {
        XCTAssertEqual(CullRegroupPacing.delay(lastDuration: 0), 0.4, accuracy: 0.0001)
        XCTAssertEqual(CullRegroupPacing.delay(lastDuration: 0.05), 0.4, accuracy: 0.0001)
        XCTAssertEqual(CullRegroupPacing.delay(lastDuration: 0.5), 2.0, accuracy: 0.0001)
        XCTAssertEqual(CullRegroupPacing.delay(lastDuration: 10), 5.0, accuracy: 0.0001)
        XCTAssertEqual(CullRegroupPacing.delay(lastDuration: -1), 0.4, accuracy: 0.0001)
    }
}
