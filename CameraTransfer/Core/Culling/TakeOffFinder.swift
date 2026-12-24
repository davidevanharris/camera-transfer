import Foundation

/// One frame of a burst as the take-off finder sees it: when it was taken and where the subject is. Built from the
/// cached analysis only (no new image work).
struct TakeOffFrame: Equatable, Sendable {
    /// Capture time in seconds (any origin); nil when the file has none.
    var time: TimeInterval?
    /// The subject's box; nil when no subject was found (the analyser fell back to the centre region).
    var box: NormRect?
    /// Whether `time` has fractions of a second. Without them, frames of a fast burst share whole seconds and the
    /// finder spaces them evenly in file order instead (see `TakeOffFinder.stepGaps`).
    var hasSubsecond: Bool

    init(time: TimeInterval?, box: NormRect?, hasSubsecond: Bool = true) {
        self.time = time
        self.box = box
        self.hasSubsecond = hasSubsecond
    }

    /// From a shot and its cached analysis. A centre-weighted fallback region is not a subject, so it gives no box.
    init(item: CullItem?, analysis: FrameAnalysis?) {
        time = item?.captureDate?.timeIntervalSinceReferenceDate
        hasSubsecond = item?.hasSubsecond ?? false
        if let analysis, analysis.subjectMethod != .centre, analysis.subjectBox.area > 0 {
            box = analysis.subjectBox
        } else {
            box = nil
        }
    }
}

/// Finds the frame of a long, fast burst where a still subject suddenly moves or changes size (a bird leaving a
/// perch, wings opening). Advisory only: it never changes a decision. Uses the cached subject boxes and capture
/// times, nothing else.
///
/// Conservative on purpose: it answers only when the subject sat still for several frames, then jumped by a clear
/// margin over that still period's own jitter, and did not come back to where it sat in the next frames. Steady
/// flight, panning, jittery boxes and short or slow bursts give no answer.
///
/// The thresholds below are first guesses checked on synthetic sequences only; they have not been tuned on real
/// bursts.
enum TakeOffFinder {
    struct Result: Equatable, Sendable {
        /// Index into the frames given: the first frame where the subject has moved.
        let index: Int
        /// 0.5 ... 1: how clear the change was.
        let confidence: Double
    }

    enum Thresholds {
        /// Fewer frames than this is not a "long" burst.
        static let minFrames = 12
        /// The median gap between frames must be under this (sub-second, Pro Capture style).
        static let maxMedianGap: TimeInterval = 0.5
        /// A step across a longer pause is not measured.
        static let maxStepGap: TimeInterval = 1.0
        /// Measured still steps needed before a take-off.
        static let minStillSteps = 4
        /// How many earlier steps describe "still".
        static let stillWindow = 8
        /// The still period's median step must be under this (box sizes moved, or log area change).
        static let stillLevel = 0.08
        /// A take-off step moves at least this many box sizes, or changes area by e^0.4 ≈ ×1.5.
        static let jumpLevel = 0.4
        /// ... and stands this many robust deviations above the still period's jitter.
        static let jitterMultiple = 6.0
        /// Frames after the take-off that must stay away from the perch (or lose the subject).
        static let sustainFrames = 2
        /// How far (fraction of `jumpLevel`) those frames must stay from the perch.
        static let sustainFraction = 0.7
        /// Smallest box side used as a scale, so a tiny box does not turn noise into a jump.
        static let minScale = 0.02
    }

    /// The take-off frame, or nil when there is no clear one (or the burst is too short or too slow).
    static func find(frames: [TakeOffFrame]) -> Result? {
        guard frames.count >= Thresholds.minFrames else { return nil }
        guard let gaps = stepGaps(frames), let medianGap = median(gaps), medianGap > 0,
              medianGap < Thresholds.maxMedianGap else { return nil }

        // step[i]: change from frame i-1 to frame i; nil when not measurable.
        var steps = [Double?](repeating: nil, count: frames.count)
        for i in 1..<frames.count {
            guard gaps[i - 1] <= Thresholds.maxStepGap,
                  let previous = frames[i - 1].box, let box = frames[i].box else { continue }
            steps[i] = change(from: previous, to: box)
        }

        for i in 1..<frames.count {
            guard let step = steps[i], step >= Thresholds.jumpLevel, let box = frames[i].box else { continue }
            let window = steps[1..<i].compactMap { $0 }.suffix(Thresholds.stillWindow)
            guard window.count >= Thresholds.minStillSteps, let still = median(Array(window)),
                  still <= Thresholds.stillLevel else { continue }
            // Where it sat: the median box of the frames just before. A frame that only jumps back to the perch
            // after a one-frame glitch is not a take-off.
            let recent = frames[max(0, i - 1 - Thresholds.stillWindow)..<i].compactMap(\.box)
            guard let perch = medianBox(recent),
                  change(from: perch, to: box) >= Thresholds.jumpLevel else { continue }
            let mad = median(window.map { abs($0 - still) }) ?? 0
            let threshold = max(Thresholds.jumpLevel, still + Thresholds.jitterMultiple * 1.4826 * mad)
            guard step >= threshold else { continue }
            // Did it really leave? The next frames stay away from the perch, or the subject is gone.
            guard sustained(after: i, perch: perch, frames: frames) else { continue }

            let margin = min(1, (step - threshold) / threshold)
            let stillness = max(0, 1 - still / Thresholds.stillLevel)
            let coverage = Double(frames[0...i].filter { $0.box != nil }.count) / Double(i + 1)
            let raw = 0.5 + 0.25 * margin + 0.25 * stillness
            let confidence = max(0.5, min(1, raw * min(1, coverage / 0.9)))
            return Result(index: i, confidence: confidence)
        }
        return nil
    }

    /// The time from each frame to the next (count - 1 values), or nil when times are missing or go backwards.
    ///
    /// With sub-second times these are the real gaps. Without them (files with no SubSecTimeOriginal, or a Photos
    /// date on a whole second), a fast burst puts several frames in each whole second, so the real gaps are mostly
    /// 0. Then the frames are taken as evenly spaced in file order: the rate is the typical number of frames per
    /// whole second (the first and last seconds are usually partial, so they count only when there are no
    /// others), each step within a second or into the next second is 1 / rate, and a jump of two or more whole
    /// seconds is a pause of at least one second (so the pause check still applies).
    static func stepGaps(_ frames: [TakeOffFrame]) -> [Double]? {
        let times = frames.compactMap(\.time)
        guard times.count == frames.count, times.count >= 2 else { return nil }
        let real = zip(times.dropFirst(), times).map { $0 - $1 }
        guard real.allSatisfy({ $0 >= 0 }) else { return nil }
        let wholeSeconds = frames.contains { !$0.hasSubsecond } || (median(real) ?? 0) == 0
        guard wholeSeconds else { return real }

        let seconds = times.map { Int($0.rounded(.down)) }
        guard zip(seconds.dropFirst(), seconds).allSatisfy({ $0 >= $1 }) else { return nil }
        // Frames per whole second, in order.
        var buckets: [Int] = []
        for (index, second) in seconds.enumerated() {
            if index > 0, second == seconds[index - 1] { buckets[buckets.count - 1] += 1 } else { buckets.append(1) }
        }
        let interior = buckets.count > 2 ? Array(buckets.dropFirst().dropLast()) : buckets
        let rate = max(1, median(interior.map(Double.init)) ?? 1)
        let gap = 1 / rate
        return zip(seconds.dropFirst(), seconds).map { next, previous in
            let jump = next - previous
            return jump <= 1 ? gap : Double(jump - 1) + gap
        }
    }

    /// From shots and their cached analyses, in burst order.
    static func find(items: [CullItem?], analyses: [FrameAnalysis?]) -> Result? {
        guard items.count == analyses.count else { return nil }
        return find(frames: zip(items, analyses).map { TakeOffFrame(item: $0, analysis: $1) })
    }

    /// Indices to keep around the take-off: `before` frames before it and `after` after, clamped to the burst.
    static func keepRange(around index: Int, count: Int, before: Int = 3, after: Int = 5) -> ClosedRange<Int>? {
        guard count > 0, index >= 0, index < count else { return nil }
        return max(0, index - before)...min(count - 1, index + after)
    }

    // MARK: Measures

    /// How much the subject changed: centre movement in box sizes, or the log of the area ratio, whichever is more.
    static func change(from a: NormRect, to b: NormRect) -> Double {
        let scale = max(Thresholds.minScale, (max(a.area, 0)).squareRoot())
        let move = hypot(b.midX - a.midX, b.midY - a.midY) / scale
        let areaA = max(a.area, Thresholds.minScale * Thresholds.minScale)
        let areaB = max(b.area, Thresholds.minScale * Thresholds.minScale)
        return max(move, abs(log(areaB / areaA)))
    }

    private static func sustained(after index: Int, perch: NormRect, frames: [TakeOffFrame]) -> Bool {
        let needed = Thresholds.sustainFraction * Thresholds.jumpLevel
        let following = frames.dropFirst(index + 1).prefix(Thresholds.sustainFrames)
        // The burst ends right at the change: not enough to tell a take-off from a one-frame glitch.
        guard following.count == Thresholds.sustainFrames else { return false }
        return following.allSatisfy { frame in
            guard let box = frame.box else { return true }   // left the frame
            return change(from: perch, to: box) >= needed
        }
    }

    private static func medianBox(_ boxes: [NormRect]) -> NormRect? {
        guard let midX = median(boxes.map(\.midX)), let midY = median(boxes.map(\.midY)),
              let width = median(boxes.map(\.width)), let height = median(boxes.map(\.height)) else { return nil }
        return NormRect(x: midX - width / 2, y: midY - height / 2, width: width, height: height)
    }

    private static func median(_ values: [Double]) -> Double? {
        guard !values.isEmpty else { return nil }
        let sorted = values.sorted()
        let mid = sorted.count / 2
        return sorted.count.isMultiple(of: 2) ? (sorted[mid - 1] + sorted[mid]) / 2 : sorted[mid]
    }
}

/// Holds the finder's last answer for one burst so a view can ask on every render without running it again.
/// The answer is worked out again only when the burst's frames or the number of analysed frames change.
/// A reference type so a SwiftUI view can keep it in `@State` and update it during `body` without a state change.
final class TakeOffFinderMemo {
    struct Key: Equatable {
        let frames: [CullContentID]
        let analysed: Int
    }

    private var key: Key?
    private var cached: TakeOffFinder.Result?
    /// How many times `compute` ran (for tests).
    private(set) var computeCount = 0

    func result(for key: Key, compute: () -> TakeOffFinder.Result?) -> TakeOffFinder.Result? {
        if let held = self.key, held == key { return cached }
        let fresh = compute()
        computeCount += 1
        self.key = key
        cached = fresh
        return fresh
    }
}

/// What the take-off banner says.
enum TakeOffWording {
    /// "Take-off · frame 23 of 60" (1-based).
    static func title(index: Int, count: Int) -> String {
        "Take-off · frame \(index + 1) of \(count)"
    }

    /// "Keep 3 Before and 5 After", with the counts the burst really has room for.
    static func keepButton(index: Int, count: Int, before: Int = 3, after: Int = 5) -> String? {
        guard let range = TakeOffFinder.keepRange(around: index, count: count, before: before, after: after) else {
            return nil
        }
        let b = index - range.lowerBound
        let a = range.upperBound - index
        switch (b, a) {
        case (0, 0): return "Keep This Frame"
        case (_, 0): return "Keep \(b) Before"
        case (0, _): return "Keep \(a) After"
        default: return "Keep \(b) Before and \(a) After"
        }
    }

    /// The Undo message after keeping them: "Kept 9 frames around the take-off".
    static func keptMessage(frames: Int) -> String {
        frames == 1 ? "Kept 1 frame at the take-off" : "Kept \(frames) frames around the take-off"
    }

    static let footnote = "A guess from where the subject is in each frame. Nothing changes until you choose."
}
