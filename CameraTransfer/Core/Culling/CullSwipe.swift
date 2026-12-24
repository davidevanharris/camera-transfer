import CoreGraphics

/// Interactive swipes in the cull review, decided by pure rules (unit tested): the photo follows the
/// finger; the drag locks to one axis after a small movement (horizontal: previous / next frame,
/// vertical: up keeps, down rejects); on release it completes past a distance threshold or with a
/// fast flick in the same direction, else it springs back and nothing happens.
enum CullSwipeAxis: Equatable, Sendable {
    case undecided
    case horizontal
    case vertical
}

enum CullSwipeOutcome: Equatable, Sendable {
    case none
    case previous
    case next
    case keep
    case reject
}

enum CullSwipeGesture {
    /// Movement (points) after which the drag locks to an axis.
    static let lockDistance: CGFloat = 8
    /// Share of the width a page drag must pass.
    static let pageFraction: CGFloat = 0.35
    /// Share of the height a keep / reject drag must pass.
    static let decideFraction: CGFloat = 0.2
    /// A flick (points per second) completes from a short distance.
    static let flickVelocity: CGFloat = 650
    static let flickMinimumDistance: CGFloat = 24
    /// Width (points) of the strip at the leading edge of the screen where a drag is the system's back swipe.
    static let backSwipeEdge: CGFloat = 24

    /// Whether a touch at `x` (points from the window's left) belongs to the back swipe rather than to the
    /// photo: only at the leading edge (the right edge in a right-to-left language). Anywhere else a drag on
    /// the photo pages or scrubs and never leaves the screen.
    static func isBackSwipeTouch(x: CGFloat, windowWidth: CGFloat, rightToLeft: Bool = false) -> Bool {
        rightToLeft ? x >= windowWidth - backSwipeEdge : x <= backSwipeEdge
    }

    /// The axis for a drag so far (`.undecided` until it has moved `lockDistance`). The dominant
    /// direction wins; a perfect diagonal counts as horizontal (paging is the cheaper mistake).
    static func lockAxis(_ translation: CGPoint) -> CullSwipeAxis {
        let dx = abs(translation.x), dy = abs(translation.y)
        guard max(dx, dy) >= lockDistance else { return .undecided }
        return dy > dx ? .vertical : .horizontal
    }

    /// iOS-style rubber band: the further the drag, the less the content follows (never past `limit`).
    static func rubberBand(_ offset: CGFloat, limit: CGFloat) -> CGFloat {
        guard limit > 0, offset != 0 else { return 0 }
        let magnitude = limit * (1 - 1 / (abs(offset) * 0.55 / limit + 1))
        return offset < 0 ? -magnitude : magnitude
    }

    /// Where the photo is drawn for a drag: along the locked axis only; horizontally it follows the
    /// finger when there is a frame on that side, else it rubber-bands (first / last frame).
    static func displayOffset(_ translation: CGPoint, axis: CullSwipeAxis, size: CGSize,
                              canGoPrevious: Bool, canGoNext: Bool) -> CGPoint {
        switch axis {
        case .undecided:
            return CGPoint(x: translation.x, y: translation.y)
        case .horizontal:
            let allowed = translation.x < 0 ? canGoNext : canGoPrevious
            return CGPoint(x: allowed ? translation.x : rubberBand(translation.x, limit: size.width * 0.25), y: 0)
        case .vertical:
            return CGPoint(x: 0, y: translation.y)
        }
    }

    /// 0 at rest, 1 at the keep / reject threshold (more past it); 0 for horizontal drags.
    static func decisionProgress(_ translation: CGPoint, axis: CullSwipeAxis, size: CGSize) -> CGFloat {
        guard axis == .vertical, size.height > 0 else { return 0 }
        return abs(translation.y) / (size.height * decideFraction)
    }

    /// The decision the drag would make if released now (for the badge and the threshold haptic).
    static func pendingDecision(_ translation: CGPoint, axis: CullSwipeAxis, size: CGSize) -> CullSwipeOutcome {
        guard axis == .vertical, decisionProgress(translation, axis: axis, size: size) >= 1 else { return .none }
        return translation.y < 0 ? .keep : .reject
    }

    /// What a release does.
    static func outcome(translation: CGPoint, velocity: CGPoint, size: CGSize, axis: CullSwipeAxis,
                        canGoPrevious: Bool, canGoNext: Bool) -> CullSwipeOutcome {
        let resolved = axis == .undecided ? lockAxis(translation) : axis
        switch resolved {
        case .undecided:
            return .none
        case .horizontal:
            guard size.width > 0 else { return .none }
            let distance = translation.x
            let flick = abs(velocity.x) >= flickVelocity && abs(distance) >= flickMinimumDistance
                && (velocity.x < 0) == (distance < 0)
            // A flick back towards the start cancels even past the threshold.
            let reversed = abs(velocity.x) >= flickVelocity && (velocity.x < 0) != (distance < 0)
            guard !reversed, abs(distance) >= size.width * pageFraction || flick else { return .none }
            if distance < 0 { return canGoNext ? .next : .none }
            return canGoPrevious ? .previous : .none
        case .vertical:
            guard size.height > 0 else { return .none }
            let distance = translation.y
            let flick = abs(velocity.y) >= flickVelocity && abs(distance) >= flickMinimumDistance
                && (velocity.y < 0) == (distance < 0)
            let reversed = abs(velocity.y) >= flickVelocity && (velocity.y < 0) != (distance < 0)
            guard !reversed, abs(distance) >= size.height * decideFraction || flick else { return .none }
            return distance < 0 ? .keep : .reject
        }
    }

    /// While zoomed in, a horizontal drag pages only once the image is at its edge in that direction
    /// (as in Photos); otherwise it pans the image.
    static func pagesWhileZoomed(dragX: CGFloat, atLeftEdge: Bool, atRightEdge: Bool) -> Bool {
        if dragX > 0 { return atLeftEdge }
        if dragX < 0 { return atRightEdge }
        return false
    }
}
