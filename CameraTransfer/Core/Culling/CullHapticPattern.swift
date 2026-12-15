import Foundation

/// The feel of each Cull event, kept apart so Keep, Reject, Favorite and "burst done" are told apart
/// without looking. Played by `CullHaptics` with the system's feedback generators, which follow the
/// system setting (Settings › Sounds & Haptics › System Haptics): when that is off, nothing plays.
enum CullHapticEvent: CaseIterable, Sendable {
    case keep, reject, unmark, favorite, unfavorite, burstDone, undo, step
}

struct CullHapticPulse: Equatable, Sendable {
    enum Style: Equatable, Sendable {
        case light, medium, heavy, soft, rigid
        case selection
        case success, warning
    }

    var style: Style
    /// 0...1 (impact styles only).
    var intensity: Double = 1
    /// Seconds after the previous pulse.
    var delay: Double = 0
}

enum CullHapticPattern {
    static func pulses(for event: CullHapticEvent) -> [CullHapticPulse] {
        switch event {
        // One firm tap.
        case .keep: return [CullHapticPulse(style: .medium)]
        // A hard, short knock.
        case .reject: return [CullHapticPulse(style: .rigid)]
        case .unmark: return [CullHapticPulse(style: .selection)]
        // A soft double tap ("heartbeat").
        case .favorite: return [CullHapticPulse(style: .soft), CullHapticPulse(style: .soft, intensity: 0.7, delay: 0.09)]
        case .unfavorite: return [CullHapticPulse(style: .selection)]
        // The system's "success" pattern: a whole burst is decided.
        case .burstDone: return [CullHapticPulse(style: .success)]
        case .undo: return [CullHapticPulse(style: .light, intensity: 0.8)]
        case .step: return [CullHapticPulse(style: .selection)]
        }
    }
}
