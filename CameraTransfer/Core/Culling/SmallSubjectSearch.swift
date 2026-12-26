import Foundation

// Second look for a small moving subject in a burst (a distant bird in flight over sharp trees and buildings).
// The full-frame detector misses subjects of well under 1% of the frame, and then a burst was ranked on the
// whole frame, which rewards the static background. For bursts where nothing living was found, three cheap
// cues are combined, all pure and bounded (the runner is `SmallSubjectRefresher`):
// 1. motion: with the camera roughly still, the compact region that changes between frames is the subject
//    (`MotionSubjectFinder`); quiet when the whole frame changes;
// 2. a closer look: the detector on crops around that region, or on a few overlapping tiles, on a few frames
//    only, with a stricter score (`SmallSubjectTiles`);
// 3. carry-over: frames with no box of their own get one from their neighbours, bounded by gap and motion
//    (`SubjectCarryOver`), marked as a lower-confidence box.

/// What the second look did for one frame. Optional in `FrameAnalysis` (results saved without it stay valid).
struct SecondLook: Codable, Hashable, Sendable {
    enum Source: String, Codable, Hashable, Sendable {
        /// The detector found the subject on a closer look (a crop or a tile).
        case tiles
        /// Found as the compact region that moves across the burst.
        case motion
        /// Taken from neighbouring frames (lower confidence).
        case carried
    }

    /// Bumped when the search changes enough that bursts searched before should be searched again.
    static let currentVersion = 1

    var version = SecondLook.currentVersion
    /// Where this frame's subject came from; nil: nothing for this frame.
    var source: Source?
    /// Some frame of the burst got a subject from the second look.
    var burstFound = false
    /// Something compact moved in the burst, even if it could not be followed.
    var movement = false
}

// MARK: - Motion

enum MotionSubjectFinder {
    struct Config: Sendable {
        /// Long edge of the grey copies the motion is measured on.
        var size = 160
        /// Largest camera shift searched between neighbouring frames, as a fraction of the long edge.
        var maxShift = 0.05
        /// A pixel changed when its difference to both neighbours is above this (0...1 luma) ...
        var minDifference = 0.07
        /// ... and above this many times the frame's median difference.
        var noiseFactor = 6.0
        /// More than this share of the frame changing: the whole frame moves (panning, water, wind). Quiet.
        var maxChangedFraction = 0.04
        /// The main region must hold at least this share of all changed pixels.
        var minClusterShare = 0.6
        var minClusterPixels = 3
        /// The region's box at most this share of the frame.
        var maxBoxArea = 0.08
        /// A track: at least this many frames with a region ...
        var minTrackFrames = 3
        /// ... moving at most this far per frame (fraction of the frame) ...
        var maxStep = 0.2
        /// ... with box sizes within this factor ...
        var maxSizeRatio = 3.0
        /// ... and moving at least this many box sizes overall (a leaf flickering in one place is not a subject).
        var minTravel = 0.5
    }

    /// The integer shift (dx, dy) that best aligns `b` to `a` (a[x, y] ≈ b[x + dx, y + dy]), and the mean absolute
    /// difference over the overlap at that shift. Brute force on a coarse stride: the images are small.
    static func shift(_ a: LumaImage, _ b: LumaImage, maxShift: Int) -> (dx: Int, dy: Int, residual: Double) {
        guard a.width == b.width, a.height == b.height, a.width > 2 * maxShift, a.height > 2 * maxShift else { return (0, 0, 1) }
        var best = (dx: 0, dy: 0, residual: Double.infinity)
        let w = a.width, h = a.height
        for dy in -maxShift...maxShift {
            for dx in -maxShift...maxShift {
                var sum: Float = 0
                var count = 0
                var y = max(0, -dy)
                while y < min(h, h - dy) {
                    var x = max(0, -dx)
                    let rowA = y * w, rowB = (y + dy) * w
                    while x < min(w, w - dx) {
                        sum += abs(a.pixels[rowA + x] - b.pixels[rowB + x + dx])
                        count += 1
                        x += 2
                    }
                    y += 2
                }
                guard count > 0 else { continue }
                let residual = Double(sum) / Double(count)
                // Ties go to the smaller shift (a static scene stays at zero).
                if residual < best.residual - 1e-9 || (abs(residual - best.residual) <= 1e-9 && abs(dx) + abs(dy) < abs(best.dx) + abs(best.dy)) {
                    best = (dx, dy, residual)
                }
            }
        }
        return best.residual.isFinite ? best : (0, 0, 1)
    }

    /// What one frame's change map showed.
    struct FrameMotion: Equatable, Sendable {
        /// The compact moving region (normalised), nil when there is none or the whole frame changes.
        var box: NormRect?
        var changedFraction: Double
    }

    /// The region of `current` that differs from both its aligned neighbours (three-frame difference: only the
    /// subject where it is now, not where it was). nil box when nothing compact changed.
    static func frameMotion(previous: LumaImage, current: LumaImage, next: LumaImage, config: Config = Config()) -> FrameMotion {
        let w = current.width, h = current.height
        guard previous.width == w, next.width == w, previous.height == h, next.height == h, w >= 16, h >= 16 else {
            return FrameMotion(box: nil, changedFraction: 0)
        }
        let maxShift = max(1, Int((config.maxShift * Double(max(w, h))).rounded()))
        let s1 = shift(current, previous, maxShift: maxShift)
        let s2 = shift(current, next, maxShift: maxShift)
        var diff = [Float](repeating: 0, count: w * h)
        // A margin as wide as the shift is left out: it has no aligned neighbour.
        let margin = maxShift
        for y in margin..<(h - margin) {
            for x in margin..<(w - margin) {
                let c = current.pixels[y * w + x]
                let p = previous.pixels[(y + s1.dy) * w + x + s1.dx]
                let n = next.pixels[(y + s2.dy) * w + x + s2.dx]
                diff[y * w + x] = min(abs(c - p), abs(c - n))
            }
        }
        var sorted = diff
        sorted.sort()
        let median = Double(sorted[sorted.count / 2])
        let threshold = Float(max(config.minDifference, config.noiseFactor * median))
        var mask = [Bool](repeating: false, count: w * h)
        var changed = 0
        for index in 0..<(w * h) where diff[index] > threshold {
            mask[index] = true
            changed += 1
        }
        let fraction = Double(changed) / Double(w * h)
        guard changed >= config.minClusterPixels, fraction <= config.maxChangedFraction else {
            return FrameMotion(box: nil, changedFraction: fraction)
        }
        let components = Self.components(mask, width: w, height: h)
        guard let main = components.max(by: { $0.count < $1.count }) else { return FrameMotion(box: nil, changedFraction: fraction) }
        // The parts of one subject (a wing tip, the leading and trailing edges) join the main region when they lie
        // within its own size of it.
        let reach = main.box.padded(by: 1.0)
        var box = main.box
        var pixels = 0
        for component in components where reach.intersects(component.box) {
            box = box.union(component.box)
            pixels += component.count
        }
        guard pixels >= config.minClusterPixels, Double(pixels) >= config.minClusterShare * Double(changed),
              box.area <= config.maxBoxArea else {
            return FrameMotion(box: nil, changedFraction: fraction)
        }
        return FrameMotion(box: box, changedFraction: fraction)
    }

    struct Component {
        var count: Int
        var box: NormRect
    }

    /// 8-connected regions of a mask, with their boxes (normalised).
    static func components(_ mask: [Bool], width: Int, height: Int) -> [Component] {
        var seen = [Bool](repeating: false, count: mask.count)
        var result: [Component] = []
        var stack: [Int] = []
        for start in 0..<mask.count where mask[start] && !seen[start] {
            seen[start] = true
            stack.append(start)
            var count = 0
            var minX = width, maxX = -1, minY = height, maxY = -1
            while let index = stack.popLast() {
                count += 1
                let x = index % width, y = index / width
                minX = min(minX, x); maxX = max(maxX, x); minY = min(minY, y); maxY = max(maxY, y)
                for dy in -1...1 {
                    for dx in -1...1 where dx != 0 || dy != 0 {
                        let nx = x + dx, ny = y + dy
                        guard nx >= 0, ny >= 0, nx < width, ny < height else { continue }
                        let other = ny * width + nx
                        if mask[other] && !seen[other] {
                            seen[other] = true
                            stack.append(other)
                        }
                    }
                }
            }
            result.append(Component(count: count, box: NormRect(x: Double(minX) / Double(width), y: Double(minY) / Double(height),
                                                                width: Double(maxX - minX + 1) / Double(width),
                                                                height: Double(maxY - minY + 1) / Double(height))))
        }
        return result
    }

    /// Result for a burst: one box per frame where the moving subject was followed, and whether anything compact
    /// moved at all.
    struct BurstMotion: Equatable, Sendable {
        var boxes: [NormRect?]
        var movement: Bool
        var found: Bool { boxes.contains { $0 != nil } }
    }

    /// Motion for every frame of a burst (grey copies of one size, in capture order). The first and last frames
    /// have only one neighbour and get no box here (carry-over fills them).
    static func burst(_ frames: [LumaImage], config: Config = Config()) -> BurstMotion {
        guard frames.count >= 3 else { return BurstMotion(boxes: frames.map { _ in nil }, movement: false) }
        var raw: [NormRect?] = frames.map { _ in nil }
        for index in 1..<(frames.count - 1) {
            raw[index] = frameMotion(previous: frames[index - 1], current: frames[index], next: frames[index + 1], config: config).box
        }
        let movement = raw.contains { $0 != nil }
        return BurstMotion(boxes: track(raw, config: config), movement: movement)
    }

    /// The longest chain of regions that behaves like one subject: steps of at most `maxStep` per frame, sizes
    /// within `maxSizeRatio`, at least `minTrackFrames` frames and `minTravel` box sizes of travel. Regions off the
    /// chain are dropped; no chain gives all nil.
    static func track(_ boxes: [NormRect?], config: Config = Config()) -> [NormRect?] {
        let found = boxes.indices.filter { boxes[$0] != nil }
        var bestChain: [Int] = []
        for start in found {
            var chain = [start]
            for index in found where index > start {
                guard let last = chain.last, let a = boxes[last], let b = boxes[index] else { continue }
                let gap = Double(index - last)
                let step = a.centreDistance(to: b) / gap
                let sizeA = max(a.width, a.height), sizeB = max(b.width, b.height)
                let ratio = max(sizeA, sizeB) / max(1e-6, min(sizeA, sizeB))
                if step <= config.maxStep, ratio <= config.maxSizeRatio { chain.append(index) }
            }
            if chain.count > bestChain.count { bestChain = chain }
        }
        guard bestChain.count >= config.minTrackFrames,
              let first = bestChain.first.flatMap({ boxes[$0] }), let last = bestChain.last.flatMap({ boxes[$0] }) else {
            return boxes.map { _ in nil }
        }
        let sizes = bestChain.compactMap { boxes[$0] }.map { max($0.width, $0.height) }.sorted()
        let size = sizes[sizes.count / 2]
        guard first.centreDistance(to: last) >= config.minTravel * size else { return boxes.map { _ in nil } }
        let keep = Set(bestChain)
        return boxes.indices.map { keep.contains($0) ? boxes[$0] : nil }
    }
}

// MARK: - Carry-over

enum SubjectCarryOver {
    struct Box: Equatable, Sendable {
        var box: NormRect
        var source: SecondLook.Source
    }

    /// Frames between two boxes at most this many frames apart get an interpolated box ...
    static let maxInterpolationSpan = 5
    /// ... frames past the first or last box get one moved on by its last motion, for at most this many frames ...
    static let maxExtrapolation = 2
    /// ... and never when the subject would move more than this per frame (fraction of the frame).
    static let maxStep = 0.2

    /// Every frame's box: its own when it has one, else one carried from its neighbours (`.carried`), else nil.
    static func fill(_ boxes: [Box?]) -> [Box?] {
        let found = boxes.indices.filter { boxes[$0] != nil }
        guard !found.isEmpty else { return boxes }
        return boxes.indices.map { index in
            if let own = boxes[index] { return own }
            let before = found.last { $0 < index }
            let after = found.first { $0 > index }
            if let p = before, let n = after, let a = boxes[p]?.box, let b = boxes[n]?.box, n - p <= maxInterpolationSpan,
               a.centreDistance(to: b) / Double(n - p) <= maxStep {
                let t = Double(index - p) / Double(n - p)
                return Box(box: NormRect.lerp(a, b, t).clamped(), source: .carried)
            }
            // Past the ends: moved on by the motion between the two nearest boxes on that side (or held).
            if let p = before, after == nil || (after! - p > maxInterpolationSpan), index - p <= maxExtrapolation {
                return extrapolate(from: p, towards: index, found: found.filter { $0 <= p }.suffix(2).map { $0 }, boxes: boxes)
            }
            if let n = after, before == nil || (n - before! > maxInterpolationSpan), n - index <= maxExtrapolation {
                return extrapolate(from: n, towards: index, found: found.filter { $0 >= n }.prefix(2).map { $0 }, boxes: boxes)
            }
            return nil
        }
    }

    private static func extrapolate(from anchor: Int, towards index: Int, found: [Int], boxes: [Box?]) -> Box? {
        guard let base = boxes[anchor]?.box else { return nil }
        var vx = 0.0, vy = 0.0
        if found.count == 2, let a = boxes[found[0]]?.box, let b = boxes[found[1]]?.box, found[1] != found[0] {
            let span = Double(found[1] - found[0])
            vx = (b.x + b.width / 2 - a.x - a.width / 2) / span
            vy = (b.y + b.height / 2 - a.y - a.height / 2) / span
        }
        guard (vx * vx + vy * vy).squareRoot() <= maxStep else { return nil }
        let steps = Double(index - anchor)
        let moved = NormRect(x: base.x + vx * steps, y: base.y + vy * steps, width: base.width, height: base.height)
        // A little larger: where the subject is now is less certain.
        let box = moved.padded(by: 0.15).clamped()
        guard box.width > 0, box.height > 0 else { return nil }
        return Box(box: box, source: .carried)
    }
}

// MARK: - Closer look (tiles)

enum SmallSubjectTiles {
    /// Lowest score kept on a crop around a moving region (motion already points there).
    static let focusMinimumScore = 0.3
    /// Lowest score kept on blind tiles (no motion hint): stricter than the full frame's 0.25, as tiles were
    /// measured to add false detections.
    static let gridMinimumScore = 0.4

    /// A square crop around `box` for the detector: four times the box's long side, at least `minSide` pixels, at
    /// most the image's short side; clamped inside the image. Normalised.
    static func focusRegion(around box: NormRect, imageWidth: Int, imageHeight: Int, minSide: Int = 384) -> NormRect {
        let w = Double(max(1, imageWidth)), h = Double(max(1, imageHeight))
        let long = max(box.width * w, box.height * h)
        let side = min(min(w, h), max(Double(minSide), 4 * long))
        let cx = (box.x + box.width / 2) * w, cy = (box.y + box.height / 2) * h
        let x0 = min(max(0, cx - side / 2), w - side), y0 = min(max(0, cy - side / 2), h - side)
        return NormRect(x: x0 / w, y: y0 / h, width: side / w, height: side / h)
    }

    /// `columns` × `rows` tiles covering the frame, each overlapping its neighbours by `overlap` of its size.
    static func grid(columns: Int = 3, rows: Int = 2, overlap: Double = 0.2) -> [NormRect] {
        let c = max(1, columns), r = max(1, rows)
        // n tiles of width t overlapping by o·t cover 1: n·t − (n − 1)·o·t = 1.
        let tw = 1 / (Double(c) - Double(c - 1) * overlap), th = 1 / (Double(r) - Double(r - 1) * overlap)
        var tiles: [NormRect] = []
        for row in 0..<r {
            for column in 0..<c {
                let x = min(1 - tw, Double(column) * tw * (1 - overlap)), y = min(1 - th, Double(row) * th * (1 - overlap))
                tiles.append(NormRect(x: max(0, x), y: max(0, y), width: tw, height: th))
            }
        }
        return tiles
    }

    /// Detections of every region (already in image coordinates) at or above `minimumScore`, animals and people,
    /// merged across overlapping regions (NMS).
    static func merge(_ perRegion: [[SubjectDetection]], minimumScore: Double) -> [SubjectDetection] {
        DetectorTiles.merge(perRegion.map { $0.filter { $0.score >= minimumScore && ($0.kind == .animal || $0.kind == .person) } }, iou: 0.5)
    }
}

// MARK: - The burst decision

enum SmallSubjectSearch {
    /// Bursts longer than this are not searched (bounded work).
    static let maxFrames = 60
    /// The closer look runs on at most this many frames of a burst.
    static let maxDetectorFrames = 3

    /// A frame's subject from the second look.
    struct Hint: Equatable, Sendable {
        var box: NormRect
        var source: SecondLook.Source
        /// What the detector saw on the closer look (nil: found by motion only).
        var creature: SubjectCreature?
        /// The frame's own detector box was elsewhere than the moving subject (see `anchorPlan`): its detections are
        /// only used where they overlap this box.
        var replacesDetector = false
    }

    /// The frame's own detection found a creature (the model's box, a cat / dog pose, or a person or animal region):
    /// such a frame is not changed by the second look (unless its box contradicts a clear moving subject, see
    /// `anchorPlan`); it anchors the carry-over for its neighbours.
    static func hasOwnSubject(_ analysis: FrameAnalysis) -> Bool {
        switch analysis.subjectMethod {
        case .detector, .animalPose: return true
        case .burstTrack, .centre: return false
        case .foregroundMask, .saliency:
            return analysis.kind?.kind == .animal || analysis.kind?.kind == .person
        }
    }

    /// Whether a burst gets a second look: at least 3 frames, at most `maxFrames`, not searched yet (this version),
    /// no faces, and at least one frame where nothing living was found. When some frames found their subject, only
    /// the others are filled in from them (carry-over); when none did, the whole search runs.
    static func qualifies(_ analyses: [FrameAnalysis]) -> Bool {
        guard analyses.count >= 3, analyses.count <= maxFrames else { return false }
        if analyses.contains(where: { ($0.secondLook?.version ?? 0) >= SecondLook.currentVersion }) { return false }
        if analyses.contains(where: { $0.faceCount > 0 }) { return false }
        if analyses.allSatisfy(hasOwnSubject) {
            // Every frame found something: looked at again only when those finds are weak or jump about the frame
            // (a detector picking leaves and branches around a small bird it cannot see).
            let scores = analyses.map(ownScore).sorted()
            return scores[scores.count / 2] < sureScore || !anchorsConsistent(analyses)
        }
        return true
    }

    /// An own subject at least this sure is never replaced by the second look.
    static let sureScore = 0.5

    /// How sure the frame's own subject is: the detector's (or classifier's) creature score; 1 when unknown.
    static func ownScore(_ analysis: FrameAnalysis) -> Double {
        analysis.subjectFocus?.creature?.confidence ?? 1
    }

    /// Whether the frames' own subjects behave like one subject: at least 70% of them on one chain of plausible steps
    /// (`MotionSubjectFinder.track` without the travel rule: a perched bird does not move).
    static func anchorsConsistent(_ analyses: [FrameAnalysis]) -> Bool {
        let boxes = analyses.map { hasOwnSubject($0) ? $0.subjectBox : nil }
        let count = boxes.compactMap { $0 }.count
        guard count >= 2 else { return true }
        let chain = MotionSubjectFinder.track(boxes, config: stillChain).compactMap { $0 }.count
        return Double(chain) >= 0.7 * Double(count)
    }

    private static var stillChain: MotionSubjectFinder.Config {
        var config = MotionSubjectFinder.Config()
        config.minTrackFrames = 1
        config.minTravel = 0
        return config
    }

    /// Whether two boxes are the same subject: sizes within 3× (long sides) and either centre within the other box
    /// grown by its own size on each side.
    static func agrees(_ a: NormRect, _ b: NormRect) -> Bool {
        let la = max(a.width, a.height), lb = max(b.width, b.height)
        guard max(la, lb) <= 3 * max(1e-6, min(la, lb)) else { return false }
        let pa = a.padded(by: 1.0), pb = b.padded(by: 1.0)
        return (pa.x...(pa.x + pa.width)).contains(b.midX) && (pa.y...(pa.y + pa.height)).contains(b.midY)
            || (pb.x...(pb.x + pb.width)).contains(a.midX) && (pb.y...(pb.y + pb.height)).contains(a.midY)
    }

    /// Which frames' own subjects anchor the carry-over, and which are replaced by the second look. With a moving
    /// subject found, an own box is compared with that frame's place on the motion track (carried over to frames
    /// without a motion box of their own): a box that agrees anchors; a weak box (below `sureScore`) that does not is
    /// replaced (the detector was looking at a leaf or a building); a sure one that does not is kept as it is and only
    /// left out of the carry-over (a perched bird beside a flying one). Without motion, the own boxes on the main chain
    /// anchor and nothing is replaced. Pure.
    static func anchorPlan(_ analyses: [FrameAnalysis], motion: [NormRect?]) -> (anchors: [Int: SubjectDetection], replace: Set<Int>) {
        let own = analyses.indices.filter { hasOwnSubject(analyses[$0]) }
        guard !own.isEmpty else { return ([:], []) }
        func detections(_ indices: [Int]) -> [Int: SubjectDetection] {
            Dictionary(uniqueKeysWithValues: indices.compactMap { i in anchor(analyses[i]).map { (i, $0) } })
        }
        guard motion.contains(where: { $0 != nil }) else {
            let chain = MotionSubjectFinder.track(analyses.indices.map { own.contains($0) ? analyses[$0].subjectBox : nil }, config: stillChain)
            return (detections(own.filter { chain[$0] != nil }), [])
        }
        let track = SubjectCarryOver.fill(analyses.indices.map { i in
            i < motion.count ? motion[i].map { SubjectCarryOver.Box(box: $0, source: .motion) } : nil
        })
        var anchors: [Int] = [], replace: Set<Int> = []
        for index in own {
            guard let place = track[index]?.box else {
                if ownScore(analyses[index]) >= sureScore { anchors.append(index) }
                continue
            }
            if agrees(analyses[index].subjectBox, place) {
                anchors.append(index)
            } else if ownScore(analyses[index]) < sureScore {
                replace.insert(index)
            }
        }
        return (detections(anchors), replace)
    }

    /// A frame's own subject as an anchor for carry-over (nil when it has none).
    static func anchor(_ analysis: FrameAnalysis) -> SubjectDetection? {
        guard hasOwnSubject(analysis) else { return nil }
        let person = analysis.kind?.kind == .person
        return SubjectDetection(box: analysis.subjectBox, kind: person ? .person : .animal, score: min(1, ownScore(analysis)),
                                source: analysis.subjectDetector ?? .builtIn, label: person ? "person" : (analysis.kind?.noun == "bird" ? "bird" : nil))
    }

    /// Whether blind tiles (no motion hint) may run: only when no frame has a subject of its own, or the burst reads
    /// as a scene (a plant or an object with its own outline keeps it; only a moving region can replace that).
    static func allowsBlindTiles(_ analyses: [FrameAnalysis]) -> Bool {
        analyses.allSatisfy { $0.subjectMethod == .centre || $0.subjectMethod == .saliency || ($0.kind?.kind.isScene ?? false) || $0.kind?.kind == .unknown }
    }

    /// Which frames get the closer look: frames with a moving region first (spread over the burst), else the
    /// first, middle and last. At most `maxDetectorFrames`.
    static func detectorFrames(count: Int, motion: [NormRect?]) -> [Int] {
        let moving = motion.indices.filter { motion[$0] != nil }
        let pool = moving.isEmpty ? Array(0..<count) : moving
        guard !pool.isEmpty else { return [] }
        if pool.count <= maxDetectorFrames { return pool }
        let picks = (0..<maxDetectorFrames).map { pool[Int((Double($0) * Double(pool.count - 1) / Double(maxDetectorFrames - 1)).rounded())] }
        return Array(Set(picks)).sorted()
    }

    /// One hint per frame from the closer look's detections (frame index → surest detection) and the motion track.
    /// Detections win in their frame; motion boxes count where no detection is (they confirm each other when they
    /// overlap); the rest is carried over. A detection anywhere names the subject for every frame.
    static func combine(count: Int, detections: [Int: SubjectDetection], motion: [NormRect?]) -> [Hint?] {
        var own: [SubjectCarryOver.Box?] = (0..<count).map { _ in nil }
        for index in 0..<count {
            if let found = detections[index] {
                own[index] = SubjectCarryOver.Box(box: found.box, source: .tiles)
            } else if index < motion.count, let box = motion[index] {
                own[index] = SubjectCarryOver.Box(box: box, source: .motion)
            }
        }
        let creature: SubjectCreature? = detections.values.max { $0.score < $1.score }.map { best in
            SubjectCreature(kind: best.kind, confidence: best.score,
                            noun: best.kind == .person ? "person" : (best.label == "bird" ? "bird" : "animal"))
        }
        return SubjectCarryOver.fill(own).map { box in
            box.map { Hint(box: $0.box, source: $0.source, creature: creature) }
        }
    }

    /// The surest detection of a frame's closer look, nil when none (already filtered by `SmallSubjectTiles.merge`).
    static func best(_ detections: [SubjectDetection]) -> SubjectDetection? {
        detections.filter { $0.box.area >= DetectorSubject.minimumArea }
            .max { $0.score != $1.score ? $0.score < $1.score : $0.box.area < $1.box.area }
    }

    /// The analysis marked as searched, with `hint`'s source (nil: nothing for this frame).
    static func mark(_ analysis: FrameAnalysis, source: SecondLook.Source?, burstFound: Bool, movement: Bool) -> FrameAnalysis {
        var copy = analysis
        copy.secondLook = SecondLook(source: source, burstFound: burstFound, movement: movement)
        return copy
    }
}

// MARK: - Geometry helpers

extension NormRect {
    func intersects(_ other: NormRect) -> Bool {
        x < other.x + other.width && other.x < x + width && y < other.y + other.height && other.y < y + height
    }

    func union(_ other: NormRect) -> NormRect {
        let minX = min(x, other.x), minY = min(y, other.y)
        let maxX = max(x + width, other.x + other.width), maxY = max(y + height, other.y + other.height)
        return NormRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }

    func centreDistance(to other: NormRect) -> Double {
        let dx = (x + width / 2) - (other.x + other.width / 2), dy = (y + height / 2) - (other.y + other.height / 2)
        return (dx * dx + dy * dy).squareRoot()
    }

    /// Clamped inside the frame.
    func clamped() -> NormRect {
        let minX = min(1, max(0, x)), minY = min(1, max(0, y))
        let maxX = min(1, max(0, x + width)), maxY = min(1, max(0, y + height))
        return NormRect(x: minX, y: minY, width: max(0, maxX - minX), height: max(0, maxY - minY))
    }

    static func lerp(_ a: NormRect, _ b: NormRect, _ t: Double) -> NormRect {
        NormRect(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t,
                 width: a.width + (b.width - a.width) * t, height: a.height + (b.height - a.height) * t)
    }
}
