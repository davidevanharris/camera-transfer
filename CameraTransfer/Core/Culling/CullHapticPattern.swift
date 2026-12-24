import Foundation

/// Cull haptics, the design spec's five kinds (v2 §90). Each has a visible twin (badge, toast, snap).
/// Played by `CullHaptics` with the system's feedback generators, which follow the system setting
/// (Settings › Sounds & Haptics › System Haptics): when that is off, nothing plays. No haptic for
/// scrolling, opening screens or deleting. Scrubbing a burst ticks per frame and bumps on the frames that
/// matter (`scrubPulse`, `BurstScrubFeel`).
enum CullHapticEvent: CaseIterable, Sendable {
    /// Keep, Reject, Mark Undecided, Favorite on or off, Keep A Only / B Only / Both.
    case decision
    /// Undo, Redo, Restore.
    case undo
    /// Zoom at Fit or 100%, snaps.
    case detent
    /// Burst or review finished, anything saved.
    case success
    /// Couldn't save or read.
    case error
}

struct CullHapticPulse: Equatable, Sendable {
    enum Style: Equatable, Sendable {
        case light, medium, rigid
        case selection
        case success, error
    }

    var style: Style
}

enum CullHapticPattern {
    static func pulse(for event: CullHapticEvent) -> CullHapticPulse {
        switch event {
        case .decision: return CullHapticPulse(style: .medium)
        case .undo: return CullHapticPulse(style: .light)
        case .detent: return CullHapticPulse(style: .selection)
        case .success: return CullHapticPulse(style: .success)
        case .error: return CullHapticPulse(style: .error)
        }
    }

    /// A decision feels like what it was: Keep a soft medium tap, Reject a sharp rigid one, so outdoors without
    /// looking you know which one landed. Clearing a mark is the plain decision tap.
    static func pulse(for decision: CullDecision) -> CullHapticPulse {
        switch decision {
        case .keep: return CullHapticPulse(style: .medium)
        case .reject: return CullHapticPulse(style: .rigid)
        case .undecided: return pulse(for: .decision)
        }
    }

    /// Scrubbing a burst: a light selection tick for each frame, a firmer medium bump on the suggested pick
    /// or a frame the owner kept (`BurstScrubFeel` says which). Its visible twin is the ring on the thumbnail.
    static func scrubPulse(for bump: BurstScrubFeel.Bump) -> CullHapticPulse {
        bump.isFirm ? CullHapticPulse(style: .medium) : CullHapticPulse(style: .selection)
    }
}
