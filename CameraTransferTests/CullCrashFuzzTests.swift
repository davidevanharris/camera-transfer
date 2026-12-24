import XCTest
import CoreGraphics
@testable import CameraTransfer

/// Fuzz and stress tests for the Cull analysis and the screens that show it while results stream in (the
/// "crashing when trying to cull" report). Thousands of random and adversarial inputs go through the pure
/// analysis functions, the ranking and every reason sentence; a crash here is a crash on the device.
/// Deterministic: every random value comes from a seeded generator.
final class CullCrashFuzzTests: XCTestCase {

    // MARK: Inputs

    /// SplitMix64.
    struct Rng {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9E3779B97F4A7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
            z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
            return z ^ (z >> 31)
        }
        mutating func unit() -> Double { Double(next() >> 11) / Double(1 << 53) }
        mutating func int(_ upper: Int) -> Int { upper <= 0 ? 0 : Int(next() % UInt64(upper)) }
        mutating func chance(_ p: Double) -> Bool { unit() < p }
        mutating func pick<T>(_ values: [T]) -> T { values[int(values.count)] }
    }

    /// Values a broken measurement, a 0 / 0 or a damaged file can give.
    static let oddValues: [Double] = [.nan, .infinity, -.infinity, 0, -0.0, -1, 1e-320, .leastNonzeroMagnitude,
                                      1e300, -1e300, .greatestFiniteMagnitude, 1, 0.5, 2, 1e19, -1e19]

    /// Mostly ordinary values, sometimes odd ones.
    static func value(_ rng: inout Rng, odd: Double = 0.25, range: ClosedRange<Double> = 0...1) -> Double {
        rng.chance(odd) ? rng.pick(oddValues) : range.lowerBound + rng.unit() * (range.upperBound - range.lowerBound)
    }

    static func rect(_ rng: inout Rng, odd: Double = 0.2) -> NormRect {
        NormRect(x: value(&rng, odd: odd, range: -0.2...1.1), y: value(&rng, odd: odd, range: -0.2...1.1),
                 width: value(&rng, odd: odd, range: 0...1.2), height: value(&rng, odd: odd, range: 0...1.2))
    }

    // MARK: Percent wording

    func testPercentWordingNeverTraps() {
        XCTAssertEqual(CullPercent.of(.nan), 0)
        XCTAssertEqual(CullPercent.of(-.infinity), 0)
        XCTAssertEqual(CullPercent.of(.infinity), CullPercent.cap)
        XCTAssertEqual(CullPercent.of(1e300), CullPercent.cap)
        XCTAssertEqual(CullPercent.of(-0.3), 0)
        XCTAssertEqual(CullPercent.of(0.825), 83)
        XCTAssertEqual(CullPercent.of(0.829, rounding: .down), 82)
        XCTAssertEqual(CullPercent.of(0.98), 98)
        XCTAssertEqual(CullPercent.whole(250.4), 250)
        XCTAssertEqual(CullPercent.whole(.nan), 0)
        var rng = Rng(state: 1)
        for _ in 0..<20_000 {
            let percent = CullPercent.of(Self.value(&rng, odd: 0.5, range: -10...10))
            XCTAssertTrue((0...CullPercent.cap).contains(percent))
        }
    }

    /// Reason sentences read relative sharpness and exposure times. With NaN (0 / 0, infinity / infinity) or
    /// an infinite exposure time from a damaged EXIF rational, `Int(_:)` stopped the app while drawing them.
    func testReasonSentencesSurviveNonFiniteNumbers() {
        for odd in Self.oddValues {
            var why = CullWhy()
            why.burstSize = 6
            why.sharpnessRank = 2
            why.relativeSharpness = odd
            why.relativeToPick = odd
            for suggestion in [CullSuggestion.best, .keep, .soft, .nearDuplicate, .unusable] {
                for decision in CullDecision.allCases {
                    _ = CullExplainer.caption(why: why, suggestion: suggestion, decision: decision)
                }
            }
            why.blur = CullBlurVerdict(kind: .headSoft, certain: true, headSource: .face)
            _ = CullExplainer.rejectReason(why, suggestion: .soft)
            why.blur = nil
            why.kind = CullKindWhy(kind: .landscape, noun: nil, source: .classifier)
            _ = CullExplainer.rejectReason(why, suggestion: .soft)
            let verdict = CullBlurVerdict(kind: .longExposure, certain: true, exposureTime: odd)
            _ = verdict.sentence
            _ = verdict.label
            _ = CullBlurJudge.exposureText(odd)
            var facts = CullRunnerUpFacts(choice: 1)
            facts.sharpnessVsPick = odd
            _ = CullRunnerUpExplainer.explanation(facts, config: CullConfig())
            _ = CullRunnerUpExplainer.sharpnessPhrase(odd)
        }
        XCTAssertEqual(CullBlurJudge.exposureText(.infinity).hasSuffix(" s"), true)
    }

    // MARK: Ranking, grouping and every caption

    /// A random analysis: ordinary numbers with some NaN / infinity / extreme values in every measure the
    /// ranking and the reasons read.
    static func randomAnalysis(_ rng: inout Rng, odd: Double) -> FrameAnalysis {
        var a = FrameAnalysis()
        a.subjectMethod = rng.pick([SubjectMethod.centre, .foregroundMask, .saliency, .animalPose])
        a.subjectBox = rect(&rng, odd: odd / 2)
        a.subjectArea = value(&rng, odd: odd)
        a.subjectTouchesEdge = rng.chance(0.2)
        a.subjectSharpness = value(&rng, odd: odd)
        a.subjectMeanSharpness = value(&rng, odd: odd)
        a.subjectStructure = value(&rng, odd: odd)
        a.frameSharpness = value(&rng, odd: odd)
        a.motionAnisotropy = value(&rng, odd: odd)
        a.noiseSigma = value(&rng, odd: odd, range: 0...0.05)
        a.clippedHighlights = value(&rng, odd: odd, range: 0...0.2)
        a.clippedShadows = value(&rng, odd: odd, range: 0...0.2)
        a.meanLuma = value(&rng, odd: odd)
        if rng.chance(0.6) {
            a.subjectAtFrameScale = value(&rng, odd: odd)
            a.backgroundSharpness = value(&rng, odd: odd)
        }
        if rng.chance(0.6) {
            a.regions = CullRegionSharpness(headBox: rect(&rng, odd: odd / 2),
                                            headSource: rng.pick([CullHeadSource.face, .animalPose, .eyeSpot, .sharpestPatch]),
                                            head: value(&rng, odd: odd), rest: rng.chance(0.7) ? value(&rng, odd: odd) : nil,
                                            headAnisotropy: value(&rng, odd: odd), restAnisotropy: value(&rng, odd: odd),
                                            backgroundAnisotropy: value(&rng, odd: odd))
        }
        if rng.chance(0.5) {
            var scene = SceneMeasures()
            scene.horizonTilt = rng.chance(0.7) ? value(&rng, odd: odd, range: -10...10) : nil
            scene.verticalTilt = rng.chance(0.5) ? value(&rng, odd: odd, range: -10...10) : nil
            scene.verticalConvergence = rng.chance(0.5) ? value(&rng, odd: odd, range: 0...5) : nil
            scene.skyClipped = value(&rng, odd: odd)
            scene.contrastRange = value(&rng, odd: odd)
            scene.frameDetail = value(&rng, odd: odd)
            scene.cornerToCentre = rng.chance(0.7) ? value(&rng, odd: odd, range: 0...2) : nil
            a.scene = scene
        }
        if rng.chance(0.4) {
            a.subjectFocus = SubjectFocusMeasure(subject: rng.chance(0.8) ? value(&rng, odd: odd, range: 0.4...1) : nil,
                                                 elsewhere: rng.chance(0.8) ? value(&rng, odd: odd, range: 0.4...1) : nil,
                                                 elsewhereBox: rng.chance(0.5) ? rect(&rng, odd: odd) : nil,
                                                 creature: rng.chance(0.5) ? SubjectCreature(kind: .animal, confidence: value(&rng, odd: odd), noun: "bird") : nil,
                                                 frameCreature: value(&rng, odd: odd))
        }
        if rng.chance(0.3) {
            a.faces = (0..<(1 + rng.int(4))).map { _ in
                var face = CullFace(box: rect(&rng, odd: odd / 2), quality: rng.chance(0.8) ? value(&rng, odd: odd) : nil,
                                    eyeAspect: rng.chance(0.8) ? value(&rng, odd: odd, range: 0...0.5) : nil)
                face.smiling = rng.chance(0.5)
                face.eyeClosed = rng.chance(0.2)
                face.sharpness = value(&rng, odd: odd)
                face.yaw = rng.chance(0.5) ? value(&rng, odd: odd, range: -1...1) : nil
                face.pitch = rng.chance(0.5) ? value(&rng, odd: odd, range: -1...1) : nil
                face.pupilOffset = rng.chance(0.5) ? value(&rng, odd: odd) : nil
                return face
            }
            a.faceCount = a.faces?.count ?? 0
            a.faceQuality = value(&rng, odd: odd)
        }
        if rng.chance(0.5) { a.aesthetics = value(&rng, odd: odd, range: -1...1) }
        if rng.chance(0.4) {
            a.modelScores = ["learnedAesthetic": value(&rng, odd: odd, range: 1...10), "learnedTechnical": value(&rng, odd: odd)]
        }
        if rng.chance(0.5) {
            var eye = EyeObservation(source: rng.pick([EyeSource.face, .animalPose, .blob]))
            eye.aspectRatio = rng.chance(0.7) ? value(&rng, odd: odd, range: 0...0.5) : nil
            eye.headBox = rng.chance(0.7) ? rect(&rng, odd: odd / 2) : nil
            eye.jointConfidence = rng.chance(0.5) ? value(&rng, odd: odd) : nil
            a.eye = eye
        }
        if rng.chance(0.8) {
            let kind = rng.pick(SubjectKind.allCases)
            a.kind = SubjectKindEvidence(kind: kind, confidence: value(&rng, odd: odd), source: .classifier,
                                         noun: kind == .animal ? "bird" : nil,
                                         labels: [SubjectLabel(identifier: "bird", confidence: value(&rng, odd: odd))])
        }
        a.focusGrid = rng.chance(0.8) ? (0..<9).map { _ in value(&rng, odd: odd) } : nil
        if rng.chance(0.8) {
            a.featurePrint = Data((0..<64).map { _ in UInt8(truncatingIfNeeded: rng.next()) })
        }
        return a
    }

    /// Random shots (some in bursts, some single, some without a time) with random analyses, EXIF with
    /// damaged values, random edits; every burst is ranked and every caption the review shows is made.
    func testRankingAndCaptionsSurviveOddAnalyses() {
        var rng = Rng(state: 0xC011)
        let config = CullConfig()
        for round in 0..<60 {
            let count = 1 + rng.int(40)
            var time = 1_700_000_000.0 + Double(round) * 1000
            var items: [CullItem] = []
            var analyses: [CullContentID: FrameAnalysis] = [:]
            var failed = Set<CullContentID>()
            for index in 0..<count {
                time += rng.chance(0.2) ? 30 : 0.1
                let date: Date? = rng.chance(0.05) ? nil : Date(timeIntervalSince1970: time)
                var shot = CullShotInfo()
                shot.exposureTime = rng.chance(0.5) ? Self.value(&rng, odd: 0.3, range: 0.0001...2) : nil
                shot.focalLength = rng.chance(0.5) ? Self.value(&rng, odd: 0.3, range: 10...600) : nil
                shot.subjectDistance = rng.chance(0.3) ? Self.value(&rng, odd: 0.3, range: 0...10) : nil
                let id = CullContentID.photosAsset("fuzz-\(round)-\(index)")
                items.append(CullItem(id: id, name: "IMG_\(index)", assetIdentifier: "fuzz-\(round)-\(index)", captureDate: date,
                                      shot: shot))
                switch rng.int(10) {
                case 0: failed.insert(id)
                case 1: break  // not analysed yet
                default: analyses[id] = Self.randomAnalysis(&rng, odd: round % 3 == 0 ? 0 : 0.3)
                }
            }
            var edits = BurstEdits()
            for item in items where rng.chance(0.05) { edits.breakBefore.insert(item.id) }
            for item in items where rng.chance(0.05) { edits.joinBefore.insert(item.id) }
            for item in items where rng.chance(0.05) { edits.intentionalBlur.insert(item.id) }
            for item in items where rng.chance(0.03) { edits.forceStack.insert(item.id) }
            for item in items where rng.chance(0.03) { edits.subjectKinds[item.id] = rng.pick(SubjectKind.allCases) }
            let input = CullRegroupInput(items: items, analyses: analyses, failed: failed, burstEdits: edits,
                                         config: config, taste: nil, defaultStackOption: .resultAndBest)
            let bursts = CullRegrouper.compute(input)
            XCTAssertEqual(bursts.reduce(0) { $0 + $1.count }, items.count, "every shot is in exactly one group")
            var dates: [CullContentID: Date] = [:]
            for item in items { dates[item.id] = item.captureDate }
            for burst in bursts {
                XCTAssertFalse(burst.frameIDs.isEmpty)
                _ = burst.bestID
                _ = burst.label
                var decisions: [CullContentID: CullDecision] = [:]
                for id in burst.frameIDs { decisions[id] = rng.pick(CullDecision.allCases) }
                _ = CullRunnerUpExplainer.captions(frameIDs: burst.frameIDs, picks: burst.picks, decisions: decisions,
                                                   analyses: analyses, ranks: burst.ranks, dates: dates, config: config)
                for id in burst.frameIDs {
                    guard let rank = burst.ranks[id] else { continue }
                    for decision in CullDecision.allCases {
                        _ = CullExplainer.caption(why: rank.why, suggestion: rank.suggestion, decision: decision, selfName: "IMG")
                    }
                    _ = rank.reasons
                    _ = rank.why.blur?.sentence
                    _ = rank.why.blur?.label
                }
                // The review steps through the frames and keeps a valid selection after a regroup.
                for index in burst.frameIDs.indices {
                    _ = CullKeyMap.step(from: index, by: rng.pick([-1, 1, 5, -5]), count: burst.frameIDs.count)
                }
            }
            let shown = bursts.map { (id: $0.id, frames: $0.frameIDs) }
            let visible = Set(bursts.filter { $0.count > 1 || rng.chance(0.3) }.map(\.id))
            for item in items.prefix(10) {
                if let resolved = CullSelection.resolve(item.id, bursts: shown, visible: visible) {
                    XCTAssertTrue(visible.contains(resolved))
                }
                _ = CullRestore.burstToOpen(saved: item.id.rawValue, shown: shown)
            }
        }
    }

    // MARK: Subject choice and missed focus

    func testSubjectChoiceSurvivesDegenerateCandidates() {
        var rng = Rng(state: 7)
        let sources: [SubjectCandidateSource] = [.foregroundInstance, .animalPose, .saliency]
        for _ in 0..<5_000 {
            let candidates = (0..<rng.int(9)).map { _ -> SubjectCandidate in
                let box = Self.rect(&rng, odd: 0.3)
                let creature = rng.chance(0.5) ? SubjectCreature(kind: rng.pick([SubjectKind.animal, .person]),
                                                                 confidence: Self.value(&rng, odd: 0.3), noun: "bird") : nil
                return SubjectCandidate(box: box, area: rng.chance(0.5) ? box.area : Self.value(&rng, odd: 0.3),
                                        source: rng.pick(sources), instance: rng.chance(0.5) ? rng.int(256) : nil, creature: creature)
            }
            let frameCreature = Self.value(&rng, odd: 0.3)
            if let chosen = SubjectChooser.choose(candidates, frameCreature: frameCreature) {
                // By description: a candidate holding NaN is never == to itself.
                XCTAssertTrue(candidates.contains { "\($0)" == "\(chosen)" })
            }
            let order = SubjectChooser.classificationOrder(candidates)
            XCTAssertLessThanOrEqual(order.count, SubjectFocusConfig.standard.maxClassifiedCandidates)
            _ = SubjectChooser.worthClassifying(candidates, frameCreature: frameCreature)
        }
    }

    func testMissedFocusSurvivesOddCellsAndBoxes() {
        var rng = Rng(state: 11)
        for _ in 0..<5_000 {
            let count = rng.pick([0, 1, 2, 4, 9, 15, 16, 17, 25])
            let cells: [EdgeAcuity.Result?] = (0..<count).map { _ in
                rng.chance(0.2) ? nil : EdgeAcuity.Result(acuity: Self.value(&rng, odd: 0.3, range: 0.4...1),
                                                          peak: Self.value(&rng, odd: 0.3, range: 0...0.3))
            }
            let subject = Self.rect(&rng, odd: 0.3)
            if let found = MissedFocus.crispestElsewhere(cells, subject: subject, noiseSigma: Self.value(&rng, odd: 0.3, range: 0...0.02)) {
                XCTAssertTrue(cells.indices.contains(found.index))
                _ = MissedFocus.cellBox(found.index, cells: Int(Double(count).squareRoot().rounded()))
            }
            for side in 0...5 { _ = MissedFocus.cellsOutside(subject, cells: side) }
            let measure = SubjectFocusMeasure(subject: rng.chance(0.8) ? Self.value(&rng, odd: 0.3) : nil,
                                              elsewhere: rng.chance(0.8) ? Self.value(&rng, odd: 0.3) : nil)
            _ = MissedFocus.isMissed(measure)
            var analysis = FrameAnalysis()
            analysis.subjectMethod = rng.pick([SubjectMethod.centre, .foregroundMask])
            analysis.subjectFocus = measure
            _ = MissedFocus.isMissed(analysis, kind: rng.pick(SubjectKind.allCases))
        }
    }

    // MARK: Pixel measures

    static func luma(width: Int, height: Int, rng: inout Rng, oddPixels: Bool) -> LumaImage {
        let pixels = (0..<(width * height)).map { _ -> Float in
            if oddPixels && rng.chance(0.05) { return Float(rng.pick(oddValues)) }
            return Float(rng.unit())
        }
        return LumaImage(width: width, height: height, pixels: pixels)
    }

    /// Edge acuity and the noise estimate on tiny, thin, empty and NaN-filled images; a NaN gradient used to
    /// reach `Int(_:)` in the histogram.
    func testEdgeAcuitySurvivesTinyAndNonFiniteImages() {
        var rng = Rng(state: 13)
        let sizes = [(0, 0), (1, 1), (1, 40), (40, 1), (2, 2), (3, 3), (5, 64), (64, 5), (17, 9), (33, 47)]
        for _ in 0..<40 {
            for (w, h) in sizes {
                let image = Self.luma(width: w, height: h, rng: &rng, oddPixels: rng.chance(0.5))
                for cells in 0...5 {
                    let mode = rng.int(3)
                    let inside: (Double, Double) -> Bool = { x, y in
                        switch mode {
                        case 0: return true
                        case 1: return x < 0.5 && y > 0.3
                        default: return (Int(x * 97) + Int(y * 89)) % 3 == 0
                        }
                    }
                    let measured = EdgeAcuity.measure(image, inside: inside, cells: cells)
                    XCTAssertEqual(measured.cells.count, cells * cells)
                    _ = EdgeAcuity.flattestNoise(image, cells: cells)
                    _ = MissedFocus.crispestElsewhere(measured.cells, subject: Self.rect(&rng), noiseSigma: 0.01)
                }
                if w >= 8 && h >= 8 {
                    let weights = (0..<(w * h)).map { _ in Float(Self.value(&rng, odd: 0.1)) }
                    _ = FocusMeasure.measure(image, weights: weights)
                    _ = FocusMeasure.measure(image)
                    _ = FocusMeasure.grid(image)
                }
                _ = FocusMeasure.downsample2(image)
            }
        }
        var histogram = EdgeAcuity.Histogram()
        for odd in Self.oddValues { histogram.add(Float(odd)) }
        histogram.add(Float.greatestFiniteMagnitude)
        XCTAssertGreaterThan(histogram.count, 0)
        _ = histogram.topMean(5)
    }

    /// Masks sampled at odd positions (a box with NaN, a far-off region): `Int(_:)` of NaN used to stop the app.
    func testSubjectMaskSurvivesOddPositionsAndRegions() {
        var rng = Rng(state: 17)
        let masks = [SubjectMask.centreWeighted(), SubjectMask.box(NormRect(x: 0.2, y: 0.2, width: 0.3, height: 0.3)),
                     SubjectMask(width: 3, height: 2, values: [0, 1, 0, 1, 0, 1]), SubjectMask(width: 0, height: 0, values: [])]
        for mask in masks {
            for x in Self.oddValues {
                for y in Self.oddValues {
                    let v = mask.value(atX: x, y: y)
                    XCTAssertTrue(v.isFinite)
                }
            }
        }
        for _ in 0..<500 {
            let rect = Self.rect(&rng, odd: 0.4)
            let mask = SubjectMask.box(rect, resolution: 1 + rng.int(64))
            let w = rng.int(40), h = rng.int(40)
            let weights = mask.weights(width: w, height: h, region: Self.rect(&rng, odd: 0.4), inverted: rng.chance(0.5))
            XCTAssertEqual(weights.count, w * h)
            _ = mask.boundingBox
            _ = mask.areaFraction
        }
    }

    // MARK: Images of every kind

    /// Synthetic test photos: a gradient, a few sharp textured blocks and an oval "subject". Nothing is read
    /// from any photo library.
    enum Synthetic {
        enum Format: CaseIterable { case rgba8, gray8, rgba16, rgbaFloat, cmyk }

        static func image(width: Int, height: Int, format: Format = .rgba8, seed: UInt64 = 1, fill: CGFloat? = nil) -> CGImage? {
            let context: CGContext?
            switch format {
            case .rgba8:
                context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                    space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            case .gray8:
                context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                    space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)
            case .rgba16:
                context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 16, bytesPerRow: 0,
                                    space: CGColorSpace(name: CGColorSpace.displayP3) ?? CGColorSpaceCreateDeviceRGB(),
                                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder16Little.rawValue)
            case .rgbaFloat:
                context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 32, bytesPerRow: 0,
                                    space: CGColorSpace(name: CGColorSpace.extendedLinearSRGB) ?? CGColorSpaceCreateDeviceRGB(),
                                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.floatComponents.rawValue
                                        | CGBitmapInfo.byteOrder32Little.rawValue)
            case .cmyk:
                context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                    space: CGColorSpaceCreateDeviceCMYK(), bitmapInfo: CGImageAlphaInfo.none.rawValue)
            }
            guard let context else { return nil }
            let full = CGRect(x: 0, y: 0, width: width, height: height)
            if let fill {
                context.setFillColor(CGColor(gray: fill, alpha: 1))
                context.fill(full)
                return context.makeImage()
            }
            var rng = Rng(state: seed)
            let colors = [CGColor(red: 0.2, green: 0.3, blue: 0.25, alpha: 1), CGColor(red: 0.7, green: 0.75, blue: 0.8, alpha: 1)]
            if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors as CFArray, locations: [0, 1]) {
                context.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: width, y: height), options: [])
            }
            // Sharp texture ("roots") in a few places.
            for _ in 0..<6 {
                let bx = rng.unit() * Double(width), by = rng.unit() * Double(height)
                for _ in 0..<40 {
                    context.setFillColor(CGColor(gray: rng.unit(), alpha: 1))
                    context.fill(CGRect(x: bx + rng.unit() * Double(width) * 0.15, y: by + rng.unit() * Double(height) * 0.15,
                                        width: 1 + rng.unit() * 6, height: 1 + rng.unit() * 30))
                }
            }
            // The subject: an oval with an eye.
            let sw = Double(width) * (0.05 + rng.unit() * 0.3), sh = Double(height) * (0.05 + rng.unit() * 0.3)
            let sx = rng.unit() * (Double(width) - sw), sy = rng.unit() * (Double(height) - sh)
            context.setFillColor(CGColor(red: 0.9, green: 0.85, blue: 0.7, alpha: 1))
            context.fillEllipse(in: CGRect(x: sx, y: sy, width: sw, height: sh))
            context.setFillColor(CGColor(gray: 0.05, alpha: 1))
            context.fillEllipse(in: CGRect(x: sx + sw * 0.7, y: sy + sh * 0.6, width: max(2, sw * 0.06), height: max(2, sw * 0.06)))
            return context.makeImage()
        }
    }

    /// Renders of odd regions, in every pixel format the decoder can hand over (8 and 16 bit, float / HDR,
    /// grey, CMYK), on panoramas and slivers: nil or finite grey pixels, never a crash.
    func testLumaRendererSurvivesOddRegionsAndFormats() {
        var rng = Rng(state: 19)
        let sizes = [(16, 16), (9, 9), (2048, 16), (16, 2048), (300, 200)]
        for format in Synthetic.Format.allCases {
            for (w, h) in sizes {
                guard let image = Synthetic.image(width: w, height: h, format: format, seed: UInt64(w * h)) else { continue }
                for _ in 0..<30 {
                    let region = rng.chance(0.3) ? NormRect(x: 0, y: 0, width: 1, height: 1) : Self.rect(&rng, odd: 0.4)
                    guard let luma = LumaRenderer.render(image, region: region, maxLongEdge: rng.pick([8, 256, 2048])) else { continue }
                    XCTAssertEqual(luma.pixels.count, luma.width * luma.height)
                    XCTAssertTrue(luma.pixels.allSatisfy { $0.isFinite && $0 >= 0 && $0 <= 1 })
                }
            }
        }
    }

    /// The real analyser on adversarial images: every result must be savable (a result that cannot be saved
    /// is analysed again on every open), and ranking and captions on them must not crash. Prints any field
    /// that is not a finite number ("CULLNONFINITE") so its source can be fixed.
    func testAnalyzerOnAdversarialImages() throws {
        let analyzer = VisionFrameAnalyzer()
        let config = CullConfig()
        var cases: [(String, CGImage)] = []
        func add(_ name: String, _ image: CGImage?) { if let image { cases.append((name, image)) } }
        add("tiny16", Synthetic.image(width: 16, height: 16))
        add("panorama", Synthetic.image(width: 2048, height: 120))
        add("sliver", Synthetic.image(width: 2048, height: 16))
        add("tall", Synthetic.image(width: 16, height: 2048))
        add("black", Synthetic.image(width: 1365, height: 2048, fill: 0))
        add("white", Synthetic.image(width: 2048, height: 1365, fill: 1))
        add("gray8", Synthetic.image(width: 1200, height: 800, format: .gray8, seed: 3))
        add("rgba16", Synthetic.image(width: 1200, height: 800, format: .rgba16, seed: 4))
        add("float", Synthetic.image(width: 1200, height: 800, format: .rgbaFloat, seed: 5))
        add("cmyk", Synthetic.image(width: 800, height: 600, format: .cmyk, seed: 6))
        add("photo", Synthetic.image(width: 2048, height: 1365, seed: 7))
        var analyses: [CullContentID: FrameAnalysis] = [:]
        var items: [CullItem] = []
        for (index, entry) in cases.enumerated() {
            let analysis = try analyzer.analyze(CullLoadedImage(image: entry.1), config: config)
            do {
                _ = try JSONEncoder().encode(analysis)
            } catch let EncodingError.invalidValue(value, context) {
                print("CULLNONFINITE \(entry.0) \(context.codingPath.map(\.stringValue).joined(separator: ".")) = \(value)")
            }
            let data = try CullAnalysisCache.makeEncoder().encode(analysis)
            _ = try CullAnalysisCache.makeDecoder().decode(FrameAnalysis.self, from: data)
            let id = CullContentID.photosAsset("adversarial-\(index)")
            analyses[id] = analysis
            items.append(CullItem(id: id, name: entry.0, assetIdentifier: id.rawValue,
                                  captureDate: Date(timeIntervalSince1970: 1_700_000_000 + Double(index) * 0.1)))
        }
        XCTAssertThrowsError(try analyzer.analyze(CullLoadedImage(image: Synthetic.image(width: 15, height: 15)!), config: config))
        let bursts = CullRegrouper.compute(CullRegroupInput(items: items, analyses: analyses, failed: [], burstEdits: BurstEdits(),
                                                            config: config, taste: nil, defaultStackOption: .resultAndBest))
        for burst in bursts {
            for id in burst.frameIDs {
                guard let rank = burst.ranks[id] else { continue }
                _ = CullExplainer.caption(why: rank.why, suggestion: rank.suggestion, decision: .undecided)
            }
        }
    }

    /// Memory over a long run: the real analyser on 48 different synthetic 2048 px photos, four at a time
    /// (as on an iPad). After the first 16 photos (caches and models loaded, four photos in flight) the
    /// footprint may grow by less than 1.5 MB per photo over the other 32: a per-photo leak of 1.5 MB or more
    /// fails. (160 photos took more than the 5-minute limit in a Debug Simulator build; 32 photos past the
    /// warm-up still show a steady leak.) Prints "CULLMEM" with the numbers.
    func testAnalyzerMemoryStaysFlatOverManyPhotos() throws {
        let start = FootprintSampler.footprintMB()
        try XCTSkipIf(start <= 0, "The footprint is not readable here")
        let analyzer = VisionFrameAnalyzer()
        let config = CullConfig()
        let total = 48, warm = 16, workers = 4
        let leakPerPhotoMB = 1.5
        let next = Counter()
        let done = Counter()
        let lock = NSLock()
        var warmFootprint: Double?
        let sampler = FootprintSampler()
        sampler.start()
        let started = Date()
        DispatchQueue.concurrentPerform(iterations: workers) { _ in
            while true {
                let index = next.add(1) - 1
                guard index < total else { return }
                autoreleasepool {
                    let wide = index % 3 != 0
                    guard let image = Synthetic.image(width: wide ? 2048 : 1365, height: wide ? 1365 : 2048, seed: UInt64(index + 100)) else { return }
                    _ = try? analyzer.analyze(CullLoadedImage(image: image), config: config)
                }
                if done.add(1) == warm {
                    let now = FootprintSampler.footprintMB()
                    lock.lock(); warmFootprint = now; lock.unlock()
                }
            }
        }
        let peak = sampler.stop()
        let end = FootprintSampler.footprintMB()
        lock.lock(); let warmValue = warmFootprint ?? start; lock.unlock()
        print(String(format: "CULLMEM photos=%d start=%.0fMB afterWarm=%.0fMB end=%.0fMB peak=%.0fMB seconds=%.1f",
                     total, start, warmValue, end, peak, Date().timeIntervalSince(started)))
        XCTAssertEqual(done.value, total)
        XCTAssertLessThan(end - warmValue, leakPerPhotoMB * Double(total - warm), "memory grew with every photo analysed")
    }

    // MARK: The analysis cache

    /// A result with NaN or infinity in it was dropped by the JSON encoder, so the photo was analysed again on
    /// every open. It is now saved and read back.
    func testCacheKeepsResultsWithNonFiniteNumbers() {
        let folder = CullTestSupport.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: folder) }
        var analysis = FrameAnalysis()
        analysis.subjectSharpness = .nan
        analysis.backgroundSharpness = .infinity
        var scene = SceneMeasures()
        scene.frameDetail = -.infinity
        analysis.scene = scene
        let cache = CullAnalysisCache(directory: folder)
        cache.store(analysis, forKey: "odd")
        var plain = FrameAnalysis()
        plain.subjectSharpness = 0.25
        cache.store(plain, forKey: "plain")
        cache.flush()
        let reopened = CullAnalysisCache(directory: folder)
        let read = reopened.analysis(forKey: "odd")
        XCTAssertNotNil(read, "the result is saved, not dropped")
        XCTAssertEqual(read?.subjectSharpness.isNaN, true)
        XCTAssertEqual(read?.backgroundSharpness, .infinity)
        XCTAssertEqual(read?.scene?.frameDetail, -.infinity)
        XCTAssertEqual(reopened.analysis(forKey: "plain")?.subjectSharpness, 0.25)
    }

    /// The version 5 change: a file full of version 4 lines, a torn last line (the app ended mid-write) and
    /// new results. Old lines are dropped, the torn line is skipped and never glued to the next result.
    func testCacheAfterVersionChangeWithTornLine() throws {
        let folder = CullTestSupport.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: folder) }
        var old = FrameAnalysis()
        old.version = 4
        old.subjectSharpness = 0.9
        var current = FrameAnalysis()
        current.subjectSharpness = 0.4
        let encoder = JSONEncoder()
        let oldJSON = String(decoding: try encoder.encode(old), as: UTF8.self)
        let currentJSON = String(decoding: try encoder.encode(current), as: UTF8.self)
        var text = ""
        for index in 0..<1500 { text += "{\"k\":\"old\(index)\",\"a\":\(oldJSON)}\n" }
        text += "{\"k\":\"current\",\"a\":\(currentJSON)}\n"
        text += "{\"k\":\"torn\",\"a\":{\"vers"
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data(text.utf8).write(to: folder.appendingPathComponent("analysis.jsonl"))
        let cache = CullAnalysisCache(directory: folder)
        XCTAssertNil(cache.analysis(forKey: "old0"), "version 4 results are analysed again")
        XCTAssertEqual(cache.analysis(forKey: "current")?.subjectSharpness, 0.4)
        XCTAssertNil(cache.analysis(forKey: "torn"))
        var next = FrameAnalysis()
        next.subjectSharpness = 0.7
        cache.store(next, forKey: "next")
        cache.flush()
        let reopened = CullAnalysisCache(directory: folder)
        XCTAssertEqual(reopened.analysis(forKey: "next")?.subjectSharpness, 0.7)
        XCTAssertEqual(reopened.analysis(forKey: "current")?.subjectSharpness, 0.4)
        XCTAssertEqual(reopened.count, 2)
    }

    /// Four analysis threads storing at once while memory warnings let the cache go: every result is on disk.
    func testCacheSurvivesConcurrentStoresAndReleases() {
        let folder = CullTestSupport.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: folder) }
        let cache = CullAnalysisCache(directory: folder)
        let perThread = 300, threads = 4
        DispatchQueue.concurrentPerform(iterations: threads) { thread in
            for index in 0..<perThread {
                var analysis = FrameAnalysis()
                analysis.subjectSharpness = Double(index)
                cache.store(analysis, forKey: "t\(thread)-\(index)")
                if index % 100 == 50 { cache.releaseMemory() }
                if index % 37 == 0 { _ = cache.analyses(forKeys: ["t0-1", "t1-2"]) }
            }
        }
        cache.flush()
        let reopened = CullAnalysisCache(directory: folder)
        XCTAssertEqual(reopened.count, perThread * threads)
        XCTAssertEqual(reopened.analysis(forKey: "t3-299")?.subjectSharpness, 299)
    }

    // MARK: Restarts and memory pressure

    /// Analysis started and stopped again and again (an alert from iOS, Pause, a camera choice) and then run
    /// to the end: every photo is done once at the end and no permit of the app-wide limit is left taken.
    func testPipelineStartedAndCancelledRepeatedlyLeavesNothingBehind() async throws {
        let folder = CullTestSupport.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: folder) }
        let items = (0..<120).map { CullTestSupport.item("R\($0)", time: 1_700_000_000 + Double($0) * 0.2) }
        let source = FakeCullSource(items: items)
        let cache = CullAnalysisCache(directory: folder)
        let analyzer = CancellingAnalyzer()
        let pipeline = CullPipeline(source: source, analyzer: analyzer, cache: cache, config: CullConfig())
        // Permits other work may still hold (an earlier test's session winding down); this test adds none.
        let before = AnalysisGate.shared.active
        var rng = Rng(state: 23)
        for _ in 0..<25 {
            // Cancelled from inside the Nth photo's analysis (0: before the first), so the stop lands in the
            // middle of the work at a varied point, without the clock.
            let task = Task { await pipeline.run(items: items) { _ in } }
            analyzer.cancel(task, atPhoto: rng.int(6))
            await task.value
        }
        analyzer.cancel(nil, atPhoto: 0)
        let finished = Counter()
        await pipeline.run(items: items) { batch in finished.raise(to: batch.done) }
        XCTAssertEqual(finished.value, items.count)
        XCTAssertEqual(cache.analyses(forKeys: items.map(\.analysisKey)).count, items.count)
        // Every run has returned, so every permit it took is given back.
        XCTAssertLessThanOrEqual(AnalysisGate.shared.active, before, "no permit is left taken")
    }

    func testMemoryPressureAndDeviceLimits() {
        XCTAssertEqual(AnalysisLoad.pressureLimited(4, secondsSinceWarning: nil), 4)
        XCTAssertEqual(AnalysisLoad.pressureLimited(4, secondsSinceWarning: 5), 1)
        XCTAssertEqual(AnalysisLoad.pressureLimited(4, secondsSinceWarning: -5), 1, "a clock change counts as recent")
        XCTAssertEqual(AnalysisLoad.pressureLimited(4, secondsSinceWarning: AnalysisMemoryPressure.quietSeconds + 1), 4)
        XCTAssertEqual(AnalysisLoad.pressureLimited(0, secondsSinceWarning: .nan), 1)
        let gb: UInt64 = 1_073_741_824
        XCTAssertEqual(AnalysisLoad.deviceLimited(4, physicalMemory: 3 * gb), 2)
        XCTAssertEqual(AnalysisLoad.deviceLimited(4, physicalMemory: 4 * gb), 2)
        XCTAssertEqual(AnalysisLoad.deviceLimited(4, physicalMemory: 6 * gb), 3)
        XCTAssertEqual(AnalysisLoad.deviceLimited(4, physicalMemory: 8 * gb), 4)
        XCTAssertEqual(AnalysisLoad.deviceLimited(1, physicalMemory: 3 * gb), 1)
        XCTAssertEqual(AnalysisLoad.deviceLimited(4, physicalMemory: 0), 4)
        let pressure = AnalysisMemoryPressure()
        XCTAssertNil(pressure.secondsSinceWarning())
        let now = Date()
        pressure.record(at: now.addingTimeInterval(-10))
        XCTAssertEqual(pressure.secondsSinceWarning(now: now) ?? 0, 10, accuracy: 0.001)
        pressure.reset()
        XCTAssertNil(pressure.secondsSinceWarning())
        pressure.startListening()
        pressure.startListening()  // twice is harmless
    }
}

/// An analyser that cancels a run from inside its Nth photo (so cancellations land in the middle of photos).
private final class CancellingAnalyzer: FrameAnalyzing, @unchecked Sendable {
    private let lock = NSLock()
    private var task: Task<Void, Never>?
    private var target = 0
    private var calls = 0

    /// Cancels `task` when the analysis of photo `atPhoto` (counted from 0) of this run starts; at once for 0.
    func cancel(_ task: Task<Void, Never>?, atPhoto: Int) {
        lock.lock()
        self.task = task
        target = atPhoto
        calls = 0
        lock.unlock()
        if atPhoto == 0 { task?.cancel() }
    }

    func analyze(_ image: CullLoadedImage, config: CullConfig) throws -> FrameAnalysis {
        lock.lock()
        calls += 1
        let due = calls == target ? task : nil
        lock.unlock()
        due?.cancel()
        var analysis = FrameAnalysis()
        analysis.subjectSharpness = 0.5
        return analysis
    }
}
