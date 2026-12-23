import Foundation

/// Moving through a burst like scrubbing a Live Photo: the rules behind the filmstrip scrubber, the drag
/// on the big photo, press-and-hold playback and the switch from the quick preview to the sharp image.
/// Pure, so they are tested without a screen.
enum BurstScrub {
    // MARK: Filmstrip

    /// The frame under a finger at `x` (points, in the strip's own space) on a row of cells `cellWidth`
    /// wide whose first cell starts at `rowOrigin`. Left of the first cell is the first frame, right of the
    /// last is the last, so the finger never "falls off" the strip. Nil for an empty strip.
    static func frameIndex(atX x: Double, rowOrigin: Double, cellWidth: Double, count: Int) -> Int? {
        guard count > 0 else { return nil }
        guard cellWidth > 0, x.isFinite, rowOrigin.isFinite else { return 0 }
        let raw = ((x - rowOrigin) / cellWidth).rounded(.down)
        return Int(min(Double(count - 1), max(0, raw)))
    }

    /// Where a strip whose cells all fit is drawn: centred in `width`, so its first cell starts here.
    static func centredRowOrigin(width: Double, cellWidth: Double, count: Int) -> Double {
        (width - cellWidth * Double(max(0, count))) / 2
    }

    /// Width (points) of the zone at each end of a strip that scrolls: a finger held in it moves on
    /// through the frames beyond the edge.
    static func edgeZone(cellWidth: Double) -> Double {
        max(24, cellWidth * 0.75)
    }

    /// -1 (towards earlier frames), +1 (later frames) or 0 for a finger at `x` in a strip `width` wide.
    static func edgeDirection(x: Double, width: Double, zone: Double) -> Int {
        guard width > zone * 2, zone > 0 else { return 0 }
        if x < zone { return -1 }
        if x > width - zone { return 1 }
        return 0
    }

    /// Seconds between frames while a finger is held in an edge zone: the deeper into the zone, the faster
    /// (from about 8 to 25 frames a second). A finger past the edge counts as all the way in.
    static func edgeStepInterval(x: Double, width: Double, zone: Double) -> Double {
        guard zone > 0 else { return slowEdgeStep }
        let depth = x < zone ? (zone - x) / zone : (x - (width - zone)) / zone
        let clamped = min(1, max(0, depth))
        return slowEdgeStep - (slowEdgeStep - fastEdgeStep) * clamped
    }

    static let slowEdgeStep = 0.12
    static let fastEdgeStep = 0.04

    // MARK: Drag on the photo

    /// The first frame comes after this much drag (points): a short drag is the next frame.
    static let firstStepDistance = 14.0

    /// Points of drag per further frame: the width of the photo spread over the burst, but never so little
    /// that a frame is hard to stop on, nor so much that a short burst needs long drags.
    static func pointsPerFrame(width: Double, count: Int) -> Double {
        guard count > 1, width > 0 else { return maxPointsPerFrame }
        return min(maxPointsPerFrame, max(minPointsPerFrame, width * 0.8 / Double(count - 1)))
    }

    static let minPointsPerFrame = 12.0
    static let maxPointsPerFrame = 44.0

    /// Frames to move for a horizontal drag of `dragX` points on a photo `width` wide. Dragging left
    /// (negative) goes to later frames, as paging does; right goes back.
    static func frameOffset(dragX: Double, width: Double, count: Int) -> Int {
        let distance = abs(dragX)
        guard distance >= firstStepDistance, dragX.isFinite else { return 0 }
        let steps = 1 + Int(((distance - firstStepDistance) / pointsPerFrame(width: width, count: count)).rounded(.down))
        return dragX < 0 ? steps : -steps
    }

    /// The frame a drag that began on frame `start` shows now: clamped to the burst.
    static func target(start: Int, dragX: Double, width: Double, count: Int) -> Int {
        guard count > 0 else { return 0 }
        return min(count - 1, max(0, start + frameOffset(dragX: dragX, width: width, count: count)))
    }

    // MARK: Zoom on a preview

    /// The shared zoom is in points per pixel of the full image. A preview with fewer pixels shows the
    /// same part of the photo at this scale (nil, fit, stays fit).
    static func previewScale(_ shared: Double?, fullLongEdge: Double?, previewLongEdge: Double?) -> Double? {
        guard let shared else { return nil }
        guard let fullLongEdge, let previewLongEdge, fullLongEdge > 0, previewLongEdge > 0 else { return shared }
        return shared * fullLongEdge / previewLongEdge
    }

    /// A pinch on a preview, stored as the scale for the full image.
    static func sharedScale(fromPreview scale: Double?, fullLongEdge: Double?, previewLongEdge: Double?) -> Double? {
        guard let scale else { return nil }
        guard let fullLongEdge, let previewLongEdge, fullLongEdge > 0, previewLongEdge > 0 else { return scale }
        return scale * previewLongEdge / fullLongEdge
    }

    /// How much further than usual a preview may be zoomed, so 100% of the full image (up to 4x) can be
    /// shown from it while scrubbing.
    static func zoomLimitFactor(fullLongEdge: Double?, previewLongEdge: Double?) -> Double {
        guard let fullLongEdge, let previewLongEdge, fullLongEdge > 0, previewLongEdge > 0 else { return 1 }
        return max(1, fullLongEdge / previewLongEdge)
    }
}

/// When the sharp, full-size image of a frame is loaded while scrubbing.
enum BurstSharpenRule {
    /// The finger (or a held arrow key) must rest this long on a frame before its full image is decoded:
    /// a decode started for every frame passed would only queue up behind each other.
    static let restDelay: TimeInterval = 0.15
    /// A step this recent counts as scrubbing (key repeat, a drag that just ended).
    static let recentStep: TimeInterval = 0.3

    /// Seconds to wait before loading the full image; nil while a burst plays (the preview is shown and
    /// the full image is loaded once it stops).
    static func delayBeforeFullImage(fingerDown: Bool, playing: Bool, secondsSinceLastStep: TimeInterval?) -> TimeInterval? {
        if playing { return nil }
        if fingerDown { return restDelay }
        if let seconds = secondsSinceLastStep, seconds >= 0, seconds < recentStep { return restDelay }
        return 0
    }
}

/// Press and hold plays the burst from its first frame at the rate it was shot, like a Live Photo.
enum BurstPlayback {
    static let fastest: TimeInterval = 1.0 / 30
    static let slowest: TimeInterval = 0.5
    /// With no usable capture times: 10 frames a second.
    static let fallback: TimeInterval = 0.1

    /// Seconds per frame: the median gap between consecutive capture times, within 1/30 s and 0.5 s.
    /// Missing, equal or backwards times are skipped (many cameras stamp whole seconds).
    static func frameInterval(captureDates: [Date?]) -> TimeInterval {
        var gaps: [TimeInterval] = []
        var previous: Date?
        for date in captureDates {
            if let date, let previous {
                let gap = date.timeIntervalSince(previous)
                if gap > 0.001 && gap < 5 { gaps.append(gap) }
            }
            if date != nil { previous = date }
        }
        guard !gaps.isEmpty else { return fallback }
        gaps.sort()
        let median = gaps.count % 2 == 1 ? gaps[gaps.count / 2] : (gaps[gaps.count / 2 - 1] + gaps[gaps.count / 2]) / 2
        return min(slowest, max(fastest, median))
    }
}

/// Which frames of the burst on screen get a screen-size preview decoded ahead of time, and at what size,
/// within a memory budget set by the device.
struct BurstPreloadPlan: Equatable {
    /// Long edge, in pixels, the previews are decoded at.
    let edge: Int
    /// Frame indices to decode, nearest to the current frame first.
    let indices: [Int]
    /// Bytes the planned previews take, at most the budget.
    let bytes: Int

    /// Previews are never smaller than this on the long edge (a soft but recognisable frame while moving).
    static let minimumEdge = 960
    /// Nor larger than this: the sharp image replaces the preview as soon as the finger rests.
    static let maximumEdge = 1600

    /// Bytes for all previews: a 48th of the device's memory, within 32 MB and 128 MB (4 GB: 85 MB,
    /// 6 GB and up: 128 MB). A quarter of that (at least 16 MB) for a minute after iOS warns that memory is
    /// short (`AnalysisMemoryPressure`).
    static func budgetBytes(physicalMemory: UInt64, secondsSinceWarning: TimeInterval?) -> Int {
        let megabyte = 1024 * 1024
        let base = min(128 * megabyte, max(32 * megabyte, Int(physicalMemory / 48)))
        if let seconds = secondsSinceWarning, seconds.isFinite, seconds < AnalysisMemoryPressure.quietSeconds {
            return max(16 * megabyte, base / 4)
        }
        return base
    }

    /// Decoded bytes of one preview with long edge `edge` for photos of this aspect (long / short, >= 1).
    static func bytes(edge: Int, aspect: Double) -> Int {
        let short = Int((Double(edge) / max(1, aspect)).rounded(.up))
        return CullImageSizing.bytes(width: edge, height: short)
    }

    /// The plan: previews as large as the photo area (`viewportLongEdgePixels`, within the minimum and
    /// maximum edge), made smaller (down to the minimum) until every frame fits the budget; if they still
    /// do not, only the frames nearest the current one.
    static func make(count: Int, current: Int, viewportLongEdgePixels: Int, aspect: Double, budget: Int) -> BurstPreloadPlan {
        guard count > 0, budget > 0 else { return BurstPreloadPlan(edge: minimumEdge, indices: [], bytes: 0) }
        let aspect = aspect.isFinite && aspect >= 1 ? aspect : 1.5
        var edge = min(maximumEdge, max(minimumEdge, viewportLongEdgePixels))
        while edge > minimumEdge && bytes(edge: edge, aspect: aspect) * count > budget {
            edge = max(minimumEdge, edge - 64)
        }
        let each = max(1, bytes(edge: edge, aspect: aspect))
        let limit = min(count, budget / each)
        let ordered = order(count: count, current: current, limit: limit)
        return BurstPreloadPlan(edge: edge, indices: ordered, bytes: ordered.count * each)
    }

    /// Up to `limit` indices of `0..<count`, outward from `current`: the frame itself, then the next, the
    /// previous, the one after next... (later frames first at each distance: a scrub usually moves on).
    static func order(count: Int, current: Int, limit: Int) -> [Int] {
        guard count > 0, limit > 0 else { return [] }
        let centre = min(count - 1, max(0, current))
        let wanted = min(limit, count)
        var result = [centre]
        var distance = 1
        // Every index is reached by distance `count`, so this ends.
        while result.count < wanted && distance <= count {
            if centre + distance < count { result.append(centre + distance) }
            if result.count < wanted, centre - distance >= 0 { result.append(centre - distance) }
            distance += 1
        }
        return result
    }

    /// When not every frame fits: the plan is made again once the current frame has moved this far from
    /// where it was planned around (a quarter of the frames it covers, at least 1).
    static func replanStride(planned: Int) -> Int {
        max(1, planned / 4)
    }
}
