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
