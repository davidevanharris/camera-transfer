import XCTest
@testable import CameraTransfer

/// Clip finder: sound classes, shake and pan, score combination, window selection, non-overlap, snapping
/// (words and scene changes), reasons, pacing, scene location, copy plans, metadata parsing, taste
/// examples and the cache. Synthetic timelines only.
final class ClipFinderTests: XCTestCase {
    // MARK: Helpers

    /// A timeline straight from scores (step 0.5 s).
    private func timeline(_ score: [Double], speech: [Double]? = nil, fine: [Double] = [], cuts: [Double] = []) -> ClipTimeline {
        var sounds: [ClipSoundClass: [Double]] = [:]
        if let speech {
            for kind in ClipSoundClass.allCases { sounds[kind] = [Double](repeating: 0, count: score.count) }
            sounds[.speech] = speech
        }
        return ClipTimeline(step: 0.5, duration: Double(score.count) * 0.5, score: score,
                            shake: [Double](repeating: 0, count: score.count), pan: [Double](repeating: 0, count: score.count),
                            motionMeasured: true, sounds: sounds, loudness: [], fineLoudness: fine, fineWindow: 0.1,
                            sceneCuts: cuts, frameIndex: [Int](repeating: -1, count: score.count))
    }

    /// Scores per step from (from, to, value) stretches in seconds over a background.
    private func scores(duration: Double, background: Double, _ stretches: [(Double, Double, Double)]) -> [Double] {
        let count = Int(duration / 0.5)
        return (0..<count).map { index in
            let t = Double(index) * 0.5
            return stretches.first { t >= $0.0 && t < $0.1 }?.2 ?? background
        }
    }

    private func frames(from: Double, to: Double, _ make: (Double) -> ClipFrame) -> [ClipFrame] {
        stride(from: from + 0.25, to: to, by: 0.5).map(make)
    }

    private func plainFrame(_ t: Double) -> ClipFrame {
        var frame = ClipFrame(time: t)
        frame.sharpness = 1
        frame.meanLuma = 0.5
        frame.motionX = 0
        frame.motionY = 0
        return frame
    }

    // MARK: Sound classes

    func testSoundClassesFromClassifierIdentifiers() {
        XCTAssertEqual(ClipSoundClass.of("laughter"), .laughter)
        XCTAssertEqual(ClipSoundClass.of("baby_laughter"), .laughter)
        XCTAssertEqual(ClipSoundClass.of("giggling"), .laughter)
        XCTAssertEqual(ClipSoundClass.of("speech"), .speech)
        XCTAssertEqual(ClipSoundClass.of("conversation"), .speech)
        XCTAssertEqual(ClipSoundClass.of("cheering"), .cheering)
        XCTAssertEqual(ClipSoundClass.of("crowd"), .cheering)
        XCTAssertEqual(ClipSoundClass.of("applause"), .applause)
        XCTAssertEqual(ClipSoundClass.of("clapping"), .applause)
        XCTAssertEqual(ClipSoundClass.of("music"), .music)
        XCTAssertEqual(ClipSoundClass.of("singing"), .music)
        XCTAssertEqual(ClipSoundClass.of("wind_noise_microphone"), .wind)
        XCTAssertEqual(ClipSoundClass.of("wind"), .wind)
        XCTAssertNil(ClipSoundClass.of("wind_chime"))
        XCTAssertNil(ClipSoundClass.of("dog_bark"))
        XCTAssertNil(ClipSoundClass.of("sunrise_rising"), "word stems only: no singing in 'rising'")

        let moment = ClipSoundClass.moment(time: 3, classifications: [("speech", 0.7), ("laughter", 0.4), ("chuckle_chortle", 0.6), ("dog", 0.9)])
        XCTAssertEqual(moment.time, 3)
        XCTAssertEqual(moment.speech, 0.7, accuracy: 1e-9)
        XCTAssertEqual(moment.laughter, 0.6, accuracy: 1e-9, "the strongest of a class")
        XCTAssertEqual(moment.cheering, 0)
    }

    // MARK: Shake and pan

    func testSmoothPanIsNotShake() {
        let frames = (0..<20).map { index -> ClipFrame in
            var frame = plainFrame(Double(index) * 0.5)
            frame.motionX = 0.12
            return frame
        }
        let result = ClipScoring.shakeAndPan(frames)
        XCTAssertTrue(result.measured)
        XCTAssertTrue(result.shake.allSatisfy { $0 < 0.05 }, "\(result.shake)")
        XCTAssertTrue(result.pan.allSatisfy { $0 > 0.7 }, "\(result.pan)")
    }

    func testJitterIsShake() {
        let frames = (0..<20).map { index -> ClipFrame in
            var frame = plainFrame(Double(index) * 0.5)
            frame.motionX = index % 2 == 0 ? 0.3 : -0.3
            frame.motionY = index % 2 == 0 ? -0.2 : 0.2
            return frame
        }
        let result = ClipScoring.shakeAndPan(frames)
        XCTAssertTrue(result.shake[2..<18].allSatisfy { $0 > 0.6 }, "\(result.shake)")
        XCTAssertTrue(result.pan[2..<18].allSatisfy { $0 < 0.2 }, "\(result.pan)")
    }

    func testWhipIsShakeNotPan() {
        let frames = (0..<10).map { index -> ClipFrame in
            var frame = plainFrame(Double(index) * 0.5)
            frame.motionX = 2.0
            return frame
        }
        let result = ClipScoring.shakeAndPan(frames)
        XCTAssertTrue(result.shake.allSatisfy { $0 > 0.9 })
        XCTAssertTrue(result.pan.allSatisfy { $0 == 0 })
    }

    func testUnmeasuredMotion() {
        var frame = plainFrame(0)
        frame.motionX = nil
        frame.motionY = nil
        let result = ClipScoring.shakeAndPan([frame])
        XCTAssertFalse(result.measured)
        XCTAssertEqual(result.shake, [0])
    }

    // MARK: Score combination

    /// 0–20 s a landscape, 20–32 s two smiling people laughing (loud), 32–60 s shaky and empty.
    private func peopleAnalysis() -> ClipAnalysis {
        var analysis = ClipAnalysis(duration: 60)
        analysis.frames = frames(from: 0, to: 60) { t in
            var frame = self.plainFrame(t)
            if t < 20 {
                frame.kind = .landscape
            } else if t < 32 {
                frame.faces = 2
                frame.eyesOpen = 2
                frame.smiling = 2
                frame.largestFace = 0.2
            } else {
                let even = Int((t / 0.5).rounded(.down)) % 2 == 0
                frame.motionX = even ? 0.5 : -0.5
            }
            return frame
        }
        analysis.hasSound = true
        analysis.soundClassified = true
        analysis.audio = stride(from: 0.5, to: 60, by: 0.5).map { t in
            ClipAudioMoment(time: t, laughter: (t >= 20.5 && t <= 31.5) ? 0.9 : 0)
        }
        analysis.loudness = stride(from: 0.0, to: 60, by: 0.1).map { t in (t >= 20 && t < 32) ? -20 : -60 }
        return analysis
    }

    func testScoreCombinationPrefersPeopleLaughingOverEmptyShakyFootage() {
        let line = ClipScoring.timeline(peopleAnalysis())
        XCTAssertEqual(line.count, 120)
        let landscape = line.score[5..<35].reduce(0, +) / 30
        let people = line.score[42..<62].reduce(0, +) / 20
        let shaky = line.score[70..<115].reduce(0, +) / 45
        XCTAssertGreaterThan(people, landscape + 0.2, "people laughing beat a quiet landscape")
        XCTAssertGreaterThan(landscape, shaky + 0.15, "wild shake is penalised")
        XCTAssertTrue(line.score.allSatisfy { $0 >= 0 && $0 <= 1 })
    }

    func testPocketFramesScoreZeroAndWindHurts() {
        var analysis = ClipAnalysis(duration: 10)
        analysis.frames = frames(from: 0, to: 10) { t in
            var frame = self.plainFrame(t)
            if t < 5 { frame.meanLuma = 0.01 }
            return frame
        }
        analysis.soundClassified = true
        analysis.audio = stride(from: 0.5, to: 10, by: 0.5).map { t in ClipAudioMoment(time: t, wind: t >= 7.5 ? 1 : 0) }
        let line = ClipScoring.timeline(analysis)
        XCTAssertLessThan(line.score[2], 0.05, "pocket footage")
        XCTAssertGreaterThan(line.score[12], line.score[18], "wind noise is a weak negative")
    }

    // MARK: Windows

    func testFindsTheHighlightWithinLengthLimits() throws {
        let line = timeline(scores(duration: 60, background: 0.35, [(30, 40, 0.9)]))
        let found = ClipWindows.select(line, options: ClipFinderOptions())
        let first = try XCTUnwrap(found.first)
        XCTAssertLessThanOrEqual(first.range.start, 30.5)
        XCTAssertGreaterThanOrEqual(first.range.end, 39.5)
        XCTAssertGreaterThanOrEqual(first.range.duration, 6 - 1e-9)
        XCTAssertLessThanOrEqual(first.range.duration, 20 + 1e-9)
    }

    func testLongHighlightIsCappedAtMaximum() throws {
        let line = timeline(scores(duration: 120, background: 0.3, [(20, 80, 0.9)]))
        let first = try XCTUnwrap(ClipWindows.select(line, options: ClipFinderOptions(maxCount: 1)).first)
        XCTAssertEqual(first.range.duration, 20, accuracy: 1e-9)
        XCTAssertGreaterThanOrEqual(first.range.start, 20)
        XCTAssertLessThanOrEqual(first.range.end, 80)
    }

    func testSeveralHighlightsDoNotOverlap() {
        let line = timeline(scores(duration: 90, background: 0.3, [(10, 18, 0.9), (30, 38, 0.85), (50, 58, 0.8), (70, 72, 0.95)]))
        let found = ClipWindows.suggestions(timeline: line, analysis: ClipAnalysis(duration: 90), options: ClipFinderOptions(maxCount: 4))
        XCTAssertGreaterThanOrEqual(found.count, 3)
        let sorted = found.map(\.range).sorted { $0.start < $1.start }
        for (a, b) in zip(sorted, sorted.dropFirst()) {
            XCTAssertLessThanOrEqual(a.end, b.start + 1e-9, "\(a) overlaps \(b)")
        }
        for clip in found {
            XCTAssertGreaterThanOrEqual(clip.range.duration, 6 - 1e-9)
            XCTAssertLessThanOrEqual(clip.range.duration, 20 + 1e-9)
        }
        XCTAssertEqual(found.map(\.id), Array(1...found.count), "numbered best first")
        XCTAssertGreaterThanOrEqual(found[0].score, found[1].score)
    }

    func testMaxCountIsRespected() {
        let line = timeline(scores(duration: 200, background: 0.3, (0..<8).map { (Double($0) * 25, Double($0) * 25 + 8, 0.9) }))
        XCTAssertEqual(ClipWindows.select(line, options: ClipFinderOptions(maxCount: 2)).count, 2)
        XCTAssertEqual(ClipFinderOptions.defaultCount(duration: 30), 1)
        XCTAssertEqual(ClipFinderOptions.defaultCount(duration: 100), 3)
        XCTAssertEqual(ClipFinderOptions.defaultCount(duration: 3600), 8)
    }

    func testWeakSecondHighlightsAreLeftOut() {
        let line = timeline(scores(duration: 90, background: 0.3, [(10, 20, 0.95), (50, 58, 0.45)]))
        XCTAssertEqual(ClipWindows.select(line, options: ClipFinderOptions(maxCount: 5)).count, 1)
    }

    func testEvenClipGivesOneShortWindow() throws {
        let line = timeline([Double](repeating: 0.6, count: 80))
        let found = ClipWindows.select(line, options: ClipFinderOptions())
        XCTAssertEqual(found.count, 1)
        XCTAssertEqual(try XCTUnwrap(found.first).range.duration, 6, accuracy: 1e-9)
    }

    func testShortOrPoorVideosGiveNothing() {
        XCTAssertTrue(ClipWindows.select(timeline([Double](repeating: 0.9, count: 10)), options: ClipFinderOptions()).isEmpty, "5 s")
        XCTAssertTrue(ClipWindows.select(timeline([Double](repeating: 0.1, count: 100)), options: ClipFinderOptions()).isEmpty, "all poor")
    }

    // MARK: Snapping

    func testBoundaryMovesOutOfAWord() {
        // Speech 8.0–10.5 and 11.0–14.0 (a pause between words at 10.5–11.0); quiet in the pause.
        let count = 60
        let speech = (0..<count).map { index -> Double in
            let t = Double(index) * 0.5
            return (t >= 8 && t < 10.5) || (t >= 11 && t < 14) ? 0.9 : 0
        }
        let fine = (0..<300).map { index -> Double in
            let t = Double(index) * 0.1
            return (t >= 8 && t < 10.5) || (t >= 11 && t < 14) ? 0.8 : 0.05
        }
        let line = timeline([Double](repeating: 0.5, count: count), speech: speech, fine: fine)
        let options = ClipFinderOptions()
        XCTAssertTrue(ClipWindows.inSpeech(10, timeline: line, options: options))
        let start = ClipWindows.snapOutOfSpeech(10, isStart: true, other: 25, timeline: line, options: options)
        XCTAssertFalse(ClipWindows.inSpeech(start, timeline: line, options: options), "start \(start)")
        XCTAssertLessThanOrEqual(abs(start - 10), 1.5 + 1e-9)
        let end = ClipWindows.snapOutOfSpeech(13, isStart: false, other: 2, timeline: line, options: options)
        XCTAssertFalse(ClipWindows.inSpeech(end, timeline: line, options: options), "end \(end)")
        XCTAssertEqual(ClipWindows.snapOutOfSpeech(20, isStart: true, other: 28, timeline: line, options: options), 20,
                       "no speech: the boundary stays")
    }

    func testMovingOutOfAWordNeverCrossesASceneChange() {
        // Quiet and wordless 8.5–9.0, speech from 9.0; a scene change at 9.2.
        let count = 60
        let speech = (0..<count).map { index -> Double in Double(index) * 0.5 >= 9 && Double(index) * 0.5 < 14 ? 0.9 : 0 }
        let fine = (0..<300).map { index -> Double in Double(index) * 0.1 >= 9 && Double(index) * 0.1 < 14 ? 0.8 : 0.05 }
        let options = ClipFinderOptions()
        let free = timeline([Double](repeating: 0.5, count: count), speech: speech, fine: fine)
        XCTAssertLessThan(ClipWindows.snapOutOfSpeech(10, isStart: true, other: 25, timeline: free, options: options), 9,
                          "without a scene change the start moves into the pause")
        let withCut = timeline([Double](repeating: 0.5, count: count), speech: speech, fine: fine, cuts: [9.2])
        XCTAssertGreaterThanOrEqual(ClipWindows.snapOutOfSpeech(10, isStart: true, other: 25, timeline: withCut, options: options), 9.2,
                                    "but not across the scene change")
        let snapped = ClipWindows.snap(VideoTimeRange(start: 10, end: 25), timeline: withCut, options: options)
        XCTAssertGreaterThanOrEqual(snapped.start, 9.5 - 1e-9)
    }

    func testRoundingNeverBringsABoundaryBackNearACut() {
        for cut in stride(from: 8.9, to: 9.0, by: 0.003125) {
            let start = ClipWindows.clearOfCuts(cut + 0.1, isStart: true, cuts: [cut], margin: 0.3, duration: 60)
            XCTAssertGreaterThanOrEqual(start - cut, 0.3 - 1e-9, "cut \(cut)")
            let end = ClipWindows.clearOfCuts(cut - 0.1, isStart: false, cuts: [cut], margin: 0.3, duration: 60)
            XCTAssertGreaterThanOrEqual(cut - end, 0.3 - 1e-9, "cut \(cut)")
        }
    }

    func testBoundariesKeepClearOfSceneChanges() {
        XCTAssertEqual(ClipWindows.clearOfCuts(10.0, isStart: true, cuts: [10.1], margin: 0.3, duration: 60), 10.4, accuracy: 1e-9)
        XCTAssertEqual(ClipWindows.clearOfCuts(20.2, isStart: false, cuts: [20.0], margin: 0.3, duration: 60), 19.7, accuracy: 1e-9)
        XCTAssertEqual(ClipWindows.clearOfCuts(15, isStart: true, cuts: [10, 20], margin: 0.3, duration: 60), 15)

        let line = timeline(scores(duration: 60, background: 0.3, [(10, 26, 0.9)]), cuts: [9.9, 15.1, 26.05])
        let found = ClipWindows.suggestions(timeline: line, analysis: ClipAnalysis(duration: 60), options: ClipFinderOptions())
        XCTAssertFalse(found.isEmpty)
        for clip in found {
            for cut in line.sceneCuts {
                XCTAssertGreaterThanOrEqual(abs(clip.range.start - cut), 0.3 - 1e-6, "start \(clip.range.start) near \(cut)")
                XCTAssertGreaterThanOrEqual(abs(clip.range.end - cut), 0.3 - 1e-6, "end \(clip.range.end) near \(cut)")
            }
        }
    }

    func testOverlapAfterSnappingIsRemoved() {
        let kept = ClipWindows.removeOverlaps([VideoTimeRange(start: 0, end: 10), VideoTimeRange(start: 9, end: 20),
                                               VideoTimeRange(start: 19.5, end: 21)],
                                              cuts: [], options: ClipFinderOptions(), duration: 30)
        XCTAssertEqual(kept[0], VideoTimeRange(start: 0, end: 10))
        XCTAssertEqual(kept[1], VideoTimeRange(start: 10, end: 20))
        XCTAssertNil(kept[2], "too short once it no longer overlaps")
    }

    // MARK: Whole suggestion and reasons

    func testPeopleLaughingIsSuggestedWithAPlainReason() throws {
        let analysis = peopleAnalysis()
        let found = ClipWindows.suggestions(analysis)
        let best = try XCTUnwrap(found.suggestions.first)
        XCTAssertGreaterThanOrEqual(best.range.start, 18)
        XCTAssertLessThanOrEqual(best.range.end, 34)
        XCTAssertGreaterThan(best.range.intersectionLength(VideoTimeRange(start: 20, end: 32)), 9)
        XCTAssertTrue(best.facts.isPeople)
        XCTAssertEqual(best.facts.people, 2)
        XCTAssertEqual(best.reason, "Two people laughing, steady camera.")
    }

    func testHighlightProviderForOtherFeatures() {
        let provider: ClipHighlightProviding = ClipHighlights()
        let found = provider.highlights(for: peopleAnalysis(), maxCount: 1)
        XCTAssertEqual(found.count, 1)
        XCTAssertEqual(found.first?.reason, "Two people laughing, steady camera.")
    }

    func testReasonsNeverNameFacesForOtherSubjects() {
        var facts = ClipFacts(duration: 10)
        facts.isAnimal = true
        facts.animalName = "dog"
        facts.steady = true
        facts.cheering = true
        XCTAssertEqual(ClipReasonText.reason(facts), "A dog, steady camera. You can hear cheering.")

        let forbidden = SubjectWords.anatomyWords + ["smil", "people", "person"]
        let kinds: [SubjectKind?] = [nil, .landscape, .plant, .architecture, .object, .animal, .unknown]
        for kind in kinds {
            for mask in 0..<256 {
                var facts = ClipFacts(duration: 12)
                facts.kind = kind
                facts.isAnimal = kind == .animal && mask & 1 != 0
                facts.animalName = mask & 2 != 0 ? "cat" : nil
                facts.smiling = mask & 4 != 0
                facts.laughter = mask & 8 != 0
                facts.speech = mask & 16 != 0
                facts.steady = mask & 32 != 0
                facts.smoothPan = mask & 64 != 0
                facts.shaky = mask & 128 != 0
                facts.music = mask & 3 == 3
                facts.wellComposed = mask & 5 == 5
                let text = ClipReasonText.reason(facts).lowercased()
                for word in forbidden {
                    XCTAssertFalse(text.contains(word), "\(text) (kind \(String(describing: kind)), mask \(mask))")
                }
                XCTAssertTrue(text.hasSuffix("."))
                XCTAssertLessThanOrEqual(text.filter { $0 == "." }.count, 2, "at most two sentences: \(text)")
            }
        }
    }

    func testReasonWording() {
        var facts = ClipFacts(duration: 8)
        facts.isPeople = true
        facts.people = 1
        facts.smiling = true
        facts.smoothPan = true
        XCTAssertEqual(ClipReasonText.reason(facts), "A person smiling, smooth pan.")
        facts.people = 14
        facts.smiling = false
        facts.speech = true
        facts.smoothPan = false
        facts.shaky = true
        XCTAssertEqual(ClipReasonText.reason(facts), "A group of people talking. A bit shaky.")
        var landscape = ClipFacts(duration: 8)
        landscape.kind = .landscape
        landscape.steady = true
        landscape.music = true
        XCTAssertEqual(ClipReasonText.reason(landscape), "A landscape, steady camera. You can hear music.")
        var flower = ClipFacts(duration: 8)
        flower.kind = .plant
        flower.kindNoun = "flower"
        XCTAssertEqual(ClipReasonText.reason(flower), "A flower.")
        XCTAssertEqual(ClipReasonText.reason(ClipFacts(duration: 8)), "The best-looking stretch.")
    }

    // MARK: Pacing and scenes

    func testPacingFollowsLengthHeatAndLowPower() {
        XCTAssertEqual(ClipPacing.plan(duration: 60, thermal: 0, lowPower: false).interval, 0.5)
        XCTAssertEqual(ClipPacing.plan(duration: 300, thermal: 0, lowPower: false).interval, 1)
        XCTAssertEqual(ClipPacing.plan(duration: 1200, thermal: 0, lowPower: false).interval, 2, accuracy: 1e-9)
        let low = ClipPacing.plan(duration: 60, thermal: 0, lowPower: true)
        XCTAssertEqual(low.interval, 1)
        XCTAssertFalse(low.aesthetics)
        let hot = ClipPacing.plan(duration: 60, thermal: 2, lowPower: false)
        XCTAssertGreaterThan(hot.pause, 0)
        let critical = ClipPacing.plan(duration: 60, thermal: 3, lowPower: false)
        XCTAssertEqual(critical.interval, 1.5, accuracy: 1e-9)
        XCTAssertGreaterThan(critical.pause, hot.pause)
        XCTAssertEqual(ClipPacing.pause(thermal: 0), 0)
        XCTAssertEqual(ClipPacing.times(duration: 2, interval: 0.5), [0.25, 0.75, 1.25, 1.75])
        XCTAssertTrue(ClipPacing.times(duration: 0, interval: 0.5).isEmpty)
    }

    func testSceneChangeHistogramsAndLocation() async {
        let dark = ClipScenes.histogram([Float](repeating: 0.1, count: 100))
        let bright = ClipScenes.histogram([Float](repeating: 0.9, count: 100))
        let mostlyDark = ClipScenes.histogram([Float](repeating: 0.1, count: 90) + [Float](repeating: 0.9, count: 10))
        XCTAssertEqual(dark.reduce(0, +), 1, accuracy: 1e-9)
        XCTAssertTrue(ClipScenes.isCut(dark, bright))
        XCTAssertFalse(ClipScenes.isCut(dark, mostlyDark))
        let cut = await ClipScenes.locate(lo: 3, hi: 3.5, left: dark, right: bright) { t in t < 3.37 ? dark : bright }
        XCTAssertEqual(cut, 3.37, accuracy: 0.06)
    }

    // MARK: Copies

    func testCopyPlanPassthroughOnlyWithoutAFlashOfAnotherScene() {
        let range = VideoTimeRange(start: 10, end: 20)
        let near = ClipCopyPlan.piece(range, keyframes: [8.5, 9.5, 11], cuts: [])
        XCTAssertTrue(near.passthrough)
        XCTAssertEqual(near.range.start, 9.5)
        XCTAssertEqual(near.widenedBy, 0.5, accuracy: 1e-9)
        let far = ClipCopyPlan.piece(range, keyframes: [7], cuts: [])
        XCTAssertFalse(far.passthrough)
        XCTAssertEqual(far.range, range)
        let acrossCut = ClipCopyPlan.piece(range, keyframes: [9], cuts: [9.6])
        XCTAssertFalse(acrossCut.passthrough, "a keyframe before a scene change would show the other scene")
        XCTAssertTrue(ClipCopyPlan.piece(range, keyframes: [10], cuts: [10]).passthrough, "on the cut itself is fine")

        let segments = ClipCopyPlan.reelSegments([
            ClipCopyPlan.Piece(range: VideoTimeRange(start: 19, end: 30), passthrough: true, widenedBy: 1),
            ClipCopyPlan.Piece(range: VideoTimeRange(start: 9.5, end: 20), passthrough: true, widenedBy: 0.5)
        ])
        XCTAssertEqual(segments, [VideoTimeRange(start: 9.5, end: 20), VideoTimeRange(start: 20, end: 30)])

        XCTAssertEqual(ClipCopyPlan.title(name: "IMG/0042", index: 2, range: VideoTimeRange(start: 72, end: 84)),
                       "IMG-0042 clip 2 (1.12-1.24)")
        XCTAssertEqual(ClipCopyPlan.reelTitle(name: "  "), "Video highlights")
        XCTAssertEqual(ClipCopyPlan.clock(65), "1:05")
    }

    func testISO6709Locations() throws {
        let full = try XCTUnwrap(ClipMetadata.parseISO6709("+37.7749-122.4194+010.000/"))
        XCTAssertEqual(full.latitude, 37.7749, accuracy: 1e-9)
        XCTAssertEqual(full.longitude, -122.4194, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(full.altitude), 10, accuracy: 1e-9)
        let flat = try XCTUnwrap(ClipMetadata.parseISO6709("+48.8584+002.2945/"))
        XCTAssertNil(flat.altitude)
        XCTAssertEqual(flat.longitude, 2.2945, accuracy: 1e-9)
        XCTAssertNil(ClipMetadata.parseISO6709("somewhere"))
        XCTAssertNil(ClipMetadata.parseISO6709("+91.0+000.0/"))
        XCTAssertNil(ClipMetadata.parseISO6709("+37.7749-122.4194CRSWGS_84/"))
    }

    // MARK: Taste

    func testTasteExamplesFromOverrides() throws {
        let analysis = peopleAnalysis()
        let people = ClipTaste.features(VideoTimeRange(start: 20, end: 32), analysis: analysis, isPeople: true)
        XCTAssertEqual(people[TasteFeature.smiles.rawValue], 1)
        XCTAssertEqual(people[TasteFeature.eyesOpen.rawValue], 1)
        let scenery = ClipTaste.features(VideoTimeRange(start: 0, end: 10), analysis: analysis, isPeople: false)
        XCTAssertNil(scenery[TasteFeature.smiles.rawValue], "no face features for other subjects")
        XCTAssertNotNil(scenery[TasteFeature.exposure.rawValue])

        XCTAssertFalse(ClipTaste.isMeaningfulChange(from: VideoTimeRange(start: 10, end: 20), to: VideoTimeRange(start: 10.5, end: 20.4)))
        XCTAssertTrue(ClipTaste.isMeaningfulChange(from: VideoTimeRange(start: 10, end: 20), to: VideoTimeRange(start: 12, end: 20)))

        XCTAssertNil(ClipTaste.example(kind: .person, decision: .clipAdjusted, chosen: people, passed: people, scoreDifference: 0),
                     "nothing to learn when both measure the same")
        var other = people
        other[TasteFeature.smiles.rawValue] = 0
        let example = try XCTUnwrap(ClipTaste.example(kind: .person, decision: .clipAdjusted, chosen: people, passed: other, scoreDifference: 0.1))
        XCTAssertTrue(example.isPair)
        XCTAssertEqual(example.weight, TasteDecision.clipAdjusted.weight)
        XCTAssertGreaterThan(TasteDecision.clipRejected.weight, 0)

        var facts = ClipFacts()
        XCTAssertEqual(ClipTaste.kind(facts), .unknown)
        facts.kind = .landscape
        XCTAssertEqual(ClipTaste.kind(facts), .landscape)
        facts.isPeople = true
        XCTAssertEqual(ClipTaste.kind(facts), .person)
    }

    // MARK: Cache

    func testCacheRoundTripAndIncompleteAnalysesAreNotKept() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("clip-cache-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let cache = ClipCache(directory: directory)
        let analysis = peopleAnalysis()
        cache.store(analysis, forKey: "synthetic-1")
        XCTAssertEqual(cache.analysis(forKey: "synthetic-1"), analysis)
        var partial = analysis
        partial.incomplete = true
        cache.store(partial, forKey: "synthetic-2")
        XCTAssertNil(cache.analysis(forKey: "synthetic-2"))
        XCTAssertNil(cache.analysis(forKey: "unknown"))
    }

    func testKeepAwakeHasAClipFinderReason() {
        XCTAssertTrue(KeepAwake.Reason.allCases.contains(.clipFinder))
    }
}

private extension VideoTimeRange {
    func intersectionLength(_ other: VideoTimeRange) -> Double {
        max(0, min(end, other.end) - max(start, other.start))
    }
}
