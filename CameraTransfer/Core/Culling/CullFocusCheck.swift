import Foundation
import CoreGraphics

/// "Focus Check": one tap shows the place that decides whether a photo is sharp, at 100%. People and
/// animals: the detected eye, else the head, else the subject. Plants, scenes and objects (no anatomy):
/// the sharpest area of the subject the analysis measured, else the sharpest part of the frame, else the
/// subject. The words never name a body part the subject does not have.
enum CullFocusCheck {
    enum Target: String, Equatable, Sendable {
        case eye, head, subject, sharpestArea, centre
    }

    struct Result: Equatable, Sendable {
        /// Normalised image point, top-left origin.
        var point: CGPoint
        var target: Target
        /// The eye or head may be named (animals only; people are "the subject").
        var namesAnatomy = false

        /// "100% on the eye" (animals), "100% on the subject", "100% on the sharpest area".
        var phrase: String {
            switch target {
            case .eye: return namesAnatomy ? "100% on the eye" : "100% on the subject"
            case .head: return namesAnatomy ? "100% on the head" : "100% on the subject"
            case .subject: return "100% on the subject"
            case .sharpestArea: return "100% on the sharpest area"
            case .centre: return "100% on the centre"
            }
        }
    }

    struct Inputs: Equatable, Sendable {
        /// The reliable eye (or face) point (`CullSessionModel.anchor`).
        var eye: CGPoint?
        /// Head region (face box or pose head), when known.
        var headBox: NormRect?
        /// Whether head / eye words and targets apply (people, animals, unclassified).
        var allowsAnatomy: Bool
        /// Animals: the words may say "eye" and "head".
        var isAnimal = false
        /// The sharpest cell of the subject (`FrameAnalysis.areaRegions.headBox`).
        var sharpestPatch: NormRect?
        /// Detail in a 3×3 grid over the frame, row-major.
        var focusGrid: [Double]?
        /// The subject box; nil when the analysis found none.
        var subjectBox: NormRect?
    }

    static func target(_ inputs: Inputs) -> Result {
        if inputs.allowsAnatomy {
            if let eye = inputs.eye { return Result(point: clamp(eye), target: .eye, namesAnatomy: inputs.isAnimal) }
            if let head = inputs.headBox {
                return Result(point: clamp(CGPoint(x: head.midX, y: head.midY)), target: .head, namesAnatomy: inputs.isAnimal)
            }
            if let subject = inputs.subjectBox { return Result(point: clamp(CGPoint(x: subject.midX, y: subject.midY)), target: .subject) }
            if let cell = sharpestCell(inputs.focusGrid) { return Result(point: cell, target: .sharpestArea) }
            return Result(point: CGPoint(x: 0.5, y: 0.5), target: .centre)
        }
        if let patch = inputs.sharpestPatch { return Result(point: clamp(CGPoint(x: patch.midX, y: patch.midY)), target: .sharpestArea) }
        if let cell = sharpestCell(inputs.focusGrid) { return Result(point: cell, target: .sharpestArea) }
        if let subject = inputs.subjectBox { return Result(point: clamp(CGPoint(x: subject.midX, y: subject.midY)), target: .subject) }
        return Result(point: CGPoint(x: 0.5, y: 0.5), target: .centre)
    }

    /// Centre of the sharpest cell of a 3×3 grid (nil without a full grid or without any detail).
    static func sharpestCell(_ grid: [Double]?) -> CGPoint? {
        guard let grid, grid.count == 9, let best = grid.indices.max(by: { grid[$0] < grid[$1] }), grid[best] > 0 else { return nil }
        let column = best % 3
        let row = best / 3
        return CGPoint(x: (Double(column) + 0.5) / 3, y: (Double(row) + 0.5) / 3)
    }

    private static func clamp(_ point: CGPoint) -> CGPoint {
        CGPoint(x: min(1, max(0, point.x)), y: min(1, max(0, point.y)))
    }
}

/// How long the Focus Check note ("Eye sharp") stays on screen: long enough to read outdoors, longer while
/// VoiceOver runs (the note is also announced).
enum CullFocusNoteTiming {
    static func seconds(voiceOver: Bool) -> Double {
        voiceOver ? 5 : 3
    }

    static func nanoseconds(voiceOver: Bool) -> UInt64 {
        UInt64(seconds(voiceOver: voiceOver) * 1_000_000_000)
    }
}
