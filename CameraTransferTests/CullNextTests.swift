import XCTest
import AVFoundation
import CoreGraphics
@testable import CameraTransfer

/// Decoding off the cooperative pool, Focus Check, haptics, Rejects: Last Look, This Week's Family Photos,
/// Make a Clip and the quick-look wording.
final class CullNextTests: XCTestCase {
    private func id(_ value: String) -> CullContentID { CullContentID(rawValue: value) }

    // MARK: Decoding off the cooperative pool (full screen never loading on a small iPhone)

    func testBlockingWorkRunsOnItsOwnQueue() async {
        let interactive = await CullBlockingWork.perform(.interactive) { String(cString: __dispatch_queue_get_label(nil)) }
        XCTAssertEqual(interactive, "cull.decode.interactive")
        let analysis = await CullBlockingWork.perform(.analysis) { String(cString: __dispatch_queue_get_label(nil)) }
        XCTAssertEqual(analysis, "cull.decode.analysis")
        // Large review images decode one at a time on their own queue (see MemoryLimitsTests).
        XCTAssertEqual(CullBlockingWork.lane(for: .display), .display)
        XCTAssertEqual(CullBlockingWork.lane(for: .thumbnail), .interactive)
        XCTAssertEqual(CullBlockingWork.lane(for: .analysis), .analysis)
    }

    func testPhotosOnScreenDoNotWaitBehindAnalysis() async throws {
        // More blocked analysis jobs than there are CPU cores (the cooperative pool's size). They stay
        // blocked until the interactive job has run, so the order says whether it had to wait; the
        // 60 s timeout only keeps a broken build from hanging. No timing assumptions.
        let count = ProcessInfo.processInfo.activeProcessorCount * 2 + 2
        let release = DispatchSemaphore(value: 0)
        let timedOut = TimeoutFlag()
        let jobs = (0..<count).map { _ in
            Task {
                await CullBlockingWork.perform(.analysis) {
                    if release.wait(timeout: .now() + 60) == .timedOut { timedOut.set() }
                }
            }
        }
        let value = await CullBlockingWork.perform(.interactive) { 42 }
        XCTAssertEqual(value, 42)
        XCTAssertFalse(timedOut.isSet, "a photo on screen waited behind the analysis")
        for _ in 0..<count { release.signal() }
        for job in jobs { await job.value }
    }

    private final class TimeoutFlag: @unchecked Sendable {
        private let lock = NSLock()
        private var value = false
        func set() { lock.lock(); value = true; lock.unlock() }
        var isSet: Bool { lock.lock(); defer { lock.unlock() }; return value }
    }

    func testBlockingWorkPassesErrorsOn() async {
        struct Boom: Error {}
        do {
            _ = try await CullBlockingWork.run(.interactive) { () throws -> Int in throw Boom() }
            XCTFail("expected an error")
        } catch {
            XCTAssertTrue(error is Boom)
        }
    }

    // MARK: Focus Check

    func testFocusCheckForPeopleAndAnimals() {
        var inputs = CullFocusCheck.Inputs(eye: CGPoint(x: 0.3, y: 0.4), headBox: NormRect(x: 0.2, y: 0.2, width: 0.2, height: 0.2),
                                           allowsAnatomy: true, sharpestPatch: nil, focusGrid: nil,
                                           subjectBox: NormRect(x: 0.5, y: 0.5, width: 0.4, height: 0.4))
        XCTAssertEqual(CullFocusCheck.target(inputs), CullFocusCheck.Result(point: CGPoint(x: 0.3, y: 0.4), target: .eye))
        // People: the face is the target, but the words say "subject" (design spec).
        XCTAssertEqual(CullFocusCheck.target(inputs).phrase, "100% on the subject")
        inputs.isAnimal = true
        XCTAssertEqual(CullFocusCheck.target(inputs).phrase, "100% on the eye")
        inputs.isAnimal = false
        inputs.eye = nil
        XCTAssertEqual(CullFocusCheck.target(inputs).target, .head)
        XCTAssertEqual(CullFocusCheck.target(inputs).point.x, 0.3, accuracy: 1e-9)
        inputs.headBox = nil
        XCTAssertEqual(CullFocusCheck.target(inputs).target, .subject)
        XCTAssertEqual(CullFocusCheck.target(inputs).point.x, 0.7, accuracy: 1e-9)
        inputs.subjectBox = nil
        XCTAssertEqual(CullFocusCheck.target(inputs).target, .centre)
    }

    func testFocusCheckForPlantsNeverUsesEyesOrHeads() {
        let grid = [0.1, 0.2, 0.1, 0.1, 0.1, 0.9, 0.1, 0.1, 0.1]
        var inputs = CullFocusCheck.Inputs(eye: CGPoint(x: 0.3, y: 0.4), headBox: NormRect(x: 0.2, y: 0.2, width: 0.2, height: 0.2),
                                           allowsAnatomy: false, sharpestPatch: NormRect(x: 0.6, y: 0.0, width: 0.2, height: 0.2),
                                           focusGrid: grid, subjectBox: NormRect(x: 0.1, y: 0.1, width: 0.2, height: 0.2))
        var result = CullFocusCheck.target(inputs)
        XCTAssertEqual(result.target, .sharpestArea)
        XCTAssertEqual(result.point.x, 0.7, accuracy: 1e-9)
        XCTAssertEqual(result.point.y, 0.1, accuracy: 1e-9)
        inputs.sharpestPatch = nil
        result = CullFocusCheck.target(inputs)
        XCTAssertEqual(result.target, .sharpestArea, "the sharpest cell of the frame grid")
        XCTAssertEqual(result.point.x, 2.5 / 3, accuracy: 1e-9)
        XCTAssertEqual(result.point.y, 1.5 / 3, accuracy: 1e-9)
        inputs.focusGrid = nil
        XCTAssertEqual(CullFocusCheck.target(inputs).target, .subject)
        for target in [CullFocusCheck.Target.sharpestArea, .subject, .centre] {
            let phrase = CullFocusCheck.Result(point: .zero, target: target).phrase.lowercased()
            for word in SubjectWords.anatomyWords {
                XCTAssertFalse(phrase.contains(word), "\(phrase) names \(word)")
            }
        }
    }

    func testSharpestCellNeedsAFullGridWithDetail() {
        XCTAssertNil(CullFocusCheck.sharpestCell(nil))
        XCTAssertNil(CullFocusCheck.sharpestCell([1, 2, 3]))
        XCTAssertNil(CullFocusCheck.sharpestCell(Array(repeating: 0, count: 9)))
        XCTAssertEqual(CullFocusCheck.sharpestCell([9, 0, 0, 0, 0, 0, 0, 0, 0]), CGPoint(x: 0.5 / 3, y: 0.5 / 3))
    }

    // MARK: Haptics

    func testFiveHapticKindsAreDistinct() {
        let pulses = CullHapticEvent.allCases.map(CullHapticPattern.pulse(for:))
        XCTAssertEqual(CullHapticEvent.allCases.count, 5)
        XCTAssertEqual(Set(pulses.map { "\($0.style)" }).count, 5, "each kind feels different")
        XCTAssertEqual(CullHapticPattern.pulse(for: .decision).style, .medium)
        XCTAssertEqual(CullHapticPattern.pulse(for: .success).style, .success)
    }

    // MARK: Rejects: Last Look

    func testRejectsMostLikelyMistakesFirst() {
        let base = Date(timeIntervalSince1970: 1_780_000_000)
        let soft = CullRejectsReview.Candidate(id: id("soft"), captureDate: base, suggestion: .soft, relativeSharpness: 0.3,
                                               sharpnessRank: 4, burstCount: 5, eye: .closed)
        let best = CullRejectsReview.Candidate(id: id("best"), captureDate: base.addingTimeInterval(1), suggestion: .best,
                                               relativeSharpness: 1, sharpnessRank: 1, burstCount: 5, eye: .open)
        let lonely = CullRejectsReview.Candidate(id: id("lonely"), captureDate: base.addingTimeInterval(2), suggestion: .nearDuplicate,
                                                 relativeSharpness: 0.9, sharpnessRank: 2, burstCount: 3, wholeBurstRejected: true)
        let favorite = CullRejectsReview.Candidate(id: id("fav"), captureDate: base.addingTimeInterval(3), suggestion: .soft,
                                                   burstCount: 4, isFavorite: true)
        let order = CullRejectsReview.order([soft, lonely, favorite, best])
        XCTAssertEqual(order.map(\.id), [id("best"), id("lonely"), id("fav"), id("soft")])
        XCTAssertEqual(order[0].reasons, ["Suggested", "Appears sharpest of its burst"])
        XCTAssertTrue(order[0].worthASecondLook)
        XCTAssertFalse(order[3].worthASecondLook)
        XCTAssertLessThanOrEqual(order[0].reasons.count, 2)
        XCTAssertEqual(order[1].reasons, ["Whole burst rejected"])
        XCTAssertEqual(order[1].detail, "All 3 frames of its burst.")
        XCTAssertEqual(order[2].reasons.first, "Marked Favorite")
        XCTAssertTrue(order[3].reasons.isEmpty)
    }

    func testRejectReasonsNeverMentionFaces() {
        let candidate = CullRejectsReview.Candidate(id: id("p"), suggestion: .keep, relativeSharpness: 1, sharpnessRank: 1,
                                                    burstCount: 9, wholeBurstRejected: true, eye: .open, smilingEyesOpen: 3)
        let entry = CullRejectsReview.score(candidate)
        XCTAssertEqual(entry.reasons.first, "Appears sharpest of a rejected burst")
        XCTAssertEqual(entry.detail, "All 9 frames of its burst are rejected.")
        let text = (entry.reasons + [entry.detail ?? ""]).joined(separator: " ").lowercased()
        for word in ["eye", "face", "smil", "head"] { XCTAssertFalse(text.contains(word), word) }
        XCTAssertEqual(CullRejectsReview.score(CullRejectsReview.Candidate(id: id("one"), suggestion: .soft)).reasons,
                       ["Only frame found in this group"])
    }

    func testRejectsTieInCaptureOrder() {
        let base = Date(timeIntervalSince1970: 1_780_000_000)
        let a = CullRejectsReview.Candidate(id: id("z"), captureDate: base)
        let b = CullRejectsReview.Candidate(id: id("a"), captureDate: base.addingTimeInterval(5))
        XCTAssertEqual(CullRejectsReview.order([b, a]).map(\.id), [id("z"), id("a")])
    }

    // MARK: This Week's Family Photos

    private func candidate(_ name: String, hoursAgo: Double, now: Date, burst: String? = nil, faces: Int = 2, smiling: Int = 2,
                           flattering: Double = 0.8, decision: CullDecision = .undecided) -> CullWeeklyPicks.Candidate {
        CullWeeklyPicks.Candidate(id: id(name), captureDate: now.addingTimeInterval(-hoursAgo * 3600),
                                  burstID: burst.map(id), faces: faces, smilingEyesOpen: smiling, flattering: flattering,
                                  suggestion: nil, decision: decision)
    }

    func testWeeklyPicksWindowAndExclusions() {
        let now = Date(timeIntervalSince1970: 1_780_000_000)
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(identifier: "UTC")!
        let picks = CullWeeklyPicks.select([
            candidate("old", hoursAgo: 24 * 8, now: now),
            candidate("future", hoursAgo: -2, now: now),
            candidate("nobody", hoursAgo: 5, now: now, faces: 0, smiling: 0),
            candidate("rejected", hoursAgo: 6, now: now, decision: .reject),
            candidate("good", hoursAgo: 7, now: now)
        ], now: now, calendar: utc)
        XCTAssertEqual(picks, [id("good")])
    }

    func testWeeklyPicksVariety() {
        let now = Date(timeIntervalSince1970: 1_780_000_000)
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(identifier: "UTC")!
        let dayStart = utc.startOfDay(for: now)
        let hoursIntoDay = now.timeIntervalSince(dayStart) / 3600
        var list: [CullWeeklyPicks.Candidate] = []
        // Two frames of one burst: only the better one.
        list.append(candidate("burstA1", hoursAgo: 30, now: now, burst: "A", flattering: 0.9))
        list.append(candidate("burstA2", hoursAgo: 30.01, now: now, burst: "A", flattering: 0.5))
        // Five photos on one earlier day, an hour apart: at most three.
        for index in 0..<5 {
            list.append(candidate("day\(index)", hoursAgo: hoursIntoDay + 48 + Double(index) + 1, now: now, flattering: 0.6))
        }
        // Two photos five minutes apart: only one.
        list.append(candidate("close1", hoursAgo: 100, now: now, flattering: 0.7))
        list.append(candidate("close2", hoursAgo: 100 + 5.0 / 60, now: now, flattering: 0.65))
        let picks = CullWeeklyPicks.select(list, now: now, calendar: utc)
        XCTAssertTrue(picks.contains(id("burstA1")))
        XCTAssertFalse(picks.contains(id("burstA2")))
        XCTAssertEqual(picks.filter { $0.rawValue.hasPrefix("day") }.count, 3)
        XCTAssertEqual(picks.filter { $0.rawValue.hasPrefix("close") }, [id("close1")])
        // Capture order.
        let dates = Dictionary(uniqueKeysWithValues: list.map { ($0.id, $0.captureDate!) })
        XCTAssertEqual(picks, picks.sorted { dates[$0]! < dates[$1]! })
        XCTAssertLessThanOrEqual(CullWeeklyPicks.select(list, now: now, rules: CullWeeklyPicks.Rules(limit: 2), calendar: utc).count, 2)
    }

    // MARK: Compare 2 decisions

    func testKeepAOnlyRejectsBAndBringsTheNextFrameIntoB() throws {
        let frames = ["f1", "f2", "f3", "f4", "f5"].map(id)
        let panes = CullFullScreenPanes(pinned: frames[1], other: frames[2], frames: frames)
        let outcome = try XCTUnwrap(CullCompareChoice.outcome(.keepAOnly, panes: panes, frames: frames, decisions: [frames[3]: .reject]))
        XCTAssertEqual(outcome.decisions, [frames[1]: .keep, frames[2]: .reject], "only these two frames")
        XCTAssertEqual(outcome.next?.ids, [frames[1], frames[4]], "skips frame 4, already decided")
        XCTAssertEqual(outcome.next?.active, 1)
        XCTAssertEqual(CullCompareChoice.summary(outcome, frames: frames), "Kept frame 2, rejected frame 3")
    }

    func testKeepBOnlyMovesTheWinnerIntoA() throws {
        let frames = ["f1", "f2", "f3"].map(id)
        let panes = CullFullScreenPanes(pinned: frames[0], other: frames[1], frames: frames)
        let outcome = try XCTUnwrap(CullCompareChoice.outcome(.keepBOnly, panes: panes, frames: frames, decisions: [:]))
        XCTAssertEqual(outcome.decisions, [frames[0]: .reject, frames[1]: .keep])
        XCTAssertEqual(outcome.next?.ids, [frames[1], frames[2]])
    }

    func testKeepBothWrapsAroundAndEndsWhenNothingIsLeft() throws {
        let frames = ["f1", "f2", "f3", "f4"].map(id)
        var panes = CullFullScreenPanes(pinned: frames[2], other: frames[3], frames: frames)
        var outcome = try XCTUnwrap(CullCompareChoice.outcome(.keepBoth, panes: panes, frames: frames, decisions: [:]))
        XCTAssertEqual(outcome.decisions, [frames[2]: .keep, frames[3]: .keep])
        XCTAssertEqual(outcome.next?.ids, [frames[2], frames[0]], "wraps to the start of the burst")
        panes = try XCTUnwrap(outcome.next)
        outcome = try XCTUnwrap(CullCompareChoice.outcome(.keepAOnly, panes: panes, frames: frames,
                                                         decisions: [frames[1]: .keep, frames[2]: .keep, frames[3]: .keep]))
        XCTAssertNil(outcome.next, "no frame left that is not decided")
        XCTAssertEqual(outcome.winner, frames[2])
        XCTAssertNil(CullCompareChoice.outcome(.keepAOnly, panes: CullFullScreenPanes(single: frames[0]), frames: frames, decisions: [:]))
    }

    func testCompareKeys() {
        XCTAssertEqual(CullFullScreenCommand.command(for: .character("1")), .compare(.keepAOnly))
        XCTAssertEqual(CullFullScreenCommand.command(for: .character("2")), .compare(.keepBOnly))
        XCTAssertEqual(CullFullScreenCommand.command(for: .character("b")), .compare(.keepBoth))
        XCTAssertEqual(CullFullScreenCommand.command(for: .character("k")), .action(.keep))
    }

    // MARK: Burst to Video

    func testBurstVideoPhotosAndRange() {
        let frames = ["a", "b", "c", "d", "e"].map(id)
        XCTAssertEqual(BurstVideoPlan.photos(frames, decisions: [:], keptOnly: false, range: nil), frames)
        XCTAssertEqual(BurstVideoPlan.photos(frames, decisions: [:], keptOnly: false, range: 1...3), ["b", "c", "d"].map(id))
        XCTAssertEqual(BurstVideoPlan.photos(frames, decisions: [:], keptOnly: false, range: 3...99), ["d", "e"].map(id), "clamped")
        XCTAssertEqual(BurstVideoPlan.photos(frames, decisions: [id("b"): .keep, id("e"): .keep], keptOnly: true, range: 0...3), [id("b")])
        XCTAssertEqual(BurstVideoPlan.photos([], decisions: [:], keptOnly: false, range: nil), [])
        let many = (0..<200).map { id("f\($0)") }
        XCTAssertEqual(BurstVideoPlan.photos(many, decisions: [:], keptOnly: false, range: nil).count, BurstVideoPlan.maximumPhotos)
    }

    func testBurstVideoSequences() {
        let photos = ["a", "b", "c", "d"].map(id)
        var options = BurstVideoOptions()
        options.speed = .normal  // 10 fps: repeats until at least 30 frames
        options.playback = .once
        XCTAssertEqual(BurstVideoPlan.sequence(photos, options: options), photos)
        options.playback = .loop
        let loop = BurstVideoPlan.sequence(photos, options: options)
        XCTAssertGreaterThanOrEqual(loop.count, 30)
        XCTAssertEqual(loop.count % 4, 0)
        XCTAssertEqual(Array(loop.prefix(5)).map(\.rawValue), ["a", "b", "c", "d", "a"])
        options.playback = .backAndForth
        let bounce = BurstVideoPlan.sequence(photos, options: options)
        XCTAssertEqual(Array(bounce.prefix(8)).map(\.rawValue), ["a", "b", "c", "d", "c", "b", "a", "b"])
        XCTAssertGreaterThanOrEqual(bounce.count, 30)
        XCTAssertEqual(bounce.last, id("a"), "ends where it started")
        options.speed = .slow
        options.playback = .loop
        XCTAssertGreaterThanOrEqual(Double(BurstVideoPlan.sequence(photos, options: options).count) / 5, 3)
        XCTAssertEqual(BurstVideoPlan.sequence([id("a")], options: options), [id("a")])
        XCTAssertEqual(BurstVideoOptions.Speed.allCases.map(\.fps), [5, 10, 20])
    }

    func testBurstVideoSizesAndNames() {
        XCTAssertEqual(BurstVideoPlan.outputSize(source: CGSize(width: 6000, height: 4000)), CGSize(width: 1920, height: 1280))
        XCTAssertEqual(BurstVideoPlan.outputSize(source: CGSize(width: 4000, height: 6001)), CGSize(width: 1278, height: 1920))
        XCTAssertEqual(BurstVideoPlan.outputSize(source: CGSize(width: 641, height: 481)), CGSize(width: 640, height: 480), "never enlarged; even")
        XCTAssertEqual(BurstVideoPlan.duration(frames: 20, speed: .normal), 2, accuracy: 1e-9)
        let name = BurstVideoPlan.fileName(date: Date(timeIntervalSince1970: 0))
        XCTAssertTrue(name.hasPrefix("Burst "))
        XCTAssertTrue(name.hasSuffix(".mp4"))
    }

    private func syntheticFrame(_ shade: CGFloat) -> CGImage {
        let context = CGContext(data: nil, width: 64, height: 48, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue)!
        context.setFillColor(CGColor(red: shade, green: 0.4, blue: 1 - shade, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 64, height: 48))
        return context.makeImage()!
    }

    func testRendersAVideo() async throws {
        let frames = ["a", "b", "c", "d", "e"].map(id)
        let images = Dictionary(uniqueKeysWithValues: frames.enumerated().map { ($1, syntheticFrame(CGFloat($0) / 4)) })
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("burst-video-test-\(UUID().uuidString).mp4")
        defer { try? FileManager.default.removeItem(at: url) }
        var reported = 0
        try await BurstVideoRenderer.render(sequence: frames, fps: 10, to: url,
                                            image: { id, _ in images[id]! }, progress: { done, _ in reported = done })
        XCTAssertEqual(reported, 5)
        let asset = AVURLAsset(url: url)
        let duration = try await asset.load(.duration)
        XCTAssertEqual(duration.seconds, 0.5, accuracy: 0.05)
        let tracks = try await asset.loadTracks(withMediaType: .video)
        XCTAssertEqual(tracks.count, 1)
    }

    // MARK: Quick look

    func testQuickLookWording() {
        let rank = FrameRank(score: 1, relativeSharpness: 1, sharpnessRank: 1, suggestion: .best, eye: .open)
        let item = CullItem(id: id("x"), name: "IMG_0001", captureDate: nil)
        let person = CullQuickLookText.lines(item: item, decision: .undecided, rank: rank, position: "6 of 14", namesEye: false)
        XCTAssertEqual(person.first, "Frame 6 of 14 \u{00B7} Undecided \u{00B7} Suggested")
        XCTAssertFalse(person.joined().lowercased().contains("eye"))
        let animal = CullQuickLookText.lines(item: item, decision: .keep, rank: rank, namesEye: true)
        XCTAssertEqual(animal.first, "Kept")
        XCTAssertTrue(animal.contains(EyeState.open.label))
    }
}
