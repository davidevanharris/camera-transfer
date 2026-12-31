import XCTest
@testable import CameraTransfer

/// Burst Review's subject box: drawn only from a stored region, and placed on the photo correctly at Fit and zoomed.
final class SpeciesRegionTests: XCTestCase {

    private func analysis(_ box: NormRect, method: SubjectMethod = .foregroundMask) -> FrameAnalysis {
        var analysis = FrameAnalysis()
        analysis.subjectBox = box
        analysis.subjectMethod = method
        return analysis
    }

    private func evidence(name: String?, common: String?) -> SpeciesEvidence {
        SpeciesEvidence(embedding: Data(), rank: nil, name: name, probability: 0.6, speciesProbability: nil,
                        model: "synthetic", text: nil, common: common)
    }

    func testNothingIsDrawnWithoutAStoredRegion() {
        let line = "Probably a bird of the family Testidae"
        // No analysis, the centre fallback, a whole-frame box: nothing.
        XCTAssertNil(SpeciesRegionRule.box(analysis: nil, guessLine: line, evidence: nil, kind: .animal))
        XCTAssertNil(SpeciesRegionRule.box(analysis: analysis(.centre, method: .centre), guessLine: line, evidence: nil, kind: .animal))
        XCTAssertNil(SpeciesRegionRule.box(analysis: analysis(NormRect(x: 0, y: 0, width: 1, height: 1)), guessLine: line,
                                           evidence: nil, kind: .animal))
        XCTAssertNil(SpeciesRegionRule.box(analysis: analysis(NormRect(x: 0.2, y: 0.2, width: 0, height: 0.3)), guessLine: line,
                                           evidence: nil, kind: .animal))
    }

    func testNothingIsDrawnWithoutAGuess() {
        let stored = analysis(NormRect(x: 0.1, y: 0.2, width: 0.3, height: 0.4))
        XCTAssertNil(SpeciesRegionRule.box(analysis: stored, guessLine: nil, evidence: nil, kind: nil))
        XCTAssertNil(SpeciesRegionRule.box(analysis: stored, guessLine: nil, evidence: nil, kind: .landscape))
        XCTAssertNil(SpeciesRegionRule.box(analysis: stored, guessLine: nil, evidence: nil, kind: .person), "people get no box")
    }

    func testLabelIsTheShortNameAndVoiceOverTheFullLine() {
        let stored = analysis(NormRect(x: 0.1, y: 0.2, width: 0.3, height: 0.4), method: .detector)
        let line = "Possibly a plant of the genus Testia"
        let box = SpeciesRegionRule.box(analysis: stored, guessLine: line, evidence: evidence(name: "Testia", common: ""), kind: .plant)
        XCTAssertEqual(box?.rect, NormRect(x: 0.1, y: 0.2, width: 0.3, height: 0.4))
        XCTAssertEqual(box?.label, "Testia")
        XCTAssertEqual(box?.spoken, "Region identified as: " + line)
        let common = SpeciesRegionRule.box(analysis: stored, guessLine: "Probably a synthetic finch",
                                           evidence: evidence(name: "Testus testus", common: "Synthetic Finch"), kind: .animal)
        XCTAssertEqual(common?.label, "Synthetic Finch")
        // A kind guess alone (no species line): the kind's word.
        XCTAssertEqual(SpeciesRegionRule.box(analysis: stored, guessLine: nil, evidence: nil, kind: .animal)?.label, "Animal")
        // Evidence is not used when the review shows no line for it.
        XCTAssertEqual(SpeciesRegionRule.box(analysis: stored, guessLine: nil, evidence: evidence(name: "Testia", common: nil),
                                             kind: .plant)?.label, "Plant")
    }

    func testABoxPastTheEdgeIsClampedToThePhoto() {
        let stored = analysis(NormRect(x: 0.8, y: -0.05, width: 0.4, height: 0.3))
        let box = SpeciesRegionRule.box(analysis: stored, guessLine: nil, evidence: nil, kind: .animal)
        XCTAssertEqual(box?.rect.x ?? 0, 0.8, accuracy: 1e-9)
        XCTAssertEqual(box?.rect.y ?? 1, 0, accuracy: 1e-9)
        XCTAssertEqual(box?.rect.width ?? 0, 0.2, accuracy: 1e-9)
    }

    func testBoxLandsOnThePhotoAtFit() {
        // A 6000 × 4000 photo fitted into a 1000 × 1000 pane: 0.1666… points per pixel, 1000 × 666.7 points,
        // centred with 166.7 points above and below.
        let image = CGSize(width: 6000, height: 4000)
        let viewport = CGSize(width: 1000, height: 1000)
        let scale = ZoomMath.fitScale(image: image, viewport: viewport)
        let offset = ZoomMath.contentOffset(centre: CGPoint(x: 0.5, y: 0.5), scale: scale, image: image, viewport: viewport)
        let rect = SpeciesRegionGeometry.viewportRect(NormRect(x: 0.5, y: 0.25, width: 0.25, height: 0.5),
                                                      imagePixels: image, zoomScale: scale, contentOffset: offset)
        let photoTop = (1000 - 4000 * scale) / 2
        XCTAssertEqual(rect.minX, 500, accuracy: 0.01)
        XCTAssertEqual(rect.width, 250, accuracy: 0.01)
        XCTAssertEqual(rect.minY, photoTop + 0.25 * 4000 * scale, accuracy: 0.01)
        XCTAssertEqual(rect.height, 0.5 * 4000 * scale, accuracy: 0.01)
        // The whole photo maps to the fitted picture exactly.
        let whole = SpeciesRegionGeometry.viewportRect(NormRect(x: 0, y: 0, width: 1, height: 1), imagePixels: image,
                                                       zoomScale: scale, contentOffset: offset)
        XCTAssertEqual(whole.minX, 0, accuracy: 0.01)
        XCTAssertEqual(whole.minY, photoTop, accuracy: 0.01)
        XCTAssertEqual(whole.maxY, 1000 - photoTop, accuracy: 0.01)
    }

    func testBoxFollowsZoomAndPan() {
        // 100% zoom centred on the box's middle: the box is centred in the pane at its pixel size.
        let image = CGSize(width: 6000, height: 4000)
        let viewport = CGSize(width: 800, height: 600)
        let norm = NormRect(x: 0.4, y: 0.4, width: 0.05, height: 0.05)
        let offset = ZoomMath.contentOffset(centre: CGPoint(x: norm.midX, y: norm.midY), scale: 1, image: image, viewport: viewport)
        let rect = SpeciesRegionGeometry.viewportRect(norm, imagePixels: image, zoomScale: 1, contentOffset: offset)
        XCTAssertEqual(rect.midX, 400, accuracy: 0.01)
        XCTAssertEqual(rect.midY, 300, accuracy: 0.01)
        XCTAssertEqual(rect.width, 300, accuracy: 0.01)
        XCTAssertEqual(rect.height, 200, accuracy: 0.01)
        // Panned 50 points right: the box moves 50 points left.
        let panned = SpeciesRegionGeometry.viewportRect(norm, imagePixels: image, zoomScale: 1,
                                                        contentOffset: CGPoint(x: offset.x + 50, y: offset.y))
        XCTAssertEqual(panned.midX, 350, accuracy: 0.01)
        // Portrait pane (turned): same rule, the box keeps its place on the photo.
        let tall = CGSize(width: 600, height: 900)
        let fit = ZoomMath.fitScale(image: image, viewport: tall)
        let tallOffset = ZoomMath.contentOffset(centre: CGPoint(x: 0.5, y: 0.5), scale: fit, image: image, viewport: tall)
        let tallRect = SpeciesRegionGeometry.viewportRect(norm, imagePixels: image, zoomScale: fit, contentOffset: tallOffset)
        XCTAssertEqual(tallRect.minX, 0.4 * 600, accuracy: 0.01)
        XCTAssertEqual(tallRect.minY, (900 - 4000 * fit) / 2 + 0.4 * 4000 * fit, accuracy: 0.01)
    }

    func testLabelGoesAboveTheBoxOrInsideAtTheTop() {
        let size = CGSize(width: 80, height: 18)
        XCTAssertEqual(SpeciesRegionGeometry.labelOrigin(box: CGRect(x: 10, y: 100, width: 50, height: 50), labelSize: size),
                       CGPoint(x: 10, y: 78))
        XCTAssertEqual(SpeciesRegionGeometry.labelOrigin(box: CGRect(x: 10, y: 5, width: 50, height: 50), labelSize: size),
                       CGPoint(x: 10, y: 9))
    }
}
