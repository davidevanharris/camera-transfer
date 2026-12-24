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
