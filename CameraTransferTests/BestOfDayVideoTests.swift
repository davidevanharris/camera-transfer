import XCTest
@testable import CameraTransfer

/// Best of the day, videos: sampling plan, interest curve, best part, highlights, snapping, trim plan,
/// wording, registration, sound levels and the trim flow with a fake backend. Synthetic data only.
final class BestOfDayVideoTests: XCTestCase {
    // MARK: Sampling and curve

    func testSampleTimesAreBounded() {
        XCTAssertEqual(BestVideo.sampleTimes(duration: 10).count, 20, "two a second for short clips")
        XCTAssertEqual(BestVideo.sampleTimes(duration: 10).first, 0.25)
        XCTAssertEqual(BestVideo.sampleTimes(duration: 40).count, 40, "one a second")
        XCTAssertEqual(BestVideo.sampleTimes(duration: 3600).count, BestVideo.maxSamples, "long videos: capped")
        XCTAssertTrue(BestVideo.sampleTimes(duration: 0).isEmpty)
        XCTAssertTrue(BestVideo.sampleTimes(duration: 3600).allSatisfy { $0 < 3600 })
    }

    func testSmoothing() {
        XCTAssertEqual(BestVideo.smooth([0, 3, 0], radius: 1), [1.5, 1, 1.5])
        XCTAssertEqual(BestVideo.smooth([1, 2], radius: 0), [1, 2])
    }

    func testPerSecondInterpolation() {
        let values = BestVideo.perSecond(times: [0.5, 2.5], values: [0, 1], duration: 3)
        XCTAssertEqual(values.count, 3)
        XCTAssertEqual(values[0], 0, accuracy: 1e-9)
        XCTAssertEqual(values[1], 0.5, accuracy: 1e-9)
        XCTAssertEqual(values[2], 1, accuracy: 1e-9)
        XCTAssertEqual(BestVideo.perSecond(windows: [1, 1, 1, 1, 0, 0, 0, 0], window: 0.25, duration: 2), [1, 0])
    }

    // MARK: Best part

    func testBestRangeFindsTheGoodStretch() throws {
        var curve = [Double](repeating: 0.2, count: 60)
        for index in 20..<29 { curve[index] = 0.9 }
        let found = try XCTUnwrap(BestVideo.bestRange(curve, duration: 60))
        XCTAssertLessThanOrEqual(found.range.start, 20)
        XCTAssertGreaterThanOrEqual(found.range.end, 29)
        XCTAssertTrue((5...15).contains(found.range.duration))
        XCTAssertEqual(found.range, VideoTimeRange(start: 18, end: 29), "longest stretch still at least 85% as good; earliest on ties")
    }

    func testShortClipIsTheWholeClip() throws {
        let found = try XCTUnwrap(BestVideo.bestRange([0.5, 0.6, 0.7], duration: 2.6))
        XCTAssertEqual(found.range, VideoTimeRange(start: 0, end: 2.6))
        XCTAssertFalse(BestVideo.worthTrimming(found.range, duration: 2.6))
        XCTAssertTrue(BestVideo.worthTrimming(VideoTimeRange(start: 10, end: 19), duration: 100))
        XCTAssertFalse(BestVideo.worthTrimming(VideoTimeRange(start: 1, end: 10), duration: 12))
    }

    func testHighlightsForLongVideos() {
        var curve = [Double](repeating: 0.1, count: 120)
        for index in 10..<18 { curve[index] = 0.9 }
        for index in 80..<88 { curve[index] = 0.85 }
        let parts = BestVideo.highlights(curve, duration: 120)
        XCTAssertEqual(parts.count, 2)
        XCTAssertLessThan(parts[0].start, parts[1].start, "in time order")
        XCTAssertTrue(parts[0].start <= 10 && parts[0].end >= 18)
        XCTAssertTrue(parts[1].start <= 80 && parts[1].end >= 88)
        XCTAssertEqual(BestVideo.highlights(Array(curve.prefix(50)), duration: 50).count, 1, "short videos: one part")
    }

    func testSnapMovesToAPauseAndSteadyMoment() {
        var loudness = [Double](repeating: 0.8, count: 40)
        loudness[16] = 0
        let snapped = BestVideo.snap(VideoTimeRange(start: 18, end: 27), duration: 40, shake: [], loudness: loudness)
        XCTAssertEqual(snapped.start, 16.5, accuracy: 1e-9, "starts in the pause, a little earlier")
        XCTAssertEqual(snapped.end, 27, accuracy: 1e-9, "no better place for the end: unchanged")
        let edge = BestVideo.snap(VideoTimeRange(start: 0, end: 40), duration: 40, shake: [], loudness: loudness)
        XCTAssertEqual(edge, VideoTimeRange(start: 0, end: 40), "never outside the clip")
    }

    // MARK: Summary

    private func sample(_ time: Double, luma: Double = 0.5, sharp: Double = 0.02, faces: Int = 0) -> VideoFrameSample {
        VideoFrameSample(time: time, sharpness: sharp, meanLuma: luma, clipped: 0.01, faces: faces, eyesOpen: faces, smiling: faces,
                         bodies: 0, subject: true, shiftX: 0, shiftY: 0)
    }

    func testSummaryPicksBestStretchAndPeople() {
        var analysis = VideoAnalysis(duration: 100)
        for second in 0..<60 {
            let time = Double(second) * 100 / 60
            let good = time >= 40 && time <= 52
            analysis.samples.append(sample(time, sharp: good ? 0.05 : 0.005, faces: good ? 2 : 0))
        }
        let summary = BestVideo.summarize(analysis)
        let best = summary.facts.best
        XCTAssertNotNil(best)
        XCTAssertTrue(summary.isPeople)
        XCTAssertEqual(summary.facts.faces, 2)
        XCTAssertNil(summary.exclusion)
        if let best {
            XCTAssertLessThanOrEqual(best.start, 41)
            XCTAssertGreaterThanOrEqual(best.end, 51)
        }
        XCTAssertNotNil(summary.signals[.steadiness])
    }

    func testPocketAndAccidentalClipsAreLeftOut() {
        var pocket = VideoAnalysis(duration: 20)
        pocket.samples = (0..<10).map { sample(Double($0) * 2, luma: 0.01) }
        XCTAssertEqual(BestVideo.summarize(pocket).exclusion, .pocketVideo)
        var short = VideoAnalysis(duration: 1)
        short.samples = [sample(0.25), sample(0.75)]
        XCTAssertEqual(BestVideo.summarize(short).exclusion, .accidentalClip)
        let user = BestUserState()
        XCTAssertNil(BestOfDay.videoCandidate(id: CullContentID(rawValue: "V|x"), time: nil, summary: BestVideo.summarize(short),
                                              featurePrint: nil, user: user, camera: nil))
    }

    func testShakeIsAbruptChangeNotSmoothPan() {
        var pan = (0..<6).map { VideoFrameSample(time: Double($0), shiftX: 0.05, shiftY: 0) }
        XCTAssertTrue(BestVideo.shake(pan).dropFirst().allSatisfy { $0 < 0.01 }, "a steady pan is not shake")
        pan[3].shiftX = -0.05
        XCTAssertEqual(BestVideo.shake(pan)[3], 1, "a sudden reversal is")
    }

    // MARK: Trim plan

    func testTrimPlanWidensToKeyframes() {
        let plan = BestVideo.trimPlan(ranges: [VideoTimeRange(start: 5, end: 14), VideoTimeRange(start: 60, end: 70)], duration: 100,
                                      fileSize: 1_000_000, name: "CLIP_0001", keyframes: [0, 2, 4, 6, 58, 59.5, 62])
        XCTAssertEqual(plan.pieces.count, 2)
        XCTAssertEqual(plan.pieces[0].range.start, 4, "back to the keyframe before, never later")
        XCTAssertEqual(plan.pieces[0].widenedBy, 1)
        XCTAssertEqual(plan.pieces[1].range.start, 59.5)
        XCTAssertEqual(plan.pieces[0].title, "Best part of CLIP_0001 (1 of 2)")
        XCTAssertEqual(plan.estimatedBytes, Int64((1_000_000 * (10 + 10.5) / 100.0).rounded(.up)))
        let single = BestVideo.trimPlan(ranges: [VideoTimeRange(start: 30, end: 39)], duration: 100, fileSize: 0, name: "A",
                                        keyframes: [10])
        XCTAssertEqual(single.pieces[0].range.start, 30, "a keyframe more than 3 s earlier is not used")
        XCTAssertEqual(single.pieces[0].title, "Best part of A")
    }

    // MARK: Wording

    func testVideoReason() {
        var facts = BestVideoFacts(duration: 100)
        facts.best = VideoTimeRange(start: 40, end: 49)
        facts.faces = 2
        facts.steady = true
        facts.wellExposed = true
        XCTAssertEqual(BestVideoText.reason(facts), "Steady, well-exposed 9 seconds with 2 faces in frame, the best part of a 1 min 40 s clip.")
        var whole = BestVideoFacts(duration: 8)
        whole.lively = true
        XCTAssertEqual(BestVideoText.reason(whole), "8 s clip with lively sound.")
        XCTAssertEqual(BestVideoText.duration(45), "45 s")
        XCTAssertEqual(BestVideoText.duration(120), "2 min")
    }

    // MARK: Signals

    func testRegistrationFindsTheShift() {
        let width = 32, height = 24
        // A non-periodic pattern, so only the true shift matches.
        func f(_ x: Int, _ y: Int) -> Float {
            Float((((x * x * 31 + y * y * 17 + x * y * 7 + x * 3) % 101) + 101) % 101) / 101
        }
        var a = [Float](repeating: 0, count: width * height)
        var b = [Float](repeating: 0, count: width * height)
        for y in 0..<height {
            for x in 0..<width {
                a[y * width + x] = f(x, y)
                b[y * width + x] = f(x - 2, y + 1)
            }
        }
        let shift = BestVideo.bestShift(a, b, width: width, height: height, maxShift: 4)
        XCTAssertEqual(shift.dx, 2)
        XCTAssertEqual(shift.dy, -1)
        XCTAssertEqual(BestVideo.bestShift(a, a, width: width, height: height, maxShift: 4).dx, 0)
    }

    func testSoundLevels() {
        let loud = [Float](repeating: 0.5, count: 100)
        let quiet = [Float](repeating: 0, count: 100)
        let levels = BestVideo.levels(loud + quiet, windowSize: 100)
        XCTAssertEqual(levels.count, 2)
        XCTAssertEqual(levels[0], 20 * log10(0.5), accuracy: 1e-6)
        XCTAssertEqual(levels[1], -120)
        let relative = BestVideo.relativeLoudness([-60, -60, -60, -30])
        XCTAssertEqual(relative, [0, 0, 0, 1])
    }

    // MARK: Trim flow (fake backend)

    final class FakeBackend: BestTrimBackend, @unchecked Sendable {
        var exported: [VideoTimeRange] = []
        var saved: [String] = []
        var failSave = false

        func keyframes(_ video: BestVideoItem, from: Double, to: Double) async -> [Double] {
            stride(from: 0.0, through: 200, by: 2).filter { $0 >= from && $0 <= to }
        }
        func fileSize(_ video: BestVideoItem) async -> Int64 { 2_000_000 }
        func export(_ video: BestVideoItem, range: VideoTimeRange, to url: URL) async throws -> Bool {
            exported.append(range)
            try Data([1, 2, 3]).write(to: url)
            return false
        }
        func save(_ file: URL, for video: BestVideoItem, title: String, favorite: Bool) async throws -> String {
            if failSave { throw BestTrimError.noPhotosPermission }
            XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))
            saved.append(title)
            return "Added to Photos as \"\(title).mov\""
        }
    }

    private let video = BestVideoItem(id: CullContentID(rawValue: "V|test"), name: "CLIP_0002", date: nil, duration: 100,
                                      assetIdentifier: "test", url: nil, fileSize: 0, cacheKey: "k")

    func testTrimmerMakesNewCopiesOnly() async throws {
        let backend = FakeBackend()
        let trimmer = BestTrimmer(backend: backend)
        let plan = await trimmer.plan(video, ranges: [VideoTimeRange(start: 41, end: 50)], duration: 100)
        XCTAssertEqual(plan.pieces.first?.range.start, 40, "widened to the keyframe at 40 s")
        XCTAssertEqual(plan.estimatedBytes, 200_000)
        let results = try await trimmer.run(video, plan: plan, favorite: true)
        XCTAssertEqual(backend.exported, [VideoTimeRange(start: 40, end: 50)])
        XCTAssertEqual(backend.saved, ["Best part of CLIP_0002"])
        XCTAssertEqual(results.first?.widenedBy, 1)
    }

    func testTrimmerReportsPermissionProblem() async {
        let backend = FakeBackend()
        backend.failSave = true
        let trimmer = BestTrimmer(backend: backend)
        let plan = BestVideo.trimPlan(ranges: [VideoTimeRange(start: 10, end: 19)], duration: 100, fileSize: 1, name: "X", keyframes: [])
        do {
            _ = try await trimmer.run(video, plan: plan, favorite: false)
            XCTFail("expected an error")
        } catch {
            XCTAssertEqual(error as? BestTrimError, .noPhotosPermission)
        }
        do {
            _ = try await trimmer.run(video, plan: BestVideo.TrimPlan(pieces: [], estimatedBytes: 0), favorite: false)
            XCTFail("expected an error")
        } catch {
            XCTAssertEqual(error as? BestTrimError, .nothingToTrim)
        }
    }
}
