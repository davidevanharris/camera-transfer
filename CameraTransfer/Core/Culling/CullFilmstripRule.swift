import Foundation

/// Burst Review's filmstrip: which strip is shown and which frame it starts on. Pure, so the rule is tested
/// without a screen.
enum CullFilmstripRule {
    /// The strip is rebuilt (scroll position back to the start) whenever the frames it shows change, so a
    /// short burst never inherits a long burst's scroll position and shows an empty strip.
    static func identity(frameIDs: [CullContentID]) -> [CullContentID] {
        frameIDs
    }

    /// The frame to bring into view when a strip appears: the current frame when it is in the strip, else the first.
    static func scrollTarget(current: CullContentID?, frameIDs: [CullContentID]) -> CullContentID? {
        if let current, frameIDs.contains(current) { return current }
        return frameIDs.first
    }

    /// Thumbnail side in Burst Review's strip for a review area of this size: 56 pt on a phone (and in any short
    /// area, such as a phone in landscape), 72 pt from 600 pt wide, 88 pt from 900 pt wide (a large iPad), so
    /// the frames are big enough to compare at a glance.
    static func thumbSize(width: Double, height: Double) -> Double {
        guard height >= 600 else { return 56 }
        if width >= 900 { return 88 }
        if width >= 600 { return 72 }
        return 56
    }

    /// Whether every frame fits in the width without scrolling. Then the strip is a plain centred row: a
    /// scroll view's "scroll the current frame to the centre" pushed a short strip half off the right edge.
    static func fitsWithoutScrolling(count: Int, cellWidth: Double, spacing: Double = 0, padding: Double, available: Double) -> Bool {
        guard count > 0 else { return true }
        return Double(count) * cellWidth + Double(count - 1) * spacing + padding * 2 <= available
    }
}
