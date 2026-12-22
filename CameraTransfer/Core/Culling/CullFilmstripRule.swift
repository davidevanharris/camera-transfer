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
}
