import Foundation

/// What a frame change while scrubbing a burst feels like: the usual light tick, or a firmer bump when the
/// scrub lands on or passes a "mark" frame (the suggested best pick or a frame the owner kept), so the good
/// frames can be found by feel. Fast scrubs never fire a storm: at most one firm bump per frame change, none
/// when the change jumps more than a few frames at once, and none again within a short moment of the last.
enum BurstScrubFeel {
    enum Bump: Equatable, Sendable {
        /// The ordinary selection tick.
        case tick
        /// The firmer bump; `ring` is the index of the mark frame whose thumbnail gets a brief ring.
        case firm(ring: Int)

        var isFirm: Bool {
            if case .firm = self { return true }
            return false
        }
    }

    /// A change of more than this many frames at once is a fast fling: ticks only.
    static let maxStepForFirm = 3
    /// Two firm bumps closer together than this feel like a buzz: the second is a tick.
    static let minSecondsBetweenFirm: Double = 0.15

    /// The bump for a change from frame `from` (nil: the first change of a gesture, taken as one step) to
    /// frame `to` of a burst of `count` frames. `isMark` says whether a frame index is a mark frame.
    /// The frames passed are those after `from` up to and including `to`; the one nearest `to` rings.
    static func bump(from: Int?, to: Int, count: Int, secondsSinceLastFirm: Double?,
                     isMark: (Int) -> Bool) -> Bump {
        guard count > 0, (0..<count).contains(to) else { return .tick }
        let start = from.map { min(max($0, -1), count) }
        if let start, start == to { return .tick }
        if let start, abs(to - start) > maxStepForFirm { return .tick }
        if let seconds = secondsSinceLastFirm, seconds >= 0, seconds < minSecondsBetweenFirm { return .tick }
        let passed: [Int]
        if let start {
            passed = to > start ? Array((start + 1)...to).reversed() : Array(to..<start)
        } else {
            passed = [to]
        }
        // `passed` runs from the landing frame back toward where the change began.
        guard let ring = passed.first(where: { (0..<count).contains($0) && isMark($0) }) else { return .tick }
        return .firm(ring: ring)
    }
}
