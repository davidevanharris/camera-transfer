import Foundation

/// The thumbnail strip under the photo viewers, laid out like the scrubber in Photos: a fixed centre marks
/// the photo shown, the strip scrolls under it, and the thumbnail nearest the centre is the current one,
/// drawn wider than the others with a little extra gap on each side. Pure, so the maths is tested without a
/// screen.
///
/// The scroll offset maps straight to a position in the frames: every frame is `pitch` points of scrolling,
/// whatever its drawn width, so the current thumbnail widening never moves the strip under the finger.
/// Offset 0 centres the first frame; `offset(for: count - 1)` centres the last.
struct PhotoStripGeometry: Equatable {
    let count: Int
    /// Width of a thumbnail away from the centre (a cropped slice).
    let narrowWidth: Double
    /// Width of the thumbnail at the centre.
    let wideWidth: Double
    /// Gap between two narrow thumbnails.
    let spacing: Double
    /// Extra gap on each side of the thumbnail at the centre.
    let currentGap: Double

    /// Points of scrolling per frame.
    var pitch: Double { max(1, narrowWidth + spacing) }

    /// The largest offset (the last frame centred).
    var maxOffset: Double { Double(max(0, count - 1)) * pitch }

    /// The scroll offset that centres frame `index` (clamped to the frames).
    func offset(for index: Int) -> Double {
        guard count > 0 else { return 0 }
        return Double(min(max(index, 0), count - 1)) * pitch
    }

    /// Position in the frames at this offset: 2.5 is halfway from the third frame to the fourth. Clamped to
    /// the frames, so a bounce past either end stays on the end frame.
    func position(atOffset offset: Double) -> Double {
        // A NaN or infinite offset (a scroll view mid-layout) is the first frame, never a crash in `Int(_:)`.
        guard count > 1, offset.isFinite else { return 0 }
        return min(max(offset / pitch, 0), Double(count - 1))
    }

    /// The frame under the centre at this offset (nil for an empty strip). Halfway between two frames goes to
    /// the later one.
    func index(atOffset offset: Double) -> Int? {
        guard count > 0 else { return nil }
        return min(count - 1, Int((position(atOffset: offset) + 0.5).rounded(.down)))
    }

    /// Where a scroll that would stop at `target` settles: the offset of the frame nearest it, so a frame is
    /// always centred when the strip comes to rest.
    func snappedOffset(_ target: Double) -> Double {
        offset(for: index(atOffset: target) ?? 0)
    }

    /// How much frame `index` is the current one at `position`: 1 at the centre, 0 one frame or more away.
    func emphasis(of index: Int, position: Double) -> Double {
        max(0, 1 - abs(Double(index) - position))
    }

    /// Drawn width of frame `index` at `position`: narrow, widening smoothly as it nears the centre.
    func width(of index: Int, position: Double) -> Double {
        narrowWidth + (wideWidth - narrowWidth) * emphasis(of: index, position: position)
    }

    /// One thumbnail to draw: its frame, its centre relative to the strip's centre (points, + is right) and
    /// its width.
    struct Cell: Equatable {
        let index: Int
        let centerX: Double
        let width: Double
        /// 0...1: how much it is the current frame (see `emphasis`).
        let emphasis: Double
    }

    /// The thumbnails visible in a strip `visibleWidth` points wide at this scroll offset, left to right.
    /// Only those (and one beyond each edge) are returned, so a 300-frame burst draws a dozen or so.
    func cells(atOffset offset: Double, visibleWidth: Double) -> [Cell] {
        guard count > 0, offset.isFinite, visibleWidth.isFinite, visibleWidth >= 0 else { return [] }
        let p = position(atOffset: offset)
        // A bounce past either end moves the whole strip with the finger.
        let overshoot = offset - p * pitch
        let anchor = anchorX(position: p)
        let reach = Int(min(Double(count), (visibleWidth / 2 / pitch).rounded(.up))) + 2
        let centre = Int(p.rounded())
        let first = max(0, centre - reach)
        let last = min(count - 1, centre + reach)
        guard first <= last else { return [] }
        var cells: [Cell] = []
        cells.reserveCapacity(last - first + 1)
        for index in first...last {
            let x = centreX(of: index, position: p) - anchor - overshoot
            let width = width(of: index, position: p)
            guard x + width / 2 >= -visibleWidth / 2 - pitch, x - width / 2 <= visibleWidth / 2 + pitch else { continue }
            cells.append(Cell(index: index, centerX: x, width: width, emphasis: emphasis(of: index, position: p)))
        }
        return cells
    }

    // MARK: Layout

    /// How far frame `index` grows on each side at `position`: half its extra width plus its extra gap.
    private func growth(of index: Int, position: Double) -> Double {
        let e = emphasis(of: index, position: position)
        return (wideWidth - narrowWidth) / 2 * e + currentGap * e
    }

    /// Centre of frame `index` in the row, before the row is moved to put `position` at the strip's centre.
    /// Each growing frame pushes the frames after it right by twice its growth, and itself by its growth.
    private func centreX(of index: Int, position: Double) -> Double {
        let k = Int(position.rounded(.down))
        var pushed = 0.0
        // Only the frames at floor(position) and the one after it ever grow.
        for grown in [k, k + 1] where grown >= 0 && grown < count && grown < index {
            pushed += 2 * growth(of: grown, position: position)
        }
        return Double(index) * pitch + growth(of: index, position: position) + pushed
    }

    /// The row point that sits at the strip's centre: between the two frames either side of `position`, in
    /// proportion, so the frame at a whole position is exactly centred and the strip moves smoothly between.
    private func anchorX(position: Double) -> Double {
        let k = Int(position.rounded(.down))
        let here = centreX(of: k, position: position)
        guard k + 1 < count else { return here }
        let next = centreX(of: k + 1, position: position)
        return here + (position - Double(k)) * (next - here)
    }
}

/// What the strip does when the viewer's current photo or its frames change (pure, tested).
enum PhotoStripSync {
    enum Action: Equatable {
        /// Nothing to do: the strip already shows that frame, or the finger is moving the strip.
        case none
        /// Put that frame at the centre at once (another burst, Reduce Motion, fast scrubbing on the photo).
        case jump(Int)
        /// Slide that frame to the centre (a tap, a swipe on the photo, an arrow key).
        case slide(Int)
    }

    /// - Parameters:
    ///   - framesChanged: the strip now shows other frames (another burst, a regroup, a whole burst rejected).
    ///   - currentIndex: the viewer's current photo in the frames (nil when it is not among them).
    ///   - shownIndex: the frame at the strip's centre now.
    ///   - userScrolling: a finger is on the strip or it is still gliding.
    ///   - animated: the change may slide (not with Reduce Motion or while scrubbing fast).
    static func action(framesChanged: Bool, count: Int, currentIndex: Int?, shownIndex: Int?, userScrolling: Bool,
                       animated: Bool) -> Action {
        guard count > 0 else { return .none }
        if framesChanged {
            // Always back to the current photo (or the first), never the old burst's scroll position, even
            // mid-glide: a short burst after a long one must show all its frames.
            return .jump(min(max(currentIndex ?? 0, 0), count - 1))
        }
        guard !userScrolling, let currentIndex, currentIndex != shownIndex else { return .none }
        return animated ? .slide(currentIndex) : .jump(currentIndex)
    }

    enum Move: Equatable {
        /// Already there, nothing sliding elsewhere.
        case none
        /// Already there, but a slide to another offset is under way: stop it here.
        case stop
        case go(animated: Bool)
    }

    /// How to bring the strip to `target`. A slide's offset passes through its start: asking for the frame the
    /// strip is leaving, just after a tap on another, finds it "already there" while the slide goes on to the
    /// other frame, so the strip would come to rest on a frame that is not the one shown.
    static func move(target: Double, offset: Double, slidingTo: Double?, animated: Bool) -> Move {
        if abs(target - offset) <= 0.5 {
            if let slidingTo, abs(slidingTo - target) > 0.5 { return .stop }
            return .none
        }
        return .go(animated: animated)
    }
}
