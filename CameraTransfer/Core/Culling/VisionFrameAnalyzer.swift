import Foundation
import Vision
import CoreGraphics
import CoreVideo
import CoreImage

/// Analyses one decoded working image. Injected so tests can use fakes.
protocol FrameAnalyzing: Sendable {
    func analyze(_ image: CullLoadedImage, config: CullConfig) throws -> FrameAnalysis
}

/// The real analyser: Vision for subject, faces, aesthetics and feature print; `FocusMeasure` for focus.
/// Every Vision request is optional: when one fails (e.g. in the Simulator) the analysis falls back.
struct VisionFrameAnalyzer: FrameAnalyzing {
    var detectFaces = true
    /// Run the bundled learned models (see PhotoAssessors.swift).
    var runModels = true

    func analyze(_ loaded: CullLoadedImage, config: CullConfig) throws -> FrameAnalysis {
        try autoreleasepool {
            try analyzeImage(loaded, config: config)
        }
    }

    private func analyzeImage(_ loaded: CullLoadedImage, config: CullConfig) throws -> FrameAnalysis {
        let image = loaded.image
        guard image.width >= 16, image.height >= 16 else { throw CullImageError.unreadable("image") }
        let started = DispatchTime.now().uptimeNanoseconds
        var analysis = FrameAnalysis()
        analysis.workingLongEdge = max(image.width, image.height)
        analysis.lowConfidence = loaded.lowConfidence

        let handler = VNImageRequestHandler(cgImage: image, orientation: .up, options: [:])

        // Feature print (grouping, near-duplicates).
        let printRequest = VNGenerateImageFeaturePrintRequest()
        if (try? handler.performBackgroundSafe([printRequest])) != nil, let observation = printRequest.results?.first {
            analysis.featurePrint = VisionFrameAnalyzer.quantizedPrint(observation)
        }

        // Cats and dogs: Vision's animal body pose (iOS 17). Used for the eye, and as the subject when
        // there is no foreground mask.
        let pose = VisionFrameAnalyzer.animalPose(handler)

        // Subject: foreground instance mask, else animal pose box, else objectness saliency, else centre.
        var mask: SubjectMask?
        let maskRequest = VNGenerateForegroundInstanceMaskRequest()
        if (try? handler.performBackgroundSafe([maskRequest])) != nil, let observation = maskRequest.results?.first {
            mask = VisionFrameAnalyzer.largestInstanceMask(observation)
        }
        if let found = mask, let box = found.boundingBox, found.areaFraction >= 0.0005 {
            analysis.subjectMethod = .foregroundMask
            analysis.subjectBox = box
            analysis.subjectArea = found.areaFraction
        } else if let pose, let box = VisionFrameAnalyzer.poseBox(pose, groups: nil)?.padded(by: 0.15), box.area > 0.0005 {
            analysis.subjectMethod = .animalPose
            analysis.subjectBox = box
            analysis.subjectArea = box.area
            mask = SubjectMask.box(box)
        } else {
            mask = nil
            let saliency = VNGenerateObjectnessBasedSaliencyImageRequest()
            if (try? handler.performBackgroundSafe([saliency])) != nil,
               let objects = saliency.results?.first?.salientObjects,
               let largest = objects.max(by: { $0.boundingBox.width * $0.boundingBox.height < $1.boundingBox.width * $1.boundingBox.height }),
               largest.boundingBox.width * largest.boundingBox.height > 0.0005 {
                let b = largest.boundingBox  // Vision: normalised, origin bottom-left
                let box = NormRect(x: Double(b.minX), y: Double(1 - b.maxY), width: Double(b.width), height: Double(b.height))
                analysis.subjectMethod = .saliency
                analysis.subjectBox = box
                analysis.subjectArea = box.area
                mask = SubjectMask.box(box)
            }
        }
        if mask == nil {
            analysis.subjectMethod = .centre
            analysis.subjectBox = .centre
            analysis.subjectArea = 0
            mask = SubjectMask.centreWeighted()
        }
        analysis.subjectTouchesEdge = analysis.subjectMethod != .centre && analysis.subjectBox.touchesEdge()
        let subjectMask = mask ?? SubjectMask.centreWeighted()

        // Focus inside the subject at working resolution. Ranking uses the texture-normalised measure.
        let region = analysis.subjectBox.padded(by: 0.08)
        var subjectCrop: LumaImage?
        // The subject weights are built once and reused for the head / rest split below.
        var subjectWeights: [Float]?
        if let crop = LumaRenderer.render(image, region: region, maxLongEdge: config.workingSize) {
            subjectCrop = crop
            let weights = subjectMask.weights(width: crop.width, height: crop.height, region: region)
            subjectWeights = weights
            let measures = FocusMeasure.measure(crop, weights: weights)
            analysis.subjectSharpness = measures.detail
            analysis.subjectMeanSharpness = measures.sharpness
            analysis.subjectStructure = measures.structure
            analysis.motionAnisotropy = measures.anisotropy
            analysis.noiseSigma = measures.noiseSigma
            analysis.clippedHighlights = measures.clippedHighlights
            analysis.clippedShadows = measures.clippedShadows
        }

        // Whole frame, and subject vs background at the same (lower) resolution.
        let full = NormRect(x: 0, y: 0, width: 1, height: 1)
        let frameLuma = LumaRenderer.render(image, region: full, maxLongEdge: config.frameMeasureSize)
        var backgroundAnisotropy: Double?
        if let frame = frameLuma {
            let whole = FocusMeasure.measure(frame)
            analysis.frameSharpness = whole.sharpness
            analysis.focusGrid = FocusMeasure.grid(frame)
            analysis.meanLuma = whole.mean
            if analysis.subjectMethod != .centre {
                let inside = FocusMeasure.measure(frame, weights: subjectMask.weights(width: frame.width, height: frame.height))
                let outside = FocusMeasure.measure(frame, weights: subjectMask.weights(width: frame.width, height: frame.height, inverted: true))
                analysis.subjectAtFrameScale = inside.sharpness
                analysis.backgroundSharpness = outside.sharpness
                backgroundAnisotropy = outside.anisotropy
            }
        }

        // Faces (people shots): capture quality of the best face.
        var faceObservations: [VNFaceObservation] = []
        if detectFaces {
            let faces = VNDetectFaceRectanglesRequest()
            if (try? handler.performBackgroundSafe([faces])) != nil, let found = faces.results, !found.isEmpty {
                faceObservations = found
                analysis.faceCount = found.count
                let quality = VNDetectFaceCaptureQualityRequest()
                quality.inputFaceObservations = found
                var qualities: [Double?] = found.map { _ in nil }
                if (try? handler.performBackgroundSafe([quality])) != nil, let rated = quality.results {
                    let values = rated.compactMap { $0.faceCaptureQuality }.map(Double.init)
                    analysis.faceQuality = values.max()
                    if rated.count == found.count {
                        qualities = rated.map { $0.faceCaptureQuality.map(Double.init) }
                    }
                }
                analysis.faces = VisionFrameAnalyzer.people(found, qualities: qualities, handler: handler, image: image)
            }
            // People seen from behind or too small for a face (Best of the day's people / not-people split).
            let humans = VNDetectHumanRectanglesRequest()
            humans.upperBodyOnly = false
            if (try? handler.performBackgroundSafe([humans])) != nil, let found = humans.results {
                analysis.humanBodies = found.prefix(12).map { observation in
                    let b = observation.boundingBox
                    return CullBody(box: NormRect(x: Double(b.minX), y: Double(1 - b.maxY), width: Double(b.width), height: Double(b.height)),
                                    confidence: Double(observation.confidence))
                }
            }
        }

        // What the photo shows, decided before any head / eye logic (see SubjectKind.swift).
        analysis.kind = VisionFrameAnalyzer.subjectKind(handler: handler, faces: faceObservations,
                                                         bodies: analysis.humanBodies ?? [], pose: pose, config: config)
        if analysis.kind?.kind == .animal { analysis.human = HumanProbe.observe(handler: handler) }  // person guard: hand / body pose

        // Eye: face landmarks for people, pose eye joints for cats and dogs, else the dark-blob heuristic.
        // All are measured and cached; `FrameAnalysis.gated(for:)` keeps only what the kind supports, so a
        // blob on a flower or a berry is never used as an eye.
        if let face = faceObservations.max(by: { $0.boundingBox.width * $0.boundingBox.height < $1.boundingBox.width * $1.boundingBox.height }) {
            analysis.eye = VisionFrameAnalyzer.faceEye(face, handler: handler, image: image)
        } else if let pose, let eye = VisionFrameAnalyzer.poseEye(pose, image: image, subjectBox: analysis.subjectBox) {
            analysis.eye = eye
        } else if analysis.subjectMethod != .centre {
            analysis.eye = VisionFrameAnalyzer.blobEye(image: image, subjectBox: analysis.subjectBox, mask: subjectMask)
        }

        // Head / eye region vs the rest of the subject vs the background (deliberate blur). The background
        // anisotropy is the one measured on the whole frame above (no second render of the frame).
        if analysis.subjectMethod != .centre || analysis.faceCount > 0 {
            func measureRegions(_ head: (box: NormRect, source: CullHeadSource)) -> CullRegionSharpness? {
                let headRegion = head.box.padded(by: 0.1)
                guard let headCrop = LumaRenderer.render(image, region: headRegion, maxLongEdge: config.workingSize) else { return nil }
                let headMeasure = FocusMeasure.measure(headCrop)
                var regions = CullRegionSharpness(headBox: head.box, headSource: head.source, head: headMeasure.detail,
                                                  headAnisotropy: headMeasure.anisotropy, backgroundAnisotropy: backgroundAnisotropy)
                if let crop = subjectCrop, var weights = subjectWeights {
                    VisionFrameAnalyzer.clear(head.box, in: &weights, width: crop.width, height: crop.height, region: region)
                    if weights.reduce(0, +) > Float(crop.width * crop.height) * 0.02 {
                        let rest = FocusMeasure.measure(crop, weights: weights)
                        regions.rest = rest.detail
                        regions.restAnisotropy = rest.anisotropy
                    }
                }
                return regions
            }
            if let head = VisionFrameAnalyzer.headRegion(eye: analysis.eye, subjectBox: analysis.subjectBox, subjectCrop: subjectCrop, cropRegion: region) {
                analysis.regions = measureRegions(head)
            }
            // The sharpest area of the subject, without any head: what plants and other kinds are judged on.
            if analysis.regions?.headSource == .sharpestPatch {
                analysis.areaRegions = analysis.regions
            } else if let patch = VisionFrameAnalyzer.headRegion(eye: nil, subjectBox: analysis.subjectBox, subjectCrop: subjectCrop, cropRegion: region) {
                analysis.areaRegions = measureRegions(patch)
            }
        }
        // The subject crop and its weights (about 20 MB at 2048 px) are not needed after this.
        subjectCrop = nil
        subjectWeights = nil

        // Whole-frame scene measures (landscape, architecture): Vision's horizon when it finds one, else
        // the edge-based estimate; verticals, clipped sky, contrast and corner sharpness from the edges.
        if let frame = frameLuma {
            var scene = SceneGeometry.measure(frame, grid: analysis.focusGrid)
            // The horizon on a frame-measure-size copy: Vision's horizon detector transforms its whole input
            // (an FFT), and at the working size that was a large allocation (crash report of 2026-12-20).
            let horizon = VNDetectHorizonRequest()
            let small = CullImageResize.downsample(image, maxLongEdge: config.frameMeasureSize) ?? image
            let horizonHandler = small === image ? handler : VNImageRequestHandler(cgImage: small, orientation: .up, options: [:])
            if (try? horizonHandler.performBackgroundSafe([horizon])) != nil, let found = horizon.results?.first {
                scene.horizonTilt = Double(found.angle) * 180 / .pi
                scene.horizonSource = "vision"
            }
            analysis.scene = scene
        }

        // Overall aesthetics (iOS 18+).
        if #available(iOS 18.0, *) {
            let aesthetics = VNCalculateImageAestheticsScoresRequest()
            if (try? handler.performBackgroundSafe([aesthetics])) != nil, let observation = aesthetics.results?.first {
                analysis.aesthetics = Double(observation.overallScore)
                analysis.isUtility = observation.isUtility
            }
        }
        var millis: [String: Double] = ["Vision and focus measures": Double(DispatchTime.now().uptimeNanoseconds - started) / 1e6]

        // Learned models on the same downsized image (scaled to their input inside Core ML).
        if runModels {
            let learned = AssessmentModels.shared.assess(image)
            if !learned.scores.isEmpty { analysis.modelScores = learned.scores }
            millis.merge(learned.millis) { first, _ in first }
        }
        analysis.assessorMillis = millis
        return analysis
    }

    /// One Core Image context for the face detectors (a detector made with no context makes a new one each
    /// time), without cached intermediates.
    static let faceContext = CIContext(options: [.cacheIntermediates: false])

    // MARK: Subject kind

    /// Faces and bodies (already detected), Vision's cat / dog recogniser and pose, and Vision's image
    /// classifier, combined by `SubjectKindClassifier`.
    static func subjectKind(handler: VNImageRequestHandler, faces: [VNFaceObservation], bodies: [CullBody],
                            pose: VNAnimalBodyPoseObservation?, config: CullConfig) -> SubjectKindEvidence {
        var input = SubjectKindInputs()
        input.faceAreas = faces.map { Double($0.boundingBox.width * $0.boundingBox.height) }
        input.bodies = bodies.map { (area: $0.box.area, confidence: $0.confidence) }
        var animal: Double? = pose.map { Double($0.confidence) }
        let animals = VNRecognizeAnimalsRequest()
        if (try? handler.performBackgroundSafe([animals])) != nil, let found = animals.results {
            if let best = found.map({ Double($0.confidence) }).max() { animal = max(animal ?? 0, best) }
        }
        input.animalDetector = animal
        let classify = VNClassifyImageRequest()
        if (try? handler.performBackgroundSafe([classify])) != nil, let found = classify.results {
            input.labels = found.filter { $0.confidence >= 0.05 }
                .sorted { $0.confidence > $1.confidence }
                .prefix(60)
                .map { SubjectLabel(identifier: $0.identifier, confidence: Double($0.confidence)) }
            input.classifierRan = true
        } else {
            input.classifierRan = false
        }
        return SubjectKindClassifier.decide(input, config: config.kinds)
    }

    // MARK: Head region

    /// The head / eye region: a face or pose head box; a box around the eye spot (sized from the subject);
    /// else the sharpest of 3×3 cells of the subject crop (not a head, a compact stand-in).
    static func headRegion(eye: EyeObservation?, subjectBox: NormRect, subjectCrop: LumaImage?, cropRegion: NormRect) -> (box: NormRect, source: CullHeadSource)? {
        if let eye, let box = eye.headBox, box.area > 0 {
            return (box, eye.source == .face ? .face : .animalPose)
        }
        // A blob only counts as an eye when it is a clear, round dark spot; otherwise it may be anything.
        let usableBlob = eye?.source != .blob || (eye?.blobs.first.map { $0.contrast >= 0.2 && $0.roundness >= 0.5 } ?? false)
        if let eye, let location = eye.location, usableBlob {
            let side = max(0.02, 0.3 * min(subjectBox.width, subjectBox.height))
            let box = NormRect(x: max(0, location.x - side / 2), y: max(0, location.y - side / 2),
                               width: min(side, 1 - max(0, location.x - side / 2)), height: min(side, 1 - max(0, location.y - side / 2)))
            return (box, eye.source == .blob ? .eyeSpot : (eye.source == .face ? .face : .animalPose))
        }
        guard let crop = subjectCrop else { return nil }
        let grid = FocusMeasure.grid(crop, cells: 3)
        guard grid.count == 9, let best = grid.indices.max(by: { grid[$0] < grid[$1] }), grid[best] > 0 else { return nil }
        let row = Double(best / 3)
        let column = Double(best % 3)
        let box = NormRect(x: cropRegion.x + column / 3 * cropRegion.width, y: cropRegion.y + row / 3 * cropRegion.height,
                           width: cropRegion.width / 3, height: cropRegion.height / 3)
        return (box, .sharpestPatch)
    }

    /// Zeroes the weights inside `box` (frame coordinates) for a crop covering `region`.
    static func clear(_ box: NormRect, in weights: inout [Float], width: Int, height: Int, region: NormRect) {
        guard region.width > 0, region.height > 0 else { return }
        let x0 = max(0, Int(((box.x - region.x) / region.width * Double(width)).rounded(.down)))
        let x1 = min(width, Int(((box.x + box.width - region.x) / region.width * Double(width)).rounded(.up)))
        let y0 = max(0, Int(((box.y - region.y) / region.height * Double(height)).rounded(.down)))
        let y1 = min(height, Int(((box.y + box.height - region.y) / region.height * Double(height)).rounded(.up)))
        guard x0 < x1, y0 < y1 else { return }
        for y in y0..<y1 {
            for x in x0..<x1 { weights[y * width + x] = 0 }
        }
    }

    // MARK: Eyes

    /// The most confident animal body pose (cats and dogs only), nil when none.
    static func animalPose(_ handler: VNImageRequestHandler) -> VNAnimalBodyPoseObservation? {
        let request = VNDetectAnimalBodyPoseRequest()
        guard (try? handler.performBackgroundSafe([request])) != nil, let results = request.results, !results.isEmpty else { return nil }
        return results.max { $0.confidence < $1.confidence }
    }

    /// Joint location in frame coordinates (top-left origin) and confidence, nil when not found.
    static func joint(_ pose: VNAnimalBodyPoseObservation, _ name: VNAnimalBodyPoseObservation.JointName, minConfidence: Float = 0.1) -> (point: NormPoint, confidence: Double)? {
        guard let point = try? pose.recognizedPoint(name), point.confidence >= minConfidence else { return nil }
        return (NormPoint(x: Double(point.location.x), y: Double(1 - point.location.y)), Double(point.confidence))
    }

    /// Bounding box of the pose's joints (all, or only `groups`).
    static func poseBox(_ pose: VNAnimalBodyPoseObservation, groups: [VNAnimalBodyPoseObservation.JointName]?) -> NormRect? {
        let names = groups ?? pose.availableJointNames
        let points = names.compactMap { joint(pose, $0)?.point }
        guard points.count >= 2 else { return nil }
        let minX = points.map(\.x).min() ?? 0, maxX = points.map(\.x).max() ?? 0
        let minY = points.map(\.y).min() ?? 0, maxY = points.map(\.y).max() ?? 0
        return NormRect(x: minX, y: minY, width: max(0.001, maxX - minX), height: max(0.001, maxY - minY))
    }

    /// People: landmark eye openness (height / width in pixels) plus Core Image's blink flags.
    static func faceEye(_ face: VNFaceObservation, handler: VNImageRequestHandler, image: CGImage) -> EyeObservation {
        let box = face.boundingBox
        var eye = EyeObservation(source: .face,
                                 headBox: NormRect(x: Double(box.minX), y: Double(1 - box.maxY), width: Double(box.width), height: Double(box.height)))
        let landmarks = VNDetectFaceLandmarksRequest()
        landmarks.inputFaceObservations = [face]
        if (try? handler.performBackgroundSafe([landmarks])) != nil, let found = landmarks.results?.first?.landmarks {
            let width = Double(image.width), height = Double(image.height)
            var aspects: [Double] = []
            var centres: [NormPoint] = []
            for region in [found.leftEye, found.rightEye].compactMap({ $0 }) where region.pointCount >= 4 {
                // Points are normalised to the face box, origin bottom-left; measure in pixels.
                let points = region.normalizedPoints.map { p in
                    (x: (Double(box.minX) + Double(p.x) * Double(box.width)) * width,
                     y: (Double(box.minY) + Double(p.y) * Double(box.height)) * height)
                }
                let xs = points.map { $0.x }, ys = points.map { $0.y }
                guard let minX = xs.min(), let maxX = xs.max(), let minY = ys.min(), let maxY = ys.max(), maxX - minX > 1 else { continue }
                aspects.append((maxY - minY) / (maxX - minX))
                centres.append(NormPoint(x: (minX + maxX) / 2 / width, y: 1 - (minY + maxY) / 2 / height))
            }
            if !aspects.isEmpty { eye.aspectRatio = aspects.reduce(0, +) / Double(aspects.count) }
            if !centres.isEmpty {
                eye.location = NormPoint(x: centres.map(\.x).reduce(0, +) / Double(centres.count),
                                         y: centres.map(\.y).reduce(0, +) / Double(centres.count))
            }
        }
        // Core Image's face detector has an explicit blink flag (CIDetectorEyeBlink).
        if let detector = CIDetector(ofType: CIDetectorTypeFace, context: VisionFrameAnalyzer.faceContext, options: [CIDetectorAccuracy: CIDetectorAccuracyHigh]) {
            let features = detector.features(in: CIImage(cgImage: image), options: [CIDetectorEyeBlink: true])
            let faces = features.compactMap { $0 as? CIFaceFeature }
            if let largest = faces.max(by: { $0.bounds.width * $0.bounds.height < $1.bounds.width * $1.bounds.height }),
               largest.hasLeftEyePosition || largest.hasRightEyePosition {
                eye.blinkBothClosed = largest.leftEyeClosed && largest.rightEyeClosed
            }
        }
        return eye
    }

    /// Every face (up to 12): Vision box, capture quality and landmark eye openness, Core Image smile and
    /// blink flags (matched by overlap), and sharpness inside the face.
    static func people(_ found: [VNFaceObservation], qualities: [Double?], handler: VNImageRequestHandler, image: CGImage) -> [CullFace] {
        let faces = Array(found.prefix(12))
        let width = Double(image.width), height = Double(image.height)
        var aspects: [Double?] = faces.map { _ in nil }
        var yaws: [Double?] = faces.map { $0.yaw?.doubleValue }
        var pitches: [Double?] = faces.map { $0.pitch?.doubleValue }
        var pupils: [Double?] = faces.map { _ in nil }
        let landmarks = VNDetectFaceLandmarksRequest()
        landmarks.inputFaceObservations = faces
        if (try? handler.performBackgroundSafe([landmarks])) != nil, let results = landmarks.results, results.count == faces.count {
            for (index, result) in results.enumerated() {
                if yaws[index] == nil { yaws[index] = result.yaw?.doubleValue }
                if pitches[index] == nil { pitches[index] = result.pitch?.doubleValue }
                guard let marks = result.landmarks else { continue }
                pupils[index] = pupilOffset(marks)
                var values: [Double] = []
                for region in [marks.leftEye, marks.rightEye].compactMap({ $0 }) where region.pointCount >= 4 {
                    let box = result.boundingBox
                    let xs = region.normalizedPoints.map { (Double(box.minX) + Double($0.x) * Double(box.width)) * width }
                    let ys = region.normalizedPoints.map { (Double(box.minY) + Double($0.y) * Double(box.height)) * height }
                    guard let minX = xs.min(), let maxX = xs.max(), let minY = ys.min(), let maxY = ys.max(), maxX - minX > 1 else { continue }
                    values.append((maxY - minY) / (maxX - minX))
                }
                if !values.isEmpty { aspects[index] = values.reduce(0, +) / Double(values.count) }
            }
        }
        // Core Image smile and blink flags (CIDetectorSmile, CIDetectorEyeBlink), in frame coordinates.
        var ciFaces: [(box: NormRect, smile: Bool, closed: Bool)] = []
        if let detector = CIDetector(ofType: CIDetectorTypeFace, context: VisionFrameAnalyzer.faceContext, options: [CIDetectorAccuracy: CIDetectorAccuracyHigh]) {
            let features = detector.features(in: CIImage(cgImage: image), options: [CIDetectorSmile: true, CIDetectorEyeBlink: true])
            for case let feature as CIFaceFeature in features {
                let b = feature.bounds
                ciFaces.append((NormRect(x: Double(b.minX) / width, y: 1 - Double(b.maxY) / height,
                                         width: Double(b.width) / width, height: Double(b.height) / height),
                                feature.hasSmile, feature.leftEyeClosed || feature.rightEyeClosed))
            }
        }
        return faces.enumerated().map { index, face in
            let b = face.boundingBox
            let box = NormRect(x: Double(b.minX), y: Double(1 - b.maxY), width: Double(b.width), height: Double(b.height))
            var result = CullFace(box: box, quality: index < qualities.count ? qualities[index] : nil, eyeAspect: aspects[index])
            result.yaw = yaws[index]
            result.pitch = pitches[index]
            result.pupilOffset = pupils[index]
            if let match = ciFaces.max(by: { overlap($0.box, box) < overlap($1.box, box) }), overlap(match.box, box) >= 0.3 {
                result.smiling = match.smile
                result.eyeClosed = match.closed
            }
            if let crop = LumaRenderer.render(image, region: box, maxLongEdge: 256) {
                result.sharpness = FocusMeasure.measure(crop).sharpness
            }
            return result
        }
    }

    /// How far the pupils are from the middle of their eye openings: 0 = centred, 1 = at an eye corner
    /// (mean over the eyes with both a pupil point and an eye contour). Landmarks only, on the device;
    /// nothing is identified or kept except this one number per face.
    static func pupilOffset(_ marks: VNFaceLandmarks2D) -> Double? {
        var values: [Double] = []
        for (eye, pupil) in [(marks.leftEye, marks.leftPupil), (marks.rightEye, marks.rightPupil)] {
            guard let eye, let pupil, eye.pointCount >= 4, let point = pupil.normalizedPoints.first else { continue }
            let xs = eye.normalizedPoints.map { Double($0.x) }
            guard let low = xs.min(), let high = xs.max(), high - low > 0.001 else { continue }
            let offset = abs(Double(point.x) - (low + high) / 2) / ((high - low) / 2)
            values.append(min(1, offset))
        }
        return values.isEmpty ? nil : values.reduce(0, +) / Double(values.count)
    }

    /// Intersection over union of two rectangles.
    static func overlap(_ a: NormRect, _ b: NormRect) -> Double {
        let w = max(0, min(a.x + a.width, b.x + b.width) - max(a.x, b.x))
        let h = max(0, min(a.y + a.height, b.y + b.height) - max(a.y, b.y))
        let intersection = w * h
        let union = a.area + b.area - intersection
        return union > 0 ? intersection / union : 0
    }

    /// Cats and dogs: probe for a dark round eye at the more confident eye joint.
    static func poseEye(_ pose: VNAnimalBodyPoseObservation, image: CGImage, subjectBox: NormRect) -> EyeObservation? {
        let left = joint(pose, .leftEye)
        let right = joint(pose, .rightEye)
        guard let eyeJoint = [left, right].compactMap({ $0 }).max(by: { $0.confidence < $1.confidence }) else { return nil }
        let width = Double(image.width), height = Double(image.height)
        func pixels(_ a: NormPoint, _ b: NormPoint) -> Double {
            (((a.x - b.x) * width) * ((a.x - b.x) * width) + ((a.y - b.y) * height) * ((a.y - b.y) * height)).squareRoot()
        }
        // Eye radius from the head's own scale.
        var radius: Double
        if let left, let right {
            radius = 0.2 * pixels(left.point, right.point)
        } else if let nose = joint(pose, .nose) {
            radius = 0.15 * pixels(eyeJoint.point, nose.point)
        } else {
            radius = 0.015 * max(subjectBox.width * width, subjectBox.height * height)
        }
        radius = max(2, radius)
        var eye = EyeObservation(source: .animalPose,
                                 location: eyeJoint.point,
                                 headBox: poseBox(pose, groups: [.leftEye, .rightEye, .nose, .leftEarTop, .rightEarTop, .leftEarBottom, .rightEarBottom]),
                                 jointConfidence: eyeJoint.confidence)
        // Crop 10 radii around the joint, at most 256 px.
        let side = 10 * radius
        let region = NormRect(x: eyeJoint.point.x - side / 2 / width, y: eyeJoint.point.y - side / 2 / height,
                              width: side / width, height: side / height)
        let clamped = NormRect(x: max(0, region.x), y: max(0, region.y),
                               width: min(1, region.x + region.width) - max(0, region.x),
                               height: min(1, region.y + region.height) - max(0, region.y))
        guard clamped.width > 0, clamped.height > 0,
              let crop = LumaRenderer.render(image, region: clamped, maxLongEdge: 256) else { return eye }
        let scale = Double(crop.width) / (clamped.width * width)
        let r = max(1, Int((radius * scale).rounded()))
        let cx = Int(((eyeJoint.point.x - clamped.x) / clamped.width * Double(crop.width)).rounded())
        let cy = Int(((eyeJoint.point.y - clamped.y) / clamped.height * Double(crop.height)).rounded())
        if let blob = EyeBlobDetector.probeNear(crop, x: cx, y: cy, r: r, within: r) {
            eye.blobs = [EyeBlobDetector.normalised(blob, cropWidth: crop.width, cropHeight: crop.height, region: clamped, subjectBox: subjectBox)]
        }
        return eye
    }

    /// Search crop size and eye radius range (fractions of the crop's long side) for the blob heuristic.
    static let blobSearchSize = 512
    static let blobMinRadius = 0.006
    static let blobMaxRadius = 0.045

    /// Birds and other animals: dark round blobs inside the subject.
    static func blobEye(image: CGImage, subjectBox: NormRect, mask: SubjectMask) -> EyeObservation {
        var eye = EyeObservation(source: .blob)
        let region = subjectBox.padded(by: 0.05)
        guard let crop = LumaRenderer.render(image, region: region, maxLongEdge: blobSearchSize) else { return eye }
        let weights = mask.weights(width: crop.width, height: crop.height, region: region)
        let long = Double(max(crop.width, crop.height))
        let minRadius = max(2, Int(blobMinRadius * long))
        let maxRadius = max(minRadius + 1, Int(blobMaxRadius * long))
        let found = EyeBlobDetector.search(crop, weights: weights, minRadius: minRadius, maxRadius: maxRadius)
        eye.blobs = found.map { EyeBlobDetector.normalised($0, cropWidth: crop.width, cropHeight: crop.height, region: region, subjectBox: subjectBox) }
        eye.location = eye.blobs.first?.centre
        return eye
    }

    static func quantizedPrint(_ observation: VNFeaturePrintObservation) -> Data? {
        let count = observation.elementCount
        guard count > 0 else { return nil }
        var values = [Float](repeating: 0, count: count)
        let data = observation.data
        switch observation.elementType {
        case .float:
            guard data.count >= count * MemoryLayout<Float>.size else { return nil }
            data.withUnsafeBytes { raw in
                for index in 0..<count {
                    values[index] = raw.load(fromByteOffset: index * MemoryLayout<Float>.size, as: Float.self)
                }
            }
        case .double:
            guard data.count >= count * MemoryLayout<Double>.size else { return nil }
            data.withUnsafeBytes { raw in
                for index in 0..<count {
                    values[index] = Float(raw.load(fromByteOffset: index * MemoryLayout<Double>.size, as: Double.self))
                }
            }
        default:
            return nil
        }
        return FeaturePrintMath.quantize(values)
    }

    /// The largest foreground instance as a low-resolution mask in image coordinates.
    static func largestInstanceMask(_ observation: VNInstanceMaskObservation) -> SubjectMask? {
        let instances = observation.allInstances
        guard !instances.isEmpty else { return nil }
        let buffer = observation.instanceMask
        guard let labels = PixelBufferReader.labels(buffer) else { return nil }
        var counts = [Int](repeating: 0, count: 256)
        for label in labels.values where label > 0 {
            counts[Int(label)] += 1
        }
        let present = counts.indices.filter { counts[$0] > 0 }
        guard let best = present.filter({ instances.contains($0) }).max(by: { counts[$0] < counts[$1] })
                ?? present.max(by: { counts[$0] < counts[$1] }) else { return nil }
        let target = UInt8(best)
        let values = labels.values.map { $0 == target ? Float(1) : Float(0) }
        return SubjectMask(width: labels.width, height: labels.height, values: values)
    }
}

/// Reads instance labels from a Vision mask buffer (8-bit labels, or float).
enum PixelBufferReader {
    struct Labels {
        let width: Int
        let height: Int
        /// Instance labels, one byte per pixel (Vision's masks have at most 255 instances).
        let values: [UInt8]
    }

    static func labels(_ buffer: CVPixelBuffer) -> Labels? {
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        let width = CVPixelBufferGetWidth(buffer)
        let height = CVPixelBufferGetHeight(buffer)
        let rowBytes = CVPixelBufferGetBytesPerRow(buffer)
        guard width > 0, height > 0, let base = CVPixelBufferGetBaseAddress(buffer) else { return nil }
        let format = CVPixelBufferGetPixelFormatType(buffer)
        var values = [UInt8](repeating: 0, count: width * height)
        switch format {
        case kCVPixelFormatType_OneComponent8:
            for y in 0..<height {
                let row = base.advanced(by: y * rowBytes).assumingMemoryBound(to: UInt8.self)
                for x in 0..<width { values[y * width + x] = row[x] }
            }
        case kCVPixelFormatType_OneComponent32Float:
            for y in 0..<height {
                let row = base.advanced(by: y * rowBytes).assumingMemoryBound(to: Float.self)
                for x in 0..<width {
                    let label = row[x]
                    values[y * width + x] = label.isFinite ? UInt8(max(0, min(255, label.rounded()))) : 0
                }
            }
        default:
            return nil
        }
        return Labels(width: width, height: height, values: values)
    }
}

/// Renders a region of an image to 8-bit grey and converts it to `LumaImage`.
enum LumaRenderer {
    static func render(_ image: CGImage, region: NormRect, maxLongEdge: Int) -> LumaImage? {
        let cropRect = CGRect(x: (region.x * Double(image.width)).rounded(.down),
                              y: (region.y * Double(image.height)).rounded(.down),
                              width: (region.width * Double(image.width)).rounded(.down),
                              height: (region.height * Double(image.height)).rounded(.down))
        guard cropRect.width >= 8, cropRect.height >= 8, let cropped = image.cropping(to: cropRect) else { return nil }
        let longEdge = max(cropped.width, cropped.height)
        let scale = longEdge > maxLongEdge ? Double(maxLongEdge) / Double(longEdge) : 1
        let width = max(8, Int((Double(cropped.width) * scale).rounded()))
        let height = max(8, Int((Double(cropped.height) * scale).rounded()))
        var bytes = [UInt8](repeating: 0, count: width * height)
        let drawn: Bool = bytes.withUnsafeMutableBytes { raw in
            guard let context = CGContext(data: raw.baseAddress,
                                          width: width,
                                          height: height,
                                          bitsPerComponent: 8,
                                          bytesPerRow: width,
                                          space: CGColorSpaceCreateDeviceGray(),
                                          bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
            context.interpolationQuality = .medium
            context.draw(cropped, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard drawn else { return nil }
        let scaleFactor: Float = 1.0 / 255.0
        return LumaImage(width: width, height: height, pixels: bytes.map { Float($0) * scaleFactor })
    }
}

extension VNImageRequestHandler {
    /// `perform`, but CPU-only while the app is in the background: the GPU is not available there for
    /// this app, and a request that wants it would fail instead of running slower.
    @discardableResult
    func performBackgroundSafe(_ requests: [VNRequest]) throws -> Void {
        if BackgroundCompute.cpuOnly {
            for request in requests { request.usesCPUOnly = true }
        }
        try perform(requests)
    }
}
