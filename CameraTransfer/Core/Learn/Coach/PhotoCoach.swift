import Foundation

// Photo Coach: advice for one photo ("How to make this better") and a review of the whole body of work
// ("Your photography"). Two coaches give the same shape of answer: `RuleBasedPhotoCoach` (the app's own
// rules, always available) and `AppleIntelligencePhotoCoach` (Apple's on-device model, checked line by line
// against the facts, with the rules' line in place of any line that fails the check). Every answer says who
// wrote it.

/// Who wrote a line of advice.
enum CoachAuthor: String, Sendable, Equatable {
    /// Apple's on-device model, checked by the app.
    case onDeviceModel
    /// The app's own rules.
    case appRules
}

/// One line of advice.
struct CoachItem: Hashable, Sendable, Identifiable {
    /// What to do or what worked ("Use a faster shutter speed").
    var text: String
    /// Why, from the facts ("The heron was blurred at 1/250 s with a 600 mm equivalent lens").
    var reason: String?
    /// The camera setting to use, copied from the camera's guide ("Shutter: 1/2000 s").
    var setting: String?
    var author: CoachAuthor

    var id: String { text + "|" + (reason ?? "") }
}

/// Who wrote an answer, said plainly on screen.
enum CoachAuthorship: Equatable, Sendable {
    case model
    case rules(reason: String?)
    /// The model wrote most lines; `replaced` lines came from the rules because they failed the check.
    case mixed(replaced: Int)

    static func of(_ items: [CoachItem], fallbackReason: String? = nil) -> CoachAuthorship {
        let byRules = items.filter { $0.author == .appRules }.count
        if items.isEmpty || byRules == items.count { return .rules(reason: fallbackReason) }
        return byRules == 0 ? .model : .mixed(replaced: byRules)
    }

    var label: String {
        switch self {
        case .model:
            return "Written by Apple Intelligence on this device, from the app's measurements. Numbers checked by the app."
        case .rules(let reason):
            let base = "Written by the app's rules, from its measurements."
            return reason.map { "\(base) \($0)" } ?? base
        case .mixed(let replaced):
            let lines = replaced == 1 ? "1 line" : "\(replaced) lines"
            return "Written by Apple Intelligence on this device. \(lines) came from the app's rules instead, because the model's version did not match the measurements."
        }
    }

    var symbol: String {
        switch self {
        case .model, .mixed: return "sparkles"
        case .rules: return "list.bullet.rectangle"
        }
    }
}

/// "How to make this better" for one photo.
struct PhotoAdvice: Sendable, Equatable {
    /// Up to three things done well.
    var doneWell: [CoachItem]
    /// Up to three things to change next time, each with its reason and the setting to use.
    var changeNext: [CoachItem]
    /// One edit to try now.
    var edit: CoachItem?
    var authorship: CoachAuthorship

    var allItems: [CoachItem] { doneWell + changeNext + (edit.map { [$0] } ?? []) }
    var isEmpty: Bool { allItems.isEmpty }
}

/// "Your photography": the review of everything Learn has read.
struct BodyOfWorkReview: Sendable, Equatable {
    var strengths: [CoachItem]
    /// Three habits to change.
    var habits: [CoachItem]
    /// Steps for the next outing.
    var practicePlan: [CoachItem]
    var authorship: CoachAuthorship
    /// "From 2,140 photos taken with 3 cameras."
    var basis: String

    var allItems: [CoachItem] { strengths + habits + practicePlan }
}

/// A coach. Never throws: when it cannot do better it answers with the app's rules.
protocol PhotoCoach: Sendable {
    func advice(for facts: PhotoCoachFacts) async -> PhotoAdvice
    func review(of facts: BodyOfWorkFacts) async -> BodyOfWorkReview
}

enum PhotoCoachLimits {
    static let doneWell = 3
    static let changeNext = 3
    static let habits = 3
    static let strengths = 3
    static let practiceSteps = 4
    /// The longest line a coach may show.
    static let itemCharacters = 240
}

/// The coach to use on this device: Apple's on-device model when it can run here, with the rules behind it.
enum PhotoCoachFactory {
    static func standard() -> any PhotoCoach {
        AppleIntelligencePhotoCoach()
    }
}
