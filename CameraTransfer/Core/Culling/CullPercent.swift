import Foundation

/// A ratio as a whole percent for wording ("82% as sharp as the pick"). `Int(_:)` of a Double stops the app
/// when the value is NaN, infinite or beyond `Int`'s range, and the reasons are drawn for every burst on
/// screen while analysis results stream in: one odd measurement (0 / 0, x / 0) must never end the app.
/// Pure and unit-tested.
enum CullPercent {
    /// Largest value said (far beyond any real ratio).
    static let cap = 1_000_000

    /// `ratio` × 100, rounded with `rule`; 0 for NaN, clamped to 0 ... `cap`.
    static func of(_ ratio: Double, rounding rule: FloatingPointRoundingRule = .toNearestOrAwayFromZero) -> Int {
        whole(ratio * 100, rounding: rule)
    }

    /// `value` rounded with `rule` as an Int; 0 for NaN, clamped to 0 ... `cap`.
    static func whole(_ value: Double, rounding rule: FloatingPointRoundingRule = .toNearestOrAwayFromZero) -> Int {
        guard !value.isNaN else { return 0 }
        let rounded = value.rounded(rule)
        if rounded <= 0 { return 0 }
        if rounded >= Double(cap) { return cap }
        return Int(rounded)
    }
}
