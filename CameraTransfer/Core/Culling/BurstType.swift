import Foundation

// "Burst type": what kind of sequence a burst is, in the camera's words where the camera recorded it
// ("ProCap SH2 · 25 fps", "Focus stack · 15 images"), and by its measured rate otherwise
// ("Sequential · 8 fps"). The rate is always measured from the frames' capture times.

/// One frame as the burst-type description sees it.
struct BurstTypeFrame: Sendable {
    /// Capture time in seconds, nil when unknown.
    let time: Double?
    let hasSubsecond: Bool
    let drive: CullDriveInfo?
}

enum BurstType {
    /// Frame rates cameras offer; a measured rate within `snapTolerance` of one is shown as that rate.
    static let commonRates: [Double] = [2, 3, 4, 5, 6, 7, 8, 10, 12.5, 15, 16.7, 20, 25, 30, 40, 50, 60, 100, 120]
    static let snapTolerance = 0.04
    /// Frames further apart than this (s) on the whole are not a continuous sequence.
    static let slowestSequence = 0.6

    /// "Focus stack · 15 images + stacked result", "ProCap SH2 · 25 fps", "Sequential · 8 fps". nil for a
    /// single frame and when nothing is known (no camera mode, no sub-second times).
    static func describe(frames: [BurstTypeFrame], stack: FocusStackSet?) -> String? {
        guard frames.count >= 2 else { return nil }
        if let stack {
            let images = "\(stack.sources.count) images" + (stack.result == nil ? "" : " + stacked result")
            return (stack.evidence == .heuristic ? "Looks like a focus stack · " : "Focus stack · ") + images
        }
        let rate = framesPerSecond(frames).map { " · " + rateText($0) } ?? ""
        if let name = cameraMode(frames) { return name + rate }
        // No camera mode on record: a steady quick sequence is named by its rate alone.
        return rate.isEmpty ? nil : "Sequential" + rate
    }

    /// The mode most of the frames were taken in, when it is a sequence mode (not single shot).
    static func cameraMode(_ frames: [BurstTypeFrame]) -> String? {
        var counts: [String: Int] = [:]
        for drive in frames.compactMap(\.drive) where drive.kind != .single && drive.kind != .other {
            counts[drive.kind == .focusBracket ? "Focus bracketing" : drive.name, default: 0] += 1
        }
        guard let top = counts.max(by: { ($0.value, $1.key) < ($1.value, $0.key) }), top.value * 2 > frames.count else { return nil }
        return top.key
    }

    /// Frames per second from capture times: the median gap (pauses while the buffer clears do not count),
    /// or the whole span when the clock is too coarse for the gaps. nil without sub-second times, with
    /// fewer than 3 frames, or when the frames are too far apart to be a sequence.
    static func framesPerSecond(_ frames: [BurstTypeFrame]) -> Double? {
        guard frames.count >= 3, frames.allSatisfy({ $0.hasSubsecond && $0.time != nil }) else { return nil }
        let times = frames.compactMap(\.time).sorted()
        let gaps = zip(times, times.dropFirst()).map { $1 - $0 }.sorted()
        guard let first = times.first, let last = times.last, last > first else { return nil }
        let median = gaps[gaps.count / 2]
        let mean = (last - first) / Double(gaps.count)
        // Times stored in hundredths: gaps of a very fast sequence round to 0 or 0.01 s, so use the span.
        let gap = median < 0.03 ? mean : median
        guard gap > 0, gap <= slowestSequence else { return nil }
        return 1 / gap
    }

    static func rateText(_ rate: Double) -> String {
        let snapped = commonRates.min(by: { abs($0 - rate) < abs($1 - rate) })
            .flatMap { abs($0 - rate) <= snapTolerance * $0 ? $0 : nil }
        let value = snapped ?? (rate < 20 ? (rate * 10).rounded() / 10 : rate.rounded())
        let text = value == value.rounded() ? String(Int(value)) : String(format: "%.1f", value)
        return (snapped == nil ? "about " : "") + text + " fps"
    }
}
