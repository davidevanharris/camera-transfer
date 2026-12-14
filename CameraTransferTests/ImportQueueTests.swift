import XCTest
@testable import CameraTransfer

final class ImportQueueTests: XCTestCase {
    func testNothingRunningStartsNow() {
        XCTAssertEqual(ImportQueuePolicy.decide(isImporting: false, cardFinished: false, sourceID: "B",
                                                runningSourceID: nil, queuedSourceIDs: []), .startNow)
    }

    func testWhileTheCardIsStillReadAnotherCardCannotBeOpenedOrQueued() {
        XCTAssertFalse(ImportQueuePolicy.canOpenAnotherSource(isImporting: true, cardFinished: false))
        guard case .refuse = ImportQueuePolicy.decide(isImporting: true, cardFinished: false, sourceID: "B",
                                                      runningSourceID: "A", queuedSourceIDs: []) else {
            return XCTFail("must not queue while the running import still reads its card")
        }
    }

    func testOnceOffTheCardAnotherCardIsQueued() {
        XCTAssertTrue(ImportQueuePolicy.canOpenAnotherSource(isImporting: true, cardFinished: true))
        XCTAssertEqual(ImportQueuePolicy.decide(isImporting: true, cardFinished: true, sourceID: "B",
                                                runningSourceID: "A", queuedSourceIDs: []), .queue)
        XCTAssertEqual(ImportQueuePolicy.decide(isImporting: true, cardFinished: true, sourceID: "C",
                                                runningSourceID: "A", queuedSourceIDs: ["B"]), .queue)
    }

    func testTheRunningCardAndAQueuedCardAreNotQueuedTwice() {
        guard case .refuse = ImportQueuePolicy.decide(isImporting: true, cardFinished: true, sourceID: "A",
                                                      runningSourceID: "A", queuedSourceIDs: []) else {
            return XCTFail("the running card must not be queued again")
        }
        guard case .refuse = ImportQueuePolicy.decide(isImporting: true, cardFinished: true, sourceID: "B",
                                                      runningSourceID: "A", queuedSourceIDs: ["B"]) else {
            return XCTFail("a queued card must not be queued twice")
        }
        guard case .refuse = ImportQueuePolicy.decide(isImporting: false, cardFinished: false, sourceID: "B",
                                                      runningSourceID: nil, queuedSourceIDs: ["B"]) else {
            return XCTFail("a queued card must not be queued twice")
        }
    }

    /// With imports waiting (for example after you stopped the running one), a new one joins the line
    /// rather than jumping ahead of them.
    func testWithAQueueANewImportJoinsTheLine() {
        XCTAssertEqual(ImportQueuePolicy.decide(isImporting: false, cardFinished: false, sourceID: "C",
                                                runningSourceID: nil, queuedSourceIDs: ["B"]), .queue)
    }

    func testWording() {
        XCTAssertEqual(ImportQueuePolicy.runningTitle(sourceName: "OM SYSTEM", cardFinished: true, done: 16, total: 1342),
                       "OM SYSTEM: adding to Photos, 16 of \(1342.formatted())")
        XCTAssertEqual(ImportQueuePolicy.runningTitle(sourceName: nil, cardFinished: false, done: 1, total: 2),
                       "Importing, 1 of 2")
        XCTAssertTrue(ImportQueuePolicy.waitingLine(sourceName: "GR IV card", items: 200, position: 0).hasPrefix("GR IV card: waiting, 200 items"))
        XCTAssertTrue(ImportQueuePolicy.waitingLine(sourceName: "X", items: 1, position: 1).contains("Number 2 in line"))
    }
}
