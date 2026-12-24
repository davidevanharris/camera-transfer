import XCTest
@testable import CameraTransfer

/// Focus brackets and in-camera focus stacks recognised from the camera's own record (OMCameraStack.swift):
/// grouping by shot number, the stacked picture joining its sources, focus-stack detection, the bracket
/// detector hook and the labels. Synthetic records only.
final class OMCameraStackTests: XCTestCase {
    private let source = { (shot: Int) in OMCaptureRecord(driveMode: [5, shot, 0x40, 0, 4, 0]) }
    private let stacked = { (images: Int) in OMCaptureRecord(driveMode: [5, images, 0x40], stackedImage: [9, images]) }
    private let plain = OMCaptureRecord(driveMode: [0, 0, 0, 0, 4, 0x21])

    private func id(_ n: Int) -> CullContentID { CullContentID(rawValue: "f\(n)") }

    private func frame(_ n: Int, _ record: OMCaptureRecord?, time: Double? = nil, exposure: Double = 1.0 / 250,
                       size: (Int, Int) = (5184, 3888)) -> FocusStackFrame {
        FocusStackFrame(id: id(n), time: time ?? Double(n) * 0.3,
                        shot: CullShotInfo(exposureTime: exposure, fNumber: 5.6, iso: 200, focalLength: 60,
                                           pixelWidth: size.0, pixelHeight: size.1, omCapture: record),
                        focusGrid: nil, subjectCentre: nil, featurePrint: nil)
    }

    // MARK: Runs

    func testSourcesThenStackedPictureAreOneSet() {
        var items: [(id: String, record: OMCaptureRecord?)] = []
        for shot in 1...5 { items.append((id: "s\(shot)", record: source(shot))) }
        items.append((id: "r", record: stacked(5)))
        XCTAssertEqual(OMCameraStack.runs(items), [OMCameraStack.Run(sources: ["s1", "s2", "s3", "s4", "s5"], result: "r")])
    }

    func testShotNumberRestartOrOrdinaryFrameEndsASet() {
        let items: [(id: String, record: OMCaptureRecord?)] = [
            ("a1", source(1)), ("a2", source(2)), ("a3", source(3)),
            ("b1", source(1)), ("b2", source(2)),
            ("x", plain),
            ("c1", source(1)), ("c2", source(2)), ("none", nil), ("c3", source(3)),
            ("d1", source(1)), ("d3", source(3))
        ]
        let runs = OMCameraStack.runs(items)
        XCTAssertEqual(runs.map(\.sources), [["a1", "a2", "a3"], ["b1", "b2"], ["c1", "c2"]],
                       "a lone frame and a gap in shot numbers do not make a set")
        XCTAssertTrue(runs.allSatisfy { $0.result == nil })
    }

    func testAStackedPictureBeforeItsSourcesStillJoins() {
        let items: [(id: String, record: OMCaptureRecord?)] = [("r", stacked(3)), ("s1", source(1)), ("s2", source(2)), ("s3", source(3))]
        XCTAssertEqual(OMCameraStack.runs(items), [OMCameraStack.Run(sources: ["s1", "s2", "s3"], result: "r")])
    }

    func testNoFramesJoinAfterTheStackedPicture() {
        let items: [(id: String, record: OMCaptureRecord?)] = [("s1", source(1)), ("s2", source(2)), ("r", stacked(2)),
                                                               ("t3", source(3)), ("t4", source(4))]
        XCTAssertEqual(OMCameraStack.runs(items).map(\.frameIDs), [["s1", "s2", "r"], ["t3", "t4"]])
    }

    func testAStackedPictureAloneOrASingleSourceIsNoSet() {
        typealias Item = (id: String, record: OMCaptureRecord?)
        let lone: [Item] = [(id: "r", record: stacked(8))]
        XCTAssertEqual(OMCameraStack.runs(lone), [])
        let single: [Item] = [(id: "s", record: source(1))]
        XCTAssertEqual(OMCameraStack.runs(single), [])
        let pair: [Item] = [(id: "s", record: source(1)), (id: "r", record: stacked(8))]
        XCTAssertEqual(OMCameraStack.runs(pair).map(\.count), [2])
        let aeOnly = OMCaptureRecord(driveMode: [5, 1, 0x01])
        let ae: [Item] = [(id: "1", record: aeOnly), (id: "2", record: aeOnly), (id: "3", record: aeOnly)]
        XCTAssertEqual(OMCameraStack.runs(ae), [])
    }

    func testTwoStackedPicturesInARowJoinOnlyTheirOwnSets() {
        typealias Item = (id: String, record: OMCaptureRecord?)
        let items: [Item] = [("a1", source(1)), ("a2", source(2)), ("ra", stacked(2)), ("rb", stacked(2)),
                             ("b1", source(1)), ("b2", source(2))]
        XCTAssertEqual(OMCameraStack.runs(items), [OMCameraStack.Run(sources: ["a1", "a2"], result: "ra"),
                                                   OMCameraStack.Run(sources: ["b1", "b2"], result: "rb")])
        XCTAssertEqual(OMCameraStack.runs([Item]()), [])
    }

    // MARK: Focus stack detection

    func testRecordedSetIsAFocusStackFromTheCamera() throws {
        // Exposure changes and no focus distance: the metadata and image rules would say no; the camera's record decides.
        var frames = (1...6).map { frame($0, source($0), exposure: 1.0 / Double(100 * $0)) }
        frames.append(frame(7, stacked(6), size: (4900, 3675)))
        let set = try XCTUnwrap(FocusStackDetector.detect(frames.shuffled()))
        XCTAssertEqual(set.evidence, .camera)
        XCTAssertEqual(set.sources, (1...6).map(id))
        XCTAssertEqual(set.result, id(7))
        XCTAssertTrue(set.resultCertain)
        XCTAssertEqual(set.groupLabel, "Focus stack · 7 frames, from the camera")
        XCTAssertEqual(set.listLabel, "Focus stack · 7, from the camera")

        // The stacked picture is the best pick, the sources are not ranked like a burst.
        let suggestions = FocusStackDecider.suggestions(set, option: .resultAndBest, bestSource: id(3))
        XCTAssertEqual(suggestions[id(7)], .best)
        XCTAssertEqual(suggestions[id(3)], .best)
        XCTAssertEqual(suggestions[id(1)], .stackExtra)
        let why = FocusStackDecider.why(for: id(7), in: set, option: .keepAll, bestSource: id(3))
        XCTAssertTrue(CullExplainer.stackExplanation(why).contains("recorded by the camera"))
    }

    func testLargestRecordedSetInABurstWins() throws {
        let frames = [frame(1, source(1)), frame(2, source(2)), frame(3, source(1)), frame(4, source(2)), frame(5, source(3))]
        let set = try XCTUnwrap(FocusStackDetector.detect(frames))
        XCTAssertEqual(set.sources, [id(3), id(4), id(5)])
        XCTAssertNil(set.result)
        XCTAssertFalse(set.resultCertain)
    }

    func testOrdinaryBurstIsNotAStack() {
        XCTAssertNil(FocusStackDetector.detect((1...5).map { frame($0, plain) }))
        XCTAssertNil(FocusStackDetector.detect((1...5).map { frame($0, nil) }))
    }

    func testTreatAsFocusStackUsesTheMarkedPicture() {
        // The stacked picture is not last in time and is not smaller: only its record says what it is.
        let frames = [frame(1, nil), frame(2, stacked(4), time: 0.1), frame(3, nil), frame(4, nil)]
        let set = FocusStackDetector.manual(frames)
        XCTAssertEqual(set.result, id(2))
        XCTAssertTrue(set.resultCertain)
        XCTAssertEqual(set.sources, [id(1), id(3), id(4)])
        XCTAssertEqual(set.evidence, .manual)
    }

    func testOtherLabelsAreUnchanged() {
        let heuristic = FocusStackSet(sources: [id(1), id(2), id(3)], result: nil, resultCertain: false, evidence: .heuristic)
        XCTAssertEqual(heuristic.groupLabel, "Looks like a focus stack · 3 frames")
        let metadata = FocusStackSet(sources: [id(1), id(2)], result: id(3), resultCertain: true, evidence: .metadata)
        XCTAssertEqual(metadata.groupLabel, "Focus stack · 3 frames")
        XCTAssertEqual(metadata.listLabel, "Focus stack · 3")
    }

    // MARK: Bracket detector hook

    func testCameraStackIDsGroupBracketFrames() {
        let t0 = Date(timeIntervalSince1970: 1_000_000)
        func bracket(_ id: String, _ seconds: Double, camera: String = "cam-a") -> BracketFrame {
            BracketFrame(id: id, captureDate: t0.addingTimeInterval(seconds), cameraKey: camera, exposureBias: 0,
                         exposureTime: 1.0 / 250, fNumber: 8, iso: 200, exposureProgram: 3)
        }
        let frames = [bracket("1", 0), bracket("2", 0.5), bracket("3", 1), bracket("r", 4),
                      bracket("o1", 0.2, camera: "cam-b"), bracket("o2", 0.7, camera: "cam-b"),
                      bracket("later", 60)]
        let records: [String: OMCaptureRecord] = ["1": source(1), "2": source(2), "3": source(3), "r": stacked(3),
                                                  "o1": source(1), "o2": source(2), "later": plain]
        let ids = OMCameraStack.cameraStackIDs(frames, records: records)
        XCTAssertEqual(Set(["1", "2", "3", "r"].compactMap { ids[$0] }).count, 1)
        XCTAssertEqual(ids["1"], ids["r"])
        XCTAssertNotNil(ids["o1"])
        XCTAssertNotEqual(ids["o1"], ids["1"], "another camera is another set")
        XCTAssertNil(ids["later"])

        let sets = BracketDetector.detect(OMCameraStack.marking(frames, records: records))
        let marked = sets.filter { $0.kind == .cameraMarkedStack }
        XCTAssertEqual(marked.map(\.frameIDs).sorted { $0.count > $1.count }, [["1", "2", "3", "r"], ["o1", "o2"]])
    }
}
