import Foundation

// EXPERIMENTAL, not wired into the app yet: the pure planning for an optional "everyone smiling" composite
// of a group burst. Rendering (Vision image registration to align frames, Core Image blending at full
// resolution, saving a new file / Photos asset, before/after preview) is not built; see the report.
// Nothing here touches files or photos.

enum GroupComposite {
    /// Faces of two aligned frames match when their boxes overlap at least this much (IoU).
    static let minFaceOverlap = 0.5
    /// Frames whose alignment moves the image by more than this (fraction of the frame) are refused.
    static let maxAlignmentShift = 0.03
    /// A replacement face must score at least this much higher than the base frame's face.
    static let minImprovement = 0.1

    enum Refusal: Error, Equatable, Sendable {
        case notEnoughFrames
        case noFaces
        case unstableFraming(CullContentID)
        case facesDoNotMatch(CullContentID)
        case nothingToImprove

        var message: String {
            switch self {
            case .notEnoughFrames: return "A composite needs at least two frames."
            case .noFaces: return "No faces were found in the base frame."
            case .unstableFraming: return "The framing changes too much between frames to align them reliably."
            case .facesDoNotMatch: return "The faces could not be matched between frames with confidence."
            case .nothingToImprove: return "Every face already looks its best in the base frame."
            }
        }
    }

    /// One face to take from another frame.
    struct Replacement: Equatable, Sendable {
        /// Index of the face in the base frame.
        let baseFace: Int
        let sourceFrame: CullContentID
        /// Region to blend (base frame coordinates), the face box grown for hair and chin.
        let region: NormRect
    }

    struct Plan: Equatable, Sendable {
        let base: CullContentID
        let replacements: [Replacement]
        /// Frames used, the base first ("Composite of N frames").
        var frameCount: Int { 1 + Set(replacements.map(\.sourceFrame)).count }
    }

    /// Matches each base face to a face of `other` (already shifted by the alignment offset into base
    /// coordinates). Greedy by overlap; nil when any base face has no confident match.
    static func matchFaces(base: [NormRect], other: [NormRect], offset: (dx: Double, dy: Double)) -> [Int: Int]? {
        let shifted = other.map { NormRect(x: $0.x + offset.dx, y: $0.y + offset.dy, width: $0.width, height: $0.height) }
        var pairs: [(base: Int, other: Int, overlap: Double)] = []
        for (i, a) in base.enumerated() {
            for (j, b) in shifted.enumerated() {
                let o = VisionFrameAnalyzer.overlap(a, b)
                if o >= minFaceOverlap { pairs.append((i, j, o)) }
            }
        }
        pairs.sort { $0.overlap > $1.overlap }
        var result: [Int: Int] = [:]
        var used: Set<Int> = []
        for pair in pairs where result[pair.base] == nil && !used.contains(pair.other) {
            result[pair.base] = pair.other
            used.insert(pair.other)
        }
        return result.count == base.count ? result : nil
    }

    /// Plans the composite: for each face of `base`, the frame where that person scores best ("most
    /// flattering"); `offsets` are the alignment translations from each frame to the base (normalised).
    static func plan(base: CullContentID,
                     faces: [CullContentID: [CullFace]],
                     offsets: [CullContentID: (dx: Double, dy: Double)],
                     config: CullConfig) -> Result<Plan, Refusal> {
        guard faces.count >= 2 else { return .failure(.notEnoughFrames) }
        guard let baseFaces = faces[base], !baseFaces.isEmpty else { return .failure(.noFaces) }
        let maxSharpness = faces.values.flatMap { $0 }.compactMap(\.sharpness).max() ?? 0
        func score(_ face: CullFace) -> Double {
            CullPeopleScoring.flattering(face, relativeSharpness: maxSharpness > 0 ? (face.sharpness ?? 0) / maxSharpness : 0.5, config: config)
        }
        var best: [(score: Double, frame: CullContentID)] = baseFaces.map { (score($0), base) }
        for frame in faces.keys.sorted() where frame != base {
            guard let offset = offsets[frame], abs(offset.dx) <= maxAlignmentShift, abs(offset.dy) <= maxAlignmentShift else {
                return .failure(.unstableFraming(frame))
            }
            let list = faces[frame] ?? []
            guard let match = matchFaces(base: baseFaces.map(\.box), other: list.map(\.box), offset: offset) else {
                return .failure(.facesDoNotMatch(frame))
            }
            for (baseIndex, otherIndex) in match {
                let candidate = score(list[otherIndex])
                if candidate >= best[baseIndex].score + minImprovement {
                    best[baseIndex] = (candidate, frame)
                }
            }
        }
        let replacements = best.enumerated().compactMap { index, choice -> Replacement? in
            guard choice.frame != base else { return nil }
            return Replacement(baseFace: index, sourceFrame: choice.frame, region: blendRegion(baseFaces[index].box))
        }
        guard !replacements.isEmpty else { return .failure(.nothingToImprove) }
        return .success(Plan(base: base, replacements: replacements))
    }

    /// The face box grown by 25% sideways and 35% up and down (hair, chin), clamped to the frame.
    static func blendRegion(_ face: NormRect) -> NormRect {
        let x0 = max(0, face.x - 0.25 * face.width)
        let y0 = max(0, face.y - 0.35 * face.height)
        let x1 = min(1, face.x + 1.25 * face.width)
        let y1 = min(1, face.y + 1.35 * face.height)
        return NormRect(x: x0, y: y0, width: max(0, x1 - x0), height: max(0, y1 - y0))
    }

    /// Feathered mask: 1 inside the region shrunk by the feather width, falling linearly to 0 at its edge.
    /// The feather is 20% of the region's smaller side.
    static func maskAlpha(x: Double, y: Double, region: NormRect) -> Double {
        let feather = 0.2 * min(region.width, region.height)
        guard feather > 0 else { return 0 }
        let inside = min(x - region.x, region.x + region.width - x, y - region.y, region.y + region.height - y)
        return min(1, max(0, inside / feather))
    }

    /// File name for the composite, never the original's: "P1010001 Composite of 4 frames.jpg".
    static func filename(base: String, frames: Int) -> String {
        "\(base) Composite of \(frames) frames.jpg"
    }
}
