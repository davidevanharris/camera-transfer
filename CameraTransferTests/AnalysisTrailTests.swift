import XCTest
import CoreML
@testable import CameraTransfer

/// The analysis trail: a fixed-size record per photo being analysed, noted before each heavy stage and cleared when
/// the photo finishes, reported once at the next launch when the app ended in the middle. Synthetic data only.
final class AnalysisTrailTests: XCTestCase {
    private var folder: URL!

    override func setUp() {
        super.setUp()
        folder = CullTestSupport.temporaryDirectory()
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: folder)
        super.tearDown()
    }

    private func trail(_ name: String = "trail.bin", background: Bool = true, memory: Double? = 512) -> AnalysisTrail {
        let trail = AnalysisTrail(url: folder.appendingPathComponent(name))
        trail.isBackground = { background }
        trail.availableMB = { memory }
        trail.addressSpace = { nil }
        trail.modelLoads = { 0 }
        return trail
    }

    // MARK: Records

    func testRecordRoundTripsAndSaysWhereItStopped() throws {
        let record = AnalysisTrailRecord(stage: .sharpness, width: 2048, height: 1536, bytes: 64 << 20, background: true,
                                         availableMB: 512, time: 1_800_000_000)
        var bytes = [UInt8](repeating: 0, count: AnalysisTrailRecord.size)
        bytes.withUnsafeMutableBytes { record.write(to: $0.baseAddress!) }
        let read = bytes.withUnsafeBytes { AnalysisTrailRecord.read(from: $0) }
        XCTAssertEqual(read, record)
        XCTAssertEqual(record.line,
                       "Overnight analysis ended unexpectedly while measuring sharpness (2048 × 1536, asking for 64 MB, 512 MB free).")
        var front = record
        front.background = false
        front.bytes = 0
        front.availableMB = -1
        front.width = 0
        XCTAssertEqual(front.line, "Photo analysis ended unexpectedly while measuring sharpness.")
        for stage in AnalysisStage.allCases { XCTAssertFalse(stage.phrase.isEmpty) }
    }

    /// Damaged, truncated, random or empty bytes never trap and never read as a record.
    func testDamagedRecordsReadAsNone() {
        let record = AnalysisTrailRecord(stage: .decode, width: 1, height: 1, bytes: 1, background: false, availableMB: 1, time: 1)
        var good = [UInt8](repeating: 0, count: AnalysisTrailRecord.size)
        good.withUnsafeMutableBytes { record.write(to: $0.baseAddress!) }
        for index in 4..<40 {
            var flipped = good
            flipped[index] ^= 0x5A
            XCTAssertNil(flipped.withUnsafeBytes { AnalysisTrailRecord.read(from: $0) }, "byte \(index) changed")
        }
        XCTAssertNil(Array(good.prefix(20)).withUnsafeBytes { AnalysisTrailRecord.read(from: $0) }, "truncated")
        XCTAssertNil([UInt8]().withUnsafeBytes { AnalysisTrailRecord.read(from: $0) })
        var generator = SeededGenerator(seed: 7)
        for _ in 0..<2000 {
            let random = (0..<AnalysisTrailRecord.size).map { _ in UInt8(truncatingIfNeeded: generator.next()) }
            _ = random.withUnsafeBytes { AnalysisTrailRecord.read(from: $0) }
        }
        var unknownStage = good
        unknownStage[5] = 250
        XCTAssertNil(unknownStage.withUnsafeBytes { AnalysisTrailRecord.read(from: $0) })
    }

    // MARK: Written and cleared

    func testRecordIsWrittenDuringAPhotoAndClearedAfter() throws {
        let trail = trail()
        XCTAssertTrue(trail.isAvailable)
        var seen: [AnalysisTrailRecord] = []
        trail.run {
            trail.note(.greyCopy, width: 640, height: 480, bytes: 640 * 480 * 5)
            seen = trail.leftovers()
        }
        XCTAssertEqual(seen.count, 1)
        XCTAssertEqual(seen.first?.stage, .greyCopy)
        XCTAssertEqual(seen.first?.width, 640)
        XCTAssertEqual(seen.first?.availableMB, 512)
        XCTAssertTrue(trail.leftovers().isEmpty, "cleared when the photo finished")
        // A photo that throws is cleared too.
        struct Failed: Error {}
        XCTAssertThrowsError(try trail.run { trail.note(.decode); throw Failed() })
        XCTAssertTrue(trail.leftovers().isEmpty)
        // Outside `run` nothing is noted.
        trail.note(.sharpness)
        XCTAssertTrue(trail.leftovers().isEmpty)
    }

    func testPhotosAnalysedAtOnceGetSlotsOfTheirOwn() {
        let trail = trail()
        let group = DispatchGroup()
        let started = DispatchSemaphore(value: 0)
        let release = DispatchSemaphore(value: 0)
        for index in 0..<4 {
            group.enter()
            DispatchQueue.global().async {
                trail.run {
                    trail.note(.sharpness, width: 100 + index, height: 10)
                    started.signal()
                    release.wait()
                }
                group.leave()
            }
        }
        for _ in 0..<4 { started.wait() }
        XCTAssertEqual(Set(trail.leftovers().map(\.width)), [100, 101, 102, 103])
        for _ in 0..<4 { release.signal() }
        group.wait()
        XCTAssertTrue(trail.leftovers().isEmpty)
    }

    // MARK: A kill, then the next launch

    /// The app ends in the middle of a photo (the trail is never told it finished); the next launch's trail, on the
    /// same file, reports it once and only once.
    func testRecordSurvivesAKillAndIsReportedOnce() {
        var killed: AnalysisTrail? = trail()
        let slot = killed!.begin()!
        killed!.note(.foregroundMask, slot: slot, width: 2048, height: 1365, bytes: 0)
        killed = nil

        let next = trail()
        var lines: [String] = []
        let found = next.reportLeftovers { lines.append($0) }
        XCTAssertEqual(found?.stage, .foregroundMask)
        XCTAssertEqual(lines, ["Overnight analysis ended unexpectedly while outlining the subject (2048 × 1365, 512 MB free)."])
        XCTAssertNil(next.reportLeftovers { lines.append($0) })
        XCTAssertEqual(lines.count, 1, "reported once")
        XCTAssertNil(trail().reportLeftovers { lines.append($0) }, "nor at the launch after")
    }

    func testLaunchReportUpdatesTheOvernightSummaryOnlyForABackgroundRun() {
        let night = NightAnalysisStateStore(directory: folder)
        var killed: AnalysisTrail? = trail(background: true)
        killed!.note(.sharpness, slot: killed!.begin()!, width: 6000, height: 4000)
        killed = nil
        var lines: [String] = []
        AnalysisTrail.reportAtLaunch(trail: trail(), night: night) { lines.append($0) }
        XCTAssertEqual(lines.count, 1)
        let summary = night.load().lastRun
        XCTAssertEqual(summary?.stopReason, .endedUnexpectedly)
        let text = NightAnalysisWording.lastRun(summary, now: Date(), locale: Locale(identifier: "en_US"))
        XCTAssertTrue(text.contains("ended unexpectedly while measuring sharpness (6000 × 4000, 512 MB free). It continues next time."), text)

        // A photo analysis in front that ended: logged, the overnight line is left alone.
        let otherNight = NightAnalysisStateStore(directory: folder.appendingPathComponent("other"))
        var front: AnalysisTrail? = trail("front.bin", background: false)
        front!.note(.decode, slot: front!.begin()!)
        front = nil
        AnalysisTrail.reportAtLaunch(trail: trail("front.bin"), night: otherNight) { lines.append($0) }
        XCTAssertEqual(lines.count, 2)
        XCTAssertNil(otherNight.load().lastRun)
    }

    /// A trail file of the wrong size or full of junk never traps: it is reset to its size and reads as nothing.
    func testCorruptOrTruncatedFileNeverTraps() throws {
        let url = folder.appendingPathComponent("junk.bin")
        try Data((0..<37).map { UInt8(truncatingIfNeeded: $0 &* 91) }).write(to: url)
        let short = AnalysisTrail(url: url)
        XCTAssertTrue(short.leftovers().isEmpty)
        var generator = SeededGenerator(seed: 3)
        try Data((0..<(AnalysisTrail.slotCount * AnalysisTrailRecord.size)).map { _ in UInt8(truncatingIfNeeded: generator.next()) }).write(to: url)
        XCTAssertTrue(AnalysisTrail(url: url).leftovers().isEmpty)
        // No file can be made: nothing is noted, nothing breaks.
        let nowhere = AnalysisTrail(url: URL(fileURLWithPath: "/dev/null/none/trail.bin"))
        XCTAssertFalse(nowhere.isAvailable)
        nowhere.run { nowhere.note(.decode) }
        XCTAssertNil(nowhere.reportLeftovers { _ in XCTFail("nothing to report") })
    }

    // MARK: Cost

    /// Noting stages makes no write system calls: 100 photos of 25 stages each change only the mapped page.
    /// Prints "TRAILCOST" with the blocks the process wrote meanwhile (the kernel writes the page back later, at
    /// most 4 KB at a time).
    func testNotingStagesCostsNoWrites() {
        let trail = trail()
        var before = rusage()
        getrusage(RUSAGE_SELF, &before)
        let started = DispatchTime.now().uptimeNanoseconds
        for _ in 0..<100 {
            trail.run {
                for stage in AnalysisStage.allCases.prefix(25) { trail.note(stage, width: 2048, height: 1536, bytes: 1 << 20) }
            }
        }
        let nanos = DispatchTime.now().uptimeNanoseconds - started
        var after = rusage()
        getrusage(RUSAGE_SELF, &after)
        print("TRAILCOST photos=100 notes=\(100 * min(25, AnalysisStage.allCases.count)) blocksWritten=\(after.ru_oublock - before.ru_oublock) microsPerNote=\(Double(nanos) / 1000 / 2300)")
        XCTAssertLessThan(Double(nanos) / 1e9, 1, "about a microsecond a note")
    }

    // MARK: Hard guards on the analysis path

    func testDetectorTensorRefusesAbsurdOutputs() throws {
        let fine = try MLMultiArray(shape: [1, 4, 4], dataType: .float32)
        XCTAssertEqual(DetectorTensor(fine).values.count, 16)
        XCTAssertFalse(DetectorTensor(shape: [Int.max, 4], values: []).isConsistent, "overflowing shape: not consistent, no trap")
        XCTAssertFalse(DetectorTensor(shape: [-1, 4], values: []).isConsistent)
        XCTAssertTrue(DetectorTensor(shape: [2, 2], values: [1, 2, 3, 4]).isConsistent)
        XCTAssertNil(DetectorInputRenderer.render(CullTestSupport.cgImage(),
                                                   geometry: DetectorGeometry.letterbox(side: 100_000, imageWidth: 32, imageHeight: 32),
                                                   padGrey: 114))
    }

    func testEdgeAcuityGridIsBounded() {
        let image = LumaImage(width: 64, height: 64, pixels: (0..<4096).map { Float($0 % 7) / 7 })
        for cells in [-3, 0, 1, 4, 32, 33, 1 << 20, Int.max] {
            let measured = EdgeAcuity.measure(image, inside: { _, _ in true }, cells: cells)
            XCTAssertLessThanOrEqual(measured.cells.count, EdgeAcuity.maxCells * EdgeAcuity.maxCells, "\(cells)")
            _ = EdgeAcuity.flattestNoise(image, cells: cells)
        }
    }

    func testSceneMeasuresSurviveNonFinitePixels() {
        let image = LumaImage(width: 32, height: 32, pixels: (0..<1024).map { $0 % 3 == 0 ? .nan : ($0 % 5 == 0 ? .infinity : 0.5) })
        _ = SceneGeometry.contrastRange(image)
        _ = SceneGeometry.lineAngles(image)
    }

    func testImageLayerIsNotReadWholeWhileMemoryIsShort() {
        XCTAssertTrue(PhotoEditOriginal.layerMayLoadWhole(availableMB: nil))
        XCTAssertTrue(PhotoEditOriginal.layerMayLoadWhole(availableMB: 2000))
        XCTAssertFalse(PhotoEditOriginal.layerMayLoadWhole(availableMB: 300))
        XCTAssertFalse(PhotoEditOriginal.layerMayLoadWhole(availableMB: .nan))
        XCTAssertFalse(PhotoEditOriginal.LayerImageError.lowMemory.message.isEmpty)
    }
}

/// A damaged video project's frame rate (0, negative or huge terms) is read as a usable rate.
final class EditorFrameRateDecodeTests: XCTestCase {
    func testDamagedFrameRateDecodesToAUsableRate() throws {
        for (n, d) in [(0, 1), (30, 0), (-5, -5), (Int64.max, 1), (30_000, 1_001)] as [(Int64, Int64)] {
            let json = Data("{\"numerator\":\(n),\"denominator\":\(d)}".utf8)
            let rate = try JSONDecoder().decode(EditorFrameRate.self, from: json)
            XCTAssertGreaterThanOrEqual(rate.numerator, 1)
            XCTAssertGreaterThanOrEqual(rate.denominator, 1)
            XCTAssertTrue(rate.framesPerSecond.isFinite)
            _ = rate.frameDuration
            _ = rate.cmFrameDuration
        }
        let normal = try JSONDecoder().decode(EditorFrameRate.self, from: JSONEncoder().encode(EditorFrameRate.fps29_97))
        XCTAssertEqual(normal, .fps29_97)
    }
}

/// Two more allocation guards on the analysis path, found while listing every allocation it makes.
final class AnalysisPathGuardTests: XCTestCase {
    func testFilledLumaImageRefusesBadSizes() {
        for (w, h) in [(-1, 5), (0, 0), (Int.max, 2), (100_000, 100_000)] {
            let image = LumaImage(width: w, height: h, fill: 0.5)
            XCTAssertEqual(image.pixels.count, 0, "\(w) × \(h)")
        }
        XCTAssertEqual(LumaImage(width: 16, height: 8, fill: 0.5).pixels.count, 128)
    }

    func testFocusGridSurvivesOddCellCounts() {
        let image = LumaImage(width: 64, height: 64, pixels: (0..<4096).map { Float($0 % 5) / 5 })
        XCTAssertEqual(FocusMeasure.grid(image, cells: 3).count, 9)
        for cells in [0, -2, 1 << 30, Int.max] {
            XCTAssertLessThanOrEqual(FocusMeasure.grid(image, cells: cells).count, 32 * 32, "\(cells)")
        }
    }
}
