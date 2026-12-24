import XCTest
import CoreGraphics
@testable import CameraTransfer

/// A blurred frame must not outrank a sharp one within a burst. The owner's case: a bird that moved (eye,
/// beak and feathers smeared) in front of crisp pale sticks was the pick, and the frame with a crisp bird
/// in front of blurred sticks was "Soft, head / eye region 46% of the pick". Generated images and
/// hand-made analyses only.
final class BurstPickSharpnessTests: XCTestCase {
    private let config = CullConfig()

    private func id(_ n: Int) -> CullContentID { CullContentID(rawValue: "f\(n)") }

    // MARK: Generated frames

    /// 320 × 240 frame: the subject (low-contrast "feathers") fills the lower half, high-contrast pale
    /// "sticks" fill the upper half. Either part can be blurred (horizontal box blur, like motion).
    private func frame(subjectBlur: Int, backgroundBlur: Int) -> LumaImage {
        let width = 320, height = 240
        var rng = CullTestSupport.LCG(state: 11)
        var subject = LumaImage(width: width, height: height, fill: 0.45)
        var sticks = LumaImage(width: width, height: height, fill: 0.15)
        // Feathers: overlapping low-contrast discs (structure at several scales) and fine grain.
        for _ in 0..<500 {
            let cx = Int(rng.next() * Double(width)), cy = height / 2 + Int(rng.next() * Double(height / 2))
            let r = 3 + Int(rng.next() * 14), value = Float(0.38 + 0.14 * rng.next())
            for y in max(0, cy - r)..<min(height, cy + r + 1) {
                for x in max(0, cx - r)..<min(width, cx + r + 1) where (x - cx) * (x - cx) + (y - cy) * (y - cy) < r * r {
                    subject[x, y] = value
                }
            }
        }
        for y in 0..<height {
            for x in 0..<width {
                subject[x, y] += Float(0.03 * (rng.next() - 0.5))
                // Pale sticks, 14 px wide, every 40 px, with bark grain.
                if (x + y / 3) % 40 < 14 { sticks[x, y] = Float(0.85 + 0.1 * (rng.next() - 0.5)) }
            }
        }
        if subjectBlur > 0 { subject = CullTestSupport.boxBlur(subject, radius: subjectBlur, vertical: false) }
        if backgroundBlur > 0 { sticks = CullTestSupport.boxBlur(sticks, radius: backgroundBlur) }
        var out = LumaImage(width: width, height: height)
        for y in 0..<height {
            for x in 0..<width { out[x, y] = y >= height / 2 ? subject[x, y] : sticks[x, y] }
        }
        return out
    }

    private func cgImage(_ luma: LumaImage) -> CGImage {
        let bytes = luma.pixels.map { UInt8(max(0, min(255, $0 * 255 + 0.5))) }
        let provider = CGDataProvider(data: Data(bytes) as CFData)!
        return CGImage(width: luma.width, height: luma.height, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: luma.width,
                       space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)!
    }

    /// The subject: the lower half of the frame (what a foreground outline gives).
    private let subjectMask = SubjectMask.box(NormRect(x: 0, y: 0.5, width: 1, height: 0.5))
    /// A head box straddling the subject's top edge: half sticks, half subject.
    private let headBox = NormRect(x: 0.3, y: 0.3, width: 0.4, height: 0.4)

    func testUnmaskedHeadBoxScoresBackgroundSticksAsDetail() throws {
        // The cause, kept as a record: measured over the whole box, sharp sticks behind a blurred subject
        // beat a sharp subject in front of blurred sticks.
        let sharpSubject = cgImage(frame(subjectBlur: 0, backgroundBlur: 4))
        let movedSubject = cgImage(frame(subjectBlur: 4, backgroundBlur: 0))
        let a = try XCTUnwrap(VisionFrameAnalyzer.regionMeasure(sharpSubject, region: headBox, mask: nil, maxLongEdge: 2048))
        let b = try XCTUnwrap(VisionFrameAnalyzer.regionMeasure(movedSubject, region: headBox, mask: nil, maxLongEdge: 2048))
        XCTAssertGreaterThan(b.detail, a.detail * 2, "\(b.detail) vs \(a.detail)")
    }

    func testHeadMeasuredOnSubjectPixelsPrefersTheSharpSubject() throws {
        let sharpSubject = cgImage(frame(subjectBlur: 0, backgroundBlur: 4))
        let movedSubject = cgImage(frame(subjectBlur: 4, backgroundBlur: 0))
        let a = try XCTUnwrap(VisionFrameAnalyzer.regionMeasure(sharpSubject, region: headBox, mask: subjectMask, maxLongEdge: 2048))
        let b = try XCTUnwrap(VisionFrameAnalyzer.regionMeasure(movedSubject, region: headBox, mask: subjectMask, maxLongEdge: 2048))
        XCTAssertGreaterThan(a.detail, b.detail * 1.5, "the sharp subject must clearly win: \(a.detail) vs \(b.detail)")
    }

    func testHeadBoxOffTheSubjectIsNotMeasured() {
        let image = cgImage(frame(subjectBlur: 0, backgroundBlur: 0))
        let onSticks = NormRect(x: 0.2, y: 0.05, width: 0.3, height: 0.3)
        XCTAssertNil(VisionFrameAnalyzer.regionMeasure(image, region: onSticks, mask: subjectMask, maxLongEdge: 2048))
    }

    func testErosionKeepsTheOutlineOut() {
        var weights = [Float](repeating: 0, count: 20 * 20)
        for y in 5..<15 { for x in 5..<15 { weights[y * 20 + x] = 1 } }
        let inner = FocusMeasure.eroded(weights, width: 20, height: 20, radius: 3)
        XCTAssertEqual(inner.reduce(0, +), 16)  // 4 × 4 left
        XCTAssertEqual(inner[10 * 20 + 10], 1)
        XCTAssertEqual(inner[5 * 20 + 5], 0)
        // A subject too thin to erode keeps its weights.
        var thin = [Float](repeating: 0, count: 20 * 20)
        for x in 2..<18 { thin[10 * 20 + x] = 1 }
        XCTAssertEqual(FocusMeasure.inner(thin, width: 20, height: 20, radius: 3), thin)
    }

    // MARK: Subject outline for a box-shaped subject

    func testSalientBoxIsMeasuredOnTheMatchingForegroundOutline() {
        let chosen = SubjectCandidate(box: NormRect(x: 0.2, y: 0.6, width: 0.56, height: 0.3), area: 0.17, source: .saliency)
        let bird = SubjectCandidate(box: NormRect(x: 0.19, y: 0.58, width: 0.6, height: 0.4), area: 0.12, source: .foregroundInstance, instance: 1)
        let elsewhere = SubjectCandidate(box: NormRect(x: 0.7, y: 0.0, width: 0.3, height: 0.3), area: 0.05, source: .foregroundInstance, instance: 2)
        XCTAssertEqual(SubjectChooser.outline(for: chosen, among: [chosen, elsewhere, bird]), 1)
        XCTAssertNil(SubjectChooser.outline(for: chosen, among: [chosen, elsewhere]))
        XCTAssertNil(SubjectChooser.outline(for: bird, among: [bird]), "an instance is its own outline")
    }

    // MARK: Heads in different places are not compared

    private func analysis(subject: Double, head: Double? = nil, headAt: (Double, Double) = (0.2, 0.6),
                          print: [Float]? = nil, penalties eyeOpen: Bool = false) -> FrameAnalysis {
        var a = FrameAnalysis()
        a.subjectSharpness = subject
        a.subjectMethod = .foregroundMask
        a.subjectBox = NormRect(x: 0.15, y: 0.55, width: 0.6, height: 0.35)
        a.subjectArea = 0.12
        a.motionAnisotropy = 0.1
        a.meanLuma = 0.45
        a.featurePrint = print.map(FeaturePrintMath.quantize)
        if let head {
            a.regions = CullRegionSharpness(headBox: NormRect(x: headAt.0, y: headAt.1, width: 0.09, height: 0.09),
                                            headSource: .eyeSpot, head: head, headAnisotropy: 0.2)
        }
        return a
    }

    func testHeadsAgreeOnlyWhenInTheSamePlace() {
        let near = [analysis(subject: 1, head: 1, headAt: (0.2, 0.6)), analysis(subject: 1, head: 1, headAt: (0.23, 0.62))]
        XCTAssertTrue(CullBlurJudge.headsAgree(near, config: config.blur))
        // The eye-spot guess on the beak in one frame and on a dark patch of the back in another.
        let apart = near + [analysis(subject: 1, head: 1, headAt: (0.55, 0.79))]
        XCTAssertFalse(CullBlurJudge.headsAgree(apart, config: config.blur))
        XCTAssertFalse(CullBlurJudge.headsAgree([analysis(subject: 1, head: 1), analysis(subject: 1)], config: config.blur))
    }

    func testHeadsInDifferentPlacesRankOnTheWholeSubject() {
        // Frame 0: the "head" box landed elsewhere and reads high; frame 1 is sharper on the subject.
        let analyses = [id(0): analysis(subject: 0.02, head: 0.08, headAt: (0.55, 0.79)),
                        id(1): analysis(subject: 0.04, head: 0.04, headAt: (0.2, 0.6))]
        let ranking = CullBlurJudge.rankingSharpness(analyses, config: config.blur)
        XCTAssertEqual(ranking[id(0)], 0.02)
        XCTAssertEqual(ranking[id(1)], 0.04)
        let ranks = CullRanker.rank(frameIDs: [id(0), id(1)], analyses: analyses, config: config)
        XCTAssertEqual(ranks[id(1)]?.suggestion, .best)
        XCTAssertNil(ranks[id(1)]?.why.blur, "a head that is not comparable is never called soft")
    }

    // MARK: Softness past the noise, and never reject a clearly sharper frame

    func testFrameClearlySharperOnTheSubjectThanThePickIsKept() {
        // The heads agree and the moved frame's head reads higher (as when sticks crept in), but the other
        // frame's own subject pixels are much sharper: it must not be set aside.
        let analyses = [id(0): analysis(subject: 0.02, head: 0.084, headAt: (0.2, 0.6)),
                        id(1): analysis(subject: 0.04, head: 0.038, headAt: (0.21, 0.61))]
        let ranks = CullRanker.rank(frameIDs: [id(0), id(1)], analyses: analyses, config: config)
        let suggestion = ranks[id(1)]?.suggestion
        XCTAssertTrue(suggestion == .best || suggestion == .keep, "got \(String(describing: suggestion))")
    }

    func testEquallyGoodBurstHasNoSoftFrames() {
        // 16 frames the photographer would keep all of: the measure spreads them from 73% to 100%.
        let spread = [0.0600, 0.0671, 0.0690, 0.0646, 0.0565, 0.0682, 0.0665, 0.0591, 0.0662, 0.0678, 0.0567,
                      0.0602, 0.0664, 0.0745, 0.0778, 0.0665]
        var analyses: [CullContentID: FrameAnalysis] = [:]
        for (n, value) in spread.enumerated() { analyses[id(n)] = analysis(subject: value) }
        let ids = spread.indices.map(id)
        let ranks = CullRanker.rank(frameIDs: ids, analyses: analyses, config: config)
        for frame in ids {
            let rank = ranks[frame]!
            XCTAssertNotEqual(rank.suggestion, .soft, "\(frame) called soft")
            XCTAssertNotEqual(rank.suggestion, .unusable)
            XCTAssertNil(rank.why.blur)
            if rank.suggestion == .nearDuplicate {
                let reason = CullExplainer.rejectReason(rank.why, suggestion: rank.suggestion) ?? ""
                XCTAssertTrue(reason.hasPrefix("Looks like"), reason)
            }
        }
        XCTAssertEqual(ranks.values.filter { $0.suggestion == .best }.count, 2)
    }

    func testClearlySofterFrameIsStillSoft() {
        let analyses = [id(0): analysis(subject: 0.08), id(1): analysis(subject: 0.03)]
        let ranks = CullRanker.rank(frameIDs: [id(0), id(1)], analyses: analyses, config: config)
        XCTAssertEqual(ranks[id(0)]?.suggestion, .best)
        XCTAssertEqual(ranks[id(1)]?.suggestion, .soft)
    }

    func testSoftnessCheckRules() {
        func frame(_ n: Int, _ sharpness: Double, subject: Double? = nil, print: [Float]? = nil,
                   usable: Bool = true, flaws: [CullPenalty] = []) -> CullRanker.SoftnessFrame {
            CullRanker.SoftnessFrame(id: id(n), sharpness: sharpness, subjectSharpness: subject ?? sharpness, hasSubject: true,
                                     featurePrint: print.map(FeaturePrintMath.quantize), usable: usable, flaws: flaws)
        }
        var look = [Float](repeating: 0, count: 8); look[0] = 1
        var other = [Float](repeating: 0, count: 8); other[5] = 1
        let frames = [frame(0, 1, print: look), frame(1, 0.8, print: look), frame(2, 0.5, print: look),
                      frame(3, 0.8, print: look, flaws: [.motionBlur]), frame(4, 0.6, subject: 1.3, print: look),
                      frame(5, 0.8, print: other), frame(6, 0.8, print: look, usable: false)]
        var suggestions: [CullContentID: CullSuggestion] = [id(0): .best]
        for n in 1...6 { suggestions[id(n)] = .soft }
        let changes = CullRanker.softnessCheck(frames, pick: id(0), suggestions: suggestions, config: config)
        XCTAssertEqual(changes[id(1)], .similar(id(0)))
        XCTAssertNil(changes[id(2)], "clearly softer stays soft")
        XCTAssertNil(changes[id(3)], "a real flaw stays")
        XCTAssertEqual(changes[id(4)], .keep, "sharper on the subject than the pick")
        XCTAssertEqual(changes[id(5)], .keep, "within the noise but a different look")
        XCTAssertNil(changes[id(6)], "unusable, missed focus or eye closed is left alone")
    }

    func testAnalysisVersionDropsOldVerdicts() {
        // Results measured with the background inside the subject box must not be reused.
        XCTAssertGreaterThanOrEqual(FrameAnalysis.currentVersion, 7)
    }
}
