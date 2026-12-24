import Foundation

/// "How many" on a Wildlife Log entry: individuals the person counted, used by Export Sightings (eBird's Number
/// column; iNaturalist's description). Nil or 0 means not counted (eBird's X). Pure and unit-tested.
enum WildlifeCount {
    static let maximum = 9999

    /// Nil for nothing, 0 or less; at most `maximum`.
    static func clamped(_ value: Int?) -> Int? {
        guard let value, value > 0 else { return nil }
        return min(value, maximum)
    }

    /// The stepper's steps grow with the count so a flock does not take hundreds of taps:
    /// 1 at a time to 20, then 5 to 100, then 10 to 1,000, then 100.
    static func step(at value: Int) -> Int {
        switch value {
        case ..<20: return 1
        case ..<100: return 5
        case ..<1000: return 10
        default: return 100
        }
    }

    /// One step up from nil (not counted) or a number.
    static func increased(_ value: Int?) -> Int {
        let current = value ?? 0
        return min(maximum, current + step(at: current))
    }

    /// One step down; nil (not counted) below 1.
    static func decreased(_ value: Int?) -> Int? {
        guard let current = value, current > 1 else { return nil }
        return clamped(current - step(at: current - 1))
    }

    /// "Not counted", "1", "1,250".
    static func label(_ value: Int?) -> String {
        guard let value = clamped(value) else { return "Not counted" }
        return value.formatted()
    }
}
