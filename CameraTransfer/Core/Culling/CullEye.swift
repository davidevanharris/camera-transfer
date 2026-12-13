import Foundation

// Open-eye tie-breaker. Vision has no "is this bird's eye open" API: it offers face landmarks and a blink
// flag for people (Vision / Core Image), and an animal body pose with eye joints for cats and dogs only
// (VNDetectAnimalBodyPoseRequest, iOS 17). For birds and other animals the app looks for an honest image
// cue instead: a dark, round blob in the subject, ideally with a bright catchlight. Anything that is not
// clearly open or clearly closed is `.uncertain`, and an uncertain eye never changes a ranking.

enum EyeState: String, Codable, Sendable {
    case open
    case closed
    case uncertain

    var label: String {
        switch self {
        case .open: return "Eye open"
        case .closed: return "Eye closed"
        case .uncertain: return "Eye uncertain"
        }
    }
}

/// How the eye evidence was obtained.
enum EyeSource: String, Codable, Sendable {
    /// People: Vision face landmarks (eye aspect ratio) plus Core Image's blink flags.
    case face
    /// Cats and dogs: Vision animal body pose eye joint, measured with the blob probe.
    case animalPose
    /// Anything else (birds...): dark round blobs found in the subject region.
    case blob

    var label: String {
        switch self {
        case .face: return "face landmarks"
        case .animalPose: return "animal pose (cat/dog)"
        case .blob: return "dark-blob heuristic"
        }
    }
}

/// A point in normalised image coordinates, origin top-left, 0...1.
struct NormPoint: Codable, Hashable, Sendable {
    var x: Double
    var y: Double

    func distance(to other: NormPoint) -> Double {
        ((x - other.x) * (x - other.x) + (y - other.y) * (y - other.y)).squareRoot()
    }
}

/// Dark-blob measures at one place.
struct EyeBlob: Codable, Hashable, Sendable {
    /// Centre in frame coordinates.
    var centre: NormPoint
    /// Centre relative to the subject box (0...1 inside it), to compare the frames of a burst.
    var inSubject: NormPoint
    /// Radius as a fraction of the subject box's long side.
    var radius: Double
    /// Mean over the four sides of (side − core) / (ring + 0.05); > 0 means darker than its surroundings.
    var contrast: Double
    /// Weakest side contrast / strongest side contrast: 1 = darker than all four sides, ~0 = an edge or line.
    var roundness: Double
    /// (brightest core pixel − core mean) / (ring + 0.05): a catchlight.
    var highlight: Double

    var score: Double { max(0, contrast) * roundness }
}

/// What the analyser found about the subject's eye. Stored in `FrameAnalysis`.
struct EyeObservation: Codable, Hashable, Sendable {
    var source: EyeSource
    /// Where the eye is (frame coordinates), when known. For `.blob`, the best candidate's centre.
    var location: NormPoint?
    /// Head region (face box or pose head joints), when known.
    var headBox: NormRect?
    /// People: landmark eye height / width, mean over the eyes found.
    var aspectRatio: Double?
    /// People: Core Image's blink detector reports both eyes closed (nil when it did not run or found no face).
    var blinkBothClosed: Bool?
    /// Animal pose: confidence (0...1) of the eye joint used.
    var jointConfidence: Double?
    /// Pose: the blob measured at the eye joint. Blob: the best candidates, best first.
    var blobs: [EyeBlob] = []
}

// MARK: - Blob detector (pure, on luminance)

enum EyeBlobDetector {
    /// A blob in pixel coordinates of the searched image.
    struct PixelBlob: Equatable, Sendable {
        var x: Int
        var y: Int
        var radius: Int
        var contrast: Double
        var roundness: Double
        var highlight: Double

        var score: Double { max(0, contrast) * roundness }
    }

    /// Summed-area table for O(1) rectangle means.
    struct Integral {
        let width: Int
        let height: Int
        private let sums: [Double]

        init(_ image: LumaImage) {
            width = image.width
            height = image.height
            let stride = width + 1
            var table = [Double](repeating: 0, count: (width + 1) * (height + 1))
            for y in 0..<height {
                var row = 0.0
                for x in 0..<width {
                    row += Double(image.pixels[y * width + x])
                    table[(y + 1) * stride + x + 1] = table[y * stride + x + 1] + row
                }
            }
            sums = table
        }

        /// Mean over x0..<x1, y0..<y1 (clamped to the image); nil when empty.
        func mean(_ x0: Int, _ y0: Int, _ x1: Int, _ y1: Int) -> Double? {
            let ax = max(0, min(width, x0)), bx = max(0, min(width, x1))
            let ay = max(0, min(height, y0)), by = max(0, min(height, y1))
            guard bx > ax, by > ay else { return nil }
            let stride = width + 1
            let total = sums[by * stride + bx] - sums[ay * stride + bx] - sums[by * stride + ax] + sums[ay * stride + ax]
            return total / Double((bx - ax) * (by - ay))
        }
    }

    /// Measures a dark blob of radius `r` centred at (x, y): an inscribed core square against four side
    /// rectangles (left, right, top, bottom) of the surrounding ring. Nil when the ring leaves the image.
    static func probe(_ image: LumaImage, _ integral: Integral, x: Int, y: Int, r: Int, measureHighlight: Bool = true) -> PixelBlob? {
        guard r >= 1, x - 2 * r >= 0, y - 2 * r >= 0, x + 2 * r < image.width, y + 2 * r < image.height else { return nil }
        let a = max(1, Int((0.7 * Double(r)).rounded()))
        guard let core = integral.mean(x - a, y - a, x + a + 1, y + a + 1),
              let left = integral.mean(x - 2 * r, y - r, x - r, y + r + 1),
              let right = integral.mean(x + r + 1, y - r, x + 2 * r + 1, y + r + 1),
              let top = integral.mean(x - r, y - 2 * r, x + r + 1, y - r),
              let bottom = integral.mean(x - r, y + r + 1, x + r + 1, y + 2 * r + 1) else { return nil }
        let ring = (left + right + top + bottom) / 4
        let d = ring + 0.05
        let sides = [left, right, top, bottom].map { ($0 - core) / d }
        let contrast = sides.reduce(0, +) / 4
        let strongest = sides.max() ?? 0
        let weakest = sides.min() ?? 0
        let roundness = strongest > 0 ? max(0, weakest) / strongest : 0
        var brightest = Float(core)
        for yy in (y - a)...(y + a) where measureHighlight {
            for xx in (x - a)...(x + a) {
                brightest = max(brightest, image.pixels[yy * image.width + xx])
            }
        }
        let highlight = (Double(brightest) - core) / d
        return PixelBlob(x: x, y: y, radius: r, contrast: contrast, roundness: roundness, highlight: highlight)
    }

    /// Radii from `minRadius` to `maxRadius`, growing by ~40% a step.
    static func radii(min minRadius: Int, max maxRadius: Int) -> [Int] {
        var result: [Int] = []
        var r = max(1, minRadius)
        while r <= maxRadius {
            result.append(r)
            r = max(r + 1, Int((Double(r) * 1.4).rounded()))
        }
        return result
    }

    /// The strongest dark round blobs, best first, at least 1.5 radii apart. `weights` (same size as the
    /// image) restricts centres to the subject (weight ≥ 0.5).
    static func search(_ image: LumaImage,
                       weights: [Float]? = nil,
                       minRadius: Int,
                       maxRadius: Int,
                       limit: Int = 6,
                       minContrast: Double = 0.15,
                       minRoundness: Double = 0.35) -> [PixelBlob] {
        guard image.width >= 8, image.height >= 8 else { return [] }
        if let weights { precondition(weights.count == image.pixels.count, "weights must match the image") }
        let integral = Integral(image)
        var candidates: [PixelBlob] = []
        for r in radii(min: minRadius, max: maxRadius) {
            let step = max(1, r / 3)
            var y = 2 * r
            while y < image.height - 2 * r {
                var x = 2 * r
                while x < image.width - 2 * r {
                    if weights.map({ $0[y * image.width + x] >= 0.5 }) ?? true,
                       let blob = probe(image, integral, x: x, y: y, r: r, measureHighlight: false),
                       blob.contrast >= minContrast, blob.roundness >= minRoundness {
                        candidates.append(blob)
                    }
                    x += step
                }
                y += step
            }
        }
        candidates.sort { $0.score != $1.score ? $0.score > $1.score : ($0.y, $0.x, $0.radius) < ($1.y, $1.x, $1.radius) }
        var result: [PixelBlob] = []
        for candidate in candidates {
            let apart = result.allSatisfy { kept in
                let dx = Double(candidate.x - kept.x)
                let dy = Double(candidate.y - kept.y)
                let minimum = 1.5 * Double(max(candidate.radius, kept.radius))
                return dx * dx + dy * dy > minimum * minimum
            }
            if apart { result.append(candidate) }
            if result.count >= limit { break }
        }
        return result.map { probe(image, integral, x: $0.x, y: $0.y, r: $0.radius) ?? $0 }
    }

    /// The best-scoring blob of radius `r` within ±`within` pixels of (x, y) (pose eye joints are not exact).
    static func probeNear(_ image: LumaImage, x: Int, y: Int, r: Int, within: Int) -> PixelBlob? {
        let integral = Integral(image)
        var best: PixelBlob?
        let step = max(1, r / 3)
        var dy = -within
        while dy <= within {
            var dx = -within
            while dx <= within {
                if let blob = probe(image, integral, x: x + dx, y: y + dy, r: r),
                   best.map({ blob.score > $0.score }) ?? true {
                    best = blob
                }
                dx += step
            }
            dy += step
        }
        return best
    }

    /// Converts a pixel blob found in a crop that covers `region` of the frame.
    static func normalised(_ blob: PixelBlob, cropWidth: Int, cropHeight: Int, region: NormRect, subjectBox: NormRect) -> EyeBlob {
        let cx = region.x + (Double(blob.x) + 0.5) / Double(cropWidth) * region.width
        let cy = region.y + (Double(blob.y) + 0.5) / Double(cropHeight) * region.height
        let pixelsPerFrameX = Double(cropWidth) / max(region.width, 1e-9)
        let pixelsPerFrameY = Double(cropHeight) / max(region.height, 1e-9)
        // Subject long side in crop pixels.
        let longSide = max(subjectBox.width * pixelsPerFrameX, subjectBox.height * pixelsPerFrameY, 1)
        let inSubject = NormPoint(x: subjectBox.width > 0 ? (cx - subjectBox.x) / subjectBox.width : 0.5,
                                  y: subjectBox.height > 0 ? (cy - subjectBox.y) / subjectBox.height : 0.5)
        return EyeBlob(centre: NormPoint(x: cx, y: cy),
                       inSubject: inSubject,
                       radius: Double(blob.radius) / longSide,
                       contrast: blob.contrast,
                       roundness: blob.roundness,
                       highlight: blob.highlight)
    }
}

// MARK: - Classification (pure)

/// One frame as the burst-level eye decision sees it.
struct EyeFrame: Sendable {
    let id: CullContentID
    let eye: EyeObservation?
    let featurePrint: Data?
    let sharpness: Double
}

enum EyeClassifier {
    /// A blob that looks like an open eye: dark and round, with a catchlight or very dark and very round.
    static func looksOpen(_ blob: EyeBlob, config: CullConfig) -> Bool {
        guard blob.contrast >= config.eyeOpenContrast, blob.roundness >= config.eyeOpenRoundness else { return false }
        return blob.highlight >= config.eyeCatchlight
            || (blob.contrast >= config.eyeDarkOpenContrast && blob.roundness >= config.eyeDarkOpenRoundness)
    }

    /// The state from this frame alone.
    static func frameState(_ eye: EyeObservation, config: CullConfig) -> EyeState {
        switch eye.source {
        case .face:
            let aspect = eye.aspectRatio
            if eye.blinkBothClosed == true {
                // Two detectors disagreeing: say so.
                if let aspect, aspect >= config.faceOpenAspect { return .uncertain }
                return .closed
            }
            guard let aspect else { return .uncertain }
            if aspect >= config.faceOpenAspect { return .open }
            if aspect <= config.faceClosedAspect { return .closed }
            return .uncertain
        case .animalPose:
            guard let blob = eye.blobs.first else { return .uncertain }
            if looksOpen(blob, config: config) { return .open }
            if blob.contrast < config.eyeClosedContrast,
               blob.highlight < config.eyeCatchlight,
               (eye.jointConfidence ?? 0) >= config.eyePoseClosedConfidence {
                return .closed
            }
            return .uncertain
        case .blob:
            // One frame alone can show an open eye, never prove a closed one (the head may be turned).
            return eye.blobs.contains { looksOpen($0, config: config) } ? .open : .uncertain
        }
    }

    /// States for the frames of one burst. Frames without eye evidence are left out. A blob frame becomes
    /// `.closed` only when another frame of the burst in the same pose (feature prints close) shows an open
    /// eye, this frame is about as sharp, and there is no dark blob where that eye was.
    static func burstStates(_ frames: [EyeFrame], config: CullConfig) -> [CullContentID: EyeState] {
        var states: [CullContentID: EyeState] = [:]
        for frame in frames {
            if let eye = frame.eye { states[frame.id] = frameState(eye, config: config) }
        }
        let references: [(frame: EyeFrame, blob: EyeBlob)] = frames.compactMap { frame in
            guard states[frame.id] == .open, let eye = frame.eye, eye.source == .blob,
                  let blob = eye.blobs.first(where: { looksOpen($0, config: config) }) else { return nil }
            return (frame, blob)
        }
        guard !references.isEmpty else { return states }
        for frame in frames where states[frame.id] == .uncertain {
            guard let eye = frame.eye, eye.source == .blob, let print = frame.featurePrint else { continue }
            for reference in references {
                guard let other = reference.frame.featurePrint,
                      let distance = FeaturePrintMath.distance(print, other),
                      distance <= config.eyeSamePoseDistance,
                      reference.frame.sharpness > 0,
                      frame.sharpness / reference.frame.sharpness >= config.eyeMinRelativeSharpness else { continue }
                let darkThere = eye.blobs.contains { blob in
                    blob.inSubject.distance(to: reference.blob.inSubject) <= config.eyeMatchDistance
                        && blob.contrast >= config.eyeReferenceContrast
                }
                if !darkThere {
                    states[frame.id] = .closed
                    break
                }
            }
        }
        return states
    }

    /// Where head-locked zoom should centre for this frame, or nil when the eye/head position is not
    /// reliable (the zoom then keeps the same position).
    static func anchor(_ eye: EyeObservation?, state: EyeState?, config: CullConfig) -> NormPoint? {
        guard let eye else { return nil }
        switch eye.source {
        case .face:
            return eye.location ?? eye.headBox.map { NormPoint(x: $0.midX, y: $0.midY) }
        case .animalPose:
            guard (eye.jointConfidence ?? 0) >= config.eyePoseMinConfidence else { return nil }
            return eye.location
        case .blob:
            guard state == .open else { return nil }
            return eye.blobs.first { looksOpen($0, config: config) }?.centre
        }
    }
}
