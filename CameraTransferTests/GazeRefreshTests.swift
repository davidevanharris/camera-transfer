import XCTest
@testable import CameraTransfer

final class GazeRefreshTests: XCTestCase {
    private func face(x: Double = 0.3, height: Double = 0.2) -> CullFace {
        CullFace(box: NormRect(x: x, y: 0.2, width: height * 0.8, height: height))
    }

    private func analysis(faces: [CullFace]?) -> FrameAnalysis {
        var analysis = FrameAnalysis()
        analysis.faces = faces
        analysis.faceCount = faces?.count ?? 0
        analysis.subjectSharpness = 0.7
        analysis.noiseSigma = 0.01
        analysis.meanLuma = 0.4
        return analysis
    }

    private func found(for face: CullFace, yaw: Double? = 0.1, pitch: Double? = -0.05, pupil: Double? = 0.2) -> GazeObservation {
        GazeObservation(box: face.box, yaw: yaw, pitch: pitch, pupilOffset: pupil)
    }

    // MARK: Which records need it

    func testAClearFaceWithoutGazeNeedsIt() {
        XCTAssertTrue(GazeRefresh.needsRefresh(analysis(faces: [face()])))
    }

    func testNoFacesNeedNothing() {
        XCTAssertFalse(GazeRefresh.needsRefresh(analysis(faces: nil)))
        XCTAssertFalse(GazeRefresh.needsRefresh(analysis(faces: [])))
    }

    func testATinyFaceIsNotWorthIt() {
        XCTAssertFalse(GazeRefresh.needsRefresh(analysis(faces: [face(height: BestPeople.minFaceHeight / 2)])))
    }

    func testAFaceWithAnyGazeDataIsLeftAlone() {
        var withYaw = face()
        withYaw.yaw = 0.1
        var withPitch = face()
        withPitch.pitch = 0.1
        var withPupils = face()
        withPupils.pupilOffset = 0.3
        for measured in [withYaw, withPitch, withPupils] {
            XCTAssertFalse(GazeRefresh.needsRefresh(analysis(faces: [measured])))
        }
    }

    func testOneClearFaceWithoutGazeAmongOthersIsEnough() {
        var measured = face(x: 0.1)
        measured.yaw = 0.2
        XCTAssertTrue(GazeRefresh.needsRefresh(analysis(faces: [measured, face(x: 0.6)])))
    }

    func testAFaceAlreadyLookedAtIsNotLookedAtAgain() {
        var checked = face()
        checked.gazeChecked = true
        XCTAssertFalse(GazeRefresh.needsRefresh(analysis(faces: [checked])))
    }

    func testSelectKeepsTheOrderAndOnlyTheOnesInNeed() {
        let entries: [(id: CullContentID, analysis: FrameAnalysis)] = [
            (CullContentID(rawValue: "a"), analysis(faces: [face()])),
            (CullContentID(rawValue: "b"), analysis(faces: nil)),
            (CullContentID(rawValue: "c"), analysis(faces: [face()])),
        ]
        XCTAssertEqual(GazeRefresh.select(entries).map(\.rawValue), ["a", "c"])
        XCTAssertTrue(GazeRefresh.select([]).isEmpty)
    }

    // MARK: Merge

    func testMergeChangesOnlyTheGazeFields() {
        var quality = face()
        quality.quality = 0.8
        quality.smiling = true
        quality.eyeClosed = false
        quality.eyeAspect = 0.3
        quality.sharpness = 12
        let before = analysis(faces: [quality])
        let after = GazeRefresh.merge(before, gaze: [found(for: quality)])
        // Put the gaze fields of the merged face back as they were and nothing else differs.
        var restored = after
        var faces = restored.faces ?? []
        faces[0].yaw = nil
        faces[0].pitch = nil
        faces[0].pupilOffset = nil
        faces[0].gazeChecked = nil
        restored.faces = faces
        XCTAssertEqual(restored, before)
        XCTAssertEqual(after.version, before.version, "the analysis version is not bumped")
        XCTAssertEqual(after.faces?[0].yaw, 0.1)
        XCTAssertEqual(after.faces?[0].pitch, -0.05)
        XCTAssertEqual(after.faces?[0].pupilOffset, 0.2)
        XCTAssertEqual(after.faces?[0].gazeChecked, true)
    }

    func testAMergedAnalysisNoLongerNeedsTheRefresh() {
        let source = face()
        XCTAssertFalse(GazeRefresh.needsRefresh(GazeRefresh.merge(analysis(faces: [source]), gaze: [found(for: source)])))
    }

    func testWhenVisionFindsNothingTheFaceIsStillMarkedSoItIsNotRetried() {
        let source = face()
        let after = GazeRefresh.merge(analysis(faces: [source]), gaze: [])
        XCTAssertNil(after.faces?[0].yaw)
        XCTAssertEqual(after.faces?[0].gazeChecked, true)
        XCTAssertFalse(GazeRefresh.needsRefresh(after))
    }

    func testEachSavedFaceTakesTheFaceAtItsOwnPlace() {
        let left = face(x: 0.1)
        let right = face(x: 0.6)
        let after = GazeRefresh.merge(analysis(faces: [left, right]),
                                      gaze: [found(for: right, yaw: 0.9), found(for: left, yaw: -0.4)])
        XCTAssertEqual(after.faces?[0].yaw, -0.4)
        XCTAssertEqual(after.faces?[1].yaw, 0.9)
    }

    func testAFaceFoundAwayFromEveryDetectionGetsNothing() {
        let source = face(x: 0.1)
        let elsewhere = GazeObservation(box: NormRect(x: 0.8, y: 0.7, width: 0.1, height: 0.1), yaw: 0.5, pitch: 0.5, pupilOffset: 0.5)
        let after = GazeRefresh.merge(analysis(faces: [source]), gaze: [elsewhere])
        XCTAssertNil(after.faces?[0].yaw)
    }

    func testOneDetectionIsNotGivenToTwoFaces() {
        let one = face(x: 0.30)
        let near = face(x: 0.31)
        let after = GazeRefresh.merge(analysis(faces: [one, near]), gaze: [found(for: one, yaw: 0.3)])
        let withYaw = (after.faces ?? []).filter { $0.yaw != nil }
        XCTAssertEqual(withYaw.count, 1)
    }

    func testValuesAlreadyThereAreKept() {
        var measured = face()
        measured.yaw = 0.7
        let after = GazeRefresh.merge(analysis(faces: [measured]), gaze: [found(for: measured, yaw: 0.1, pitch: 0.2, pupil: 0.3)])
        XCTAssertEqual(after.faces?[0].yaw, 0.7)
        XCTAssertEqual(after.faces?[0].pitch, 0.2, "a missing value is filled in")
    }

    func testNoFacesMeansNoChange() {
        let before = analysis(faces: nil)
        XCTAssertEqual(GazeRefresh.merge(before, gaze: [GazeObservation(box: .centre, yaw: 1, pitch: 1, pupilOffset: 1)]), before)
    }

    func testTheRefreshedGazeCountsForLookingAtTheCamera() {
        let source = face()
        XCTAssertNil(LookingAtCamera.photoScore([source]))
        let after = GazeRefresh.merge(analysis(faces: [source]), gaze: [found(for: source, yaw: 0, pitch: 0, pupil: 0)])
        XCTAssertNotNil(LookingAtCamera.photoScore(after.faces ?? []))
    }

    // MARK: Saved analyses

    func testAnAnalysisSavedBeforeTheMarkExistedStillReads() throws {
        let data = try JSONEncoder().encode(analysis(faces: [face()]))
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        var faces = try XCTUnwrap(object["faces"] as? [[String: Any]])
        faces[0].removeValue(forKey: "gazeChecked")
        object["faces"] = faces
        let old = try JSONSerialization.data(withJSONObject: object)
        let decoded = try JSONDecoder().decode(FrameAnalysis.self, from: old)
        XCTAssertNil(decoded.faces?[0].gazeChecked)
        XCTAssertEqual(decoded.version, FrameAnalysis.currentVersion)
    }

    func testTheMarkIsSavedWithTheAnalysis() throws {
        let source = face()
        let merged = GazeRefresh.merge(analysis(faces: [source]), gaze: [found(for: source)])
        let decoded = try JSONDecoder().decode(FrameAnalysis.self, from: JSONEncoder().encode(merged))
        XCTAssertEqual(decoded, merged)
    }

    func testTheProgressLine() {
        XCTAssertEqual(GazeRefresh.progressLine(photos: 1_240), "Checking faces in 1,240 photos")
        XCTAssertEqual(GazeRefresh.progressLine(photos: 1), "Checking faces in 1 photo")
    }
}
