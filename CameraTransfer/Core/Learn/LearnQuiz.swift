import Foundation

// "About You": a short quiz, one question per screen, stored on this device only. Its answers pitch the tips
// at the right level and pick what to work on (LearnPersonalizer, LearnCoach). Pure.

struct LearnQuizOption: Hashable, Sendable, Identifiable {
    var id: String
    var label: String
}

struct LearnQuizQuestion: Hashable, Sendable, Identifiable {
    enum Kind: Hashable, Sendable {
        case single
        /// Several answers; the order they were picked in is their rank.
        case multi
        /// A knowledge check with one right answer.
        case check(correct: String)
    }

    var id: String
    var prompt: String
    var detail: String?
    var kind: Kind
    var options: [LearnQuizOption]
    /// Knowledge checks: the topic they test, the tips they explain, and the short explanation shown on those
    /// tips when the answer was wrong.
    var topic: LearnTopic?
    var relatedRules: [String] = []
    var explanation: String?

    var isCheck: Bool {
        if case .check = kind { return true }
        return false
    }
}

enum LearnSubject: String, CaseIterable, Sendable {
    case wildlife, family, travel, street, landscape, macro, video

    var title: String {
        switch self {
        case .wildlife: return "Wildlife and birds"
        case .family: return "Family and friends"
        case .travel: return "Travel"
        case .street: return "Street"
        case .landscape: return "Landscape"
        case .macro: return "Macro and close-ups"
        case .video: return "Video"
        }
    }
}

enum LearnLevel: String, CaseIterable, Comparable, Sendable {
    case new, improving, confident, advanced

    private var rank: Int { LearnLevel.allCases.firstIndex(of: self) ?? 0 }
    static func < (lhs: LearnLevel, rhs: LearnLevel) -> Bool { lhs.rank < rhs.rank }
}

enum LearnFrustration: String, CaseIterable, Sendable {
    case blurryBirds, missedFocus, noise, blownHighlights, tooManyFrames, dullLight, composition, slowEditing

    var title: String {
        switch self {
        case .blurryBirds: return "Blurry birds or animals"
        case .missedFocus: return "Focus on the wrong thing"
        case .noise: return "Noisy, grainy photos"
        case .blownHighlights: return "White areas blown out"
        case .tooManyFrames: return "Too many near-identical frames"
        case .dullLight: return "Dull or harsh light"
        case .composition: return "Composition"
        case .slowEditing: return "Editing takes too long"
        }
    }

    /// The tips that speak to it.
    var rules: Set<String> {
        switch self {
        case .blurryBirds:
            return ["motion.longLensSlow", "motion.animalShutter", "motion.handheld", "motion.overall", "motion.shutterPriorityAnimals",
                    "motion.fastStillSoft"]
        case .missedFocus:
            return ["focus.smallSubjects", "focus.missedOverall", "focus.subjectDetection", "focus.snapFocus", "motion.fastStillSoft"]
        case .noise:
            return ["exposure.highISOSlowLens", "exposure.highISOJPEG", "exposure.tooFastHighISO", "exposure.openUpInDim"]
        case .blownHighlights:
            return ["exposure.clippedNoComp", "exposure.clippedDespiteComp", "exposure.patternClipped", "features.neverBracketed"]
        case .tooManyFrames:
            return ["features.longBurstsLowKeep", "features.proCapture", "features.rawPlusJPEG"]
        case .dullLight:
            return ["light.midday", "light.artificialJPEG", "light.directFlashPeople"]
        case .composition:
            return ["composition.tinySubject", "composition.tinyAtLongFocal", "composition.cutOff", "composition.oneFocalRange"]
        case .slowEditing:
            return ["features.longBurstsLowKeep", "features.rawPlusJPEG"]
        }
    }
}

enum LearnStyle: String, CaseIterable, Sendable {
    case quickTip, deeper, drill
}

/// The answers, by question id (option ids, in the order picked). On this device only.
struct LearnAnswers: Codable, Equatable, Sendable {
    var values: [String: [String]] = [:]
    var completed: Date?
    /// "Skip for now" on the first screen.
    var skipped = false

    func first(_ question: String) -> String? { values[question]?.first }

    var subjects: [LearnSubject] { (values[LearnQuiz.subjects] ?? []).compactMap(LearnSubject.init(rawValue:)) }
    var topSubjects: [LearnSubject] { Array(subjects.prefix(2)) }
    var statedLevel: LearnLevel? { first(LearnQuiz.level).flatMap(LearnLevel.init(rawValue:)) }
    var frustrations: [LearnFrustration] { (values[LearnQuiz.frustrations] ?? []).compactMap(LearnFrustration.init(rawValue:)) }
    var style: LearnStyle? { first(LearnQuiz.style).flatMap(LearnStyle.init(rawValue:)) }
    var goal: LearnTopic? { first(LearnQuiz.goal).flatMap(LearnTopic.init(rawValue:)) }
    var hasAnswers: Bool { completed != nil }
}

/// What the answers say, scored.
struct LearnQuizResult: Equatable, Sendable {
    var level: LearnLevel
    var checksAnswered: Int
    var checksRight: Int
    /// Knowledge checks answered wrongly (their ids).
    var missedChecks: [String]
}

enum LearnQuiz {
    static let subjects = "subjects"
    static let level = "level"
    static let mode = "mode"
    static let comfort = "comfort"
    static let backButton = "backButton"
    static let subjectDetection = "subjectDetection"
    static let bursts = "bursts"
    static let raw = "raw"
    static let frustrations = "frustrations"
    static let style = "style"
    static let time = "time"
    static let goal = "goal"

    static let questions: [LearnQuizQuestion] = [
        LearnQuizQuestion(id: subjects, prompt: "What do you photograph most?", detail: "Pick any, most important first: the first two count most.",
                          kind: .multi, options: LearnSubject.allCases.map { LearnQuizOption(id: $0.rawValue, label: $0.title) }),
        LearnQuizQuestion(id: level, prompt: "How long have you been taking photos seriously?", kind: .single, options: [
            .init(id: LearnLevel.new.rawValue, label: "I'm just starting"),
            .init(id: LearnLevel.improving.rawValue, label: "A year or two, still learning the basics"),
            .init(id: LearnLevel.confident.rawValue, label: "Several years, I know my camera"),
            .init(id: LearnLevel.advanced.rawValue, label: "Many years, I could teach it")]),
        LearnQuizQuestion(id: mode, prompt: "Which exposure mode do you usually use?", kind: .single, options: [
            .init(id: "auto", label: "Auto or P"), .init(id: "aperture", label: "Aperture priority (A)"),
            .init(id: "shutter", label: "Shutter priority (S)"), .init(id: "manual", label: "Manual (M), often with Auto ISO"),
            .init(id: "unsure", label: "I'm not sure")]),
        LearnQuizQuestion(id: comfort, prompt: "How comfortable are you choosing shutter speed and aperture yourself?",
                          kind: .single, options: [
            .init(id: "notYet", label: "Not yet"), .init(id: "somewhat", label: "Somewhat"),
            .init(id: "comfortable", label: "Comfortable")]),
        LearnQuizQuestion(id: backButton, prompt: "Do you focus with a button on the back of the camera?",
                          detail: "Called back-button focus: the shutter button only takes the picture.", kind: .single, options: [
            .init(id: "yes", label: "Yes"), .init(id: "no", label: "No"), .init(id: "unknown", label: "What's that?")]),
        LearnQuizQuestion(id: subjectDetection, prompt: "Do you use subject detection (bird, animal or eye detection)?",
                          kind: .single, options: [
            .init(id: "yes", label: "Yes"), .init(id: "no", label: "No"), .init(id: "unsure", label: "Not sure"),
            .init(id: "none", label: "My camera doesn't have it")]),
        LearnQuizQuestion(id: bursts, prompt: "How do you shoot action?", kind: .single, options: [
            .init(id: "preBurst", label: "Pre-burst (frames from before I press, like Pro Capture)"),
            .init(id: "burst", label: "Bursts"), .init(id: "single", label: "Mostly single frames")]),
        LearnQuizQuestion(id: raw, prompt: "Do you edit RAW files?", kind: .single, options: [
            .init(id: "jpeg", label: "No, I keep the JPEGs"), .init(id: "sometimes", label: "Sometimes, the best ones"),
            .init(id: "always", label: "Yes, I edit most keepers")]),
        LearnQuizQuestion(id: frustrations, prompt: "What frustrates you most?", detail: "Pick any, most annoying first.",
                          kind: .multi, options: LearnFrustration.allCases.map { LearnQuizOption(id: $0.rawValue, label: $0.title) }),
        LearnQuizQuestion(id: style, prompt: "How do you like to learn?", kind: .single, options: [
            .init(id: LearnStyle.quickTip.rawValue, label: "A quick tip"),
            .init(id: LearnStyle.deeper.rawValue, label: "A deeper explanation"),
            .init(id: LearnStyle.drill.rawValue, label: "Something to practise on my next outing")]),
        LearnQuizQuestion(id: time, prompt: "How much time do you have for photography in a week?", kind: .single, options: [
            .init(id: "little", label: "Under an hour"), .init(id: "some", label: "A few hours"), .init(id: "lots", label: "Most days")]),
        LearnQuizQuestion(id: goal, prompt: "What do you most want to get better at this month?", kind: .single,
                          options: LearnTopic.allCases.map { LearnQuizOption(id: $0.rawValue, label: $0.title) }),
        LearnQuizQuestion(id: "check.birdShutter",
                          prompt: "A small bird is perched, and you're at 600 mm (35 mm equivalent). Which is the slowest shutter speed likely to give sharp photos?",
                          kind: .check(correct: "1000"), options: [
            .init(id: "60", label: "1/60 s"), .init(id: "250", label: "1/250 s"), .init(id: "1000", label: "1/1000 s"),
            .init(id: "8000", label: "Only 1/8000 s")],
                          topic: .motion, relatedRules: ["motion.longLensSlow", "motion.animalShutter", "motion.handheld"],
                          explanation: "Small birds move in tiny, quick twitches, and a long lens magnifies every one. Around 1/1000 s freezes most of them; stabilisation only steadies your hands, not the bird."),
        LearnQuizQuestion(id: "check.egret",
                          prompt: "A white egret stands against dark mangroves. What does −0.7 to −1 exposure compensation do?",
                          kind: .check(correct: "protect"), options: [
            .init(id: "protect", label: "Keeps detail in the white feathers"),
            .init(id: "brighter", label: "Makes the bird brighter"),
            .init(id: "nothing", label: "Nothing, the camera knows it's white")],
                          topic: .exposure, relatedRules: ["exposure.clippedNoComp", "exposure.clippedDespiteComp", "exposure.patternClipped"],
                          explanation: "The camera aims for an average brightness. With a dark background it brightens everything, and white feathers turn pure white. Dialling exposure down keeps their detail; the dark background can be lifted later."),
        LearnQuizQuestion(id: "check.aperture",
                          prompt: "You change the aperture from f/4 to f/8. What happens to depth of field (how much is sharp front to back)?",
                          kind: .check(correct: "more"), options: [
            .init(id: "more", label: "More is sharp"), .init(id: "less", label: "Less is sharp"), .init(id: "same", label: "It stays the same")],
                          topic: .exposure, relatedRules: ["exposure.alwaysWideOpen", "focus.diffraction", "exposure.openUpInDim"],
                          explanation: "A larger f-number is a smaller opening: more of the scene is sharp front to back, but less light comes in, so the shutter speed or ISO has to make up for it."),
        LearnQuizQuestion(id: "check.iso",
                          prompt: "When should you raise the ISO?",
                          kind: .check(correct: "speed"), options: [
            .init(id: "speed", label: "When the shutter speed would otherwise be too slow for the subject"),
            .init(id: "never", label: "Never: always keep the lowest ISO"),
            .init(id: "flash", label: "Only when using flash")],
                          topic: .exposure, relatedRules: ["exposure.baseISOInDim", "exposure.highISOSlowLens", "exposure.tooFastHighISO"],
                          explanation: "ISO is the price you pay to keep the shutter speed you need. Some noise can be cleaned up; blur from a slow shutter cannot.")
    ]

    static func question(_ id: String) -> LearnQuizQuestion? { questions.first { $0.id == id } }

    static var checks: [LearnQuizQuestion] { questions.filter(\.isCheck) }

    /// The stated level, moved one step down when at least half the knowledge checks were missed, and one
    /// step up from "just starting" when all were right.
    static func score(_ answers: LearnAnswers) -> LearnQuizResult {
        var answered = 0
        var right = 0
        var missed: [String] = []
        for question in checks {
            guard case .check(let correct) = question.kind, let chosen = answers.first(question.id) else { continue }
            answered += 1
            if chosen == correct { right += 1 } else { missed.append(question.id) }
        }
        var level = answers.statedLevel ?? .improving
        let all = LearnLevel.allCases
        if answered >= 2, right * 2 <= answered, let index = all.firstIndex(of: level), index > 0 {
            level = all[index - 1]
        } else if answered == checks.count, right == answered, level == .new {
            level = .improving
        }
        return LearnQuizResult(level: level, checksAnswered: answered, checksRight: right, missedChecks: missed)
    }
}

/// Keeps the answers (Application Support/Learn/about-you.json).
final class LearnAnswersStore: @unchecked Sendable {
    static let shared = LearnAnswersStore()

    let fileURL: URL
    private let lock = NSLock()
    private var cache: LearnAnswers?

    init(directory: URL? = nil) {
        fileURL = (directory ?? LearnStorage.directory).appendingPathComponent("about-you.json")
    }

    func load() -> LearnAnswers {
        lock.lock()
        defer { lock.unlock() }
        if let cache { return cache }
        let loaded = (try? Data(contentsOf: fileURL)).flatMap { try? JSONDecoder().decode(LearnAnswers.self, from: $0) } ?? LearnAnswers()
        cache = loaded
        return loaded
    }

    func save(_ answers: LearnAnswers) {
        lock.lock()
        defer { lock.unlock() }
        cache = answers
        try? FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONEncoder().encode(answers).write(to: fileURL, options: .atomic)
    }
}
