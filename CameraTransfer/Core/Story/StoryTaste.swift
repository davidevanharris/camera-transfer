import Foundation

/// What the owner tends to ask for in story edits, learned from his own choices on this device (a few
/// numbers in UserDefaults; no text, no file names). Used only as the starting point of the next edit.
/// The photo-culling Taste model compares frames, so story choices are kept separately here.
struct StoryTaste: Codable, Hashable, Sendable {
    /// 0 = action, 1 = talking.
    var talkBias = 0.5
    var length: StoryLength = .medium
    var transition: StoryTransition = .crossfade
    var includeBRoll = true
    /// Number of choices recorded.
    var examples = 0

    /// Moves gently toward each choice (recent choices count more; never jumps to an extreme).
    mutating func record(_ change: StoryChange) {
        examples += 1
        let rate = 0.2
        switch change {
        case .moreTalking: talkBias = min(0.85, talkBias + rate * (1 - talkBias))
        case .moreAction: talkBias = max(0.15, talkBias - rate * talkBias)
        case .setLength(let wanted): length = wanted
        default: break
        }
    }

    /// The length the owner saved; and his transition and B-roll choice.
    mutating func recordSave(duration: Double, transition: StoryTransition, includeBRoll: Bool) {
        examples += 1
        length = StoryLength.allCases.min { abs($0.seconds - duration) < abs($1.seconds - duration) } ?? length
        self.transition = transition
        self.includeBRoll = includeBRoll
    }

    static let key = "storyTaste"

    static func load(_ defaults: UserDefaults = .standard) -> StoryTaste {
        guard let data = defaults.data(forKey: key), let taste = try? JSONDecoder().decode(StoryTaste.self, from: data) else { return StoryTaste() }
        return taste
    }

    func save(_ defaults: UserDefaults = .standard) {
        if let data = try? JSONEncoder().encode(self) { defaults.set(data, forKey: Self.key) }
    }

    static func reset(_ defaults: UserDefaults = .standard) {
        defaults.removeObject(forKey: key)
    }
}
