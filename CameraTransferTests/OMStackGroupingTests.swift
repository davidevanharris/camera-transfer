import XCTest
@testable import CameraTransfer

/// Focus stacks the camera recorded (OM SYSTEM / Olympus DriveMode and StackedImage) stay one group in Cull even when
/// the pauses between their frames are longer than a burst's (`OMCameraStack.groups`, `CullRegrouper`), and their
/// suggestions never reject a source frame for being softer. Also: the SubjectDistance fallback no longer labels a
/// subject coming towards the camera. Synthetic records and metadata only.
final class OMStackGroupingTests: XCTestCase {
    private let t0 = 1_700_000_000.0
    private func id(_ name: String) -> CullContentID { CullContentID(rawValue: name) }
    private func source(_ shot: Int) -> OMCaptureRecord { OMCaptureRecord(driveMode: [5, shot, 0x40, 0, 4, 0]) }
    private func composite(_ images: Int) -> OMCaptureRecord { OMCaptureRecord(driveMode: [5, images, 0x40], stackedImage: [9, images]) }
    private let plain = OMCaptureRecord(driveMode: [0, 0, 0, 0, 4, 0x21])

    private func item(_ name: String, at seconds: Double, _ record: OMCaptureRecord?, camera: String = "camA",
                      size: (Int, Int) = (5184, 3888)) -> CullItem {
        CullItem(id: id(name), name: name, assetIdentifier: name, captureDate: Date(timeIntervalSince1970: t0 + seconds),
                 cameraKey: camera,
                 shot: CullShotInfo(exposureTime: 1.0 / 125, fNumber: 5.6, iso: 400, focalLength: 60,
                                    pixelWidth: size.0, pixelHeight: size.1, omCapture: record))
    }

    private func regroup(_ items: [CullItem], analyses: [CullContentID: FrameAnalysis] = [:],
                         option: FocusStackOption = .keepAll) -> [CullBurstState] {
        CullRegrouper.compute(CullRegroupInput(items: items, analyses: analyses, failed: [], burstEdits: BurstEdits(),
                                               config: CullConfig(), taste: nil, defaultStackOption: option))
    }

    /// Five sources three seconds apart (longer than any burst gap) and the stacked picture ten seconds later.
    private func slowStack(compositeFirst: Bool = false) -> [CullItem] {
        var items = (1...5).map { item("s\($0)", at: Double($0) * 3, source($0)) }
        let result = item("r", at: compositeFirst ? 0 : 25, composite(5), size: (4900, 3680))
        if compositeFirst { items.insert(result, at: 0) } else { items.append(result) }
        return items
    }

    func testARecordedStackWithLongPausesIsOneGroup() throws {
        // By time alone these frames are six separate photos (what Cull showed before the recorded sets were carved).
        XCTAssertEqual(BurstGrouper.group(slowStack().map(BurstFrame.init(item:)), config: CullConfig()).count, 6)
        let bursts = regroup(slowStack() + [item("later", at: 400, plain)])
        let stack = try XCTUnwrap(bursts.first { $0.stack != nil }, "the recorded stack is found")
        XCTAssertEqual(Set(stack.frameIDs), Set(["s1", "s2", "s3", "s4", "s5", "r"].map(id)), "every frame in one group")
        XCTAssertEqual(stack.stack?.evidence, .camera)
        XCTAssertEqual(stack.stack?.result, id("r"), "the camera's stacked picture is the stack's result")
        XCTAssertEqual(stack.stack?.groupLabel, "Focus stack · 6 frames, from the camera")
        XCTAssertEqual(bursts.filter { $0.stack != nil }.count, 1)
        XCTAssertEqual(bursts.reduce(0) { $0 + $1.count }, 7, "no frame lost or doubled")
        XCTAssertFalse(stack.frameIDs.contains(id("later")))
    }

    func testAStackedPictureDatedBeforeItsSourcesStillJoins() throws {
        let bursts = regroup(slowStack(compositeFirst: true))
        let stack = try XCTUnwrap(bursts.first { $0.stack != nil })
        XCTAssertEqual(stack.count, 6)
        XCTAssertEqual(stack.stack?.result, id("r"))
        XCTAssertEqual(bursts.count, 1)
    }

    func testOtherCamerasAndVeryLongPausesAreNotJoined() {
        // Camera B shoots at the same moments: never part of camera A's stack.
        let other = (1...3).map { item("b\($0)", at: Double($0) * 3 + 0.5, plain, camera: "camB") }
        let bursts = regroup(slowStack() + other)
        let stack = bursts.first { $0.stack != nil }
        XCTAssertEqual(stack?.count, 6)
        XCTAssertFalse(stack?.frameIDs.contains(where: { $0.rawValue.hasPrefix("b") }) ?? true)
        // A pause of more than a minute ends a recorded set, even with the next shot number.
        let split = [item("a1", at: 0, source(1)), item("a2", at: 1, source(2)),
                     item("a3", at: 200, source(3)), item("a4", at: 201, source(4))]
        let groups = OMCameraStack.groups(split.map(ExposureBracketFrame.init(item:)))
        XCTAssertEqual(groups.map(\.frameIDs), [[id("a1"), id("a2")], [id("a3"), id("a4")]])
    }

    func testOrdinaryOMFramesAreNotCarved() {
        let burst = (0..<6).map { item("p\($0)", at: Double($0) * 0.1, plain) }
        XCTAssertTrue(OMCameraStack.groups(burst.map(ExposureBracketFrame.init(item:))).isEmpty)
        XCTAssertTrue(regroup(burst).allSatisfy { $0.stack == nil })
        XCTAssertTrue(OMCameraStack.groups([]).isEmpty)
    }

    func testSoftSourcesAreNeverSuggestedForRejectAndTheStackedPictureLeads() throws {
        // Sources focused at other depths look soft on the subject; the stacked picture is sharp.
        var analyses: [CullContentID: FrameAnalysis] = [:]
        for (name, sharpness) in [("s1", 0.05), ("s2", 0.1), ("s3", 0.6), ("s4", 0.1), ("s5", 0.05), ("r", 0.9)] {
            var a = FrameAnalysis()
            a.subjectSharpness = sharpness
            a.subjectMethod = .foregroundMask
            a.meanLuma = 0.45
            analyses[id(name)] = a
        }
        let stack = try XCTUnwrap(regroup(slowStack(), analyses: analyses, option: .keepAll).first { $0.stack != nil })
        XCTAssertEqual(stack.bestID, id("r"), "Best Photos and the row lead with the camera's stacked picture")
        for frame in stack.frameIDs {
            let suggestion = try XCTUnwrap(stack.ranks[frame]?.suggestion)
            XCTAssertEqual(suggestion.suggestedDecision, .keep, "\(frame.rawValue): \(suggestion)")
        }
    }

    // MARK: Fallback (no readable maker note)

    private func fallbackFrame(_ n: Int, distance: Double, centre: NormPoint, print: [Float]) -> FocusStackFrame {
        FocusStackFrame(id: id("f\(n)"), time: Double(n) * 0.2,
                        shot: CullShotInfo(exposureTime: 1.0 / 1000, fNumber: 6.3, iso: 800, focalLength: 400,
                                           subjectDistance: distance, pixelWidth: 6000, pixelHeight: 4000),
                        focusGrid: nil, subjectCentre: centre, featurePrint: FeaturePrintMath.quantize(print))
    }

    func testASubjectComingTowardsTheCameraIsNotAStack() {
        // Manual exposure, same lens setting, distance falling steadily: a bird flying in, not a focus bracket.
        let flyingIn = (0..<6).map { n in
            fallbackFrame(n, distance: 30 - Double(n) * 4, centre: NormPoint(x: 0.3 + 0.06 * Double(n), y: 0.5), print: [1, 0.1, 0])
        }
        XCTAssertTrue(FocusStackDetector.focusDistanceSteps(flyingIn) && FocusStackDetector.exposureIsConstant(flyingIn),
                      "the distance rule alone (before this change) called this a focus stack")
        XCTAssertNil(FocusStackDetector.detect(flyingIn), "the subject moves across the frame")
        let growing = (0..<6).map { n in
            fallbackFrame(n, distance: 30 - Double(n) * 4, centre: NormPoint(x: 0.5, y: 0.5),
                          print: n.isMultiple(of: 2) ? [1, 0.1, 0] : [0, 1, 0.2])
        }
        XCTAssertNil(FocusStackDetector.detect(growing), "the picture changes from frame to frame")
        let notAnalysed = (0..<6).map { n in
            FocusStackFrame(id: id("f\(n)"), time: Double(n) * 0.2,
                            shot: CullShotInfo(exposureTime: 1.0 / 1000, fNumber: 6.3, iso: 800, focalLength: 400,
                                               subjectDistance: 30 - Double(n) * 4),
                            focusGrid: nil, subjectCentre: nil, featurePrint: nil)
        }
        XCTAssertNil(FocusStackDetector.detect(notAnalysed), "unsure before analysis: no label")
        // Still framing with the distance stepping is still a stack.
        let still = (0..<6).map { n in
            fallbackFrame(n, distance: 0.3 + Double(n) * 0.02, centre: NormPoint(x: 0.5, y: 0.5), print: [1, 0.1, 0])
        }
        XCTAssertEqual(FocusStackDetector.detect(still)?.evidence, .metadata)
    }
}
