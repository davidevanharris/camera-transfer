import CoreGraphics
import Foundation

// Burst Review: which part of the photo the species (or kind) guess belongs to. Pure, so it can be tested.
// Only regions the analysis already stored are used (the subject box the species pass crops to); nothing is
// measured or detected while reviewing.

/// A box to draw over the photo, in normalised image coordinates (top-left origin), with its label.
struct SpeciesRegionBox: Equatable, Sendable {
    var rect: NormRect
    /// Short name drawn beside the box ("Peperomia", "Animal").
    var label: String
    /// What VoiceOver says ("Region identified as: Possibly a plant of the genus Peperomia").
    var spoken: String
}

enum SpeciesRegionRule {
    /// The box for one frame, nil when there is nothing honest to show: no guess for the burst, no stored
    /// subject region for this frame (the analysis fell back to the centre), or a region that is the whole frame.
    /// - Parameters:
    ///   - guessLine: the line the review shows for the burst ("Probably a bird of the family Psittacidae"), nil
    ///     when it shows none.
    ///   - evidence: the species result behind that line, for a short label.
    ///   - kind: the burst's kind, for the label when there is no species name.
    static func box(analysis: FrameAnalysis?, guessLine: String?, evidence: SpeciesEvidence?,
                    kind: SubjectKind?) -> SpeciesRegionBox? {
        guard let analysis, analysis.subjectMethod != .centre else { return nil }
        let rect = analysis.subjectBox
        guard rect.width.isFinite, rect.height.isFinite, rect.x.isFinite, rect.y.isFinite,
              rect.width > 0, rect.height > 0, rect.area < 0.97 else { return nil }
        let line = guessLine.flatMap { $0.isEmpty ? nil : $0 }
        guard let label = shortLabel(evidence: line == nil ? nil : evidence, kind: kind, hasLine: line != nil) else { return nil }
        let clamped = NormRect(x: max(0, rect.x), y: max(0, rect.y),
                               width: min(1 - max(0, rect.x), rect.width), height: min(1 - max(0, rect.y), rect.height))
        return SpeciesRegionBox(rect: clamped, label: label, spoken: "Region identified as: " + (line ?? label))
    }

    /// The species' common name, else its taxon name; else the kind's word when the burst has a kind guess.
    static func shortLabel(evidence: SpeciesEvidence?, kind: SubjectKind?, hasLine: Bool) -> String? {
        if let common = evidence?.common?.trimmingCharacters(in: .whitespaces), !common.isEmpty { return common }
        if let name = evidence?.name?.trimmingCharacters(in: .whitespaces), !name.isEmpty { return name }
        switch kind {
        case .animal?: return "Animal"
        case .plant?: return "Plant"
        default: return hasLine ? "Subject" : nil
        }
    }
}

/// Where a box in normalised image coordinates lands on screen, for a photo shown in a zooming scroll view.
enum SpeciesRegionGeometry {
    /// In the scroll view's content (the image at `zoomScale` points per pixel, starting at the origin).
    static func contentRect(_ rect: NormRect, imagePixels: CGSize, zoomScale: CGFloat) -> CGRect {
        let width = imagePixels.width * zoomScale
        let height = imagePixels.height * zoomScale
        return CGRect(x: CGFloat(rect.x) * width, y: CGFloat(rect.y) * height,
                      width: CGFloat(rect.width) * width, height: CGFloat(rect.height) * height)
    }

    /// In the viewport: the content rect moved by the scroll offset (negative while the photo is centred).
    static func viewportRect(_ rect: NormRect, imagePixels: CGSize, zoomScale: CGFloat, contentOffset: CGPoint) -> CGRect {
        contentRect(rect, imagePixels: imagePixels, zoomScale: zoomScale).offsetBy(dx: -contentOffset.x, dy: -contentOffset.y)
    }

    /// Where the label goes: just above the box's top-left corner, or inside it when there is no room above.
    static func labelOrigin(box: CGRect, labelSize: CGSize, gap: CGFloat = 4) -> CGPoint {
        let above = box.minY - labelSize.height - gap
        return CGPoint(x: box.minX, y: above >= 0 ? above : box.minY + gap)
    }
}
