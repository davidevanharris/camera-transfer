import XCTest
import ImageIO
@testable import CameraTransfer

final class BurstGrouperTests: XCTestCase {
    private var config = CullConfig()

    private func id(_ n: Int) -> CullContentID { CullContentID(rawValue: "f\(n)") }

    private func frames(_ times: [Double], camera: String = "OM-3", subsec: Bool = true, numbers: [Int]? = nil) -> [BurstFrame] {
        times.enumerated().map { index, time in
            BurstFrame(id: id(index), cameraKey: camera, time: time, hasSubsecond: subsec,
                       frameNumber: numbers?[index], name: String(format: "P%07d", index))
        }
    }

    private func sizes(_ bursts: [Burst]) -> [Int] { bursts.map(\.count) }

    func testSubSecondBurstsSplitAtAPause() {
        let bursts = BurstGrouper.group(frames([0, 0.1, 0.2, 0.3, 2.0, 2.1]), config: config)
        XCTAssertEqual(sizes(bursts), [4, 2])
        XCTAssertEqual(bursts[0].frameIDs, [id(0), id(1), id(2), id(3)])
    }

    func testGapAdaptsToCadence() {
        // 2 fps: 0.5 s intervals stay one burst.
        XCTAssertEqual(sizes(BurstGrouper.group(frames([0, 0.5, 1.0, 1.5, 2.0]), config: config)), [5])
        // 10 fps: a 0.55 s hiccup still joins (max(0.6, 3 × 0.1)), 0.7 s splits.
        let times = [10, 10.1, 10.2, 10.3, 10.85, 11.6]
        XCTAssertEqual(sizes(BurstGrouper.group(frames(times), config: config)), [5, 1])
        // Slow cadence widens the allowed gap: 0.5 s median allows 1.5 s.
        XCTAssertEqual(sizes(BurstGrouper.group(frames([0, 0.5, 1.0, 1.5, 2.9]), config: config)), [5])
        XCTAssertEqual(sizes(BurstGrouper.group(frames([0, 0.5, 1.0, 1.5, 3.1]), config: config)), [4, 1])
    }

    func testWholeSecondTimesAreQuantised() {
        let times: [Double] = [100, 100, 100, 101, 101, 102, 105]
        XCTAssertEqual(sizes(BurstGrouper.group(frames(times, subsec: false), config: config)), [6, 1])
    }

    func testCounterContinuityAndWrap() {
        XCTAssertTrue(BurstGrouper.countersContinuous(9999, 1, maxSkip: 5))
        XCTAssertTrue(BurstGrouper.countersContinuous(9999, 0, maxSkip: 5))
        XCTAssertTrue(BurstGrouper.countersContinuous(41, 44, maxSkip: 5))
        XCTAssertFalse(BurstGrouper.countersContinuous(41, 41, maxSkip: 5))
        XCTAssertFalse(BurstGrouper.countersContinuous(41, 90, maxSkip: 5))
        XCTAssertTrue(BurstGrouper.countersContinuous(nil, 90, maxSkip: 5))

        let wrapped = BurstGrouper.group(frames([0, 0.1, 0.2, 0.3], numbers: [9998, 9999, 1, 2]), config: config)
        XCTAssertEqual(sizes(wrapped), [4])
        let jump = BurstGrouper.group(frames([0, 0.1, 0.2, 0.3], numbers: [100, 101, 500, 501]), config: config)
        XCTAssertEqual(sizes(jump), [2, 2])
    }

    func testSceneChangeSplitsATimeRun() {
        let input = frames([0, 0.1, 0.2, 0.3, 0.4])
        let distance: BurstGrouper.Distance = { a, b in
            (a == self.id(2) && b == self.id(3)) ? 0.9 : 0.05
        }
        let bursts = BurstGrouper.group(input, config: config, distance: distance)
        XCTAssertEqual(sizes(bursts), [3, 2])
        XCTAssertEqual(bursts[1].frameIDs.first, id(3))
    }

    func testUnknownDistanceNeverSplits() {
        XCTAssertEqual(sizes(BurstGrouper.group(frames([0, 0.1, 0.2]), config: config, distance: { _, _ in nil })), [3])
    }

    func testMergeNearIdenticalNeighbours() {
        let input = frames([0, 0.1, 0.2, 2.2, 2.3])
        let similar: BurstGrouper.Distance = { _, _ in 0.1 }
        XCTAssertEqual(sizes(BurstGrouper.group(input, config: config, distance: similar)), [5])
        let different: BurstGrouper.Distance = { _, _ in 0.4 }
        XCTAssertEqual(sizes(BurstGrouper.group(input, config: config, distance: different)), [3, 2])
        var noMerge = config
        noMerge.mergeSimilarBursts = false
        XCTAssertEqual(sizes(BurstGrouper.group(input, config: noMerge, distance: similar)), [3, 2])
        // Too far apart in time to merge as a burst; with "Similar shots" off they stay apart ...
        let late = frames([0, 0.1, 0.2, 9, 9.1])
        var noSimilar = config
        noSimilar.similarMaxGap = 0
        XCTAssertEqual(sizes(BurstGrouper.group(late, config: noSimilar, distance: similar)), [3, 2])
        // ... and beyond the similar-shots window they stay apart too.
        let much = frames([0, 0.1, 0.2, 90, 90.1])
        XCTAssertEqual(sizes(BurstGrouper.group(much, config: config, distance: similar)), [3, 2])
    }

    func testSinglesCamerasAndMissingTimes() {
        var input = frames([0, 0.1], camera: "A") + frames([0.05], camera: "B").map {
            BurstFrame(id: CullContentID(rawValue: "b"), cameraKey: $0.cameraKey, time: $0.time)
        }
        input.append(BurstFrame(id: CullContentID(rawValue: "x"), time: nil, name: "x"))
        input.append(BurstFrame(id: CullContentID(rawValue: "y"), time: nil, name: "y"))
        let bursts = BurstGrouper.group(input, config: config)
        XCTAssertEqual(bursts.count, 4)
        XCTAssertEqual(bursts.first?.count, 2)  // camera A at t=0
        XCTAssertEqual(bursts.filter { $0.count == 1 }.count, 3)
        XCTAssertNil(bursts.last?.startTime)
    }

    func testUnsortedInputIsSorted() {
        let input = frames([0.3, 0.1, 0.2, 0])
        let bursts = BurstGrouper.group(input, config: config)
        XCTAssertEqual(bursts.count, 1)
        XCTAssertEqual(bursts[0].frameIDs, [id(3), id(1), id(2), id(0)])
    }

    func testGapSensitivityScalesThresholds() {
        let joining = CullConfig.make(strictness: 0.5, keepersPerBurst: 0, gapSensitivity: 0)
        let splitting = CullConfig.make(strictness: 0.5, keepersPerBurst: 0, gapSensitivity: 1)
        XCTAssertGreaterThan(joining.minBurstGap, CullConfig().minBurstGap)
        XCTAssertLessThan(splitting.minBurstGap, CullConfig().minBurstGap)
        let times = [0, 0.1, 0.2, 0.9]
        XCTAssertEqual(sizes(BurstGrouper.group(frames(times), config: joining)), [4])
        XCTAssertEqual(sizes(BurstGrouper.group(frames(times), config: CullConfig())), [3, 1])
    }

    // MARK: Metadata parsing

    func testFrameNumbers() {
        XCTAssertEqual(CullMetadataReader.frameNumber(fromFilename: "P1010042.JPG"), 42)
        XCTAssertEqual(CullMetadataReader.frameNumber(fromFilename: "DSC09999.ARW"), 9999)
        XCTAssertEqual(CullMetadataReader.frameNumber(fromFilename: "R0001234.DNG"), 1234)
        XCTAssertEqual(CullMetadataReader.frameNumber(fromFilename: "DJI_20250101123456_0007_D.JPG"), 7)
        XCTAssertNil(CullMetadataReader.frameNumber(fromFilename: "IMG.JPG"))
    }

    func testSubSecondAndOffsetCaptureTimes() throws {
        let base = try XCTUnwrap(CaptureTimeReader.parseEXIF("2026:12:01 10:00:00"))
        let a = try XCTUnwrap(CullMetadataReader.captureDate(dateTime: "2026:12:01 10:00:00", subsec: "25", offset: nil))
        XCTAssertEqual(a.date.timeIntervalSince(base), 0.25, accuracy: 0.0001)
        XCTAssertTrue(a.hasSubsecond)
        let b = try XCTUnwrap(CullMetadataReader.captureDate(dateTime: "2026:12:01 10:00:00", subsec: "5", offset: "+02:00"))
        XCTAssertEqual(b.date.timeIntervalSince(base), 0.5 - 7200, accuracy: 0.0001)
        let c = try XCTUnwrap(CullMetadataReader.captureDate(dateTime: "2026:12:01 10:00:00", subsec: nil, offset: "-05:30"))
        XCTAssertEqual(c.date.timeIntervalSince(base), 19800, accuracy: 0.0001)
        XCTAssertFalse(c.hasSubsecond)
        XCTAssertNil(CullMetadataReader.captureDate(dateTime: "garbage", subsec: nil, offset: nil))
        XCTAssertNil(CullMetadataReader.offsetSeconds("02:00"))
    }

    func testMetadataFromProperties() {
        let properties: [CFString: Any] = [
            kCGImagePropertyExifDictionary: [
                kCGImagePropertyExifDateTimeOriginal: "2026:12:01 10:00:01",
                kCGImagePropertyExifSubsecTimeOriginal: "120"
            ] as [CFString: Any],
            kCGImagePropertyTIFFDictionary: [kCGImagePropertyTIFFModel: "OM-3 "] as [CFString: Any]
        ]
        let metadata = CullMetadataReader.metadata(from: properties)
        XCTAssertEqual(metadata.cameraModel, "OM-3")
        XCTAssertTrue(metadata.hasSubsecond)
        let base = CaptureTimeReader.parseEXIF("2026:12:01 10:00:01")!
        XCTAssertEqual(metadata.date!.timeIntervalSince(base), 0.12, accuracy: 0.0001)
    }
}
