import Foundation

/// Movement: three choices. One picker in Settings (Still, Gentle, Lively) in place of a speed slider and a switch.
/// It writes the values the app already keeps ("keep the scene still" and the speed), so the scene is unchanged:
/// Still is keep still (the saved speed is left alone), Gentle is speed 1, Lively is speed 2.
/// A speed saved by an older version (0.25 up to 3) shows as the nearest choice and is only rewritten when a
/// choice is made. Same words and numbers as the web app (web/js/movement-choice.js).
enum MovementChoice: String, CaseIterable, Identifiable {
    case still, gentle, lively

    var id: String { rawValue }

    var name: String {
        switch self {
        case .still: return "Still"
        case .gentle: return "Gentle"
        case .lively: return "Lively"
        }
    }

    var about: String {
        switch self {
        case .still: return "The animals, rain and snow stay still."
        case .gentle: return "The usual speed."
        case .lively: return "The animals move faster."
        }
    }

    /// The speed each moving choice writes.
    static let gentleSpeed = 1.0
    static let livelySpeed = 2.0

    /// The words under the picker.
    static let footer = "Each animal moves in its own natural way: hopping, walking, climbing, slithering or flying. "
        + "If your device is set to reduce motion, the animals skip their spins and jumps."

    /// Which choice the saved values show as. Half way between the two speeds counts as Gentle, the calmer one.
    static func choice(calm: Bool, speed: Double) -> MovementChoice {
        if calm { return .still }
        let v = speed > 0 ? speed : gentleSpeed
        return v > (gentleSpeed + livelySpeed) / 2 ? .lively : .gentle
    }

    /// The values to save for this choice. `speed` is the speed saved now: Still keeps it.
    func values(keeping speed: Double) -> (calm: Bool, speed: Double) {
        switch self {
        case .still: return (true, speed)
        case .gentle: return (false, Self.gentleSpeed)
        case .lively: return (false, Self.livelySpeed)
        }
    }
}
