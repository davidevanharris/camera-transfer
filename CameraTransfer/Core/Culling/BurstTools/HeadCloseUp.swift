import Foundation
import CoreGraphics

// Head close-ups across a burst: one tight crop per frame of the eye, else the head, else the subject, side by
// side, so the sharpest eye can be picked at a glance. Pure maths only (which box, how much padding, square,
// kept inside the frame); the view crops images the review already has decoded. Uses only boxes the analysis
// cached: animal and generic subject boxes, and for people the detected face box (detection only, nothing more).

/// What a close-up is centred on, best first.
enum HeadCropSource: String, Equatable, Sendable {
    case eye, head, face, subject, centre

    /// "Eye", "Head", "Face", "Subject", "Centre" (for VoiceOver).
    var label: String {
        switch self {
        case .eye: return "Eye"
        case .head: return "Head"
        case .face: return "Face"
        case .subject: return "Subject"
        case .centre: return "Centre"
        }
    }
}

/// The cached evidence for one frame's close-up (normalised, top-left origin).
struct HeadCropInputs: Equatable, Sendable {
    /// People: only the face box is used.
    var isPerson = false
    /// The reliable eye point (`CullSessionModel.anchor`), never a raw guess.
    var eyePoint: NormPoint?
    /// Eye radius as a fraction of the subject box's long side (`EyeBlob.radius`), when measured.
    var eyeRadiusInSubject: Double?
    /// Head region (face box or pose head, or the head region the sharpness was measured in).
    var headBox: NormRect?
    /// People: the largest detected face.
    var faceBox: NormRect?
    /// The subject box; nil when the analysis found none (centre stand-in).
    var subjectBox: NormRect?
    /// Detail measured in the head (or face) region: compare only within a burst. nil when not cached.
    var sharpness: Double?

    init(isPerson: Bool = false, eyePoint: NormPoint? = nil, eyeRadiusInSubject: Double? = nil, headBox: NormRect? = nil,
         faceBox: NormRect? = nil, subjectBox: NormRect? = nil, sharpness: Double? = nil) {
        self.isPerson = isPerson
        self.eyePoint = eyePoint
        self.eyeRadiusInSubject = eyeRadiusInSubject
        self.headBox = headBox
        self.faceBox = faceBox
        self.subjectBox = subjectBox
        self.sharpness = sharpness
    }

    /// From a cached analysis. `eyeAnchor` is the reliable eye point; `isPerson` the burst's kind when known.
    init(analysis: FrameAnalysis?, eyeAnchor: CGPoint?, isPerson: Bool? = nil) {
        let person = isPerson ?? (analysis?.kind?.kind == .person)
        self.isPerson = person
        guard let analysis else { return }
        if analysis.subjectMethod != .centre { subjectBox = analysis.subjectBox }
        if person {
            let face = (analysis.faces ?? []).max { $0.box.area < $1.box.area }
            faceBox = face?.box
            sharpness = face?.sharpness
            return
        }
        if let anchor = eyeAnchor { eyePoint = NormPoint(x: Double(anchor.x), y: Double(anchor.y)) }
        if let eye = analysis.eye {
            eyeRadiusInSubject = eye.blobs.first.map(\.radius)
            headBox = eye.headBox
        }
        if let regions = analysis.regions, regions.headSource != .sharpestPatch {
            if headBox == nil { headBox = regions.headBox }
            sharpness = regions.head
        }
    }
}

enum HeadCloseUp {
    /// Padding added around a head, face or subject box, as a fraction of its size on each side.
    static let headPadding = 0.25
    static let facePadding = 0.3
    static let subjectPadding = 0.08
    /// An eye crop is this share of the head box's long side.
    static let eyeShareOfHead = 0.6
    /// An eye crop is this many eye radii across (when the eye's size was measured).
    static let eyeRadiiAcross = 8.0
    /// Without a head or radius: this share of the subject's long side, else of the frame's long side.
    static let eyeShareOfSubject = 0.3
    static let eyeShareOfFrame = 0.08
    /// No crop is smaller than this share of the frame's long side (a tiny crop of a preview is just mush).
    static let minimumShareOfLongEdge = 0.04
    /// The centre stand-in: a square this share of the short side.
    static let centreShareOfShortEdge = 0.4

    struct Crop: Equatable, Sendable {
        /// Normalised, top-left origin, inside 0...1; square in pixels for the image it was made for.
        var rect: NormRect
        var source: HeadCropSource
    }

    /// The close-up for an image `width` x `height` pixels (any size: the review image, a preview or a
    /// thumbnail of the same photo give the same region).
    static func crop(_ inputs: HeadCropInputs, width: Double, height: Double) -> Crop {
        guard width > 0, height > 0 else { return Crop(rect: NormRect(x: 0, y: 0, width: 1, height: 1), source: .centre) }
        let long = max(width, height)
        // Everything in pixels from here: (centre x, centre y, side).
        func px(_ r: NormRect) -> (cx: Double, cy: Double, w: Double, h: Double) {
            (r.midX * width, r.midY * height, r.width * width, r.height * height)
        }
        let (cx, cy, cropSide, source): (Double, Double, Double, HeadCropSource) = {
            if inputs.isPerson {
                if let face = valid(inputs.faceBox) {
                    let p = px(face)
                    return (p.cx, p.cy, max(p.w, p.h) * (1 + 2 * facePadding), .face)
                }
            } else {
                if let eye = inputs.eyePoint, (0...1).contains(eye.x), (0...1).contains(eye.y) {
                    let eyeSide: Double
                    if let head = valid(inputs.headBox) {
                        let p = px(head)
                        eyeSide = max(p.w, p.h) * eyeShareOfHead
                    } else if let radius = inputs.eyeRadiusInSubject, radius > 0, let subject = valid(inputs.subjectBox) {
                        let p = px(subject)
                        eyeSide = radius * max(p.w, p.h) * eyeRadiiAcross
                    } else if let subject = valid(inputs.subjectBox) {
                        let p = px(subject)
                        eyeSide = max(p.w, p.h) * eyeShareOfSubject
                    } else {
                        eyeSide = long * eyeShareOfFrame
                    }
                    return (eye.x * width, eye.y * height, eyeSide, .eye)
                }
                if let head = valid(inputs.headBox) {
                    let p = px(head)
                    return (p.cx, p.cy, max(p.w, p.h) * (1 + 2 * headPadding), .head)
                }
            }
            if let subject = valid(inputs.subjectBox) {
                let p = px(subject)
                return (p.cx, p.cy, max(p.w, p.h) * (1 + 2 * subjectPadding), .subject)
            }
            return (width / 2, height / 2, min(width, height) * centreShareOfShortEdge, .centre)
        }()
        let rect = square(centreX: cx, centreY: cy, side: cropSide, width: width, height: height)
        return Crop(rect: rect, source: source)
    }

    /// A square of `side` pixels centred on the point, at least the minimum size, at most the short side, slid
    /// (not shrunk) to stay inside the image. Normalised.
    static func square(centreX: Double, centreY: Double, side: Double, width: Double, height: Double) -> NormRect {
        let short = min(width, height)
        let minimum = min(short, max(width, height) * minimumShareOfLongEdge)
        let s = min(short, max(minimum, side.isFinite ? side : minimum))
        let x = clamp(centreX - s / 2, 0, width - s)
        let y = clamp(centreY - s / 2, 0, height - s)
        return NormRect(x: x / width, y: y / height, width: s / width, height: s / height)
    }

    /// The crop in whole pixels of an image `width` x `height`, inside it and at least 1 px.
    static func pixelRect(_ rect: NormRect, width: Int, height: Int) -> CGRect {
        guard width > 0, height > 0 else { return .zero }
        let x0 = Int((clamp(rect.x, 0, 1) * Double(width)).rounded(.down))
        let y0 = Int((clamp(rect.y, 0, 1) * Double(height)).rounded(.down))
        let x1 = Int((clamp(rect.x + rect.width, 0, 1) * Double(width)).rounded(.up))
        let y1 = Int((clamp(rect.y + rect.height, 0, 1) * Double(height)).rounded(.up))
        let x = min(x0, width - 1), y = min(y0, height - 1)
        return CGRect(x: x, y: y, width: max(1, min(x1, width) - x), height: max(1, min(y1, height) - y))
    }

    /// Each frame's sharpness as a whole percent of the sharpest in the burst (frames without a value are left
    /// out; nothing when no frame has a positive value).
    static func relativeSharpness<ID: Hashable>(_ values: [ID: Double?]) -> [ID: Int] {
        let known = values.compactMapValues { $0 }.filter { $0.value.isFinite && $0.value >= 0 }
        guard let best = known.values.max(), best > 0 else { return [:] }
        return known.mapValues { Int(($0 / best * 100).rounded()) }
    }

    /// Under a close-up: "Sharpest" for the best, else "87%" (nil without a value).
    static func sharpnessCaption(percent: Int?) -> String? {
        guard let percent else { return nil }
        return percent >= 100 ? "Sharpest" : "\(percent)%"
    }

    /// VoiceOver: "Frame 3 of 12, eye close-up, 87% as sharp as the sharpest".
    static func accessibilityLabel(index: Int, count: Int, source: HeadCropSource, percent: Int?) -> String {
        var parts = ["Frame \(index + 1) of \(count)", "\(source.label.lowercased()) close-up"]
        if let percent {
            parts.append(percent >= 100 ? "the sharpest" : "\(percent)% as sharp as the sharpest")
        }
        return parts.joined(separator: ", ")
    }

    private static func valid(_ rect: NormRect?) -> NormRect? {
        guard let rect, rect.width > 0, rect.height > 0, rect.width.isFinite, rect.height.isFinite,
              rect.x.isFinite, rect.y.isFinite, rect.x < 1, rect.y < 1, rect.x + rect.width > 0, rect.y + rect.height > 0 else { return nil }
        return rect
    }

    private static func clamp(_ v: Double, _ lo: Double, _ hi: Double) -> Double {
        guard hi >= lo else { return lo }
        return min(hi, max(lo, v.isFinite ? v : lo))
    }
}
