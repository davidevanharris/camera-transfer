import XCTest
@testable import CameraTransfer

/// "Don't tell me that previously culled photos are new": the per-file record of Cull decisions, and
/// how Import, Cull and the Wi-Fi camera pages use it. All names and data are synthetic.
final class CulledNotNewTests: XCTestCase {
    private let shot = Date(timeIntervalSince1970: 1_780_000_000.25)

    private func store(_ directory: URL? = nil, legacy: URL? = nil) -> ReviewHistoryStore {
        ReviewHistoryStore(directory: directory ?? CullTestSupport.temporaryDirectory(), legacyDecisionsURL: legacy)
    }

    private func cullID(_ name: String, at date: Date?, size: Int64 = 1000, modified: Date? = nil) -> CullContentID {
        .file(filename: name, captureDate: date, size: size, modified: modified)
    }

    private func importItem(_ name: String, at date: Date?, size: Int64 = 1000, folder: String = "DCIM/100TEST",
                            modified: Date? = nil) -> ImportItem {
        let kind = ImportMediaKind.classify(name) ?? .photo
        return ImportItem(id: folder + "/" + name, filename: name, relativePath: folder + "/" + name, kind: kind, size: size,
                          captureDate: date, modified: modified)
    }

    // MARK: The record

    func testCullKeysBecomeImportIdentities() {
        let withTime = ReviewHistoryStore.identity(fromCullKey: cullID("P1010001.JPG", at: shot).rawValue)
        XCTAssertEqual(withTime?.filename, "P1010001.JPG")
        XCTAssertEqual(withTime?.size, 1000)
        XCTAssertEqual(withTime?.captureSecond, 1_780_000_000)
        let modified = Date(timeIntervalSince1970: 1_700_000_000)
        let noTime = ReviewHistoryStore.identity(fromCullKey: cullID("P1010002.ORF", at: nil, modified: modified).rawValue)
        XCTAssertNil(noTime?.captureSecond)
        XCTAssertEqual(noTime?.modifiedSecond, 1_700_000_000)
        XCTAssertNil(ReviewHistoryStore.identity(fromCullKey: cullID("P1010003.JPG", at: nil).rawValue),
                     "name and size alone are never enough to call a file decided")
        XCTAssertNil(ReviewHistoryStore.identity(fromCullKey: "P|ABC/L0/001"))
        XCTAssertEqual(ReviewHistoryStore.record(id: .photosAsset("ABC/L0/001"), verdict: .kept, at: shot)?.assetIdentifier, "ABC/L0/001")
    }

    func testLatestDecisionWinsAndSurvivesARelaunch() {
        let directory = CullTestSupport.temporaryDirectory()
        let first = store(directory)
        let id = cullID("P1010001.JPG", at: shot)
        let identity = importItem("P1010001.JPG", at: shot).identity
        first.record(.reject, for: [id])
        XCTAssertEqual(first.index().verdict(for: identity), .rejected)
        first.record(.keep, for: [id])
        XCTAssertEqual(first.index().verdict(for: identity), .kept)
        first.record(.undecided, for: [id])
        XCTAssertNil(first.index().verdict(for: identity), "taking a decision back makes the photo new again")
        first.record(.reject, for: [id])
        first.flush()
        let relaunched = store(directory)
        XCTAssertEqual(relaunched.index().verdict(for: identity), .rejected)
        XCTAssertEqual(relaunched.records().count, 4)
    }

    func testReformattedCardWithReusedNamesIsNew() {
        let history = store()
        history.record(.reject, for: [cullID("P1010001.JPG", at: shot)])
        let index = history.index()
        XCTAssertEqual(index.verdict(for: importItem("P1010001.JPG", at: shot).identity), .rejected)
        // Same name and size, another shot (weeks later) after the card was formatted.
        XCTAssertNil(index.verdict(for: importItem("P1010001.JPG", at: shot.addingTimeInterval(30 * 86_400)).identity))
        // Same name, another size.
        XCTAssertNil(index.verdict(for: importItem("P1010001.JPG", at: shot, size: 2000).identity))
        // The camera's clock read in another time zone (whole hours) is the same shot.
        XCTAssertEqual(index.verdict(for: importItem("P1010001.JPG", at: shot.addingTimeInterval(9 * 3600)).identity), .rejected)
        // Without a capture time: the modification time decides.
        let modified = Date(timeIntervalSince1970: 1_700_000_000)
        history.record(.reject, for: [cullID("CLIP0001.ORF", at: nil, modified: modified)])
        let later = history.index()
        XCTAssertEqual(later.verdict(for: importItem("CLIP0001.ORF", at: nil, modified: modified).identity), .rejected)
        XCTAssertNil(later.verdict(for: importItem("CLIP0001.ORF", at: nil, modified: modified.addingTimeInterval(86_400)).identity))
    }

    func testContentHashMustAgreeWhenBothSidesHaveOne() {
        let history = store()
        let identity = importItem("P1010001.JPG", at: shot).identity
        history.append([ReviewedFileRecord(identity: identity, verdict: .rejected, at: shot, sha256: "AA11")])
        XCTAssertEqual(history.index().verdict(for: identity, sha256: "aa11"), .rejected)
        XCTAssertNil(history.index().verdict(for: identity, sha256: "BB22"), "another file with the same name, size and time")
        XCTAssertEqual(history.index().verdict(for: identity), .rejected, "no hash on the card side: identity decides")
    }

    func testExistingCullDecisionsAreCopiedInOnce() throws {
        let cull = CullTestSupport.temporaryDirectory()
        let legacy = cull.appendingPathComponent("decisions.json")
        let decisions: [String: CullDecision] = [
            cullID("P1010001.JPG", at: shot).rawValue: .reject,
            cullID("P1010002.JPG", at: shot.addingTimeInterval(1)).rawValue: .keep,
            CullContentID.photosAsset("ASSET-1").rawValue: .reject
        ]
        try JSONEncoder().encode(decisions).write(to: legacy)
        let directory = CullTestSupport.temporaryDirectory()
        let history = store(directory, legacy: legacy)
        let index = history.index()
        XCTAssertEqual(index.verdict(for: importItem("P1010001.JPG", at: shot).identity), .rejected)
        XCTAssertEqual(index.verdict(for: importItem("P1010002.JPG", at: shot.addingTimeInterval(1)).identity), .kept)
        XCTAssertEqual(index.verdict(assetIdentifier: "ASSET-1", stem: "X", captureDate: nil), .rejected)
        history.flush()
        // A later launch reads the record and does not copy the decisions in a second time.
        let again = store(directory, legacy: legacy)
        XCTAssertEqual(again.records().count, 3)
    }

    func testUnreadableDecisionsAreNotMarkedCopied() throws {
        let cull = CullTestSupport.temporaryDirectory()
        let legacy = cull.appendingPathComponent("decisions.json")
        try Data("not json".utf8).write(to: legacy)
        let directory = CullTestSupport.temporaryDirectory()
        XCTAssertTrue(store(directory, legacy: legacy).records().isEmpty)
        let decisions = [cullID("P1010001.JPG", at: shot).rawValue: CullDecision.reject]
        try JSONEncoder().encode(decisions).write(to: legacy)
        XCTAssertEqual(store(directory, legacy: legacy).records().count, 1, "copied once the file can be read")
    }

    func testCullDecisionStoreWritesTheRecordAndForgetAllClearsIt() {
        let history = store()
        let decisions = CullDecisionStore(directory: CullTestSupport.temporaryDirectory(), reviewHistory: history)
        let id = cullID("P1010001.JPG", at: shot)
        let identity = importItem("P1010001.JPG", at: shot).identity
        decisions.set(.reject, for: [id])
        XCTAssertEqual(history.index().verdict(for: identity), .rejected)
        let snapshot = decisions.snapshot()
        decisions.clearAll()
        XCTAssertNil(history.index().verdict(for: identity), "Forget all decisions: new again")
        decisions.restore(snapshot)
        XCTAssertEqual(history.index().verdict(for: identity), .rejected, "Undo of Forget all decisions")
        decisions.flush()
    }

    // MARK: Pairs

    func testPairWhereOnlyOneFileWasJudged() {
        func listed(_ name: String, _ verdict: ReviewVerdict?, at date: Date? = nil) -> ReviewListedFile {
            ReviewListedFile(key: name, filename: name, folder: "DCIM/100TEST", captureDate: date ?? shot, verdict: verdict)
        }
        XCTAssertEqual(ReviewPairRule.rejectedKeys([listed("P1.JPG", .rejected), listed("P1.ORF", nil)]), ["P1.JPG", "P1.ORF"],
                       "a rejected JPEG takes its unjudged RAW with it")
        XCTAssertEqual(ReviewPairRule.rejectedKeys([listed("P1.JPG", .kept), listed("P1.ORF", nil)]), [],
                       "a keep is never carried over")
        XCTAssertEqual(ReviewPairRule.rejectedKeys([listed("P1.JPG", .kept), listed("P1.ORF", .rejected)]), ["P1.ORF"])
        XCTAssertEqual(ReviewPairRule.rejectedKeys([listed("P1.JPG", .rejected), listed("P1.ORF", nil, at: shot.addingTimeInterval(40 * 86_400))]),
                       ["P1.JPG"], "a reused name with another capture time is another shot")
        var other = listed("P1.ORF", nil)
        other.folder = "DCIM/101TEST"
        XCTAssertEqual(ReviewPairRule.rejectedKeys([listed("P1.JPG", .rejected), other]), ["P1.JPG"], "pairs live in one folder")
    }

    // MARK: Import

    func testImportStatusCountsAndFilter() {
        XCTAssertEqual(ImportScanStatus(reason: nil, pending: false, rejectedEarlier: true), .rejectedEarlier)
        XCTAssertEqual(ImportScanStatus(reason: .inPhotosLibrary, pending: false, rejectedEarlier: true), .inLibrary,
                       "where the file is wins over what was decided")
        XCTAssertEqual(ImportScanStatus.rejectedEarlier.label, "Rejected earlier")
        let items = (0..<4).map { importItem("IMG_000\($0).JPG", at: shot.addingTimeInterval(Double($0))) }
        let statuses: [ImportScanStatus] = [.new, .rejectedEarlier, .rejectedEarlier, .inLibrary]
        var byID: [String: ImportScanStatus] = [:]
        for (item, status) in zip(items, statuses) { byID[item.id] = status }
        let counts = ImportScanCounts.count(items) { byID[$0.id] ?? .checking }
        XCTAssertEqual(counts.new, 1)
        XCTAssertEqual(counts.rejectedEarlier, 2)
        XCTAssertEqual(counts.headline(isScanning: false), "1 new item")
        XCTAssertEqual(counts.detail, "4 in all \u{00B7} 1 already in Photos \u{00B7} 2 rejected earlier")
        var filter = ImportFilter()
        XCTAssertFalse(filter.includes(items[1], alreadyImported: false, rejectedEarlier: true))
        filter.notYetImported = false
        XCTAssertFalse(filter.includes(items[1], alreadyImported: false, rejectedEarlier: true), "All Photos still leaves rejects out")
        filter.includeRejectedEarlier = true
        XCTAssertTrue(filter.includes(items[1], alreadyImported: false, rejectedEarlier: true), "Import Rejected Too")
        XCTAssertEqual(ImportSectionState(reason: nil, rejectedEarlier: true), .rejectedEarlier)
        let sections = ImportSections.groupByState([items[0], items[1]], by: .day) {
            ImportSectionState(reason: nil, rejectedEarlier: $0.id == items[1].id)
        }
        XCTAssertEqual(sections.last?.fixedTitle, "Rejected Earlier")
    }

    @MainActor
    func testCardShowsRejectedEarlierApartAndLeavesThemOutOfTheImport() {
        let history = store()
        history.record(.reject, for: [cullID("P1010002.JPG", at: shot.addingTimeInterval(2))])
        history.record(.keep, for: [cullID("P1010003.JPG", at: shot.addingTimeInterval(3))])
        let model = ImporterModel()
        model.reviewHistory = history
        model.options = ImportOptions()
        model.addScanned([
            importItem("P1010001.JPG", at: shot.addingTimeInterval(1)),
            importItem("P1010002.JPG", at: shot.addingTimeInterval(2)),
            importItem("P1010002.ORF", at: shot.addingTimeInterval(2), size: 9000),
            importItem("P1010003.JPG", at: shot.addingTimeInterval(3))
        ])
        model.recomputeImported()
        XCTAssertEqual(model.rejectedEarlierIDs, ["DCIM/100TEST/P1010002.JPG", "DCIM/100TEST/P1010002.ORF"])
        XCTAssertEqual(model.rejectedEarlierCount, 1, "one rejected photo (a RAW + JPEG pair)")
        XCTAssertEqual(model.scanCounts.rejectedEarlier, 2)
        XCTAssertFalse(model.visible.contains { $0.filename.hasPrefix("P1010002") })
        XCTAssertEqual(Set(model.plannedUnits.map(\.primary.filename)), ["P1010001.JPG", "P1010003.JPG"],
                       "kept and not imported yet is still imported; rejected is not")
        XCTAssertEqual(model.currentExclusions.rejectedEarlier, 1)
        model.filter.includeRejectedEarlier = true
        XCTAssertEqual(model.plannedUnits.count, 3, "Import Rejected Too")
        XCTAssertEqual(model.currentExclusions.rejectedEarlier, 0)
        XCTAssertEqual(model.sections.last?.fixedTitle, "Rejected Earlier")
        // Taking the reject back makes the pair new again.
        model.filter.includeRejectedEarlier = false
        history.record(.undecided, for: [cullID("P1010002.JPG", at: shot.addingTimeInterval(2))])
        model.recomputeImported()
        XCTAssertTrue(model.rejectedEarlierIDs.isEmpty)
        XCTAssertEqual(model.plannedUnits.count, 3)
    }

    func testNothingNewNamesTheRejectedEarlier() {
        let status = ImportEmptyWording.status(sourceName: "SD", listFailure: nil, found: 40, expectedOnCard: 0, rejectedEarlier: 12)
        XCTAssertEqual(status.title, "Nothing new to import")
        XCTAssertEqual(status.action, .showRejectedEarlier)
        XCTAssertTrue(status.message?.contains("12 files") == true)
        let rows = ImportStatusWording.whyNothing(ImportExclusions(alreadyInPhotos: 3, rejectedEarlier: 5)).rows
        XCTAssertEqual(rows.map(\.label), ["Already in Photos", "Rejected Earlier"])
        XCTAssertTrue(ImportRejectedWording.footnote(files: 2).contains("stay on the card"))
        XCTAssertEqual(ImportOptionsWording.summary(ImportOptions(), newOnly: true, rejectedToo: true).components(separatedBy: " \u{00B7} ").prefix(2),
                       ["New Photos Only", "Rejected Earlier Included"])
    }

    // MARK: Cull

    func testBurstsDecidedEarlierAreNotOfferedAgain() {
        let history = store()
        let frames = (0..<3).map { index -> CullItem in
            CullTestSupport.item("P101000\(index)", time: shot.timeIntervalSince1970 + Double(index) * 0.2)
        }
        // Earlier session: the first two decided, the third left in a burst the person finished.
        history.record(.keep, for: [frames[0].id])
        history.record(.reject, for: [frames[1].id])
        history.recordReviewed([frames[2].id])
        let earlier = CullReviewedEarlier.items(frames, decisions: [:], index: history.index())
        XCTAssertEqual(earlier, Set(frames.map(\.id)))
        let ids = frames.map(\.id)
        XCTAssertTrue(CullReviewedEarlier.isReviewedEarlier(frameIDs: ids, earlier: earlier, reopened: []))
        XCTAssertFalse(CullReviewedEarlier.isReviewedEarlier(frameIDs: ids, earlier: earlier, reopened: [ids[0]]),
                       "Review Again offers it like a new burst")
        let more = CullTestSupport.item("P1010009", time: shot.timeIntervalSince1970 + 1)
        XCTAssertFalse(CullReviewedEarlier.isReviewedEarlier(frameIDs: ids + [more.id], earlier: earlier, reopened: []),
                       "a burst with a frame never seen is still to review")
        XCTAssertEqual(CullReviewedEarlier.statusLine(kept: 1, rejected: 1), "Reviewed earlier \u{00B7} 1 kept \u{00B7} 1 rejected")
        XCTAssertEqual(CullReviewedEarlier.statusLine(kept: 0, rejected: 0), "Reviewed earlier")
    }

    func testPhotosShotDecidedOnTheCardIsReviewedEarlier() {
        let history = store()
        history.record(.reject, for: [cullID("P1010001.JPG", at: shot)])
        // The same shot in a Photos range after import: no file, an asset; matched by name and time.
        let asset = CullItem(id: .photosAsset("ASSET-9"), name: "P1010001", assetIdentifier: "ASSET-9", captureDate: shot.addingTimeInterval(-3600))
        XCTAssertEqual(CullReviewedEarlier.verdict(for: asset, index: history.index()), .rejected)
        let otherDay = CullItem(id: .photosAsset("ASSET-10"), name: "P1010001", assetIdentifier: "ASSET-10",
                                captureDate: shot.addingTimeInterval(200 * 86_400))
        XCTAssertNil(CullReviewedEarlier.verdict(for: otherDay, index: history.index()), "a reused name on another day is new")
        // Decisions Cull itself holds count too.
        XCTAssertEqual(CullReviewedEarlier.items([otherDay], decisions: [otherDay.id: .keep], index: nil), [otherDay.id])
    }

    // MARK: Wi-Fi camera pages and auto-transfer

    func testCameraFilesRejectedEarlierAreNotNew() {
        let history = store()
        history.record(.reject, for: [cullID("R0001234.JPG", at: shot)])
        let index = history.index()
        let rejected = RemotePhoto(folder: "100RICOH", filename: "R0001234.JPG", size: 1000, date: shot)
        let raw = RemotePhoto(folder: "100RICOH", filename: "R0001234.DNG", size: 30_000, date: shot)
        let sizeUnknown = RemotePhoto(folder: "100RICOH", filename: "R0001234.JPG", size: nil, date: shot)
        let noDate = RemotePhoto(folder: "100RICOH", filename: "R0001234.JPG", size: 1000, date: nil)
        let reused = RemotePhoto(folder: "100RICOH", filename: "R0001234.JPG", size: 1000, date: shot.addingTimeInterval(90 * 86_400))
        XCTAssertEqual(ReviewPairRule.rejectedCameraFiles([rejected, raw], index: index), [rejected.id, raw.id])
        XCTAssertEqual(ReviewPairRule.rejectedCameraFiles([sizeUnknown], index: index), [sizeUnknown.id])
        XCTAssertTrue(ReviewPairRule.rejectedCameraFiles([noDate], index: index).isEmpty, "without a capture time: new")
        XCTAssertTrue(ReviewPairRule.rejectedCameraFiles([reused], index: index).isEmpty, "reused name after a format: new")
    }

    func testLeavingABurstFinishesItOnlyWhenSomethingWasDecided() {
        XCTAssertFalse(CullReviewedEarlier.wasStarted(decisions: []))
        XCTAssertFalse(CullReviewedEarlier.wasStarted(decisions: [.undecided, .undecided]), "only looked at: stays new")
        XCTAssertTrue(CullReviewedEarlier.wasStarted(decisions: [.undecided, .keep, .undecided]))
        XCTAssertTrue(CullReviewedEarlier.wasStarted(decisions: [.reject]))
    }
}
