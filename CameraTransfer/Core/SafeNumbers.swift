import Foundation

extension Int {
    /// A Double as an Int without ever stopping the app: NaN becomes 0 and anything out of range is
    /// held at the nearest end. Plain `Int(double)` traps on infinity, NaN and values past Int.max,
    /// which is what a time estimate becomes when a rate is close to zero.
    init(saturating value: Double) {
        if value.isNaN { self = 0 }
        else if value >= 9.2e18 { self = Int.max }
        else if value <= -9.2e18 { self = Int.min }
        else { self = Int(value) }
    }
}

extension Int64 {
    /// The same for Int64: NaN becomes 0, anything out of range is held at the nearest end.
    init(saturating value: Double) {
        if value.isNaN { self = 0 }
        else if value >= 9.2e18 { self = Int64.max }
        else if value <= -9.2e18 { self = Int64.min }
        else { self = Int64(value) }
    }
}

/// A video track's frame rate as the app may use it. `nominalFrameRate` is worked out from the file's own
/// sample timing, so a damaged file can say 0, NaN, infinity or 10^30; `Int(_:)` of the last two stops the
/// app. Anything outside 0 < fps ≤ 1000 gives the usual fallback.
enum VideoFrameRate {
    static let maximum = 1000.0

    static func usable(_ fps: Float, fallback: Double = 30) -> Double {
        let value = Double(fps)
        guard value.isFinite, value > 0, value <= maximum else { return fallback }
        return value
    }
}

extension Int {
    /// A Double as an Int inside `range`, never stopping the app: NaN gives the lower end, anything outside the
    /// range (infinity included) is held at the nearest end, the rest is truncated toward zero as `Int(_:)` does.
    /// For counts and indices worked out from durations, scales and other measured values.
    static func clamped(_ value: Double, to range: ClosedRange<Int>) -> Int {
        guard !value.isNaN else { return range.lowerBound }
        if value <= Double(range.lowerBound) { return range.lowerBound }
        if value >= Double(range.upperBound) { return range.upperBound }
        return Swift.min(range.upperBound, Swift.max(range.lowerBound, Int(saturating: value)))
    }
}

/// Bounds for arrays with one value per second (or per sample) of a video: no real clip is longer than a day.
enum VideoSeconds {
    static let maximum = 24 * 3600
}
