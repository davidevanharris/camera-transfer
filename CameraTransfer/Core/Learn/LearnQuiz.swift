import Foundation

// "About You": a short quiz, one question per screen, stored on this device only. Its answers pitch the tips
// at the right level and pick what to work on (LearnPersonalizer, LearnCoach). Pure.

struct LearnQuizOption: Codable, Hashable, Sendable, Identifiable {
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
    /// Guide camera ids picked in "Which of these cameras do you use?" ("om-3", "a7cr"…).
    var cameras: [String] { (values[LearnQuiz.cameras] ?? []).filter { $0 != LearnQuiz.otherCamera } }

    /// Per-skill levels and the practice history. Nil in answers saved before it existed: read `skills`,
    /// which builds it from the old answers (a migration that changes nothing on disk until the next save).
    var skillProfile: LearnSkillProfile?

    /// The skill profile, from what was saved or, for older answers, from the stated level and the old
    /// knowledge checks.
    var skills: LearnSkillProfile { skillProfile ?? LearnSkillProfile.migrated(from: self) }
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
    static let cameras = "cameras"
    static let otherCamera = "other"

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

    /// The knowledge checks About You can ask: the bank's probes (asked today) and the older built-in ones
    /// (answers saved by earlier versions), each once.
    static func allChecks(bank: LearnQuizBank = .shared) -> [LearnQuizQuestion] {
        var list = bank.probes.compactMap { bank.question($0)?.asCheck }
        for question in checks where !list.contains(where: { $0.id == question.id }) { list.append(question) }
        return list
    }

    /// A check by id, built-in or from the bank.
    static func check(_ id: String, bank: LearnQuizBank = .shared) -> LearnQuizQuestion? {
        allChecks(bank: bank).first { $0.id == id }
    }

    /// The stated level, moved one step down when at least half the knowledge checks answered were missed,
    /// and one step up from "just starting" when all of them (at least two) were right.
    static func score(_ answers: LearnAnswers, bank: LearnQuizBank = .shared) -> LearnQuizResult {
        var answered = 0
        var right = 0
        var missed: [String] = []
        for question in allChecks(bank: bank) {
            guard case .check(let correct) = question.kind, let chosen = answers.first(question.id) else { continue }
            answered += 1
            if chosen == correct { right += 1 } else { missed.append(question.id) }
        }
        var level = answers.statedLevel ?? .improving
        let all = LearnLevel.allCases
        if answered >= 2, right * 2 <= answered, let index = all.firstIndex(of: level), index > 0 {
            level = all[index - 1]
        } else if answered >= 2, right == answered, level == .new {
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

// MARK: - The question bank

/// What a bank question tests. Each skill has a plain explanation for beginners, a tip for experts and one
/// sentence on what to practise (in the bank file).
enum LearnQuizSkill: String, CaseIterable, Codable, Sendable, Identifiable {
    case exposure, autofocus, shutter, depthOfField, iso, light, composition, fieldcraft, birdsInFlight, macro, landscape
    case people, travel, lowLight, editing, workflow

    var id: String { rawValue }

    /// The tip topic it belongs to.
    var topic: LearnTopic {
        switch self {
        case .exposure, .iso, .depthOfField, .lowLight: return .exposure
        case .autofocus: return .focus
        case .shutter, .birdsInFlight: return .motion
        case .light: return .light
        case .composition, .people, .fieldcraft, .landscape, .travel: return .composition
        case .macro, .editing, .workflow: return .features
        }
    }

    /// The skill a tip speaks to (nil for a rule the quiz does not cover).
    static func forRule(_ ruleID: String) -> LearnQuizSkill? {
        switch ruleID {
        case "exposure.highISOJPEG", "exposure.highISOSlowLens", "exposure.tooFastHighISO", "exposure.baseISOInDim",
             "exposure.highISOConfident":
            return .iso
        case "exposure.openUpInDim", "light.artificialJPEG":
            return .lowLight
        case "exposure.alwaysWideOpen", "exposure.apertureVariety", "focus.diffraction":
            return .depthOfField
        case "focus.snapFocus":
            return .autofocus
        case "features.proCapture", "features.noBursts", "motion.fastWorks", "motion.fastStillSoft",
             "features.proCaptureKeepers", "features.proCaptureWorks", "features.singleShotAnimals":
            return .birdsInFlight
        case "features.focusStackMacro", "features.macroDiffraction":
            return .macro
        case "features.highResLandscapes", "features.pixelShiftLandscapes", "features.liveNDInsteadOfStoppingDown":
            return .landscape
        case "features.osmoLowLight":
            return .lowLight
        case "features.electronicShutter":
            return .shutter
        case "features.rawPlusJPEG", "features.noRAW", "features.longBurstsLowKeep", "features.noVideo":
            return .workflow
        case "features.ndFilter", "features.longExposureModes":
            return .landscape
        case "features.neverBracketed":
            return .exposure
        case "features.digitalZoom":
            return .composition
        case "light.directFlashPeople", "motion.peopleIndoor":
            return .people
        default:
            break
        }
        let prefix = ruleID.split(separator: ".").first.map(String.init) ?? ""
        switch prefix {
        case "exposure": return .exposure
        case "focus": return .autofocus
        case "motion": return .shutter
        case "light": return .light
        case "composition": return .composition
        case "people": return .people
        default: return nil
        }
    }
}

/// One question in the bank (LearnQuizBank.json).
struct LearnBankQuestion: Codable, Hashable, Sendable, Identifiable {
    var id: String
    var skill: LearnQuizSkill
    /// 1 basic, 2 working knowledge, 3 expert.
    var difficulty: Int
    var prompt: String
    var options: [LearnQuizOption]
    var correct: String
    /// Two or three plain sentences that teach the idea, shown right after the answer.
    var explanation: String
    /// Tips this question explains (a missed answer brings the explanation to those tips).
    var rules: [String]?
    /// A guide camera id ("om-3"): asked only of someone who uses that camera.
    var camera: String?
    /// Where a camera fact was checked (the maker's manual).
    var source: String?

    func isCorrect(_ option: String) -> Bool { option == correct }

    /// As an "About You" knowledge check.
    var asCheck: LearnQuizQuestion {
        LearnQuizQuestion(id: id, prompt: prompt, kind: .check(correct: correct), options: options, topic: skill.topic,
                          relatedRules: rules ?? [], explanation: explanation)
    }
}

/// A skill's teaching text.
struct LearnBankSkill: Codable, Hashable, Sendable {
    var id: LearnQuizSkill
    var title: String
    /// For someone new to it.
    var basic: String
    /// For someone who knows it well.
    var advanced: String
    /// One sentence: what to practise next.
    var practice: String
}

/// The bundled question bank. Pure once loaded.
struct LearnQuizBank: Codable, Sendable {
    static let fileName = "LearnQuizBank"
    static let currentVersion = 1

    var version: Int
    var skills: [LearnBankSkill]
    /// The knowledge checks in "About You".
    var probes: [String]
    var questions: [LearnBankQuestion]

    static let empty = LearnQuizBank(version: currentVersion, skills: [], probes: [], questions: [])

    /// The bank in the app (empty if the file is missing or of another version; the unit tests make sure
    /// it is neither).
    static let shared: LearnQuizBank = bundled()

    static func bundled(_ bundle: Bundle = .main) -> LearnQuizBank {
        let url = bundle.url(forResource: fileName, withExtension: "json")
            ?? bundle.url(forResource: fileName, withExtension: "json", subdirectory: "Learn")
        guard let url, let data = try? Data(contentsOf: url), let bank = try? decode(data) else { return .empty }
        return bank
    }

    enum LoadError: Error, Equatable {
        case unsupportedVersion(Int)
    }

    static func decode(_ data: Data) throws -> LearnQuizBank {
        let bank = try JSONDecoder().decode(LearnQuizBank.self, from: data)
        guard bank.version == currentVersion else { throw LoadError.unsupportedVersion(bank.version) }
        return bank
    }

    func question(_ id: String) -> LearnBankQuestion? { questions.first { $0.id == id } }
    func skill(_ skill: LearnQuizSkill) -> LearnBankSkill? { skills.first { $0.id == skill } }

    /// Questions someone with these guide cameras may be asked.
    func eligible(cameras: Set<String>) -> [LearnBankQuestion] {
        questions.filter { $0.camera.map(cameras.contains) ?? true }
    }

    /// Every problem with the bank, in words (empty when it is sound).
    func problems(knownCameras: Set<String>) -> [String] {
        var found: [String] = []
        var ids = Set<String>()
        for question in questions {
            let name = question.id
            if !ids.insert(name).inserted { found.append("\(name): duplicate id") }
            if !(1...3).contains(question.difficulty) { found.append("\(name): difficulty \(question.difficulty)") }
            if !(3...4).contains(question.options.count) { found.append("\(name): \(question.options.count) options") }
            if question.options.filter({ $0.id == question.correct }).count != 1 { found.append("\(name): not exactly one right answer") }
            if Set(question.options.map(\.id)).count != question.options.count { found.append("\(name): option ids repeat") }
            if Set(question.options.map(\.label)).count != question.options.count { found.append("\(name): option labels repeat") }
            if question.prompt.trimmingCharacters(in: .whitespaces).isEmpty { found.append("\(name): no prompt") }
            let sentences = LearnQuizBank.sentenceCount(question.explanation)
            if !(2...3).contains(sentences) { found.append("\(name): explanation has \(sentences) sentences") }
            if let camera = question.camera {
                if !knownCameras.contains(camera) { found.append("\(name): unknown camera \(camera)") }
                if (question.source ?? "").isEmpty { found.append("\(name): camera question without a source") }
            }
        }
        for skill in LearnQuizSkill.allCases where self.skill(skill) == nil { found.append("skill \(skill.rawValue): no text") }
        for probe in probes where question(probe) == nil { found.append("probe \(probe): not in the bank") }
        return found
    }

    /// Sentences, counted at ". ", "? " and "! " and the end (decimals such as "f/2.8" do not end one).
    static func sentenceCount(_ text: String) -> Int {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return 0 }
        var count = 0
        let characters = Array(trimmed)
        for (index, character) in characters.enumerated() where ".?!".contains(character) {
            if index == characters.count - 1 || characters[index + 1] == " " { count += 1 }
        }
        return max(count, 1)
    }
}

// MARK: - "About You" (the short set)

extension LearnQuiz {
    /// The guide cameras, for "Which of these cameras do you use?".
    static let guideCameras: [(id: String, name: String)] = [
        ("om-3", "OM System OM-3"), ("om-5", "OM System OM-5"), ("gr-iv", "Ricoh GR IV"),
        ("osmo-action-6", "DJI Osmo Action 6"), ("a7cr", "Sony α7CR")]

    /// About eight screens: what you shoot, your cameras, your experience, what frustrates you, what you
    /// want to get better at, then a few knowledge checks from the bank (instant feedback).
    static func aboutYou(bank: LearnQuizBank = .shared) -> [LearnQuizQuestion] {
        var list: [LearnQuizQuestion] = []
        for id in [subjects, level] { if let question = question(id) { list.append(question) } }
        list.insert(LearnQuizQuestion(id: cameras, prompt: "Which of these cameras do you use?",
                                      detail: "Pick any. Questions about a camera are asked only if you use it.", kind: .multi,
                                      options: guideCameras.map { LearnQuizOption(id: $0.id, label: $0.name) }
                                        + [LearnQuizOption(id: otherCamera, label: "Another camera")]), at: 1)
        for id in [frustrations, goal] { if let question = question(id) { list.append(question) } }
        list += bank.probes.compactMap { bank.question($0)?.asCheck }
        return list
    }

    /// The answers with the knowledge checks just answered counted in the skill profile.
    static func finishAboutYou(_ values: [String: [String]], previous: LearnAnswers, bank: LearnQuizBank = .shared,
                               now: Date) -> LearnAnswers {
        var answers = LearnAnswers(values: previous.values.merging(values) { _, new in new }, completed: now, skipped: false)
        var profile = previous.skillProfile ?? LearnSkillProfile()
        profile.setPrior(from: answers.statedLevel)
        for id in bank.probes {
            guard let question = bank.question(id), let chosen = values[id]?.first,
                  previous.values[id]?.first != chosen || previous.skillProfile == nil else { continue }
            profile.record(question, correct: question.isCorrect(chosen), at: now)
        }
        answers.skillProfile = profile
        return answers
    }
}

// MARK: - Daily practice

/// Picks the five daily questions. Deterministic for a seed.
///
/// - Missed questions that are due come back first (at most two).
/// - The rest come from the weakest skills (low level, low confidence), nudged towards what you shoot and
///   want to improve, at a difficulty just above what you get right, at most two per skill.
/// - A question is not asked again until every question you may be asked has been seen once.
enum LearnPractice {
    static let sessionLength = 5
    static let maxReviews = 2
    static let maxPerSkill = 2

    /// How much each skill matters to you (0 to about 1.5), from "About You".
    static func interests(_ answers: LearnAnswers) -> [LearnQuizSkill: Double] {
        var weights: [LearnQuizSkill: Double] = [:]
        func add(_ skills: [LearnQuizSkill], _ weight: Double) {
            for skill in skills { weights[skill, default: 0] += weight }
        }
        for (rank, subject) in answers.subjects.enumerated() {
            let weight = rank < 2 ? 0.4 : 0.2
            switch subject {
            case .wildlife: add([.fieldcraft, .birdsInFlight, .autofocus, .shutter], weight)
            case .family: add([.people], weight)
            case .travel: add([.travel, .landscape, .light], weight)
            case .street: add([.composition, .travel], weight)
            case .landscape: add([.landscape, .light, .depthOfField], weight)
            case .macro: add([.macro, .depthOfField], weight)
            case .video: add([.workflow], weight)
            }
        }
        for frustration in answers.frustrations {
            switch frustration {
            case .blurryBirds: add([.shutter, .birdsInFlight], 0.5)
            case .missedFocus: add([.autofocus], 0.5)
            case .noise: add([.iso, .lowLight], 0.5)
            case .blownHighlights: add([.exposure], 0.5)
            case .tooManyFrames: add([.workflow, .editing], 0.4)
            case .dullLight: add([.light], 0.5)
            case .composition: add([.composition], 0.5)
            case .slowEditing: add([.editing, .workflow], 0.4)
            }
        }
        if let goal = answers.goal {
            add(LearnQuizSkill.allCases.filter { $0.topic == goal }, 0.4)
        }
        return weights.mapValues { min($0, 1.5) }
    }

    /// The difficulty to aim for: one step above where the level says you get about half right.
    static func targetDifficulty(_ level: LearnSkillLevel) -> Int {
        min(3, max(1, Int((level.rating + 0.5).rounded(.toNearestOrAwayFromZero))))
    }

    /// How much a skill needs practice (higher is weaker).
    static func need(_ level: LearnSkillLevel, interest: Double) -> Double {
        1.5 * (LearnSkillLevel.maxRating - level.rating) / LearnSkillLevel.maxRating + (1 - level.confidence) * 0.3 + interest
    }

    static func pick(bank: LearnQuizBank, profile: LearnSkillProfile, cameras: Set<String>,
                     interests: [LearnQuizSkill: Double] = [:], now: Date, seed: UInt64,
                     count: Int = sessionLength) -> [LearnBankQuestion] {
        let eligible = bank.eligible(cameras: cameras)
        guard !eligible.isEmpty, count > 0 else { return [] }
        var chosen: [LearnBankQuestion] = []
        var chosenIDs = Set<String>()
        // 1. Missed questions that are due, the longest overdue first.
        let due = eligible.filter { profile.isDue($0.id, at: now) }
            .sorted { (profile.history[$0.id]?.due ?? now, $0.id) < (profile.history[$1.id]?.due ?? now, $1.id) }
        for question in due.prefix(min(maxReviews, count)) {
            chosen.append(question)
            chosenIDs.insert(question.id)
        }
        // 2. Fresh questions: not seen in this round of the bank (all of them once the round is over).
        var pool = eligible.filter { !chosenIDs.contains($0.id) && !profile.seen.contains($0.id) }
        if pool.count < count - chosen.count {
            // The round is over: the rest come from questions seen longest ago.
            let older = eligible.filter { !chosenIDs.contains($0.id) && profile.seen.contains($0.id) }
                .sorted { (profile.history[$0.id]?.lastAsked ?? .distantPast, $0.id) < (profile.history[$1.id]?.lastAsked ?? .distantPast, $1.id) }
            pool += older.prefix(count - chosen.count - pool.count)
        }
        var perSkill: [LearnQuizSkill: Int] = [:]
        for question in chosen { perSkill[question.skill, default: 0] += 1 }
        while chosen.count < count, !pool.isEmpty {
            var best: (index: Int, score: Double)?
            for (index, question) in pool.enumerated() {
                let used = perSkill[question.skill] ?? 0
                let level = profile.level(question.skill)
                var score = need(level, interest: interests[question.skill] ?? 0) * 2
                score -= Double(abs(question.difficulty - targetDifficulty(level))) * 0.6
                score -= Double(used) * 0.5
                if used >= maxPerSkill { score -= 10 }
                if question.camera != nil { score += 0.3 }
                score += jitter(seed, question.id) * 0.3
                if best == nil || score > best!.score { best = (index, score) }
            }
            guard let best else { break }
            let question = pool.remove(at: best.index)
            chosen.append(question)
            perSkill[question.skill, default: 0] += 1
        }
        // A stable mix so reviews are not always first.
        return chosen.sorted { (jitter(seed &+ 1, $0.id), $0.id) < (jitter(seed &+ 1, $1.id), $1.id) }
    }

    /// The seed for a day: the same five questions all day (the person's day, not the UTC one, so the set
    /// does not change in the afternoon in America or the morning in Asia).
    static func seed(for date: Date, timeZone: TimeZone = .current) -> UInt64 {
        let local = date.timeIntervalSince1970 + TimeInterval(timeZone.secondsFromGMT(for: date))
        return UInt64(max(0, Int((local / 86_400).rounded(.down))))
    }

    /// 0..<1 from the seed and an id (SplitMix64).
    static func jitter(_ seed: UInt64, _ id: String) -> Double {
        var z = seed &+ LearnStore.fingerprint(id) &+ 0x9E37_79B9_7F4A_7C15
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        z ^= z >> 31
        return Double(z >> 11) / Double(UInt64(1) << 53)
    }

    /// One sentence for the result: what to practise next (the weakest skill of the session).
    static func nextStep(answered: [(question: LearnBankQuestion, correct: Bool)], profile: LearnSkillProfile,
                         bank: LearnQuizBank) -> String? {
        let missed = answered.filter { !$0.correct }.map(\.question.skill)
        let candidates = missed.isEmpty ? answered.map(\.question.skill) : missed
        let weakest = candidates.min { (profile.level($0).rating, $0.rawValue) < (profile.level($1).rating, $1.rawValue) }
        return weakest.flatMap { bank.skill($0)?.practice }
    }
}
