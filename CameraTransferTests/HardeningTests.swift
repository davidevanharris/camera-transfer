import XCTest
@testable import CameraTransfer

/// Listing in bounded batches, a card that comes back under another path, and the off-main regroup.
final class CullBoundedBatchRunnerTests: XCTestCase {
    private final class Tally: @unchecked Sendable {
        private let lock = NSLock()
        private(set) var inFlight = 0
        private(set) var peak = 0
        private(set) var done: [[Int]] = []
        func begin() { lock.lock(); inFlight += 1; peak = max(peak, inFlight); lock.unlock() }
        func end(_ batch: [Int]) { lock.lock(); inFlight -= 1; done.append(batch); lock.unlock() }
    }

    func testBatchesCoverEveryPositionOnceInOrder() {
        let batches = CullBoundedBatchRunner.batches(of: Array(0..<45), size: 20)
        XCTAssertEqual(batches.map(\.count), [20, 20, 5])
        XCTAssertEqual(batches.flatMap { $0 }, Array(0..<45))
        XCTAssertEqual(CullBoundedBatchRunner.batches(of: [], size: 20), [])
        XCTAssertEqual(CullBoundedBatchRunner.batches(of: [1, 2], size: 0), [[1], [2]], "a size below 1 is 1")
    }

    func testNeverMoreBatchesInFlightThanTheLimitAndAllAreDone() async throws {
        let tally = Tally()
        let batches = CullBoundedBatchRunner.batches(of: Array(0..<40), size: 4)
        let finished = Tally()
        // A long guard: on a busy build machine a 10 ms batch has taken more than 5 s to be scheduled, and
        // this test is about the limit and completeness, not about speed.
        let unanswered = try await CullBoundedBatchRunner.run(batches: batches, concurrency: 3, seconds: 120,
                                                              work: { batch in
            tally.begin()
            Thread.sleep(forTimeInterval: 0.01)
            tally.end(batch)
        }, finished: { batch in finished.begin(); finished.end(batch) })
        XCTAssertEqual(unanswered, [])
        XCTAssertLessThanOrEqual(tally.peak, 3)
        XCTAssertEqual(Set(tally.done.flatMap { $0 }), Set(0..<40))
        XCTAssertEqual(tally.done.count, 10)
        XCTAssertEqual(finished.done.count, 10)
    }

    func testABatchThatDoesNotAnswerIsSkippedAndHandedBack() async throws {
        let batches = [[0, 1], [2, 3], [4, 5]]
        let finished = Tally()
        let unanswered = try await CullBoundedBatchRunner.run(batches: batches, concurrency: 2, seconds: 0.2,
                                                              work: { batch in
            if batch == [2, 3] { Thread.sleep(forTimeInterval: 1.0) }
        }, finished: { batch in finished.begin(); finished.end(batch) })
        XCTAssertEqual(unanswered, [[2, 3]], "the stuck batch is returned to be tried again")
        XCTAssertEqual(Set(finished.done.map { $0[0] }), [0, 4], "the others are done and counted")
    }

    func testTheReadingLineShowsARealTotalOnlyWhenItIsKnown() {
        XCTAssertEqual(CullProgressWording.line(loading: true, done: 0, total: 0, readSoFar: 1240, readTotal: 25_000), "Reading photos\u{2026} 1,240 of 25,000")
        XCTAssertEqual(CullProgressWording.line(loading: true, done: 0, total: 0, readSoFar: 1240), "Reading photos\u{2026} 1,240 so far")
        XCTAssertEqual(CullProgressWording.line(loading: true, done: 0, total: 0, readSoFar: 30, readTotal: 20), "Reading photos\u{2026} 30 so far",
                       "a total smaller than the count read is not shown")
        XCTAssertEqual(CullProgressWording.readCount(5, of: 0), "5")
        XCTAssertEqual(CullProgressWording.readCount(5, of: 12), "5 of 12")
    }
}

final class ImportCardRematchTests: XCTestCase {
    private func sample(_ path: String, recorded: Int64?, found: Int64?) -> ImportCardRematch.Sample {
        ImportCardRematch.Sample(relativePath: path, recordedSize: recorded, foundSize: found)
    }

    private func verdict(recorded: String? = "volumeUUID:AAAA", candidate: String? = "volumeUUID:AAAA",
                         name: String = "CARD_A", candidateName: String = "CARD_A",
                         samples: [ImportCardRematch.Sample]) -> ImportCardRematch.Verdict {
        ImportCardRematch.verdict(recordedVolume: recorded, candidateVolume: candidate,
                                  recordedName: name, candidateName: candidateName, samples: samples)
    }

    func testTheSameVolumeWithTheFilesAtTheSamePathsAndSizesIsTheSameCard() {
        let samples = [sample("DCIM/100/A.JPG", recorded: nil, found: 10), sample("DCIM/100/B.JPG", recorded: 20, found: 20)]
        XCTAssertEqual(verdict(samples: samples), .sameCard)
    }

    func testAMissingFileOrADifferentSizeIsNeverProof() {
        XCTAssertEqual(verdict(samples: [sample("A", recorded: 20, found: 20), sample("B", recorded: nil, found: nil)]), .unconfirmed)
        XCTAssertEqual(verdict(samples: [sample("A", recorded: 20, found: 21)]), .unconfirmed)
        XCTAssertEqual(verdict(samples: []), .unconfirmed)
    }

    func testNoRecordedSizeToCompareIsNotProof() {
        XCTAssertEqual(verdict(samples: [sample("A", recorded: nil, found: 5), sample("B", recorded: nil, found: 6)]), .unconfirmed)
    }

    func testTheVolumeNameAloneNeverProvesTheCard() {
        let good = [sample("A", recorded: 20, found: 20)]
        XCTAssertEqual(verdict(candidate: nil, samples: good), .unconfirmed, "same name, identity unknown: only the prompt")
        XCTAssertEqual(verdict(recorded: nil, samples: good), .unconfirmed)
        XCTAssertEqual(verdict(candidate: "volumeUUID:BBBB", samples: good), .different, "another volume with the same name")
        XCTAssertEqual(verdict(candidate: nil, candidateName: "OTHER", samples: good), .different)
    }

    func testOnlyAProvenMovedCardResumesByItselfAndEveryOtherRuleStillApplies() {
        var input = ImportAutoResumeDecision.Input(
            appActive: true, isImporting: false, isScanning: false, resumeAlreadyWaiting: false, markedByPerson: false,
            sessionHasWorkLeft: true, stopReason: .sourceDisconnected, sourceListed: false, sourceReachable: false,
            sameVolume: false, autoResumesSoFar: 0, secondsSinceLastAutoResume: nil)
        XCTAssertEqual(ImportAutoResumeDecision.decideForMovedCard(input, verdict: .sameCard), .reopenAndResume)
        XCTAssertEqual(ImportAutoResumeDecision.decideForMovedCard(input, verdict: .unconfirmed), .none)
        XCTAssertEqual(ImportAutoResumeDecision.decideForMovedCard(input, verdict: .different), .none)
        input.isImporting = true
        XCTAssertEqual(ImportAutoResumeDecision.decideForMovedCard(input, verdict: .sameCard), .none, "never two runs of one session")
        input.isImporting = false
        input.markedByPerson = true
        XCTAssertEqual(ImportAutoResumeDecision.decideForMovedCard(input, verdict: .sameCard), .none)
        input.markedByPerson = false
        input.autoResumesSoFar = ImportAutoResumeDecision.maxAutoResumes
        XCTAssertEqual(ImportAutoResumeDecision.decideForMovedCard(input, verdict: .sameCard), .none)
    }

    func testTheSampleIsSpreadAndAtMostTwentyPendingFiles() {
        let ids = (0..<100).map { String(format: "DCIM/100/P_%04d.JPG", $0) }
        let header = ImportSessionState.Header(sessionID: "s", sourceID: "folder::/old", sourceName: "CARD_A", options: ImportOptions(),
                                               units: ids.map { [$0] }, unitNames: ids, startedAt: Date(timeIntervalSince1970: 1_700_000_000))
        var state = ImportSessionState(header: header)
        state.apply(ImportSessionState.Event(unitID: ids[0], status: .done(assetIdentifier: "x")))
        let picked = ImportCardRematch.samplesToCheck(state)
        XCTAssertEqual(picked.count, ImportCardRematch.sampleLimit, "no finished files recorded: pending ones only")
        XCTAssertFalse(picked.contains { $0.path == ids[0] }, "a finished file is not a to-do sample")
        XCTAssertEqual(picked.first?.path, ids[1])
        XCTAssertEqual(picked.last?.path, ids[99])
        XCTAssertEqual(ImportCardRematch.spread([1, 2, 3], limit: 20), [1, 2, 3])
        XCTAssertEqual(ImportCardRematch.spread(Array(0..<10), limit: 1), [0])
        XCTAssertEqual(ImportCardRematch.spread([Int](), limit: 5), [])
    }

    func testPathsThatCouldLeaveTheCardFolderAreNeverChecked() {
        XCTAssertTrue(ImportCardRematch.isSafeRelativePath("DCIM/100/A.JPG"))
        XCTAssertFalse(ImportCardRematch.isSafeRelativePath("../A.JPG"))
        XCTAssertFalse(ImportCardRematch.isSafeRelativePath("DCIM/../../A.JPG"))
        XCTAssertFalse(ImportCardRematch.isSafeRelativePath("/etc/hosts"))
        XCTAssertFalse(ImportCardRematch.isSafeRelativePath(""))
    }

    func testRebindingChangesOnlyTheSourceAndKeepsTheUnitsAndEvents() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("rebind-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let journal = ImportJournal(directory: directory)
        let header = ImportSessionState.Header(sessionID: "s1", sourceID: "folder::/old/CARD_A", sourceName: "CARD_A", options: ImportOptions(),
                                               units: [["DCIM/A.JPG"], ["DCIM/B.JPG"]], unitNames: ["A.JPG", "B.JPG"],
                                               startedAt: Date(timeIntervalSince1970: 1_700_000_000), sourceVolume: "volumeUUID:AAAA")
        try journal.begin(header)
        try journal.record(ImportSessionState.Event(unitID: "DCIM/A.JPG", status: .done(assetIdentifier: "asset-1")), sessionID: "s1")
        let rebound = try XCTUnwrap(journal.rebindSource(sessionID: "s1", to: "folder::/new/CARD_A", name: "CARD_A"))
        XCTAssertEqual(rebound.header.sourceID, "folder::/new/CARD_A")
        XCTAssertEqual(rebound.header.units, header.units)
        XCTAssertEqual(rebound.header.sourceVolume, "volumeUUID:AAAA")
        XCTAssertEqual(rebound.remaining(includingFailed: false), ["DCIM/B.JPG"], "what was done stays done")
        XCTAssertEqual(journal.load(sessionID: "s1")?.header.sourceID, "folder::/new/CARD_A")
        XCTAssertNil(journal.rebindSource(sessionID: "gone", to: "x", name: "x"))
    }
}

final class OffMainRegroupTests: XCTestCase {
    private func input() -> CullRegroupInput {
        var items: [CullItem] = []
        // Three runs of quick frames, a lone frame, and frames without a time.
        for run in 0..<3 {
            for frame in 0..<4 {
                items.append(CullTestSupport.item("R\(run)_\(frame)", time: 1_700_000_000 + Double(run) * 100 + Double(frame) * 0.2))
            }
        }
        items.append(CullTestSupport.item("LONE", time: 1_700_001_000))
        items.append(CullTestSupport.item("NOTIME", time: nil))
        var analyses: [CullContentID: FrameAnalysis] = [:]
        for item in items.prefix(7) { analyses[item.id] = FrameAnalysis() }
        return CullRegroupInput(items: items, analyses: analyses, failed: [items[8].id], burstEdits: BurstEdits(),
                                config: CullConfig(), taste: nil, defaultStackOption: .keepAll)
    }

    func testTheComputationOffTheMainThreadEqualsTheOneOnIt() async {
        let snapshot = input()
        let here = CullRegrouper.compute(snapshot)
        XCTAssertFalse(here.isEmpty)
        let there = await Task.detached(priority: .userInitiated) { CullRegrouper.compute(snapshot) }.value
        XCTAssertEqual(there, here)
        XCTAssertEqual(there.map(\.isReady), here.map(\.isReady))
        XCTAssertEqual(CullRegrouper.compute(snapshot), here, "same input, same result every time")
    }

    func testTheResultFollowsTheSnapshotNotLaterChanges() {
        var snapshot = input()
        let before = CullRegrouper.compute(snapshot)
        let copy = snapshot
        snapshot.failed.insert(snapshot.items[0].id)
        XCTAssertEqual(CullRegrouper.compute(copy), before, "a copied input is unaffected by changes to the original")
    }
}
