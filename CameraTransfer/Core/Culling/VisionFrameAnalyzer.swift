import Foundation
import Vision
import CoreGraphics
import CoreVideo
import CoreImage
import CoreML

/// Analyses one decoded working image. Injected so tests can use fakes.
protocol FrameAnalyzing: Sendable {
    func analyze(_ image: CullLoadedImage, config: CullConfig) throws -> FrameAnalysis
    /// The same with the subject given by the burst's second look (SmallSubjectSearch.swift). A subject the
    /// frame's own detector finds still wins. By default the hint is ignored.
    func analyze(_ image: CullLoadedImage, config: CullConfig, hint: SmallSubjectSearch.Hint?) throws -> FrameAnalysis
    /// Gets ready before the first frame of a run (`CullPipeline` calls it once per run, off the main
    /// thread). Blocking; nothing by default.
    func warmUp()
}

extension FrameAnalyzing {
    func warmUp() {}

    func analyze(_ image: CullLoadedImage, config: CullConfig, hint: SmallSubjectSearch.Hint?) throws -> FrameAnalysis {
        try analyze(image, config: config)
    }
}

/// The real analyser: Vision for subject, faces, aesthetics and feature print; `FocusMeasure` for focus.
/// Every Vision request is optional: when one fails (e.g. in the Simulator) the analysis falls back.
struct VisionFrameAnalyzer: FrameAnalyzing {
    var detectFaces = true
    /// Run the bundled learned models (see PhotoAssessors.swift).
    var runModels = true
    /// Cull Settings › Subject detector (nil or Built-in: the subject is found as before). Tests pass nil or a stub.
    var subjectDetection: (any SubjectDetectionProviding)? = SubjectDetectorCenter.shared

    /// Loads the learned models once before the first frame (their first prediction is slow; once per launch), and
    /// the chosen subject detector model (Cull Settings › Subject detector; nothing for Built-in or a test's stub).
    func warmUp() {
        subjectDetection?.warmUp()
        guard runModels else { return }
        AssessmentModels.shared.warmUp()
    }

    // Each stage that allocates large buffers is noted in the analysis trail first (Core/Diagnostics/AnalysisTrail),
    // so a run that ends in the middle of a photo says where at the next launch.
    func analyze(_ loaded: CullLoadedImage, config: CullConfig) throws -> FrameAnalysis {
        try AnalysisTrail.shared.run {
            try autoreleasepool {
                try analyzeImage(loaded, config: config, hint: nil)
            }
        }
    }

    func analyze(_ loaded: CullLoadedImage, config: CullConfig, hint: SmallSubjectSearch.Hint?) throws -> FrameAnalysis {
        try AnalysisTrail.shared.run {
            try autoreleasepool {
                try analyzeImage(loaded, config: config, hint: hint)
            }
        }
    }

    private func analyzeImage(_ loaded: CullLoadedImage, config: CullConfig, hint: SmallSubjectSearch.Hint?) throws -> FrameAnalysis {
        guard loaded.image.width >= 16, loaded.image.height >= 16,
              let image = VisionFrameAnalyzer.workingImage(loaded.image, workingSize: config.workingSize) else {
            throw CullImageError.unreadable("image")
        }
        let started = DispatchTime.now().uptimeNanoseconds
        let trail = AnalysisTrail.shared
        let (w, h) = (image.width, image.height)
        var analysis = FrameAnalysis()
        analysis.workingLongEdge = max(image.width, image.height)
        analysis.lowConfidence = loaded.lowConfidence

        let handler = VNImageRequestHandler(cgImage: image, orientation: .up, options: [:])

        // Feature print (grouping, near-duplicates).
        trail.note(.featurePrint, width: w, height: h)
        let printRequest = VNGenerateImageFeaturePrintRequest()
        if (try? handler.performBackgroundSafe([printRequest])) != nil, let observation = printRequest.results?.first {
            analysis.featurePrint = VisionFrameAnalyzer.quantizedPrint(observation)
        }

        // Cats and dogs: Vision's animal body pose (iOS 17). Used for the eye, and as the subject when
        // there is no foreground mask.
        trail.note(.animalPose, width: w, height: h)
        let pose = VisionFrameAnalyzer.animalPose(handler)

        // Whole-frame classification, run once: it decides the kind below and whether candidate regions are
        // worth classifying (see SubjectFocus.swift).
        trail.note(.classify, width: w, height: h)
        let frameLabels = VisionFrameAnalyzer.classify(handler, region: nil)
        let frameCreature = frameLabels.flatMap { SubjectCreature.from($0)?.confidence } ?? 0

        // Subject candidates: every foreground instance, the cat / dog pose box, and objectness saliency
        // boxes (when there is no instance or pose, as before, or when the frame mentions a creature).
        var candidates: [SubjectCandidate] = []
        var instanceLabels: PixelBufferReader.Labels?
        trail.note(.foregroundMask, width: w, height: h)
        var maskRequest = VNGenerateForegroundInstanceMaskRequest()
        if (try? handler.performBackgroundSafe([maskRequest])) == nil {
            // Tried once more: under load the request has failed for one frame and worked for the next, and a
            // frame without its subject is measured on the centre, unlike its burst.
            maskRequest = VNGenerateForegroundInstanceMaskRequest()
            _ = try? handler.performBackgroundSafe([maskRequest])
        }
        if let observation = maskRequest.results?.first,
           let labels = PixelBufferReader.labels(observation.instanceMask) {
            instanceLabels = labels
            candidates += VisionFrameAnalyzer.instanceCandidates(labels, instances: observation.allInstances)
        }
        if let pose, let box = VisionFrameAnalyzer.poseBox(pose, groups: nil)?.padded(by: 0.15) {
            candidates.append(SubjectCandidate(box: box, area: box.area, source: .animalPose))
        }
        if candidates.isEmpty || frameCreature >= SubjectFocusConfig.standard.frameCreatureEvidence {
            trail.note(.saliency, width: w, height: h)
            let saliency = VNGenerateObjectnessBasedSaliencyImageRequest()
            if (try? handler.performBackgroundSafe([saliency])) != nil, let objects = saliency.results?.first?.salientObjects {
                for object in objects.prefix(4) {
                    let b = object.boundingBox  // Vision: normalised, origin bottom-left
                    let box = NormRect(x: Double(b.minX), y: Double(1 - b.maxY), width: Double(b.width), height: Double(b.height))
                    candidates.append(SubjectCandidate(box: box, area: box.area, source: .saliency))
                }
            }
        }
        // Cull Settings › Subject detector: a model's surest animal or person is the subject. nil (Built-in, or the
        // model could not be used for this frame) leaves the choice below exactly as it was.
        trail.note(.subjectModel, width: w, height: h)
        let model = subjectDetection?.modelDetections(in: image)
        // The burst's second look (a small moving subject the frame alone did not show) stands in for the model's
        // subject when the model found none in this frame.
        var hinted = hint.map { SubjectCandidate(box: $0.box.clamped(), area: $0.box.clamped().area, source: .burstTrack, creature: $0.creature) }
        if var candidate = hinted, candidate.creature == nil {
            // Found by motion only: what the classifier says about that region (a creature is then named).
            candidate.creature = VisionFrameAnalyzer.classify(handler, region: candidate.box).flatMap(SubjectCreature.from)
                .flatMap { $0.confidence >= SubjectFocusConfig.standard.regionCreatureMinConfidence ? $0 : nil }
            hinted = candidate
        }
        let modelSubject: SubjectCandidate?
        if let hint, hint.replacesDetector {
            // The frame's own surest box was elsewhere than the subject moving across the burst: only detections on
            // that subject count.
            let near = hint.box.padded(by: 1.0)
            modelSubject = model.flatMap { DetectorSubject.choose($0.detections.filter { near.intersects($0.box) }) } ?? hinted
        } else {
            modelSubject = model.flatMap { DetectorSubject.choose($0.detections) } ?? hinted
        }
        analysis.subjectDetector = model?.choice
        // Classify candidate regions (at most a few, on the already decoded image: nothing is decoded again)
        // when there is a choice to make; a creature region is the subject however small it is.
        if modelSubject == nil, frameLabels != nil, SubjectChooser.worthClassifying(candidates, frameCreature: frameCreature) {
            let classified = SubjectChooser.classificationOrder(candidates).map { candidate -> SubjectCandidate in
                var copy = candidate
                copy.creature = VisionFrameAnalyzer.classify(handler, region: candidate.box).flatMap(SubjectCreature.from)
                return copy
            }
            candidates = classified + candidates.filter { candidate in !classified.contains { $0.box == candidate.box && $0.source == candidate.source } }
        }
        let chosen = modelSubject ?? SubjectChooser.choose(candidates, frameCreature: frameCreature)
        let threshold = frameCreature >= SubjectFocusConfig.standard.frameCreatureEvidence
            ? SubjectFocusConfig.standard.regionCreatureMinWithFrameEvidence : SubjectFocusConfig.standard.regionCreatureMinConfidence
        let chosenCreature = modelSubject?.creature ?? chosen?.creature.flatMap { $0.confidence >= threshold ? $0 : nil }
        var mask: SubjectMask?
        if let chosen {
            switch chosen.source {
            case .foregroundInstance:
                analysis.subjectMethod = .foregroundMask
                if let labels = instanceLabels, let instance = chosen.instance {
                    mask = VisionFrameAnalyzer.instanceMask(labels, instance: instance)
                }
            case .animalPose:
                analysis.subjectMethod = .animalPose
            case .saliency:
                analysis.subjectMethod = .saliency
            case .detector:
                analysis.subjectMethod = .detector
            case .burstTrack:
                analysis.subjectMethod = .burstTrack
            }
            analysis.subjectBox = chosen.box
            analysis.subjectArea = chosen.area
            // A box (salient object, pose) also holds whatever is behind the subject: sharp sticks behind a
            // blurred bird made the bird look sharp. When a foreground instance outlines the same subject, its
            // pixels are what is measured (the box stays the subject's box).
            if mask == nil, let labels = instanceLabels,
               let instance = SubjectChooser.outline(for: chosen, among: candidates) {
                mask = VisionFrameAnalyzer.instanceMask(labels, instance: instance)
            }
            if mask == nil { mask = SubjectMask.box(chosen.box) }
        }
        if mask == nil {
            analysis.subjectMethod = .centre
            analysis.subjectBox = .centre
            analysis.subjectArea = 0
            mask = SubjectMask.centreWeighted()
        }
        analysis.subjectTouchesEdge = analysis.subjectMethod != .centre && analysis.subjectBox.touchesEdge()
        let subjectMask = mask ?? SubjectMask.centreWeighted()

        // Missed focus: the subject's edge acuity vs the crispest area elsewhere, on one working-size grey
        // copy of the frame (released straight after). Measured before the subject crop below is made, so the
        // two working-size copies (about 14 MB and 25 MB at 2048 px) are never held at the same time.
        if analysis.subjectMethod != .centre {
            trail.note(.subjectFocus, width: w, height: h)
            analysis.subjectFocus = autoreleasepool {
                VisionFrameAnalyzer.subjectFocus(image, mask: subjectMask, box: analysis.subjectBox,
                                                 creature: chosenCreature, frameCreature: frameCreature, config: config)
            }
        }

        // Focus inside the subject at working resolution. Ranking uses the texture-normalised measure.
        let region = analysis.subjectBox.padded(by: 0.08)
        var subjectCrop: LumaImage?
        // The subject weights are built once and reused for the head / rest split below.
        var subjectWeights: [Float]?
        // An empty weight map is a refused size (see `AnalysisBudget`): not measured, like a crop that cannot be
        // rendered.
        if let crop = LumaRenderer.render(image, region: region, maxLongEdge: config.workingSize),
           case let mapped = subjectMask.weights(width: crop.width, height: crop.height, region: region),
           mapped.count == crop.pixels.count {
            subjectCrop = crop
            let weights = FocusMeasure.inner(mapped, width: crop.width, height: crop.height, radius: VisionFrameAnalyzer.outlineMargin)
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
            let insideWeights = analysis.subjectMethod != .centre ? subjectMask.weights(width: frame.width, height: frame.height) : []
            if analysis.subjectMethod != .centre, insideWeights.count == frame.pixels.count {
                let inside = FocusMeasure.measure(frame, weights: insideWeights)
                let outside = FocusMeasure.measure(frame, weights: subjectMask.weights(width: frame.width, height: frame.height, inverted: true))
                analysis.subjectAtFrameScale = inside.sharpness
                analysis.backgroundSharpness = outside.sharpness
                backgroundAnisotropy = outside.anisotropy
            }
        }

        // Faces (people shots): capture quality of the best face.
        var faceObservations: [VNFaceObservation] = []
        if detectFaces {
            trail.note(.faces, width: w, height: h)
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
            trail.note(.people, width: w, height: h)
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
        trail.note(.subjectKind, width: w, height: h)
        analysis.kind = VisionFrameAnalyzer.subjectKind(handler: handler, faces: faceObservations,
                                                         bodies: analysis.humanBodies ?? [], pose: pose, config: config,
                                                         frameLabels: .some(frameLabels), regionCreature: chosenCreature)
        if analysis.kind?.kind == .animal { analysis.human = HumanProbe.observe(handler: handler) }  // person guard: hand / body pose

        // Eye: face landmarks for people, pose eye joints for cats and dogs, else the dark-blob heuristic.
        // All are measured and cached; `FrameAnalysis.gated(for:)` keeps only what the kind supports, so a
        // blob on a flower or a berry is never used as an eye.
        trail.note(.eye, width: w, height: h)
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
            trail.note(.regions, width: w, height: h)
            let hasSubject = analysis.subjectMethod != .centre
            func measureRegions(_ head: (box: NormRect, source: CullHeadSource)) -> CullRegionSharpness? {
                // A face box is the face itself and is measured whole; any other head box only on the
                // subject's own pixels.
                guard let headMeasure = VisionFrameAnalyzer.regionMeasure(image, region: head.box.padded(by: 0.1),
                                                                          mask: head.source != .face && hasSubject ? subjectMask : nil,
                                                                          maxLongEdge: config.workingSize) else { return nil }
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
            trail.note(.scene, width: frame.width, height: frame.height)
            var scene = SceneGeometry.measure(frame, grid: analysis.focusGrid)
            // The horizon on a frame-measure-size copy: Vision's horizon detector transforms its whole input
            // (an FFT), and at the working size that was a large allocation (crash report of 2026-12-20).
            // Two crash reports end inside that detector (a write through a failed allocation of its own), so
            // it gets only a small, valid copy, and does not run at all while memory is short: the edge-based
            // estimate above stands, as when Vision finds no horizon.
            if VisionFrameAnalyzer.horizonAllowed(availableMB: AnalysisLoad.availableMemoryMB(),
                                                  secondsSinceWarning: AnalysisMemoryPressure.shared.secondsSinceWarning(),
                                                  background: BackgroundCompute.isBackground,
                                                  addressSpaceFull: AddressSpaceGate.shared.isNearlyFull()),
               let small = VisionFrameAnalyzer.horizonInput(image, maxLongEdge: config.frameMeasureSize) {
                trail.note(.horizon, width: small.width, height: small.height)
                let horizon = VNDetectHorizonRequest()
                let horizonHandler = small === image ? handler : VNImageRequestHandler(cgImage: small, orientation: .up, options: [:])
                if (try? horizonHandler.performBackgroundSafe([horizon])) != nil, let found = horizon.results?.first {
                    scene.horizonTilt = Double(found.angle) * 180 / .pi
                    scene.horizonSource = "vision"
                }
            }
            analysis.scene = scene
        }

        // Overall aesthetics (iOS 18+).
        if #available(iOS 18.0, *) {
            trail.note(.aesthetics, width: w, height: h)
            let aesthetics = VNCalculateImageAestheticsScoresRequest()
            if (try? handler.performBackgroundSafe([aesthetics])) != nil, let observation = aesthetics.results?.first {
                analysis.aesthetics = Double(observation.overallScore)
                analysis.isUtility = observation.isUtility
            }
        }
        var millis: [String: Double] = ["Vision and focus measures": Double(DispatchTime.now().uptimeNanoseconds - started) / 1e6]

        // Learned models on the same downsized image (scaled to their input inside Core ML).
        if runModels {
            trail.note(.learnedModels, width: w, height: h)
            let learned = AssessmentModels.shared.assess(image)
            if !learned.scores.isEmpty { analysis.modelScores = learned.scores }
            millis.merge(learned.millis) { first, _ in first }
        }
        analysis.assessorMillis = millis
        return analysis
    }

    /// The image analysed: `image` itself up to a quarter over the working size (what every source hands over),
    /// else a copy reduced to the working size, so an oversized decode never reaches Vision or the grey copies
    /// at full size. Nil when it is too large to read or the copy cannot be made.
    static func workingImage(_ image: CGImage, workingSize: Int) -> CGImage? {
        let longEdge = max(image.width, image.height)
        let size = max(16, workingSize)
        if longEdge <= size + size / 4 { return image }
        // 200 megapixels: no camera photo is larger; a size beyond that is not decoded data.
        guard AnalysisBudget.pixelCount(width: image.width, height: image.height, limit: 200_000_000) != nil else { return nil }
        return CullImageResize.downsample(image, maxLongEdge: size)
    }

    /// Below this much memory left (MB, as iOS reports it) the horizon detector is not run.
    static let horizonMinMemoryMB = AnalysisLoad.criticalMemoryMB
    /// Nor within this many seconds of a memory warning.
    static let horizonQuietSeconds: TimeInterval = 10

    /// Whether Vision's horizon detector may run now. Unknown memory (Simulator, Mac) counts as enough. Never in
    /// the background (the overnight run): a crash report ends inside it, and the edge-based estimate is enough
    /// there (Vision's horizon only refines the tilt of landscapes).
    static func horizonAllowed(availableMB: Double?, secondsSinceWarning: TimeInterval?, background: Bool = false,
                               addressSpaceFull: Bool = false) -> Bool {
        // A crash report ends inside this detector, clearing a buffer whose allocation failed for lack of address
        // space: it does not run while address space is nearly used up.
        if background || addressSpaceFull { return false }
        if let availableMB, !(availableMB >= horizonMinMemoryMB) { return false }
        if let seconds = secondsSinceWarning, !(seconds >= horizonQuietSeconds) { return false }
        return true
    }

    /// The horizon detector's input: at most `maxLongEdge` px (it transforms its whole input), at least 16 px
    /// on each side; nil when no such copy can be made (then it does not run, rather than on the full image).
    static func horizonInput(_ image: CGImage, maxLongEdge: Int) -> CGImage? {
        guard maxLongEdge >= 16, let small = CullImageResize.downsample(image, maxLongEdge: maxLongEdge),
              small.width >= 16, small.height >= 16, max(small.width, small.height) <= maxLongEdge,
              AnalysisBudget.pixelCount(width: small.width, height: small.height) != nil else { return nil }
        return small
    }

    /// Pixels in from the subject's outline before they count as the subject (at the analysis size).
    static let outlineMargin = 3
    /// A head region with fewer subject pixels than this is not measured (it lies off the subject).
    static let minHeadPixels = 256

    /// One Core Image context for the face detectors (a detector made with no context makes a new one each
    /// time), without cached intermediates.
    static let faceContext = CIContext(options: [.cacheIntermediates: false])
    /// The same on the CPU: the GPU is not this app's while it is in the background (a frame still being
    /// measured when the person leaves finishes there).
    static let faceContextCPU = CIContext(options: [.cacheIntermediates: false, .useSoftwareRenderer: true])
    /// The context for a face detector made now.
    static var faceContextNow: CIContext { BackgroundCompute.cpuOnly ? faceContextCPU : faceContext }

    // MARK: Subject kind

    /// Faces and bodies (already detected), Vision's cat / dog recogniser and pose, and Vision's image
    /// classifier, combined by `SubjectKindClassifier`.
    /// `frameLabels`: the whole frame's classification when it already ran (`.some(nil)`: it failed); nil
    /// runs it here. `regionCreature`: the chosen subject region was classified as a creature.
    static func subjectKind(handler: VNImageRequestHandler, faces: [VNFaceObservation], bodies: [CullBody],
                            pose: VNAnimalBodyPoseObservation?, config: CullConfig,
                            frameLabels: [SubjectLabel]?? = nil, regionCreature: SubjectCreature? = nil) -> SubjectKindEvidence {
        var input = SubjectKindInputs()
        input.faceAreas = faces.map { Double($0.boundingBox.width * $0.boundingBox.height) }
        input.bodies = bodies.map { (area: $0.box.area, confidence: $0.confidence) }
        var animal: Double? = pose.map { Double($0.confidence) }
        let animals = VNRecognizeAnimalsRequest()
        if (try? handler.performBackgroundSafe([animals])) != nil, let found = animals.results {
            if let best = found.map({ Double($0.confidence) }).max() { animal = max(animal ?? 0, best) }
        }
        input.animalDetector = animal
        let labels: [SubjectLabel]? = frameLabels ?? classify(handler, region: nil)
        if let labels {
            input.labels = labels
            input.classifierRan = true
        } else {
            input.classifierRan = false
        }
        input.regionCreature = regionCreature
        return SubjectKindClassifier.decide(input, config: config.kinds)
    }

    /// Vision's image classifier on the whole image, or on `region` (frame coordinates, padded by a quarter
    /// for context) of the already decoded image. Labels of at least 5%, best first (at most 60); nil when
    /// the classifier failed (e.g. unavailable in the Simulator).
    static func classify(_ handler: VNImageRequestHandler, region: NormRect?) -> [SubjectLabel]? {
        let request = VNClassifyImageRequest()
        if let region {
            let padded = region.padded(by: 0.25)
            guard padded.width > 0, padded.height > 0 else { return nil }
            request.regionOfInterest = CGRect(x: padded.x, y: 1 - padded.y - padded.height, width: padded.width, height: padded.height)
        }
        guard (try? handler.performBackgroundSafe([request])) != nil, let found = request.results else { return nil }
        return found.filter { $0.confidence >= 0.05 }
            .sorted { $0.confidence > $1.confidence }
            .prefix(60)
            .map { SubjectLabel(identifier: $0.identifier, confidence: Double($0.confidence)) }
    }

    // MARK: Missed focus

    /// Subject acuity vs the crispest grid cell elsewhere (see `EdgeAcuity`, `MissedFocus`). The subject's
    /// pixels are those of its mask a few pixels in from the outline, so the background next to the
    /// outline does not count as the subject. nil when the frame could not be rendered.
    static func subjectFocus(_ image: CGImage, mask: SubjectMask, box: NormRect, creature: SubjectCreature?,
                             frameCreature: Double, config: CullConfig) -> SubjectFocusMeasure? {
        let full = NormRect(x: 0, y: 0, width: 1, height: 1)
        guard let frame = LumaRenderer.render(image, region: full, maxLongEdge: config.workingSize) else { return nil }
        let focus = SubjectFocusConfig.standard
        let dx = 4 / Double(frame.width), dy = 4 / Double(frame.height)
        let inside: (Double, Double) -> Bool = { x, y in
            guard x >= box.x, x <= box.x + box.width, y >= box.y, y <= box.y + box.height else { return false }
            return mask.value(atX: x, y: y) > 0.5 && mask.value(atX: x - dx, y: y) > 0.5 && mask.value(atX: x + dx, y: y) > 0.5
                && mask.value(atX: x, y: y - dy) > 0.5 && mask.value(atX: x, y: y + dy) > 0.5
        }
        // The subject counts only with enough structure to judge (MissedFocus.subjectAcuity).
        var measure = MissedFocus.measure(frame, inside: inside, box: box, config: focus)
        measure.creature = creature
        measure.frameCreature = frameCreature
        return measure
    }

    // MARK: Head region

    /// Focus measures of `region` (frame coordinates) at up to `maxLongEdge` pixels. With a `mask`, only the
    /// subject's own pixels count, a few pixels in from its outline: a box around a head also holds the
    /// background next to it, and sharp sticks behind a blurred head scored as a sharp head. nil when the
    /// region cannot be rendered or holds too few subject pixels (`minHeadPixels`).
    static func regionMeasure(_ image: CGImage, region: NormRect, mask: SubjectMask?, maxLongEdge: Int) -> FocusMeasures? {
        guard let crop = LumaRenderer.render(image, region: region, maxLongEdge: maxLongEdge) else { return nil }
        guard let mask else { return FocusMeasure.measure(crop) }
        let mapped = mask.weights(width: crop.width, height: crop.height, region: region)
        guard mapped.count == crop.pixels.count else { return nil }
        let weights = FocusMeasure.inner(mapped, width: crop.width, height: crop.height, radius: outlineMargin)
        guard weights.reduce(0, +) >= Float(minHeadPixels) else { return nil }
        return FocusMeasure.measure(crop, weights: weights)
    }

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
        // Clamped before `Int(_:)`: a tiny region makes these huge (or NaN), which would stop the app.
        func pixel(_ v: Double, _ limit: Int) -> Int { v.isNaN ? 0 : Int(min(Double(limit), max(0, v))) }
        let x0 = pixel(((box.x - region.x) / region.width * Double(width)).rounded(.down), width)
        let x1 = pixel(((box.x + box.width - region.x) / region.width * Double(width)).rounded(.up), width)
        let y0 = pixel(((box.y - region.y) / region.height * Double(height)).rounded(.down), height)
        let y1 = pixel(((box.y + box.height - region.y) / region.height * Double(height)).rounded(.up), height)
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
        if let detector = CIDetector(ofType: CIDetectorTypeFace, context: VisionFrameAnalyzer.faceContextNow, options: [CIDetectorAccuracy: CIDetectorAccuracyHigh]) {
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
        if let detector = CIDetector(ofType: CIDetectorTypeFace, context: VisionFrameAnalyzer.faceContextNow, options: [CIDetectorAccuracy: CIDetectorAccuracyHigh]) {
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
        // At least a pixel each way: a sliver gives a huge scale, and `Int(_:)` of it would stop the app.
        guard radius.isFinite, clamped.width * width >= 1, clamped.height * height >= 1,
              let crop = LumaRenderer.render(image, region: clamped, maxLongEdge: 256) else { return eye }
        let scale = Double(crop.width) / (clamped.width * width)
        // Clamped as Doubles: a joint Vision reports at NaN must not reach `Int(_:)`.
        let r = Int.clamped((radius * scale).rounded(), to: 1...crop.width + crop.height)
        let cx = Int.clamped(((eyeJoint.point.x - clamped.x) / clamped.width * Double(crop.width)).rounded(), to: -1...crop.width)
        let cy = Int.clamped(((eyeJoint.point.y - clamped.y) / clamped.height * Double(crop.height)).rounded(), to: -1...crop.height)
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
        guard weights.count == crop.pixels.count else { return eye }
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
        guard count > 0, count <= AnalysisBudget.maxPrintValues else { return nil }
        AnalysisTrail.shared.note(.featurePrint, bytes: count * MemoryLayout<Float>.size)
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

    /// One candidate per foreground instance: its box and area from the label buffer (one pass).
    static func instanceCandidates(_ labels: PixelBufferReader.Labels, instances: IndexSet) -> [SubjectCandidate] {
        guard let pixels = AnalysisBudget.pixelCount(width: labels.width, height: labels.height),
              labels.values.count >= pixels else { return [] }
        var counts = [Int](repeating: 0, count: 256)
        var minX = [Int](repeating: Int.max, count: 256), maxX = [Int](repeating: -1, count: 256)
        var minY = [Int](repeating: Int.max, count: 256), maxY = [Int](repeating: -1, count: 256)
        for y in 0..<labels.height {
            for x in 0..<labels.width {
                let label = Int(labels.values[y * labels.width + x])
                guard label > 0 else { continue }
                counts[label] += 1
                minX[label] = min(minX[label], x); maxX[label] = max(maxX[label], x)
                minY[label] = min(minY[label], y); maxY[label] = max(maxY[label], y)
            }
        }
        let total = Double(labels.width * labels.height)
        let present = counts.indices.filter { counts[$0] > 0 }
        let known = present.filter { instances.contains($0) }
        return (known.isEmpty ? present : known).map { label in
            let box = NormRect(x: Double(minX[label]) / Double(labels.width), y: Double(minY[label]) / Double(labels.height),
                               width: Double(maxX[label] - minX[label] + 1) / Double(labels.width),
                               height: Double(maxY[label] - minY[label] + 1) / Double(labels.height))
            return SubjectCandidate(box: box, area: Double(counts[label]) / total, source: .foregroundInstance, instance: label)
        }
    }

    /// One foreground instance as a mask in image coordinates.
    static func instanceMask(_ labels: PixelBufferReader.Labels, instance: Int) -> SubjectMask {
        let target = UInt8(clamping: instance)
        return SubjectMask(width: labels.width, height: labels.height, values: labels.values.map { $0 == target ? Float(1) : Float(0) })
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
        guard let count = AnalysisBudget.pixelCount(width: width, height: height),
              let base = CVPixelBufferGetBaseAddress(buffer) else { return nil }
        AnalysisTrail.shared.note(.maskLabels, width: width, height: height, bytes: count)
        let format = CVPixelBufferGetPixelFormatType(buffer)
        var values = [UInt8](repeating: 0, count: count)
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
        // A region with NaN or infinity (an odd box) renders nothing rather than an undefined crop.
        guard region.x.isFinite, region.y.isFinite, region.width.isFinite, region.height.isFinite, maxLongEdge >= 8 else { return nil }
        let cropRect = CGRect(x: (region.x * Double(image.width)).rounded(.down),
                              y: (region.y * Double(image.height)).rounded(.down),
                              width: (region.width * Double(image.width)).rounded(.down),
                              height: (region.height * Double(image.height)).rounded(.down))
        guard cropRect.width.isFinite, cropRect.height.isFinite, cropRect.width >= 8, cropRect.height >= 8,
              let cropped = image.cropping(to: cropRect), cropped.width >= 1, cropped.height >= 1 else { return nil }
        let longEdge = max(cropped.width, cropped.height)
        let scale = longEdge > maxLongEdge ? Double(maxLongEdge) / Double(longEdge) : 1
        let width = max(8, Int((Double(cropped.width) * scale).rounded()))
        let height = max(8, Int((Double(cropped.height) * scale).rounded()))
        // Checked before anything is allocated: a refused size renders nothing (the measurement is skipped).
        guard let count = AnalysisBudget.pixelCount(width: width, height: height) else { return nil }
        // A byte per pixel, then a Float per pixel.
        AnalysisTrail.shared.note(.greyCopy, width: width, height: height, bytes: count * 5)
        var bytes = [UInt8](repeating: 0, count: count)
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
        if BackgroundCompute.cpuOnly { VNRequest.useCPUOnly(requests) }
        try perform(requests)
    }
}

extension VNSequenceRequestHandler {
    /// `perform(_:on:)`, CPU-only while the app is in the background (as `performBackgroundSafe` above).
    func performBackgroundSafe(_ requests: [VNRequest], on buffer: CVPixelBuffer) throws {
        if BackgroundCompute.cpuOnly { VNRequest.useCPUOnly(requests) }
        try perform(requests, on: buffer)
    }
}

extension VNRequest {
    /// Puts every stage of each request on the CPU: the compute-device choice newer requests read, and the
    /// older flag the others read.
    static func useCPUOnly(_ requests: [VNRequest]) {
        for request in requests {
            // The flag first: setting it clears a device chosen before it.
            request.usesCPUOnly = true
            if let stages = try? request.supportedComputeStageDevices {
                for (stage, devices) in stages {
                    if let cpu = devices.first(where: { if case .cpu = $0 { return true } else { return false } }) {
                        request.setComputeDevice(cpu, for: stage)
                    }
                }
            }
        }
    }

    /// The request runs only on the CPU (every stage that offers a choice is on the CPU).
    var runsOnCPUOnly: Bool {
        guard let stages = try? supportedComputeStageDevices else { return usesCPUOnly }
        for (stage, devices) in stages where devices.contains(where: { if case .cpu = $0 { return true } else { return false } }) {
            guard let chosen = computeDevice(for: stage), case .cpu = chosen else { return false }
        }
        return true
    }
}
