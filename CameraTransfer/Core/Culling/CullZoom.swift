import Foundation
import CoreGraphics

/// The review's shared zoom: one state for every frame of a burst and every compare pane, so stepping
/// through frames keeps the same magnification and the same part of the image.
struct CullZoomState: Equatable, Sendable {
    /// Screen points per image pixel; nil = fit the whole image.
    var scale: CGFloat?
    /// Visible centre in normalised image coordinates (0...1, top-left origin).
    var centre: CGPoint = CGPoint(x: 0.5, y: 0.5)
    /// Head-lock: the eye/head anchor of the frame `centre` was measured on (nil when it had none).
    var anchor: CGPoint?
    /// Bumped by programmatic changes (double-tap, 100% button, reset); user pans and pinches only
    /// report their result and do not re-apply it to the pane they came from.
    var revision: Int = 0

    var isZoomed: Bool { scale != nil }

    static let fit = CullZoomState()
}

/// Pure geometry of a zoomable pane (UIScrollView semantics: content = image × scale, centred with
/// insets when smaller than the viewport).
enum ZoomMath {
    /// Scale at which the whole image fits the viewport.
    static func fitScale(image: CGSize, viewport: CGSize) -> CGFloat {
        guard image.width > 0, image.height > 0, viewport.width > 0, viewport.height > 0 else { return 1 }
        return min(viewport.width / image.width, viewport.height / image.height)
    }

    /// Zoom limits: never smaller than fit (or 100% for tiny images), at least 4× and at least fit.
    static func scaleRange(image: CGSize, viewport: CGSize) -> ClosedRange<CGFloat> {
        let fit = fitScale(image: image, viewport: viewport)
        let lower = min(fit, 1)
        return lower...max(4, fit, lower)
    }

    static func clampScale(_ scale: CGFloat?, image: CGSize, viewport: CGSize) -> CGFloat {
        let range = scaleRange(image: image, viewport: viewport)
        guard let scale else { return range.lowerBound }
        return min(range.upperBound, max(range.lowerBound, scale))
    }

    /// Insets that centre content smaller than the viewport.
    static func insets(content: CGSize, viewport: CGSize) -> (horizontal: CGFloat, vertical: CGFloat) {
        (max(0, (viewport.width - content.width) / 2), max(0, (viewport.height - content.height) / 2))
    }

    /// The content offset that shows normalised `centre` in the middle of the viewport, clamped so the
    /// image never scrolls past its edges.
    static func contentOffset(centre: CGPoint, scale: CGFloat, image: CGSize, viewport: CGSize) -> CGPoint {
        let content = CGSize(width: image.width * scale, height: image.height * scale)
        let inset = insets(content: content, viewport: viewport)
        var x = centre.x * content.width - viewport.width / 2
        var y = centre.y * content.height - viewport.height / 2
        x = min(content.width - viewport.width + inset.horizontal, max(-inset.horizontal, x))
        y = min(content.height - viewport.height + inset.vertical, max(-inset.vertical, y))
        return CGPoint(x: x, y: y)
    }

    /// The normalised image point in the middle of the viewport (inverse of `contentOffset`), clamped to 0...1.
    static func centre(offset: CGPoint, scale: CGFloat, image: CGSize, viewport: CGSize) -> CGPoint {
        let content = CGSize(width: image.width * scale, height: image.height * scale)
        guard content.width > 0, content.height > 0 else { return CGPoint(x: 0.5, y: 0.5) }
        let x = (offset.x + viewport.width / 2) / content.width
        let y = (offset.y + viewport.height / 2) / content.height
        return CGPoint(x: min(1, max(0, x)), y: min(1, max(0, y)))
    }

    /// The centre a pane showing a frame should use. Same position by default; with head-lock, when both
    /// the frame the centre was measured on and this frame have an anchor, the same offset from the anchor.
    static func paneCentre(shared: CGPoint, sharedAnchor: CGPoint?, frameAnchor: CGPoint?, headLock: Bool) -> CGPoint {
        guard headLock, let sharedAnchor, let frameAnchor else { return shared }
        let x = frameAnchor.x + (shared.x - sharedAnchor.x)
        let y = frameAnchor.y + (shared.y - sharedAnchor.y)
        return CGPoint(x: min(1, max(0, x)), y: min(1, max(0, y)))
    }
}
