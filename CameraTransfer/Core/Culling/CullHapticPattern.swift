import Foundation

/// The feel of each Cull event, kept apart so Keep, Reject, Favorite and "burst done" are told apart
/// without looking. Played by `CullHaptics` with the system's feedback generators, which follow the
/// system setting (Settings › Sounds & Haptics › System Haptics): when that is off, nothing plays.
enum CullHapticEvent: CaseIterable, Sendable {
    case keep, reject, unmark, favorite, unfavorite, burstDone, undo, step, saved, failed
}

struct CullHapticPulse: Equatable, Sendable {
    enum Style: Equatable, Sendable {
        case light, medium, heavy, soft, rigid
        case selection
        case success, warning, error
    }

    var style: Style
    /// 0...1 (impact styles only).
    var intensity: Double = 1
    /// Seconds after the previous pulse.
    var delay: Double = 0
}

enum CullHapticPattern {
    /// The design spec's haptics map (§6).
    static func pulses(for event: CullHapticEvent) -> [CullHapticPulse] {
        switch event {
        case .keep: return [CullHapticPulse(style: .medium)]
        case .reject: return [CullHapticPulse(style: .rigid)]
        case .unmark, .undo: return [CullHapticPulse(style: .light)]
        // Medium, then soft 80 ms later: tells a Favorite from a Keep without looking.
        case .favorite: return [CullHapticPulse(style: .medium), CullHapticPulse(style: .soft, delay: 0.08)]
        case .unfavorite: return [CullHapticPulse(style: .soft)]
        case .burstDone, .saved: return [CullHapticPulse(style: .success)]
        case .step: return [CullHapticPulse(style: .selection)]
        case .failed: return [CullHapticPulse(style: .error)]
        }
    }
}
