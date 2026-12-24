import Foundation

/// Cull Settings' one motion-blur choice, stored in the two existing settings
/// (`SettingsKey.cullStrictSharpness` and `SettingsKey.cullWingBlurIntentional`), so nothing is migrated.
/// Those settings feed `CullBlurConfig` at ranking time only; frame analysis and its cache do not read them.
enum MotionBlurChoice: String, CaseIterable, Identifiable, Sendable {
    /// Sharp head with blurred wings or limbs, panning and long exposures are not held against a frame.
    case forgiveWingsAndPanning
    /// Every motion blur counts; the whole subject is judged.
    case countAllBlur
    /// Only reachable from the older pair of switches (strict off, wings off): panning and long exposures are
    /// forgiven, wing and limb blur counts. Shown only while it is the stored state; it cannot be picked again
    /// once left.
    case forgivePanningOnly

    var id: String { rawValue }

    /// The choices the owner can pick.
    static let pickable: [MotionBlurChoice] = [.forgiveWingsAndPanning, .countAllBlur]

    var title: String {
        switch self {
        case .forgiveWingsAndPanning: "Forgive wings & panning"
        case .countAllBlur: "Count all blur"
        case .forgivePanningOnly: "Forgive panning only"
        }
    }

    /// The choice the two stored values amount to. Strict sharpness wins over the wings setting, as in
    /// `CullBlurJudge` (the wings setting is ignored while strict is on).
    init(strictSharpness: Bool, wingBlurIntentional: Bool) {
        if strictSharpness {
            self = .countAllBlur
        } else {
            self = wingBlurIntentional ? .forgiveWingsAndPanning : .forgivePanningOnly
        }
    }

    /// The values to store for this choice; nil means leave both stored values as they are.
    var stored: (strictSharpness: Bool, wingBlurIntentional: Bool)? {
        switch self {
        case .forgiveWingsAndPanning: (false, true)
        case .countAllBlur: (true, false)
        case .forgivePanningOnly: nil
        }
    }

    /// The rows the picker shows for the current stored values: the pickable two, plus the older state while
    /// it is the stored one.
    static func options(current: MotionBlurChoice) -> [MotionBlurChoice] {
        pickable.contains(current) ? pickable : pickable + [current]
    }
}
