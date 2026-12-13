import XCTest
@testable import CameraTransfer

/// Clock alignment, bracket detection, geotagging and the intervalometer.
final class FeatureTimeTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_777_645_805)

    // MARK: Clock alignment

    func testEstimateFromPairs() throws {
        let pairs = [ClockReferencePair(cameraClock: t0, referenceClock: t0.addingTimeInterval(95)),
                     ClockReferencePair(cameraClock: t0.addingTimeInterval(600), referenceClock: t0.addingTimeInterval(697))]
        let estimate = try XCTUnwrap(ClockAlignment.estimate(pairs))
        XCTAssertEqual(estimate.offset, 96, accuracy: 0.001)
        XCTAssertEqual(estimate.spread, 2, accuracy: 0.001)
        XCTAssertEqual(estimate.pairCount, 2)
        XCTAssertNil(estimate.wholeHours)
        XCTAssertNil(ClockAlignment.estimate([]))
    }

    func testWholeHourOffsetSuggestsTimeZone() throws {
        let pair = ClockReferencePair(cameraClock: t0, referenceClock: t0.addingTimeInterval(-9 * 3600 + 40))
        let estimate = try XCTUnwrap(ClockAlignment.estimate([pair]))
        XCTAssertEqual(estimate.wholeHours, -9)
        XCTAssertEqual(try XCTUnwrap(estimate.residual), 40, accuracy: 0.001)
    }

    func testReferenceInstantUsesTimeZone() throws {
        // The phone photo was taken at 12:30:05 UTC in a zone 2 hours east: local 14:30:05.
        let instant = t0.addingTimeInterval(-2 * 3600)
        let zone = try XCTUnwrap(TimeZone(secondsFromGMT: 7200))
        let pair = ClockReferencePair(cameraClock: t0.addingTimeInterval(-30), referenceInstant: instant, timeZone: zone)
        XCTAssertEqual(pair.offset, 30, accuracy: 0.001)
    }

    func testCorrectionsWithoutWriting() {
        let items = [(id: "a", cameraKey: "olympus", captureDate: t0), (id: "b", cameraKey: "ricoh", captureDate: t0),
                     (id: "c", cameraKey: "sony", captureDate: t0)]
        let corrections = ClockAlignment.corrections(for: items, using: [
            CameraClockCorrection(cameraKey: "olympus", offset: 90, timeZoneSeconds: 7200),
            CameraClockCorrection(cameraKey: "ricoh", offset: 0),
        ])
        XCTAssertEqual(corrections.count, 1)
        let first = corrections[0]
        XCTAssertEqual(first.itemID, "a")
        XCTAssertEqual(first.delta, 90)
        XCTAssertEqual(first.exifDateTime, "2026:05:01 14:31:35")
        XCTAssertEqual(first.offsetTimeText, "+02:00")
        XCTAssertEqual(first.correctedInstant, t0.addingTimeInterval(90 - 7200))
    }

    func testFormatting() {
        XCTAssertEqual(ClockAlignment.offsetText(-19800), "-05:30")
        XCTAssertEqual(ClockAlignment.offsetText(0), "+00:00")
        XCTAssertEqual(ClockAlignment.describe(3725), "+1 h 2 min 5 s")
        XCTAssertEqual(ClockAlignment.describe(-30), "-30 s")
        XCTAssertEqual(ClockAlignment.describe(0), "+0 s")
    }

    func testImportItemCorrectionsUseCameraKeys() {
        var item = ImportItem(id: "r", filename: "R1.DNG", relativePath: "DCIM/R1.DNG", kind: .raw, size: 1, captureDate: t0)
        item.cameraModelName = "RICOH GR IV"
        let undated = ImportItem(id: "u", filename: "R2.DNG", relativePath: "DCIM/R2.DNG", kind: .raw, size: 1)
        let corrections = ClockAlignment.corrections(for: [item, undated], using: [CameraClockCorrection(cameraKey: "ricoh", offset: -5)])
        XCTAssertEqual(corrections.map(\.itemID), ["r"])
    }

    // MARK: Brackets and stacks

    private func frame(_ id: String, _ seconds: Double, bias: Double? = 0, shutter: Double? = 1.0 / 250, program: Int? = 3,
                       focus: Double? = nil, stack: String? = nil, camera: String = "om3") -> BracketFrame {
        BracketFrame(id: id, captureDate: t0.addingTimeInterval(seconds), cameraKey: camera, exposureBias: bias,
                     exposureTime: shutter, fNumber: 8, iso: 200, exposureProgram: program, focusDistance: focus, cameraStackID: stack)
    }

    func testExposureBracketsBackToBack() {
        let frames = [frame("1", 0, bias: 0), frame("2", 0.3, bias: -1), frame("3", 0.6, bias: 1),
                      frame("4", 0.9, bias: 0), frame("5", 1.2, bias: -1), frame("6", 1.5, bias: 1),
                      frame("7", 20, bias: 0)]
        let sets = BracketDetector.detect(frames)
        XCTAssertEqual(sets.map(\.frameIDs), [["1", "2", "3"], ["4", "5", "6"]])
        XCTAssertEqual(sets.map(\.kind), [.exposureBracket, .exposureBracket])
        XCTAssertEqual(sets[0].evStep ?? 0, 1, accuracy: 0.001)
    }

    func testFiveFrameBracketAndUnevenStepsRejected() {
        let five = [frame("1", 0, bias: 0), frame("2", 0.2, bias: -0.7), frame("3", 0.4, bias: 0.7),
                    frame("4", 0.6, bias: -1.3), frame("5", 0.8, bias: 1.3)]
        let sets = BracketDetector.detect(five)
        XCTAssertEqual(sets.first?.frameIDs, ["1", "2", "3", "4", "5"])
        XCTAssertEqual(sets.first?.evStep ?? 0, 0.6, accuracy: 0.05)

        let uneven = [frame("1", 0, bias: 0), frame("2", 0.2, bias: -0.3), frame("3", 0.4, bias: 2)]
        XCTAssertEqual(BracketDetector.detect(uneven), [])
    }

    func testOrdinaryBurstIsNotABracket() {
        // Aperture priority with the light changing: shutter varies, bias stays 0.
        let burst = [frame("1", 0, shutter: 1.0 / 250), frame("2", 0.1, shutter: 1.0 / 320), frame("3", 0.2, shutter: 1.0 / 200)]
        XCTAssertEqual(BracketDetector.detect(burst), [])
        // The same shutter steps in manual mode (ExposureProgram 1) are a bracket.
        let manual = [frame("1", 0, shutter: 1.0 / 250, program: 1), frame("2", 0.1, shutter: 1.0 / 500, program: 1),
                      frame("3", 0.2, shutter: 1.0 / 125, program: 1)]
        XCTAssertEqual(BracketDetector.detect(manual).map(\.frameIDs), [["1", "2", "3"]])
    }

    func testSlowFramesAndOtherCamerasAreSeparate() {
        let slow = [frame("1", 0, bias: 0), frame("2", 10, bias: -1), frame("3", 20, bias: 1)]
        XCTAssertEqual(BracketDetector.detect(slow), [])
        let mixed = [frame("1", 0, bias: 0), frame("2", 0.2, bias: -1, camera: "gr"), frame("3", 0.4, bias: 1)]
        XCTAssertEqual(BracketDetector.detect(mixed), [])
        // A long exposure extends the allowed gap.
        let long = [frame("1", 0, bias: 0, shutter: 4), frame("2", 5, bias: -1, shutter: 2), frame("3", 8, bias: 1, shutter: 8)]
        XCTAssertEqual(BracketDetector.detect(long).count, 1)
    }

    func testFocusBracketAndCameraMarkedStack() {
        let focus = [frame("1", 0, focus: 0.5), frame("2", 0.3, focus: 0.55), frame("3", 0.6, focus: 0.6),
                     frame("4", 0.9, focus: 0.7), frame("5", 1.2, focus: 0.4)]
        let sets = BracketDetector.detect(focus)
        XCTAssertEqual(sets.map(\.kind), [.focusBracket])
        XCTAssertEqual(sets.first?.frameIDs, ["1", "2", "3", "4"])

        let marked = [frame("a", 0, stack: "S1"), frame("b", 30, stack: "S1"), frame("c", 31, stack: "S2")]
        let markedSets = BracketDetector.detect(marked)
        XCTAssertEqual(markedSets.map(\.kind), [.cameraMarkedStack])
        XCTAssertEqual(markedSets.first?.frameIDs, ["a", "b"])
    }

    func testFrameFromProperties() throws {
        let properties: [String: Any] = [
            "{Exif}": ["DateTimeOriginal": "2026:05:01 14:30:05", "SubsecTimeOriginal": "25", "ExposureBiasValue": -0.7,
                       "ExposureTime": 0.004, "FNumber": 5.6, "ISOSpeedRatings": [400] as [Any], "ExposureProgram": 1,
                       "SubjectDistance": 1.5] as [String: Any],
            "{TIFF}": ["Model": "OM-3"] as [String: Any]
        ]
        let frame = try XCTUnwrap(BracketFrame.from(properties: properties, id: "x"))
        XCTAssertEqual(frame.captureDate.timeIntervalSince1970, t0.timeIntervalSince1970 + 0.25, accuracy: 0.001)
        XCTAssertEqual(frame.cameraKey, "OM-3")
        XCTAssertEqual(frame.exposureBias, -0.7)
        XCTAssertEqual(frame.iso, 400)
        XCTAssertEqual(frame.exposureProgram, 1)
        XCTAssertEqual(frame.focusDistance, 1.5)
        XCTAssertNil(BracketFrame.from(properties: [:], id: "y"))
    }

    // MARK: Geotagging (synthetic coordinates)

    private func point(_ seconds: Double, _ lat: Double, _ lon: Double, accuracy: Double = 10) -> LocationTrackPoint {
        LocationTrackPoint(timestamp: t0.addingTimeInterval(seconds), latitude: lat, longitude: lon, horizontalAccuracy: accuracy)
    }

    func testInterpolationNearestAndGaps() throws {
        let track = LocationTrack(points: [point(0, 10, 20), point(100, 11, 22), point(1000, 12, 24)])
        let captures = [GeotagCapture(id: "mid", instant: t0.addingTimeInterval(25)),
                        GeotagCapture(id: "exact", instant: t0.addingTimeInterval(100)),
                        GeotagCapture(id: "near", instant: t0.addingTimeInterval(1100)),
                        GeotagCapture(id: "gap", instant: t0.addingTimeInterval(550)),
                        GeotagCapture(id: "before", instant: t0.addingTimeInterval(-1000))]
        let result = GeotagMatcher.match(captures, track: track)
        XCTAssertEqual(result.unmatched, ["gap", "before"])
        let byID = Dictionary(uniqueKeysWithValues: result.results.map { ($0.captureID, $0) })
        let mid = try XCTUnwrap(byID["mid"])
        XCTAssertEqual(mid.latitude, 10.25, accuracy: 1e-9)
        XCTAssertEqual(mid.longitude, 20.5, accuracy: 1e-9)
        XCTAssertEqual(mid.method, .interpolated)
        XCTAssertEqual(byID["exact"]?.latitude, 11)
        XCTAssertEqual(byID["near"]?.method, .nearest)
        XCTAssertEqual(byID["near"]?.latitude, 12)
    }

    func testAntimeridianAccuracyFilterAndOrdering() throws {
        var track = LocationTrack()
        track.append(point(60, 0, -179))
        track.append(point(0, 0, 179))
        track.append(point(30, 0, 0, accuracy: 5000))  // too inaccurate, ignored by the matcher
        track.append(LocationTrackPoint(timestamp: t0, latitude: 95, longitude: 0, horizontalAccuracy: 5))  // invalid, dropped
        track.append(point(10, 0, 0, accuracy: -1))  // invalid accuracy, dropped
        XCTAssertEqual(track.points.count, 3)
        XCTAssertEqual(track.points.map(\.timestamp), [t0, t0.addingTimeInterval(30), t0.addingTimeInterval(60)])
        let result = GeotagMatcher.match([GeotagCapture(id: "x", instant: t0.addingTimeInterval(30))], track: track)
        let tag = try XCTUnwrap(result.results.first)
        XCTAssertEqual(abs(tag.longitude), 180, accuracy: 1e-9)
    }

    func testCaptureFromCameraClock() throws {
        let zone = try XCTUnwrap(TimeZone(secondsFromGMT: -18000))
        let capture = GeotagCapture(id: "c", cameraClock: t0, clockOffset: 60, timeZone: zone)
        XCTAssertEqual(capture.instant, t0.addingTimeInterval(60 + 18000))
        XCTAssertEqual(GeotagMatcher.match([capture], track: LocationTrack()).unmatched, ["c"])
    }

    func testTrackStoreRoundTrip() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("tracks-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = LocationTrackStore(directory: directory)
        let track = LocationTrack(points: [point(0, 1, 2), point(5, 1.5, 2.5)])
        try store.save(track, name: "walk/1")
        XCTAssertEqual(store.names(), ["walk_1"])
        XCTAssertEqual(store.load(name: "walk/1"), track)
        XCTAssertFalse(LocationTrackStore.isEnabled(UserDefaults(suiteName: "geo-\(UUID().uuidString)")!), "opt-in: off by default")
    }

    // MARK: Intervalometer

    func testPlanFromCountAndInterval() throws {
        let plan = try IntervalPlanner.plan(IntervalPlanInput(count: 5, interval: 10, exposure: 2, startDelay: 3, bytesPerShot: 1_000))
        XCTAssertEqual(plan.shotOffsets, [3, 13, 23, 33, 43])
        XCTAssertEqual(plan.totalDuration, 45)
        XCTAssertEqual(plan.estimatedBytes, 5_000)
        XCTAssertEqual(plan.shotTimes(startingAt: t0).last, t0.addingTimeInterval(43))
    }

    func testSolveForMissingValue() throws {
        let byDuration = try IntervalPlanner.plan(IntervalPlanInput(count: 4, duration: 30))
        XCTAssertEqual(byDuration.interval, 10)
        let byInterval = try IntervalPlanner.plan(IntervalPlanInput(interval: 2.5, duration: 10))
        XCTAssertEqual(byInterval.count, 5)
        let single = try IntervalPlanner.plan(IntervalPlanInput(count: 1, duration: 0))
        XCTAssertEqual(single.shotOffsets, [0])
        let timelapse = try IntervalPlanner.plan(.timelapse(clipSeconds: 10, fps: 25, shootingTime: 2490))
        XCTAssertEqual(timelapse.count, 250)
        XCTAssertEqual(timelapse.interval, 10, accuracy: 1e-9)
        XCTAssertEqual(timelapse.clipLength(fps: 25), 10)
    }

    func testPlanValidation() {
        XCTAssertThrowsError(try IntervalPlanner.plan(IntervalPlanInput(count: 3))) {
            XCTAssertEqual($0 as? IntervalPlanError, .needTwoOfCountIntervalDuration)
        }
        XCTAssertThrowsError(try IntervalPlanner.plan(IntervalPlanInput(count: 3, interval: 1, exposure: 30))) {
            XCTAssertEqual($0 as? IntervalPlanError, .intervalTooShort(minimum: 30.5))
        }
        XCTAssertThrowsError(try IntervalPlanner.plan(IntervalPlanInput(count: 0, interval: 1)))
        XCTAssertThrowsError(try IntervalPlanner.plan(IntervalPlanInput(count: 3, interval: -1)))
        XCTAssertThrowsError(try IntervalPlanner.plan(IntervalPlanInput(interval: 0.001, duration: 1_000)))
    }

    func testAverageShotBytesCountsPairsOnce() {
        let items = [ImportItem(id: "1", filename: "P1.JPG", relativePath: "DCIM/P1.JPG", kind: .photo, size: 10),
                     ImportItem(id: "2", filename: "P1.ORF", relativePath: "DCIM/P1.ORF", kind: .raw, size: 30),
                     ImportItem(id: "3", filename: "P2.JPG", relativePath: "DCIM/P2.JPG", kind: .photo, size: 20),
                     ImportItem(id: "4", filename: "V.MP4", relativePath: "DCIM/V.MP4", kind: .video, size: 999)]
        XCTAssertEqual(IntervalPlanner.averageShotBytes(items), 30)
        XCTAssertNil(IntervalPlanner.averageShotBytes([]))
    }

    func testRunnerFiresOnScheduleAndSkipsLateShots() async throws {
        let clock = FakeIntervalClock(start: t0)
        let trigger = FakeShutter(clock: clock)
        trigger.durations = [0, 15, 0, 0]  // the second shot takes 15 s, so the third (due at 20 s) is missed
        let plan = try IntervalPlanner.plan(IntervalPlanInput(count: 4, interval: 10, startDelay: 0))
        let report = await IntervalRunner(trigger: trigger, clock: clock).run(plan)
        XCTAssertEqual(report.fired, [0, 1, 3])
        XCTAssertEqual(report.skipped, [2])
        XCTAssertEqual(trigger.firedAt, [t0, t0.addingTimeInterval(10), t0.addingTimeInterval(30)])
        XCTAssertFalse(report.cancelled)
    }

    func testRunnerRecordsFailures() async throws {
        let clock = FakeIntervalClock(start: t0)
        let trigger = FakeShutter(clock: clock)
        trigger.failing = [1]
        let plan = try IntervalPlanner.plan(IntervalPlanInput(count: 3, interval: 1))
        let report = await IntervalRunner(trigger: trigger, clock: clock).run(plan)
        XCTAssertEqual(report.fired, [0, 2])
        XCTAssertEqual(Array(report.failures.keys), [1])
    }
}

final class FakeIntervalClock: IntervalClock {
    var now: Date
    init(start: Date) { now = start }
    func sleep(until date: Date) async throws {
        if date > now { now = date }
    }
}

final class FakeShutter: ShutterTrigger {
    let clock: FakeIntervalClock
    var durations: [TimeInterval] = []
    var failing: Set<Int> = []
    private(set) var firedAt: [Date] = []
    private var calls = 0

    init(clock: FakeIntervalClock) { self.clock = clock }

    func trigger(exposure: TimeInterval) async throws {
        let index = calls
        calls += 1
        if failing.contains(index) { throw NSError(domain: "Test", code: 1) }
        firedAt.append(clock.now)
        if index < durations.count { clock.now = clock.now.addingTimeInterval(durations[index]) }
    }
}
