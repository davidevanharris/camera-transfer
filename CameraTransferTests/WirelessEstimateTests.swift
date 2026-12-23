import XCTest
@testable import CameraTransfer

/// Time left and size estimates of Wi-Fi downloads, the card import's time-left fixes, and the
/// wording of the Wi-Fi download's problem list.
final class WirelessEstimateTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_000_000)

    private func at(_ seconds: Double) -> Date { t0.addingTimeInterval(seconds) }

    private func file(_ name: String, size: Int64? = nil) -> RemotePhoto {
        RemotePhoto(folder: "DCIM/100TEST", filename: name, size: size, date: nil, storage: nil)
    }

    // MARK: TimeEstimate (card import)

    /// Photos takes items in batches: finishes a few milliseconds apart used to be dropped, so the
    /// rate counted one item per batch.
    func testTimeEstimateCountsProgressReportedInBursts() {
        var estimate = TimeEstimate()
        estimate.add(done: 0, total: 100_000, at: at(0))
        var done = 0.0
        for burst in 1...25 {
            for step in 0..<3 {
                done += 10
                estimate.add(done: done, total: 100_000, at: at(Double(burst * 10) + Double(step) * 0.01))
            }
        }
        // Three items of 10 every 10 s: 3 per second.
        XCTAssertGreaterThan(estimate.rate ?? 0, 2.9)
        XCTAssertLessThan(estimate.rate ?? 0, 3.1)
    }

    /// Irregular progress (an item now, nothing for a while) never holds still enough to "settle":
    /// after 30 s a figure is shown anyway, never "Estimating…" to the end.
    func testTimeEstimateShowsAFigureAfterThirtySecondsEvenIfUnsettled() {
        var estimate = TimeEstimate()
        estimate.add(done: 0, total: 10_000, at: at(0))
        var done = 0.0
        for second in 1...40 {
            if second % 3 == 0 { done += 60 }
            estimate.add(done: done, total: 10_000, at: at(Double(second)))
            if second >= 31 {
                XCTAssertTrue(estimate.isSettled, "second \(second)")
                XCTAssertNotEqual(estimate.text, "Estimating\u{2026}")
            }
        }
    }

    func testTimeWording() {
        XCTAssertEqual(TimeEstimate.text(seconds: 45), "Less than a minute left")
        XCTAssertEqual(TimeEstimate.text(seconds: 12 * 60), "About 12 min left")
        XCTAssertEqual(TimeEstimate.text(seconds: 80 * 60), "About 1 h 20 min left")
        XCTAssertEqual(TimeEstimate.duration(seconds: 25 * 60), "25 min")
        XCTAssertEqual(TimeEstimate.duration(seconds: 2 * 3600), "2 h")
        XCTAssertEqual(TimeEstimate.duration(seconds: 20), "less than a minute")
    }

    // MARK: Throughput

    func testThroughputLeavesOutTimeAndBytesWhilePaused() {
        var meter = WirelessThroughput()
        meter.record(bytesDone: 0, at: at(0))
        for second in 1...10 { meter.record(bytesDone: Double(second) * 1_000_000, at: at(Double(second))) }
        meter.pause(bytesDone: 10_000_000, at: at(10))
        meter.record(bytesDone: 60_000_000, at: at(60))
        meter.resume(bytesDone: 60_000_000, at: at(100))
        for second in 1...5 { meter.record(bytesDone: 60_000_000 + Double(second) * 1_000_000, at: at(100 + Double(second))) }
        XCTAssertEqual(meter.activeTime, 15, accuracy: 0.001)
        XCTAssertEqual(meter.activeBytes, 15_000_000, accuracy: 1)
        XCTAssertEqual(meter.recentRate ?? 0, 1_000_000, accuracy: 1)
        XCTAssertEqual(meter.overallRate ?? 0, 1_000_000, accuracy: 1)
    }

    func testThroughputFollowsTheRecentWindow() {
        var meter = WirelessThroughput()
        meter.record(bytesDone: 0, at: at(0))
        var bytes = 0.0
        for second in 1...100 {
            bytes += second <= 50 ? 4_000_000 : 1_000_000
            meter.record(bytesDone: bytes, at: at(Double(second)))
        }
        XCTAssertEqual(meter.recentRate ?? 0, 1_000_000, accuracy: 50_000, "the last 45 s ran at 1 MB/s")
        XCTAssertEqual(meter.overallRate ?? 0, 2_500_000, accuracy: 1)
    }

    // MARK: Time left while it runs

    func testDownloadEstimateIsEstimatingOnlyForTheFirstSeconds() {
        let files = (1...10).map { file("R\($0).JPG", size: 10_000_000) }
        var estimate = WirelessDownloadEstimate(files: files, listed: files)
        estimate.tick(at: at(0))
        // 1 MB per second through the first file.
        for second in 1...7 {
            estimate.progress(file: files[0].id, fraction: Double(second) / 10, at: at(Double(second)))
            XCTAssertEqual(estimate.text, "Estimating\u{2026}", "second \(second)")
        }
        estimate.progress(file: files[0].id, fraction: 0.8, at: at(8))
        // 92 MB left at 1 MB/s.
        XCTAssertEqual(estimate.text, "About 2 min left")
        XCTAssertEqual(estimate.bytesLeft, 92_000_000, accuracy: 1)
    }

    func testDownloadEstimateCountsDownAndIgnoresBackgroundTime() {
        let files = (1...60).map { file("R\($0).JPG", size: 10_000_000) }
        var estimate = WirelessDownloadEstimate(files: files, listed: files)
        estimate.tick(at: at(0))
        var second = 0.0
        for index in 0..<20 {
            for part in 1...9 {
                second += 1
                estimate.progress(file: files[index].id, fraction: Double(part) / 10, at: at(second))
            }
            second += 1
            estimate.finished(file: files[index].id, bytes: 10_000_000, at: at(second))
        }
        // 200 s in, 400 MB left at 1 MB/s.
        XCTAssertEqual(estimate.text, "About 7 min left")
        // Ten minutes in the background with nothing arriving: the figure does not change.
        estimate.pause(at: at(second))
        estimate.tick(at: at(second + 600))
        estimate.resume(at: at(second + 600))
        XCTAssertEqual(estimate.text, "About 7 min left")
        XCTAssertEqual(estimate.throughput.activeTime, 200, accuracy: 0.001)
    }

    /// The camera lists names only (Ricoh): sizes come from the files as they arrive.
    func testUnlistedSizesAreLearnedFromDownloadedFiles() {
        let files = [file("R1.JPG"), file("R2.JPG"), file("R3.JPG"), file("R3.DNG")]
        var estimate = WirelessDownloadEstimate(files: files, listed: files, remembered: [.raw: 30_000_000])
        XCTAssertEqual(estimate.bytesLeft, 3 * 12_000_000 + 30_000_000, accuracy: 1, "typical JPEG, remembered RAW")
        estimate.finished(file: files[0].id, bytes: 20_000_000, at: at(1))
        XCTAssertEqual(estimate.bytesLeft, 2 * 20_000_000 + 30_000_000, accuracy: 1)
        estimate.dropped(files: [files[1].id], at: at(2))
        XCTAssertEqual(estimate.bytesLeft, 20_000_000 + 30_000_000, accuracy: 1, "a failed file is no longer to come")
        XCTAssertEqual(estimate.sizes.downloadedAverage[.jpeg] ?? 0, 20_000_000, accuracy: 1)
    }

    // MARK: Before it starts

    func testPlanLineAndJPEGOnly() throws {
        let files = [file("R1.JPG", size: 12_000_000), file("R1.DNG"), file("R2.JPG", size: 12_000_000), file("R2.DNG")]
        let sizes = WirelessSizeGuess(listed: files, remembered: [.raw: 30_000_000])
        let all = WirelessImportPlanText.cost(of: files, sizes: sizes, bytesPerSecond: 1_000_000)
        XCTAssertEqual(WirelessImportPlanText.line(all), "2 photos (RAW + JPEG) \u{00B7} about 84 MB \u{00B7} about 1 min")
        let jpegs = try XCTUnwrap(WirelessImportPlanText.jpegOnly(of: files))
        XCTAssertEqual(jpegs.map(\.filename), ["R1.JPG", "R2.JPG"])
        let jpegCost = WirelessImportPlanText.cost(of: jpegs, sizes: sizes, bytesPerSecond: 1_000_000)
        XCTAssertEqual(WirelessImportPlanText.jpegOnlyLine(all: all, jpegOnly: jpegCost),
                       "JPEG only: 24 MB \u{00B7} under a minute. RAWs stay on the camera.")
    }

    func testPlanLineInGigabytesAndHours() {
        let files = (1...436).map { file("R\($0).JPG", size: 22_500_000) }
        let cost = WirelessImportPlanText.cost(of: files, sizes: WirelessSizeGuess(listed: files), bytesPerSecond: 2_000_000)
        XCTAssertEqual(WirelessImportPlanText.line(cost), "436 photos \u{00B7} 9.8 GB \u{00B7} about 1 h 20 min")
        XCTAssertNil(WirelessImportPlanText.line(WirelessImportPlanText.cost(of: [], sizes: WirelessSizeGuess(), bytesPerSecond: 1)))
    }

    func testJPEGOnlyOnlyWithPairsAndOnlyWhenSmaller() {
        XCTAssertNil(WirelessImportPlanText.jpegOnly(of: [file("R1.JPG"), file("R2.JPG")]), "no RAWs")
        XCTAssertNil(WirelessImportPlanText.jpegOnly(of: [file("R1.JPG"), file("R9.DNG")]), "a RAW without its JPEG is no pair")
        XCTAssertNotNil(WirelessImportPlanText.jpegOnly(of: [file("R1.JPG"), file("R1.DNG"), file("R2.JPG")]))
        let big = WirelessImportPlanText.Cost(files: 2, bytes: 100, sizeIsGuess: false, seconds: 10)
        let same = WirelessImportPlanText.Cost(files: 1, bytes: 100, sizeIsGuess: false, seconds: 10)
        XCTAssertNil(WirelessImportPlanText.jpegOnlyLine(all: big, jpegOnly: same), "not smaller: not shown")
    }

    func testSizeWordingAndLimitedLine() {
        XCTAssertEqual(WirelessImportPlanText.size(9_800_000_000), "9.8 GB")
        XCTAssertEqual(WirelessImportPlanText.size(150_000_000_000), "150 GB")
        XCTAssertEqual(WirelessImportPlanText.size(640_000_000), "640 MB")
        XCTAssertEqual(WirelessImportPlanText.size(400_000), "1 MB")
        XCTAssertEqual(WirelessImportPlanText.limitedLine(kind: .jpeg, left: 218),
                       "Only JPEG files are imported. 218 other new files stay on the camera.")
        XCTAssertNil(WirelessImportPlanText.limitedLine(kind: .jpeg, left: 0))
    }

    func testSpeedMemoryKeepsNumbersPerCameraModel() throws {
        let suite = "wireless-estimate-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let memory = WirelessSpeedMemory(defaults: defaults)
        XCTAssertNil(memory.bytesPerSecond(.ricoh))
        memory.remember(.ricoh, bytesPerSecond: 4_500_000, sizes: [.jpeg: 14_000_000])
        XCTAssertEqual(memory.bytesPerSecond(.ricoh), 4_500_000)
        XCTAssertEqual(memory.sizes(.ricoh), [.jpeg: 14_000_000])
        XCTAssertNil(memory.bytesPerSecond(.olympus))
        memory.remember(.ricoh, bytesPerSecond: nil, sizes: [:])
        XCTAssertEqual(memory.bytesPerSecond(.ricoh), 4_500_000, "a run too short to measure keeps the last speed")
    }

    // MARK: The camera page (filter = what Import takes)

    @MainActor
    func testTheJPEGFilterIsWhatImportTakes() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("eta-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = LibraryStore(documentsURL: root.appendingPathComponent("Documents"), indexDirectory: root.appendingPathComponent("idx"))
        let deliveries = AppFileDeliveries(fileURL: root.appendingPathComponent("idx/deliveries.json"), documentsURL: root.appendingPathComponent("Documents"))
        let suite = "wireless-estimate-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let model = CameraBrowserViewModel(camera: .olympus, store: store, deliveries: deliveries)
        model.speedMemory = WirelessSpeedMemory(defaults: defaults)
        model.photos = [file("P1.JPG", size: 10_000_000), file("P1.ORF", size: 20_000_000),
                        file("P2.JPG", size: 10_000_000), file("P2.ORF", size: 20_000_000)]
        XCTAssertEqual(model.importCandidates.count, 4)
        XCTAssertEqual(model.importCandidateCount, 2, "two pairs are two photos")
        XCTAssertEqual(model.newPhotoCount, 2)
        XCTAssertEqual(model.photoCountOnCamera, 2)
        XCTAssertNil(model.importLimitedLine)
        let plan = model.importPlan(for: model.filesToImport)
        XCTAssertEqual(plan.line, "2 photos (RAW + JPEG) \u{00B7} 60 MB \u{00B7} under a minute")
        XCTAssertEqual(plan.jpegOnly, "JPEG only: 20 MB \u{00B7} under a minute. RAWs stay on the camera.")
        // Nothing changes until the JPEG Only tap (which sets the filter).
        model.filter = .jpeg
        XCTAssertEqual(model.importCandidates.map(\.filename), ["P1.JPG", "P2.JPG"])
        XCTAssertEqual(model.importCandidateCount, 2)
        XCTAssertEqual(model.importPlan(for: model.filesToImport).line, "2 photos \u{00B7} 20 MB \u{00B7} under a minute")
        XCTAssertEqual(model.importLimitedLine, "Only JPEG files are imported. 2 other new files stay on the camera.")
        XCTAssertEqual(model.newPhotos.count, 4, "the RAWs stay new")
        XCTAssertNil(model.importPlan(for: model.filesToImport).jpegOnly)
        model.filter = .all
        XCTAssertEqual(model.importCandidates.count, 4)
    }

    // MARK: Counting photos

    func testCountsArePhotosWithPairsAsOne() {
        let files = [file("R1.JPG"), file("R1.DNG"), file("R2.JPG"), file("R3.DNG"), file("R4.MOV")]
        XCTAssertEqual(WirelessPhotoCount.photos(files), 4, "pair, JPEG, lone RAW, video")
        XCTAssertEqual(WirelessPhotoCount.phrase(photos: 218, pairs: 218, videos: 0), "218 photos (RAW + JPEG)")
        XCTAssertEqual(WirelessPhotoCount.phrase(photos: 218, pairs: 150, videos: 0), "218 photos (150 RAW + JPEG)")
        XCTAssertEqual(WirelessPhotoCount.phrase(photos: 5, pairs: 0, videos: 1), "5 items")
        XCTAssertEqual(WirelessPhotoCount.buttonTitle(verb: "Import", count: 218, kind: nil), "Import 218")
        XCTAssertEqual(WirelessPhotoCount.buttonTitle(verb: "Import", count: 218, kind: .jpeg), "Import 218 JPEGs")
        XCTAssertEqual(WirelessPhotoCount.buttonTitle(verb: "Download", count: 1, kind: .raw), "Download 1 RAW")
        XCTAssertEqual(WirelessPhotoCount.buttonTitle(verb: "Import", count: 0, kind: .jpeg), "Import")
    }

    /// "29 of 422" after a pause came from rebuilding the total from what was left: it stays 218.
    func testTheTotalStaysTheSameAcrossAPause() {
        var progress = WirelessPhotoCount.Progress()
        progress.start(photos: 218, continuing: false)
        for _ in 0..<29 { progress.finishedOne() }
        // Paused in the background; the continued run has the 189 still to do.
        progress.start(photos: 189, continuing: true)
        XCTAssertEqual(progress.total, 218)
        XCTAssertEqual(progress.done, 29)
        progress.finishedOne()
        XCTAssertEqual(progress.done, 30)
        // A new Import starts again from zero.
        progress.start(photos: 10, continuing: false)
        XCTAssertEqual(progress.total, 10)
        XCTAssertEqual(progress.done, 0)
    }

    // MARK: Problem list wording

    func testAPendingRAWCheckIsNoProblemRow() {
        let pending = WirelessUnitResult(name: "R0001.JPG", isVideo: false, isPair: true, localFiles: [],
                                         outcome: .waitingForPhotos(WirelessTransfer.rawCheckWaiting))
        XCTAssertTrue(pending.isRAWCheckPending)
        XCTAssertNil(WirelessProblemWording.row(pending))
        let notAdded = WirelessUnitResult(name: "R0002.JPG", isVideo: false, isPair: false, localFiles: [],
                                          outcome: .waitingForPhotos("Photos did not answer."))
        let row = try? XCTUnwrap(WirelessProblemWording.row(notAdded))
        XCTAssertEqual(row, "R0002.JPG: not added to Photos. The download is kept in this app and added later. Photos did not answer.")
        XCTAssertFalse(row?.contains("In Photos") ?? true)
        XCTAssertEqual(WirelessProblemWording.checkLater(pairs: 2),
                       "2 pairs are in Photos. Their RAW files are checked later; the copies stay in this app until then.")
        XCTAssertNil(WirelessProblemWording.checkLater(pairs: 0))
    }

    func testASessionWithAPendingRAWCheckSaysItIsInPhotos() {
        var session = WirelessSession(camera: .ricoh, origin: .download)
        session.requested = 1
        session.results = [WirelessUnitResult(name: "R0001.JPG", isVideo: false, isPair: true, localFiles: [URL(fileURLWithPath: "/x/R0001.JPG")],
                                              outcome: .waitingForPhotos(WirelessTransfer.rawCheckWaiting))]
        XCTAssertEqual(session.line, "1 pair in Photos: RAW check pending")
        XCTAssertFalse(session.placementLine.contains("not in Photos"), session.placementLine)
        let reason = session.historyEntry().problems.first?.reason ?? ""
        XCTAssertTrue(reason.hasPrefix("In Photos."), reason)
        XCTAssertFalse(reason.contains("Not in Photos"), reason)
    }
}
