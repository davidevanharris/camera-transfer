import XCTest
import ImageIO
@testable import CameraTransfer

/// Exposure brackets as their own group: detection (and what is not a bracket), carving out of bursts,
/// the regrouper, metadata parsing, wording, and old saved data still loading. Synthetic values only.
final class ExposureBracketGroupsTests: XCTestCase {
    private let t0 = 1_780_000_000.0

    private func id(_ n: Int) -> CullContentID { CullContentID(rawValue: "f\(String(format: "%03d", n))") }

    /// Frames `n...` at `spacing` seconds, one per bias value (aperture priority).
    private func frames(_ biases: [Double], from start: Int = 0, at time: Double? = nil, spacing: Double = 0.1,
                        focal: Double = 50, camera: String = "camA") -> [ExposureBracketFrame] {
        let base = time ?? t0
        return biases.enumerated().map { index, bias -> ExposureBracketFrame in
            var shot = CullShotInfo()
            shot.exposureBias = bias
            shot.exposureProgram = 3
            shot.exposureTime = 1.0 / 500
            shot.fNumber = 8
            shot.iso = 200
            shot.focalLength = focal
            return ExposureBracketFrame(id: id(start + index), cameraKey: camera,
                                        time: base + Double(index) * spacing, shot: shot)
        }
    }

    // MARK: Detection

    func testThreeFrameBracketIsFound() throws {
        let sets = ExposureBracketGrouper.sets(frames([0, -1, 1]))
        XCTAssertEqual(sets.count, 1)
        XCTAssertEqual(sets.first?.frameIDs, [id(0), id(1), id(2)])
        XCTAssertEqual(try XCTUnwrap(sets.first?.evStep), 1, accuracy: 0.001)
    }

    func testFiveFrameThirdStopBracketIsFound() throws {
        let sets = ExposureBracketGrouper.sets(frames([0, -0.7, 0.7, -1.3, 1.3]))
        XCTAssertEqual(sets.count, 1)
        XCTAssertEqual(sets.first?.frameIDs.count, 5)
        XCTAssertEqual(try XCTUnwrap(sets.first?.evStep), 0.65, accuracy: 0.06)
    }

    func testCompensationChangedMidBurstIsNotABracket() {
        XCTAssertTrue(ExposureBracketGrouper.sets(frames([0, 0, 0, 0.7, 0.7, 0.7, 0.7])).isEmpty)
        XCTAssertTrue(ExposureBracketGrouper.sets(frames([-0.3, -0.3, 0, 0, 0])).isEmpty)
    }

    func testDialTurnedDuringABurstIsNotABracket() {
        // Even steps of 0.3 EV, but part of a longer burst: frames right before and after.
        XCTAssertTrue(ExposureBracketGrouper.sets(frames([0, 0, 0, 0.3, 0.7, 1.0, 1.0, 1.0])).isEmpty)
        XCTAssertTrue(ExposureBracketGrouper.sets(frames([0, 0.3, 0.7, 1.0, 1.0])).isEmpty)
    }

    func testSlowSuccessionIsNotABracket() {
        XCTAssertTrue(ExposureBracketGrouper.sets(frames([0, -1, 1], spacing: 2.5)).isEmpty)
    }

    func testEvenCountIsNotABracket() {
        XCTAssertTrue(ExposureBracketGrouper.sets(frames([0, -1, 1, 2])).isEmpty)
    }

    func testUnevenStepsAreNotABracket() {
        XCTAssertTrue(ExposureBracketGrouper.sets(frames([0, -0.3, 1.7])).isEmpty)
    }

    func testZoomChangeIsNotABracket() {
        var list = frames([0, -1, 1])
        var shot = list[2].shot
        shot?.focalLength = 120
        list[2] = ExposureBracketFrame(id: list[2].id, cameraKey: list[2].cameraKey, time: list[2].time, shot: shot)
        XCTAssertTrue(ExposureBracketGrouper.sets(list).isEmpty)
    }

    func testContinuousBracketingGivesOneGroupPerBracket() {
        let sets = ExposureBracketGrouper.sets(frames([0, -1, 1, 0, -1, 1]))
        XCTAssertEqual(sets.map(\.frameIDs), [[id(0), id(1), id(2)], [id(3), id(4), id(5)]])
    }

    func testSeparateBracketsSecondsApartAreBothFound() {
        let list = frames([0, -1, 1]) + frames([0, -2, 2], from: 3, at: t0 + 30)
        XCTAssertEqual(ExposureBracketGrouper.sets(list).count, 2)
    }

    func testFramesOfAnotherCameraDoNotBreakIsolation() {
        let list = frames([0, -1, 1]) + frames([0], from: 9, at: t0 + 0.35, camera: "camB")
        XCTAssertEqual(ExposureBracketGrouper.sets(list).count, 1)
    }

    func testManualModeBracketFromShutterSteps() {
        let shutters = [1.0 / 250, 1.0 / 500, 1.0 / 125]
        let list = shutters.enumerated().map { index, time -> ExposureBracketFrame in
            var shot = CullShotInfo()
            shot.exposureProgram = 1
            shot.exposureTime = time
            shot.fNumber = 8
            shot.iso = 100
            return ExposureBracketFrame(id: id(index), cameraKey: "camA", time: t0 + Double(index) * 0.2, shot: shot)
        }
        XCTAssertEqual(ExposureBracketGrouper.sets(list).first?.frameIDs.count, 3)
    }

    /// Aperture priority with a constant bias: only shutter speeds, at 0.2 s.
    private func shutterFrames(_ shutters: [Double], bias: Double? = 0, program: Int = 3) -> [ExposureBracketFrame] {
        shutters.enumerated().map { index, time -> ExposureBracketFrame in
            var shot = CullShotInfo()
            shot.exposureProgram = program
            shot.exposureBias = bias
            shot.exposureTime = time
            shot.fNumber = 8
            shot.iso = 200
            return ExposureBracketFrame(id: id(index), cameraKey: "camA", time: t0 + Double(index) * 0.2, shot: shot)
        }
    }

    func testShutterStepsInAutomaticModeOutOfCameraOrderAreNotABracket() {
        // Getting steadily brighter (light changing during a burst), not base, darker, brighter.
        XCTAssertTrue(ExposureBracketGrouper.sets(shutterFrames([1.0 / 500, 1.0 / 250, 1.0 / 125])).isEmpty)
        // Base first but brighter second.
        XCTAssertTrue(ExposureBracketGrouper.sets(shutterFrames([1.0 / 250, 1.0 / 125, 1.0 / 500])).isEmpty)
        // Uneven around the base.
        XCTAssertTrue(ExposureBracketGrouper.sets(shutterFrames([1.0 / 250, 1.0 / 500, 1.0 / 60])).isEmpty)
        // Same exposure throughout.
        XCTAssertTrue(ExposureBracketGrouper.sets(shutterFrames([1.0 / 250, 1.0 / 250, 1.0 / 250])).isEmpty)
    }

    func testBracketFoundFromShutterStepsWhenBiasDoesNotStep() throws {
        // A camera that writes only the dial's compensation (+0.3) in ExposureBiasValue: the bracket shows in
        // the shutter speeds, in the documented order (base, darker, brighter).
        let sets = ExposureBracketGrouper.sets(shutterFrames([1.0 / 250, 1.0 / 500, 1.0 / 125], bias: 0.3))
        XCTAssertEqual(sets.first?.frameIDs, [id(0), id(1), id(2)])
        XCTAssertEqual(try XCTUnwrap(sets.first?.evStep), 1, accuracy: 0.01)
    }

    func testFiveFrameSettingsBracketInEitherCameraOrder() {
        let b = 1.0 / 250
        // Base, darker, brighter, darker, brighter.
        XCTAssertEqual(ExposureBracketGrouper.sets(shutterFrames([b, b / 2, b * 2, b / 4, b * 4])).first?.frameIDs.count, 5)
        // Base, the darker frames, then the brighter ones.
        XCTAssertEqual(ExposureBracketGrouper.sets(shutterFrames([b, b / 2, b / 4, b * 2, b * 4])).first?.frameIDs.count, 5)
    }

    func testSettingsFallbackIgnoresManualAndUnknownModes() {
        // Unknown mode: no fallback. Manual mode uses the detector's own settings path (covered above).
        XCTAssertTrue(ExposureBracketGrouper.settingsBrackets(shutterFrames([1.0 / 250, 1.0 / 500, 1.0 / 125], program: 0)).isEmpty)
        XCTAssertTrue(ExposureBracketGrouper.settingsBrackets(shutterFrames([1.0 / 250, 1.0 / 500, 1.0 / 125], program: 1)).isEmpty)
    }

    func testCameraOrderStepRejectsDamagedValues() {
        let date = Date(timeIntervalSince1970: t0)
        let zero = (0..<3).map { BracketFrame(id: "z\($0)", captureDate: date, cameraKey: "camA", exposureTime: 0) }
        XCTAssertNil(ExposureBracketGrouper.cameraOrderStep(zero))
        XCTAssertNil(ExposureBracketGrouper.cameraOrderStep([]))
        let mixedBias = [0.0, 1, 0].enumerated().map {
            BracketFrame(id: "m\($0.offset)", captureDate: date, cameraKey: "camA", exposureBias: $0.element,
                         exposureTime: [1.0 / 250, 1.0 / 500, 1.0 / 125][$0.offset])
        }
        XCTAssertNil(ExposureBracketGrouper.cameraOrderStep(mixedBias))
    }

    func testCameraOrderBiasBracketWithCompensation() throws {
        // Compensation +0.7 with a 1 EV bracket: 0.7, -0.3, 1.7 (the bracket is applied around the dial's value).
        let sets = ExposureBracketGrouper.sets(frames([0.7, -0.3, 1.7]))
        XCTAssertEqual(sets.first?.frameIDs.count, 3)
        XCTAssertEqual(try XCTUnwrap(sets.first?.evStep), 1, accuracy: 0.001)
    }

    func testFiveFrameDarkerFirstBiasBracket() {
        XCTAssertEqual(ExposureBracketGrouper.sets(frames([0, -0.3, -0.7, 0.3, 0.7])).first?.frameIDs.count, 5)
    }

    func testNoExposureDataNoBracket() {
        let list = (0..<3).map { ExposureBracketFrame(id: id($0), cameraKey: "camA", time: t0 + Double($0) * 0.1, shot: nil) }
        XCTAssertTrue(ExposureBracketGrouper.sets(list).isEmpty)
        XCTAssertTrue(ExposureBracketGrouper.sets([]).isEmpty)
    }

    // MARK: Carving

    func testBracketIsCarvedOutOfABurst() {
        let ids = (0..<6).map(id)
        let burst = Burst(frameIDs: ids, startTime: t0, cameraKey: "camA")
        let set = ExposureBracketSet(frameIDs: [ids[2], ids[3], ids[4]], evStep: 1)
        let times = Dictionary(uniqueKeysWithValues: ids.enumerated().map { ($1, t0 + Double($0)) })
        let carved = ExposureBracketGrouper.carve([burst], sets: [set], startTimes: times)
        XCTAssertEqual(carved.bursts.map(\.frameIDs), [[ids[0], ids[1]], [ids[2], ids[3], ids[4]], [ids[5]]])
        XCTAssertEqual(carved.bracketIDs.keys.sorted(), [ids[2]])
        XCTAssertEqual(carved.bursts[1].startTime, t0 + 2)
        XCTAssertEqual(carved.bursts[0].startTime, t0)
    }

    func testBracketSplitAcrossTwoBurstsIsJoined() {
        let ids = (0..<4).map(id)
        let bursts = [Burst(frameIDs: [ids[0], ids[1]], startTime: t0, cameraKey: "camA"),
                      Burst(frameIDs: [ids[2], ids[3]], startTime: t0 + 2, cameraKey: "camA")]
        let set = ExposureBracketSet(frameIDs: [ids[1], ids[2], ids[3]], evStep: 1)
        let carved = ExposureBracketGrouper.carve(bursts, sets: [set], startTimes: [:])
        XCTAssertEqual(carved.bursts.map(\.frameIDs), [[ids[0]], [ids[1], ids[2], ids[3]]])
        XCTAssertEqual(carved.bursts.reduce(0) { $0 + $1.count }, 4)
    }

    func testCarvingWithoutBracketsChangesNothing() {
        let bursts = [Burst(frameIDs: [id(0), id(1)], startTime: t0, cameraKey: "camA")]
        XCTAssertEqual(ExposureBracketGrouper.carve(bursts, sets: [], startTimes: [:]).bursts, bursts)
        let stray = ExposureBracketSet(frameIDs: [id(7), id(8), id(9)], evStep: 1)
        XCTAssertEqual(ExposureBracketGrouper.carve(bursts, sets: [stray], startTimes: [:]).bursts, bursts)
    }

    // MARK: Regrouper

    private func items(_ biases: [Double]) -> [CullItem] {
        frames(biases).map { frame in
            CullItem(id: frame.id, name: frame.id.rawValue, assetIdentifier: frame.id.rawValue,
                     captureDate: Date(timeIntervalSince1970: frame.time ?? 0), cameraKey: frame.cameraKey, shot: frame.shot)
        }
    }

    private func regroup(_ items: [CullItem], edits: BurstEdits = BurstEdits(),
                         option: FocusStackOption = .resultAndBest) -> [CullBurstState] {
        CullRegrouper.compute(CullRegroupInput(items: items, analyses: [:], failed: [], burstEdits: edits,
                                               config: CullConfig(), taste: nil, defaultStackOption: option))
    }

    func testRegrouperMarksABracketGroup() throws {
        let bursts = regroup(items([0, -1, 1]))
        let bracket = try XCTUnwrap(bursts.first { $0.stack != nil })
        XCTAssertEqual(bracket.count, 3)
        XCTAssertEqual(bracket.stack?.isExposureBracket, true)
        XCTAssertNil(bracket.stack?.result)
        XCTAssertEqual(bursts.reduce(0) { $0 + $1.count }, 3)
    }

    func testTreatAsNormalBurstWins() {
        let list = items([0, -1, 1])
        var edits = BurstEdits()
        edits.setStack(false, for: list[0].id)
        XCTAssertTrue(regroup(list, edits: edits).allSatisfy { $0.stack == nil })
    }

    func testOrdinaryBurstIsNotABracketInTheRegrouper() {
        XCTAssertTrue(regroup(items([0, 0, 0.7, 0.7, 0.7])).allSatisfy { $0.stack == nil })
    }

    func testBracketsDefaultToKeepAll() {
        let set = ExposureBracketGrouper.stackSet(ExposureBracketSet(frameIDs: [id(0), id(1), id(2)], evStep: 1))
        XCTAssertEqual(FocusStackOption.automatic(for: set, preference: .resultAndBest), .keepAll)
        let focus = FocusStackSet(sources: [id(0), id(1)], result: nil, resultCertain: false, evidence: .metadata)
        XCTAssertEqual(FocusStackOption.automatic(for: focus, preference: .resultAndBest), .resultAndBest)
        XCTAssertEqual(FocusStackOption.automatic(for: nil, preference: .keepAll), .keepAll)
    }

    func testKeepAllKeepsTheDarkAndBrightFrames() {
        let set = ExposureBracketGrouper.stackSet(ExposureBracketSet(frameIDs: [id(0), id(1), id(2)], evStep: 1))
        let all = FocusStackDecider.suggestions(set, option: .keepAll, bestSource: id(0))
        XCTAssertEqual(all[id(0)], .best)
        XCTAssertEqual(all[id(1)], .keep)
        XCTAssertEqual(all[id(2)], .keep)
        let one = FocusStackDecider.suggestions(set, option: .resultAndBest, bestSource: id(0))
        XCTAssertEqual(one[id(1)], .stackExtra)
        let why = FocusStackDecider.why(for: id(1), in: set, option: .keepAll, bestSource: id(0))
        XCTAssertTrue(why.isExposureBracket)
        XCTAssertEqual(why.evStep, 1)
    }

    // MARK: Metadata

    func testExposureBiasAndProgramAreRead() throws {
        let properties: [CFString: Any] = [
            kCGImagePropertyExifDictionary: [
                kCGImagePropertyExifDateTimeOriginal: "2026:12:01 10:00:01",
                kCGImagePropertyExifExposureBiasValue: NSNumber(value: -0.7),
                kCGImagePropertyExifExposureProgram: NSNumber(value: 3)
            ] as [CFString: Any]
        ]
        let shot = try XCTUnwrap(CullMetadataReader.metadata(from: properties).shot)
        XCTAssertEqual(try XCTUnwrap(shot.exposureBias), -0.7, accuracy: 0.0001)
        XCTAssertEqual(shot.exposureProgram, 3)
    }

    func testDamagedExposureValuesAreDropped() {
        let properties: [CFString: Any] = [
            kCGImagePropertyExifDictionary: [
                kCGImagePropertyExifExposureBiasValue: NSNumber(value: 9999.0),
                kCGImagePropertyExifExposureProgram: NSNumber(value: 77)
            ] as [CFString: Any]
        ]
        let shot = CullMetadataReader.metadata(from: properties).shot
        XCTAssertNil(shot?.exposureBias)
        XCTAssertNil(shot?.exposureProgram)
    }

    // MARK: Old saved data

    func testOldMetadataCacheEntryStillDecodes() throws {
        let json = #"{"version":3,"hasSubsecond":true,"cameraModel":"Model","shot":{"exposureTime":0.002,"fNumber":8,"iso":200}}"#
        let decoded = try JSONDecoder().decode(CullCaptureMetadata.self, from: Data(json.utf8))
        XCTAssertEqual(decoded.shot?.iso, 200)
        XCTAssertNil(decoded.shot?.exposureBias)
        XCTAssertNil(decoded.shot?.exposureProgram)
        XCTAssertFalse(decoded.isCurrent, "read again once to pick up the exposure bias")
        let cache = try JSONDecoder().decode([String: CullCaptureMetadata].self, from: Data(#"{"k":\#(json)}"#.utf8))
        XCTAssertEqual(cache["k"]?.cameraModel, "Model")
    }

    func testNewMetadataRoundTrips() throws {
        var shot = CullShotInfo()
        shot.exposureBias = 1.3
        shot.exposureProgram = 2
        var metadata = CullCaptureMetadata()
        metadata.shot = shot
        let decoded = try JSONDecoder().decode(CullCaptureMetadata.self, from: JSONEncoder().encode(metadata))
        XCTAssertEqual(decoded, metadata)
        XCTAssertTrue(decoded.isCurrent)
    }

    func testOldBurstEditsStillDecode() throws {
        let json = #"{"joinBefore":[],"breakBefore":[],"forceStack":[],"forceNormal":[{"rawValue":"f001"}],"stackOptions":[]}"#
        let edits = try JSONDecoder().decode(BurstEdits.self, from: Data(json.utf8))
        XCTAssertTrue(edits.forceNormal.contains(id(1)))
    }

    // MARK: Wording

    func testWording() {
        XCTAssertEqual(CaptureGroupWording.ev(1), "1 EV")
        XCTAssertEqual(CaptureGroupWording.ev(0.33), "0.3 EV")
        XCTAssertEqual(CaptureGroupWording.ev(0.67), "0.7 EV")
        XCTAssertEqual(CaptureGroupWording.ev(2.0), "2 EV")
        let set = ExposureBracketGrouper.stackSet(ExposureBracketSet(frameIDs: [id(0), id(1), id(2)], evStep: 1))
        XCTAssertEqual(CaptureGroupWording.groupLabel(set), "Exposure bracket · 3 frames")
        XCTAssertEqual(CaptureGroupWording.listLabel(set), "Exposure bracket · 3")
        XCTAssertEqual(CaptureGroupWording.barLabel(set), "Exposure bracket (3 frames, 1 EV steps)")
        XCTAssertEqual(CaptureGroupWording.title(set), "Exposure bracket")
        XCTAssertNil(CaptureGroupWording.title(nil))
        XCTAssertEqual(FocusStackOption.resultAndBest.menuLabel(for: set), "Keep best frame only")
        XCTAssertEqual(FocusStackOption.keepAll.menuLabel(for: set), "Keep all frames")
        XCTAssertEqual(FocusStackOption.resultAndBest.menuLabel(for: nil), FocusStackOption.resultAndBest.label)
        let focus = FocusStackSet(sources: [id(0), id(1), id(2)], result: nil, resultCertain: false, evidence: .heuristic)
        // Found from the pictures alone (heuristic): a guess, so it says "Looks like", as its bar does.
        XCTAssertEqual(CaptureGroupWording.groupLabel(focus), "Looks like a focus stack · 3 frames")
        XCTAssertEqual(CaptureGroupWording.barLabel(focus), "Looks like a focus stack (3 frames)")
        let why = FocusStackDecider.why(for: id(0), in: set, option: .keepAll, bestSource: id(0))
        XCTAssertEqual(CaptureGroupWording.bracketExplanation(why),
                       "Best frame of an exposure bracket of 3 frames (exposures 1 EV apart, from the metadata). All its frames are kept, so they can be merged later.")
        XCTAssertNil(CaptureGroupWording.bracketExplanation(FocusStackDecider.why(for: id(0), in: focus, option: .keepAll, bestSource: nil)))
    }

    func testKeepOneWordingForBrackets() {
        let set = ExposureBracketGrouper.stackSet(ExposureBracketSet(frameIDs: [id(0), id(1), id(2)], evStep: nil))
        let other = FocusStackDecider.why(for: id(1), in: set, option: .resultAndBest, bestSource: id(0))
        XCTAssertEqual(CaptureGroupWording.suggestionLabel(.stackExtra, stack: other), "Other bracket frame")
        XCTAssertEqual(CaptureGroupWording.suggestionLabel(.keep, stack: other), CullSuggestion.keep.label)
        XCTAssertEqual(CaptureGroupWording.bracketRejectReason(other), "Other frame of an exposure bracket (only the best frame is kept).")
        XCTAssertEqual(CaptureGroupWording.bracketExplanation(other),
                       "Frame of an exposure bracket of 3 frames (different exposures, from the metadata). Only the best frame is kept.")
        XCTAssertEqual(CaptureGroupWording.barLabel(set), "Exposure bracket (3 frames)")

        let focus = FocusStackSet(sources: [id(0), id(1), id(2)], result: nil, resultCertain: false, evidence: .metadata)
        let focusOther = FocusStackDecider.why(for: id(1), in: focus, option: .resultAndBest, bestSource: id(0))
        XCTAssertEqual(CaptureGroupWording.suggestionLabel(.stackExtra, stack: focusOther), "Other stack frame")
        XCTAssertNil(CaptureGroupWording.bracketRejectReason(focusOther))
        XCTAssertNil(CaptureGroupWording.bracketRejectReason(nil))

        var rank = FrameRank(score: 0, relativeSharpness: 0, sharpnessRank: 2, suggestion: .stackExtra)
        rank.why.stack = other
        XCTAssertEqual(rank.suggestionLabel, "Other bracket frame")
        XCTAssertEqual(CullExplainer.stackExplanation(other), CaptureGroupWording.bracketExplanation(other))
    }
}
