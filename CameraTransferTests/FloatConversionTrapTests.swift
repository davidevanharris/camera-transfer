import XCTest
import CoreGraphics
@testable import CameraTransfer

/// `Int(_:)` (and its siblings) stop the app on NaN, infinity and values past the integer's range. A damaged
/// video or photo can report any of those as a duration, frame rate, size or EXIF number. Each function here
/// is called with such values (no trap = the test runs to the end) and with ordinary values, which must give
/// the same answers as before. Synthetic data only.
final class FloatConversionTrapTests: XCTestCase {
    /// The values a damaged file can report, plus a negative one.
    private let hostile: [Double] = [.nan, .infinity, -.infinity, -5, 1e300, -1e300]

    // MARK: Int.clamped

    func testClampedHandlesNonFiniteAndOutOfRange() {
        XCTAssertEqual(Int.clamped(.nan, to: 1...6), 1)
        XCTAssertEqual(Int.clamped(.infinity, to: 1...6), 6)
        XCTAssertEqual(Int.clamped(-.infinity, to: 1...6), 1)
        XCTAssertEqual(Int.clamped(1e300, to: 1...6), 6)
        XCTAssertEqual(Int.clamped(-1e300, to: 1...6), 1)
        XCTAssertEqual(Int.clamped(-5, to: 0...10), 0)
        XCTAssertEqual(Int.clamped(.infinity, to: 0...Int.max), Int.max)
        XCTAssertEqual(Int.clamped(-.infinity, to: Int.min...0), Int.min)
    }

    func testClampedMatchesPlainConversionInRange() {
        // Truncates toward zero, as `Int(_:)` does, and matches `max(lo, min(hi, Int(x)))` for finite values.
        for value in [0.0, 0.4, 2.999, 3.0, 3.7, 5.99, 6.0, 6.5, -0.5, -2.5, 100] {
            XCTAssertEqual(Int.clamped(value, to: 1...6), max(1, min(6, Int(value))), "\(value)")
            XCTAssertEqual(Int.clamped(value, to: -3...10), max(-3, min(10, Int(value))), "\(value)")
        }
        XCTAssertEqual(Int.clamped(6, to: 6...6), 6)
    }

    // MARK: Best of the day: videos

    func testPerSecondFromTimesNeverTraps() {
        for duration in hostile {
            let curve = BestVideo.perSecond(times: [0.5, 1.5], values: [1, 3], duration: duration)
            XCTAssertGreaterThanOrEqual(curve.count, 1)
            XCTAssertLessThanOrEqual(curve.count, VideoSeconds.maximum)
        }
        XCTAssertEqual(BestVideo.perSecond(times: [], values: [], duration: .nan).count, 1)
        XCTAssertEqual(BestVideo.perSecond(times: [], values: [], duration: .infinity).count, VideoSeconds.maximum)
        XCTAssertEqual(BestVideo.perSecond(times: [], values: [], duration: -5).count, 1)
        // Ordinary values: unchanged.
        XCTAssertEqual(BestVideo.perSecond(times: [0.5, 1.5], values: [1, 3], duration: 2), [1, 3])
        XCTAssertEqual(BestVideo.perSecond(times: [], values: [], duration: 3.2).count, 4)
    }

    func testPerSecondFromWindowsNeverTraps() {
        let windows: [Double] = [1, 2, 3, 4, 5, 6, 7, 8]
        for duration in hostile {
            let values = BestVideo.perSecond(windows: windows, window: 0.25, duration: duration)
            XCTAssertGreaterThanOrEqual(values.count, 1)
            XCTAssertLessThanOrEqual(values.count, VideoSeconds.maximum)
        }
        // A tiny window makes every index enormous: clamped to the windows, never a trap.
        XCTAssertEqual(BestVideo.perSecond(windows: windows, window: 1e-300, duration: 2), [4.5, 8])
        XCTAssertEqual(BestVideo.perSecond(windows: windows, window: .infinity, duration: 2).count, 2)
        XCTAssertEqual(BestVideo.perSecond(windows: windows, window: .nan, duration: 2), [0, 0])
        // Ordinary values: unchanged.
        XCTAssertEqual(BestVideo.perSecond(windows: windows, window: 0.25, duration: 2), [2.5, 6.5])
    }

    func testMeanOfRangeNeverTraps() {
        let curve: [Double] = [1, 2, 3, 4]
        for start in hostile {
            for end in hostile {
                _ = BestVideo.mean(curve, VideoTimeRange(start: start, end: end))
            }
        }
        XCTAssertEqual(BestVideo.mean(curve, VideoTimeRange(start: 1, end: 3)), 2.5)
        XCTAssertEqual(BestVideo.mean(curve, VideoTimeRange(start: 0, end: 4)), 2.5)
    }

    func testSummarizeWithDamagedDurationNeverTraps() {
        for duration in hostile + [30] {
            let summary = BestVideo.summarize(analysis(duration: duration))
            XCTAssertGreaterThanOrEqual(summary.curve.count, 1, "\(duration)")
            XCTAssertLessThanOrEqual(summary.curve.count, VideoSeconds.maximum, "\(duration)")
            for range in summary.facts.highlights {
                XCTAssertTrue(range.start.isFinite && range.end.isFinite, "\(duration)")
            }
        }
        // Ordinary values: one value per started second.
        let normal = BestVideo.summarize(analysis(duration: 30))
        XCTAssertEqual(normal.curve.count, 30)
        XCTAssertEqual(normal.loudness.count, 30)
    }

    func testTrimPlanEstimateNeverTraps() {
        let range = VideoTimeRange(start: 0, end: 10)
        // Int64.max × 1.0 rounds up to 2^63 as a Double, one past Int64's range.
        let huge = BestVideo.trimPlan(ranges: [range], duration: 10, fileSize: .max, name: "Clip", keyframes: [])
        XCTAssertEqual(huge.estimatedBytes, .max)
        let normal = BestVideo.trimPlan(ranges: [VideoTimeRange(start: 0, end: 5)], duration: 10, fileSize: 1_000,
                                        name: "Clip", keyframes: [])
        XCTAssertEqual(normal.estimatedBytes, 500)
    }

    // MARK: Story

    func testFlatScoresNeverTrap() {
        for duration in hostile {
            let scores = StoryVideoScores.flat(duration: duration)
            XCTAssertGreaterThanOrEqual(scores.curve.count, 1)
            XCTAssertLessThanOrEqual(scores.curve.count, VideoSeconds.maximum)
            XCTAssertTrue(scores.windows.allSatisfy { $0.start.isFinite && $0.end.isFinite })
        }
        XCTAssertEqual(StoryVideoScores.flat(duration: .nan).curve.count, 1)
        XCTAssertEqual(StoryVideoScores.flat(duration: .infinity).curve.count, VideoSeconds.maximum)
        XCTAssertTrue(StoryVideoScores.flat(duration: .infinity).windows.isEmpty)
        // Ordinary values: unchanged.
        let normal = StoryVideoScores.flat(duration: 10)
        XCTAssertEqual(normal.curve, Array(repeating: 0.5, count: 10))
        XCTAssertEqual(normal.windows, [VideoTimeRange(start: 2, end: 8)])
        XCTAssertEqual(StoryVideoScores.flat(duration: 2.5).curve.count, 3)
        XCTAssertTrue(StoryVideoScores.flat(duration: 2.5).windows.isEmpty)
    }

    func testStoryScoresMeanNeverTraps() {
        let scores = StoryVideoScores(curve: [0.2, 0.4, 0.6, 0.8], windows: [])
        for start in hostile {
            for end in hostile {
                let value = scores.mean(VideoTimeRange(start: start, end: end))
                XCTAssertTrue(value.isFinite)
            }
        }
        XCTAssertEqual(scores.mean(VideoTimeRange(start: 1, end: 3)), 0.5, accuracy: 1e-12)
        XCTAssertEqual(scores.mean(VideoTimeRange(start: .nan, end: .nan)), 0.2, accuracy: 1e-12)
        XCTAssertEqual(scores.mean(VideoTimeRange(start: .infinity, end: .infinity)), 0.8, accuracy: 1e-12)
    }

    func testBestOfDayStoryScoresNeverTrap() {
        for duration in hostile + [30] {
            let scores = StoryBestOfDayScorer.scores(from: analysis(duration: duration))
            XCTAssertGreaterThanOrEqual(scores.curve.count, 1, "\(duration)")
            XCTAssertTrue(scores.curve.allSatisfy { (0...1).contains($0) }, "\(duration)")
            XCTAssertTrue(scores.windows.allSatisfy { $0.start.isFinite && $0.end.isFinite }, "\(duration)")
        }
        XCTAssertEqual(StoryBestOfDayScorer.scores(from: analysis(duration: 30)).curve.count, 30)
    }

    func testClipFinderStoryScoresNeverTrap() {
        for duration in hostile {
            let scores = StoryClipFinderScorer.scores(analysis: ClipAnalysis(duration: duration), suggestions: [])
            XCTAssertGreaterThanOrEqual(scores.curve.count, 1, "\(duration)")
            XCTAssertLessThanOrEqual(scores.curve.count, VideoSeconds.maximum, "\(duration)")
            XCTAssertTrue(scores.curve.allSatisfy { (0...1).contains($0) }, "\(duration)")
        }
        let normal = StoryClipFinderScorer.scores(analysis: ClipAnalysis(duration: 10), suggestions: [])
        XCTAssertEqual(normal.curve.count, 10)
        XCTAssertTrue(normal.curve.allSatisfy { (0...1).contains($0) })
    }

    func testTranscriberChunksStopForEndlessDurations() {
        XCTAssertEqual(StoryAudio.chunks(duration: .infinity, levels: []), [])
        XCTAssertEqual(StoryAudio.chunks(duration: .nan, levels: []), [])
        XCTAssertEqual(StoryAudio.chunks(duration: -.infinity, levels: []), [])
        // An absurd but finite length is held at a day instead of looping for ever.
        let day = StoryAudio.chunks(duration: 1e300, levels: [-40, -50, -60])
        XCTAssertEqual(day.last?.end, Double(VideoSeconds.maximum))
        XCTAssertEqual(day.count, VideoSeconds.maximum / 50)
        // Ordinary values: unchanged.
        XCTAssertEqual(StoryAudio.chunks(duration: 120, levels: []),
                       [VideoTimeRange(start: 0, end: 50), VideoTimeRange(start: 50, end: 100), VideoTimeRange(start: 100, end: 120)])
    }

    func testRenderSizeIgnoresInfiniteSources() {
        let mixed = StoryTimeline.renderSize([CGSize(width: CGFloat.infinity, height: 1080), CGSize(width: 1920, height: 1080)])
        XCTAssertEqual(mixed, CGSize(width: 1920, height: 1080))
        let onlyBroken = StoryTimeline.renderSize([CGSize(width: CGFloat.infinity, height: CGFloat.infinity)])
        XCTAssertEqual(onlyBroken, CGSize(width: 1920, height: 1080))
        XCTAssertEqual(StoryTimeline.renderSize([CGSize(width: 3000, height: 2000)]), CGSize(width: 3000, height: 2000))
    }

    func testSaveOptionsNeverTrap() {
        for edge in hostile {
            for duration in hostile {
                _ = StorySaveEstimate.options(renderSize: CGSize(width: edge, height: edge), duration: duration)
            }
        }
        let infinite = StorySaveEstimate.options(renderSize: CGSize(width: 1920, height: 1080), duration: .infinity)
        XCTAssertTrue(infinite.allSatisfy { $0.bytes == .max })
        // Ordinary values: unchanged.
        let normal = StorySaveEstimate.options(renderSize: CGSize(width: 1920, height: 1080), duration: 10)
        XCTAssertEqual(normal.map(\.shortEdge), [1080, 720])
        XCTAssertEqual(normal.first?.bytes, Int64(StorySaveEstimate.bitsPerSecond(shortEdge: 1080) * 10 / 8))
        XCTAssertEqual(StorySaveEstimate.options(renderSize: CGSize(width: 3840, height: 2160), duration: 1).map(\.shortEdge),
                       [2160, 1080, 720])
    }

    func testSuggestionLengthWordingNeverTraps() {
        for seconds in hostile { _ = StorySuggester.roughLength(seconds) }
        XCTAssertEqual(StorySuggester.roughLength(45), "45 s")
        XCTAssertEqual(StorySuggester.roughLength(420), "7 min")
    }

    // MARK: Clip finder

    func testDefaultClipCountNeverTraps() {
        XCTAssertEqual(ClipFinderOptions.defaultCount(duration: .nan), 1)
        XCTAssertEqual(ClipFinderOptions.defaultCount(duration: .infinity), 8)
        XCTAssertEqual(ClipFinderOptions.defaultCount(duration: -.infinity), 1)
        XCTAssertEqual(ClipFinderOptions.defaultCount(duration: 1e300), 8)
        XCTAssertEqual(ClipFinderOptions.defaultCount(duration: -5), 1)
        // Ordinary values: unchanged (1 clip per started 40 s, at most 8).
        XCTAssertEqual(ClipFinderOptions.defaultCount(duration: 0), 1)
        XCTAssertEqual(ClipFinderOptions.defaultCount(duration: 39), 1)
        XCTAssertEqual(ClipFinderOptions.defaultCount(duration: 40), 2)
        XCTAssertEqual(ClipFinderOptions.defaultCount(duration: 85), 3)
        XCTAssertEqual(ClipFinderOptions.defaultCount(duration: 400), 8)
    }

    func testTimelineWithDamagedDurationNeverTraps() {
        for duration in hostile {
            let line = ClipScoring.timeline(ClipAnalysis(duration: duration))
            XCTAssertGreaterThanOrEqual(line.count, 1, "\(duration)")
            XCTAssertTrue(line.duration.isFinite, "\(duration)")
        }
        XCTAssertEqual(ClipScoring.timeline(ClipAnalysis(duration: .infinity)).count, 1)
        XCTAssertEqual(ClipScoring.timeline(ClipAnalysis(duration: 1e300)).duration, Double(VideoSeconds.maximum))
        // A zero step makes the step count infinite: held, never a trap.
        XCTAssertGreaterThanOrEqual(ClipScoring.timeline(ClipAnalysis(duration: 10), step: 0).count, 1)
        // Ordinary values: unchanged.
        XCTAssertEqual(ClipScoring.timeline(ClipAnalysis(duration: 10)).count, 20)
        XCTAssertEqual(ClipScoring.timeline(ClipAnalysis(duration: 10.2)).count, 21)
    }

    func testTimelineWithDamagedSoundNeverTraps() {
        var analysis = ClipAnalysis(duration: 10)
        analysis.soundClassified = true
        let damagedTimes: [Double] = [.nan, .infinity, -.infinity, 1e300, -1e300]
        analysis.audio = damagedTimes.map { ClipAudioMoment(time: $0, laughter: 1) } + [ClipAudioMoment(time: 2, laughter: 0.8)]
        analysis.loudness = [-30, -20, -60, -10]
        analysis.loudnessWindow = 1e-300
        let line = ClipScoring.timeline(analysis)
        XCTAssertEqual(line.count, 20)
        XCTAssertTrue(line.score.allSatisfy { $0.isFinite })
        // The moment at 2 s covers steps 3...5 (±0.5 s); the damaged moments add nothing anywhere.
        XCTAssertEqual(line.sounds[.laughter]?[4], 0.8)
        XCTAssertEqual(line.sounds[.laughter]?[0], 0)
        XCTAssertEqual(line.sounds[.laughter]?[19], 0)
    }

    func testQuietCostWithTinyWindowNeverTraps() {
        let fine: [Double] = [0.1, 0.2, 0.3]
        let tiny = timeline(fine: fine, fineWindow: 1e-300)
        XCTAssertEqual(tiny.quietCost(at: 1), 0)
        XCTAssertEqual(tiny.quietCost(at: 1e300), 0)
        // Ordinary values: unchanged.
        let normal = timeline(fine: fine, fineWindow: 0.1)
        XCTAssertEqual(normal.quietCost(at: 0.15), 0.2, accuracy: 1e-12)
        XCTAssertEqual(normal.quietCost(at: -0.05), 0.1, accuracy: 1e-12)
        XCTAssertEqual(normal.quietCost(at: -0.5), 0)
        XCTAssertEqual(normal.quietCost(at: 10), 0)
    }

    func testSceneHistogramNeverTraps() {
        let damaged = ClipScenes.histogram([.nan, .infinity, -.infinity, 0.5, 2, -1])
        XCTAssertEqual(damaged.count, 32)
        XCTAssertEqual(damaged.reduce(0, +), 1, accuracy: 1e-12)
        XCTAssertEqual(damaged[0], 3.0 / 6, accuracy: 1e-12)
        XCTAssertEqual(damaged[31], 2.0 / 6, accuracy: 1e-12)
        // Ordinary values: unchanged.
        let normal = ClipScenes.histogram([0, 0.5, 0.999])
        XCTAssertEqual(normal[0], 1.0 / 3, accuracy: 1e-12)
        XCTAssertEqual(normal[16], 1.0 / 3, accuracy: 1e-12)
        XCTAssertEqual(normal[31], 1.0 / 3, accuracy: 1e-12)
    }

    // MARK: Editor

    func testWaveformBarsNeverTrap() {
        let waveform = EditorWaveform(peaks: (0..<100).map { Float($0) / 100 })
        let far = EditorTimeRange(start: EditorTime(ticks: .max), duration: EditorTime(seconds: 1))
        XCTAssertEqual(waveform.bars(for: far, count: 5), [0, 0, 0, 0, 0])
        let before = EditorTimeRange(start: EditorTime(ticks: .min), duration: EditorTime(seconds: 1))
        XCTAssertEqual(waveform.bars(for: before, count: 5).count, 5)
        // Ordinary values: unchanged (the max of each tenth of the first 50 peaks).
        let first = EditorTimeRange(start: .zero, duration: EditorTime(seconds: 1))
        XCTAssertEqual(waveform.bars(for: first, count: 5), [9, 19, 29, 39, 49].map { Float($0) / 100 })
    }

    // MARK: Library tools

    func testFavoritesDurationWordingNeverTraps() {
        for seconds in hostile { _ = FavAlbumWording.duration(seconds) }
        XCTAssertEqual(FavAlbumWording.duration(.nan), "0:00")
        // Ordinary values: unchanged.
        XCTAssertEqual(FavAlbumWording.duration(32), "0:32")
        XCTAssertEqual(FavAlbumWording.duration(65), "1:05")
        XCTAssertEqual(FavAlbumWording.duration(3670), "1:01:10")
    }

    // MARK: EXIF numbers in words

    func testLearnTextNeverTraps() {
        for value in hostile + [.leastNonzeroMagnitude] {
            _ = LearnText.shutter(value)
            _ = LearnText.percent(value)
            _ = LearnText.fNumber(value)
            _ = LearnText.millimetres(value)
            _ = LearnSharpSpeeds.speedText(value)
            _ = CoachSuggest.ev(value)
            _ = CoachSuggest.degrees(value)
            _ = CaptureGroupWording.ev(value)
        }
        // Ordinary values: unchanged.
        XCTAssertEqual(LearnText.shutter(0.004), "1/250 s")
        XCTAssertEqual(LearnText.shutter(2), "2 s")
        XCTAssertEqual(LearnText.percent(0.256), "26%")
        XCTAssertEqual(LearnText.fNumber(8), "f/8")
        XCTAssertEqual(LearnText.fNumber(5.6), "f/5.6")
        XCTAssertEqual(LearnText.millimetres(50), "50 mm")
        XCTAssertEqual(LearnSharpSpeeds.speedText(0.004), "1/250")
        XCTAssertEqual(CoachSuggest.ev(-0.7), "\u{2212}0.7 EV")
        XCTAssertEqual(CoachSuggest.ev(1), "+1 EV")
        XCTAssertEqual(CoachSuggest.degrees(2), "2°")
        XCTAssertEqual(CaptureGroupWording.ev(1), "1 EV")
        XCTAssertEqual(CaptureGroupWording.ev(0.3), "0.3 EV")
    }

    @MainActor
    func testCoachSettingsLineNeverTraps() {
        var shot = LearnShot(ref: nil, camera: .unknown)
        shot.exposureTime = .leastNonzeroMagnitude
        shot.focalLength = 1e300
        XCTAssertNotNil(PhotoCoachCullSheet.settingsLine(shot))
        // Ordinary values: unchanged.
        shot.exposureTime = 0.002
        shot.focalLength = 300
        let line = PhotoCoachCullSheet.settingsLine(shot) ?? ""
        XCTAssertTrue(line.contains("1/500 s"), line)
        XCTAssertTrue(line.contains("300 mm"), line)
    }

    func testBracketFrameWithDamagedNumbersNeverTraps() throws {
        let damaged: [Any] = ["nan", "inf", "-inf", "1e300", Double.nan, Double.infinity, 1e300]
        for iso in damaged {
            let properties: [String: Any] = [
                "{Exif}": ["DateTimeOriginal": "2026:05:01 14:30:05", "ISOSpeedRatings": [iso] as [Any],
                           "ExposureProgram": "1e300"] as [String: Any]
            ]
            let frame = try XCTUnwrap(BracketFrame.from(properties: properties, id: "x"))
            XCTAssertNil(frame.iso, "\(iso)")
            XCTAssertNil(frame.exposureProgram)
        }
        // Ordinary values: unchanged.
        let properties: [String: Any] = [
            "{Exif}": ["DateTimeOriginal": "2026:05:01 14:30:05", "ISOSpeedRatings": [400] as [Any], "ExposureProgram": 1] as [String: Any]
        ]
        let frame = try XCTUnwrap(BracketFrame.from(properties: properties, id: "y"))
        XCTAssertEqual(frame.iso, 400)
        XCTAssertEqual(frame.exposureProgram, 1)
    }

    // MARK: Helpers

    /// A plain synthetic analysis: a frame every half second over the first 30 s, sound levels per quarter second.
    private func analysis(duration: Double) -> VideoAnalysis {
        let samples = stride(from: 0.5, to: 30, by: 0.5).map { time in
            VideoFrameSample(time: time, sharpness: 0.01 + (time > 10 && time < 18 ? 0.02 : 0), meanLuma: 0.5, faces: time > 12 ? 1 : 0,
                             eyesOpen: time > 12 ? 1 : 0, subject: true, shiftX: 0.001, shiftY: 0)
        }
        let levels = (0..<120).map { index -> Double in index > 40 && index < 70 ? -20 : -50 }
        return VideoAnalysis(duration: duration, samples: samples, audioLevels: levels, audioWindow: 0.25)
    }

    /// A clip timeline with only fine loudness set.
    private func timeline(fine: [Double], fineWindow: Double) -> ClipTimeline {
        ClipTimeline(step: 0.5, duration: 10, score: [Double](repeating: 0.5, count: 20),
                     shake: [Double](repeating: 0, count: 20), pan: [Double](repeating: 0, count: 20),
                     motionMeasured: true, sounds: [:], loudness: [], fineLoudness: fine, fineWindow: fineWindow,
                     sceneCuts: [], frameIndex: [Int](repeating: -1, count: 20))
    }
}
