import XCTest
import AVFoundation
import CoreGraphics
import ImageIO
@testable import CameraTransfer

/// Decoding off the cooperative pool, Check Focus, haptics, Rejects: Last Look, This Week's Family Photos,
/// Make a Clip and the quick-look wording.
final class CullNextTests: XCTestCase {
    private func id(_ value: String) -> CullContentID { CullContentID(rawValue: value) }

    // MARK: Decoding off the cooperative pool (full screen never loading on a small iPhone)

    func testBlockingWorkRunsOnItsOwnQueue() async {
        let interactive = await CullBlockingWork.perform(.interactive) { String(cString: __dispatch_queue_get_label(nil)) }
        XCTAssertEqual(interactive, "cull.decode.interactive")
        let analysis = await CullBlockingWork.perform(.analysis) { String(cString: __dispatch_queue_get_label(nil)) }
        XCTAssertEqual(analysis, "cull.decode.analysis")
        XCTAssertEqual(CullBlockingWork.lane(for: .display), .interactive)
        XCTAssertEqual(CullBlockingWork.lane(for: .thumbnail), .interactive)
        XCTAssertEqual(CullBlockingWork.lane(for: .analysis), .analysis)
    }

    func testPhotosOnScreenDoNotWaitBehindAnalysis() async throws {
        // More slow analysis jobs than there are CPU cores (the cooperative pool's size).
        let count = ProcessInfo.processInfo.activeProcessorCount * 2 + 2
        let jobs = (0..<count).map { _ in
            Task { await CullBlockingWork.perform(.analysis) { Thread.sleep(forTimeInterval: 1.5) } }
        }
        try await Task.sleep(nanoseconds: 100_000_000)
        let start = Date()
        let value = await CullBlockingWork.perform(.interactive) { 42 }
        XCTAssertEqual(value, 42)
        XCTAssertLessThan(Date().timeIntervalSince(start), 1.0, "a photo on screen waited behind the analysis")
        for job in jobs { await job.value }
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

    // MARK: Check Focus

    func testFocusCheckForPeopleAndAnimals() {
        var inputs = CullFocusCheck.Inputs(eye: CGPoint(x: 0.3, y: 0.4), headBox: NormRect(x: 0.2, y: 0.2, width: 0.2, height: 0.2),
                                           allowsAnatomy: true, sharpestPatch: nil, focusGrid: nil,
                                           subjectBox: NormRect(x: 0.5, y: 0.5, width: 0.4, height: 0.4))
        XCTAssertEqual(CullFocusCheck.target(inputs), CullFocusCheck.Result(point: CGPoint(x: 0.3, y: 0.4), target: .eye))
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

    func testHapticsAreDistinct() {
        let events: [CullHapticEvent] = [.keep, .reject, .favorite, .burstDone]
        for (i, a) in events.enumerated() {
            for b in events[(i + 1)...] {
                XCTAssertNotEqual(CullHapticPattern.pulses(for: a), CullHapticPattern.pulses(for: b), "\(a) feels like \(b)")
            }
        }
        for event in CullHapticEvent.allCases {
            XCTAssertFalse(CullHapticPattern.pulses(for: event).isEmpty)
        }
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
        let favorite = CullRejectsReview.Candidate(id: id("fav"), captureDate: base.addingTimeInterval(3), suggestion: .soft, isFavorite: true)
        let order = CullRejectsReview.order([soft, lonely, favorite, best])
        XCTAssertEqual(order.map(\.id), [id("best"), id("lonely"), id("fav"), id("soft")])
        XCTAssertEqual(order[0].reasons.first, "Suggested best of its burst")
        XCTAssertLessThanOrEqual(order[0].reasons.count, 2)
        XCTAssertTrue(order[1].reasons.contains("Nothing kept from this burst"))
        XCTAssertEqual(order[2].reasons.first, "Marked Favorite")
        XCTAssertTrue(order[3].reasons.isEmpty)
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

    // MARK: Make a Clip

    func testClipSequences() {
        let photos = ["a", "b", "c", "d"].map(id)
        var options = CullClipOptions()
        options.format = .video
        options.loop = .once
        XCTAssertEqual(CullClipPlan.sequence(photos, options: options), photos)
        options.loop = .threeTimes
        XCTAssertEqual(CullClipPlan.sequence(photos, options: options).count, 12)
        options.loop = .backAndForth
        XCTAssertEqual(CullClipPlan.sequence(photos, options: options).map(\.rawValue), ["a", "b", "c", "d", "c", "b", "a"])
        options.format = .animatedImage
        XCTAssertEqual(CullClipPlan.sequence(photos, options: options).map(\.rawValue), ["a", "b", "c", "d", "c", "b"])
        options.loop = .threeTimes
        XCTAssertEqual(CullClipPlan.sequence(photos, options: options), photos)
        XCTAssertEqual(CullClipPlan.animatedImageLoopCount(.threeTimes), 3)
        XCTAssertEqual(CullClipPlan.animatedImageLoopCount(.backAndForth), 0)
        XCTAssertEqual(CullClipPlan.sequence([id("a")], options: options), [id("a")])
    }

    func testClipPhotosAndSizes() {
        let frames = ["a", "b", "c", "d"].map(id)
        XCTAssertEqual(CullClipPlan.photos(frames, decisions: [id("b"): .keep, id("d"): .keep], keptOnly: true), [id("b"), id("d")])
        XCTAssertEqual(CullClipPlan.photos(frames, decisions: [id("b"): .keep], keptOnly: true), frames, "one kept frame is not a clip")
        XCTAssertEqual(CullClipPlan.photos(frames, decisions: [:], keptOnly: false), frames)
        let many = (0..<100).map { id("f\($0)") }
        XCTAssertEqual(CullClipPlan.photos(many, decisions: [:], keptOnly: false).count, CullClipPlan.maximumPhotos)
        XCTAssertEqual(CullClipPlan.outputSize(source: CGSize(width: 6000, height: 4000), longEdge: 1920), CGSize(width: 1920, height: 1280))
        XCTAssertEqual(CullClipPlan.outputSize(source: CGSize(width: 4000, height: 6001), longEdge: 1920), CGSize(width: 1278, height: 1920))
        XCTAssertEqual(CullClipPlan.outputSize(source: CGSize(width: 641, height: 481), longEdge: 1920), CGSize(width: 640, height: 480), "never enlarged; even")
        XCTAssertEqual(CullClipPlan.duration(frames: 16, speed: .normal), 2, accuracy: 1e-9)
        let name = CullClipPlan.fileName(date: Date(timeIntervalSince1970: 0), format: .animatedImage)
        XCTAssertTrue(name.hasPrefix("Clip "))
        XCTAssertTrue(name.hasSuffix(".gif"))
    }

    private func syntheticFrame(_ shade: CGFloat) -> CGImage {
        let context = CGContext(data: nil, width: 64, height: 48, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue)!
        context.setFillColor(CGColor(red: shade, green: 0.4, blue: 1 - shade, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 64, height: 48))
        return context.makeImage()!
    }

    func testRendersAnAnimatedImage() async throws {
        let frames = ["a", "b", "c"].map(id)
        let images = Dictionary(uniqueKeysWithValues: frames.enumerated().map { ($1, syntheticFrame(CGFloat($0) / 2)) })
        var options = CullClipOptions()
        options.format = .animatedImage
        options.loop = .backAndForth
        let sequence = CullClipPlan.sequence(frames, options: options)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("clip-test-\(UUID().uuidString).gif")
        defer { try? FileManager.default.removeItem(at: url) }
        try await CullClipRenderer.render(sequence: sequence, options: options, to: url,
                                          image: { id, _ in images[id]! }, progress: { _, _ in })
        let source = try XCTUnwrap(CGImageSourceCreateWithURL(url as CFURL, nil))
        XCTAssertEqual(CGImageSourceGetCount(source), sequence.count)
    }

    func testRendersAVideo() async throws {
        let frames = ["a", "b", "c", "d"].map(id)
        let images = Dictionary(uniqueKeysWithValues: frames.enumerated().map { ($1, syntheticFrame(CGFloat($0) / 3)) })
        var options = CullClipOptions()
        options.format = .video
        options.loop = .once
        options.speed = .normal
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("clip-test-\(UUID().uuidString).mp4")
        defer { try? FileManager.default.removeItem(at: url) }
        var reported = 0
        try await CullClipRenderer.render(sequence: frames, options: options, to: url,
                                          image: { id, _ in images[id]! }, progress: { done, _ in reported = done })
        XCTAssertEqual(reported, 4)
        let asset = AVURLAsset(url: url)
        let duration = try await asset.load(.duration)
        XCTAssertEqual(duration.seconds, 0.5, accuracy: 0.05)
        let tracks = try await asset.loadTracks(withMediaType: .video)
        XCTAssertEqual(tracks.count, 1)
    }

    // MARK: Quick look

    func testQuickLookNeverNamesEyesForPlants() {
        let rank = FrameRank(score: 1, relativeSharpness: 1, sharpnessRank: 1, suggestion: .best, eye: .open)
        let item = CullItem(id: id("x"), name: "IMG_0001", captureDate: nil)
        let plant = CullQuickLookText.lines(item: item, decision: .undecided, rank: rank, eyeAllowed: false)
        XCTAssertFalse(plant.joined().lowercased().contains("eye"))
        let person = CullQuickLookText.lines(item: item, decision: .keep, rank: rank, eyeAllowed: true)
        XCTAssertTrue(person.contains("Kept"))
        XCTAssertTrue(person.contains(EyeState.open.label))
    }
}
