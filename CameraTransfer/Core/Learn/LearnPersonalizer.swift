import Foundation

/// A tip as shown to you: ordered by what you said matters, with the reason it is near the top, a short
/// "Why this works" when a related knowledge check was missed, and the basics left out at advanced level.
struct LearnPersonalTip: Identifiable, Hashable, Sendable {
    var tip: LearnTip
    /// "You said blurry birds frustrate you."
    var reason: String?
    /// Shown as "Why this works" (a missed knowledge check on this topic).
    var explainer: String?
    /// The "Why it matters" paragraph; left out for advanced photographers unless a check was missed.
    var showsWhy: Bool
    var score: Double
    /// The quiz skill the tip speaks to.
    var skill: LearnQuizSkill? = nil
    /// How the advice is pitched, from your measured level in that skill (standard until measured).
    var depth: LearnAdviceDepth = .standard
    /// For someone who knows the skill well: the next step beyond the tip ("Going further").
    var advancedTip: String? = nil

    var id: String { tip.id }
}

/// How a tip is pitched.
enum LearnAdviceDepth: String, Sendable {
    /// The plain explanation is shown, and the tip moves up.
    case basic
    case standard
    /// Basics are left out and an advanced tip is added.
    case advanced
}

/// Weights and filters tips by the quiz answers. Only tips the photos already confirm exist here (each rule's
/// condition and minimum number of photos), so a tip about a stated frustration is always backed by numbers.
/// Pure.
enum LearnPersonalizer {
    /// Rules about people, and about animals and birds (for the subjects answer).
    static let peopleRules: Set<String> = ["people.blinks", "people.goingWell", "motion.peopleIndoor", "light.directFlashPeople",
                                           "focus.snapFocus"]
    static let wildlifeRules: Set<String> = ["motion.animalShutter", "motion.shutterPriorityAnimals", "focus.subjectDetection",
                                             "features.proCapture", "features.noBursts", "motion.longLensSlow", "motion.fastWorks"]
    /// Tips that explain basics an advanced photographer knows.
    static let basicsRules: Set<String> = ["exposure.onlyAuto", "motion.handheld", "motion.overall"]

    static let frustrationBoost = 10.0
    static let goalBoost = 2.0
    static let subjectBoost = 1.0
    static let offSubjectPenalty = 2.0

    /// A measured weak skill: how much its tips move up.
    static let weakSkillBoost = 1.5

    static func personalize(_ tips: [LearnTip], answers: LearnAnswers) -> [LearnPersonalTip] {
        personalize(tips, answers: answers, bank: .shared)
    }

    static func personalize(_ tips: [LearnTip], answers: LearnAnswers, bank: LearnQuizBank) -> [LearnPersonalTip] {
        let result = LearnQuiz.score(answers)
        let skills = answers.skills
        let frustrations = answers.frustrations
        let subjects = Set(answers.subjects)
        let goal = answers.goal
        let level = answers.hasAnswers ? result.level : .improving
        var explainers: [String: String] = [:]
        for id in result.missedChecks {
            guard let question = LearnQuiz.question(id), let text = question.explanation else { continue }
            for rule in question.relatedRules where explainers[rule] == nil { explainers[rule] = text }
        }
        var personal: [LearnPersonalTip] = []
        for (position, tip) in LearnTipEngine.order(tips).enumerated() {
            // The engine's own order is the base (problems, then features, then what goes well).
            var score = -Double(position) * 0.01
            var reason: String?
            if tip.kind != .goingWell,
               let index = frustrations.firstIndex(where: { $0.rules.contains(tip.ruleID) }) {
                // The first-named frustration weighs most.
                score += frustrationBoost - Double(index) * 0.5
                reason = "You said \u{201C}\(frustrations[index].title.lowercased())\u{201D} frustrates you, and your photos show it too."
            }
            if tip.kind != .goingWell, tip.topic == goal {
                score += goalBoost
                if reason == nil { reason = "You want to get better at \(tip.topic.title.lowercased()) this month." }
            }
            if !subjects.isEmpty {
                let isPeople = peopleRules.contains(tip.ruleID)
                let isWildlife = wildlifeRules.contains(tip.ruleID)
                if isPeople {
                    score += subjects.contains(.family) || subjects.contains(.street) ? subjectBoost : -offSubjectPenalty
                }
                if isWildlife {
                    score += subjects.contains(.wildlife) ? subjectBoost : -offSubjectPenalty
                }
            }
            if level == .advanced, basicsRules.contains(tip.ruleID), reason == nil {
                score -= offSubjectPenalty
            }
            var explainer = explainers[tip.ruleID]
            var showsWhy = level != .advanced || explainer != nil
            var depth = LearnAdviceDepth.standard
            var advancedTip: String?
            let skill = LearnQuizSkill.forRule(tip.ruleID)
            // Your measured level in the tip's skill words it: the basic explanation for someone new to
            // it, the advanced tip (and no basics) for someone who knows it well.
            if let skill, case let measured = skills.level(skill), measured.isMeasured {
                let text = bank.skill(skill)
                switch measured.band {
                case .basic:
                    depth = .basic
                    showsWhy = true
                    if explainer == nil { explainer = text?.basic }
                    if tip.kind != .goingWell {
                        score += weakSkillBoost
                        if reason == nil, let title = text?.title {
                            reason = "Your quiz answers suggest \(title.lowercased()) is worth working on."
                        }
                    }
                case .intermediate:
                    break
                case .advanced:
                    depth = .advanced
                    showsWhy = explainer != nil
                    advancedTip = text?.advanced
                    if basicsRules.contains(tip.ruleID), reason == nil { score -= offSubjectPenalty }
                }
            }
            personal.append(LearnPersonalTip(tip: tip, reason: reason, explainer: explainer, showsWhy: showsWhy, score: score,
                                             skill: skill, depth: depth, advancedTip: advancedTip))
        }
        // Kind first (what to work on before what goes well), then the score.
        return personal.sorted { lhs, rhs in
            let l = lhs.tip.kind == .goingWell ? 0 : 1
            let r = rhs.tip.kind == .goingWell ? 0 : 1
            if l != r { return l > r }
            return lhs.score != rhs.score ? lhs.score > rhs.score : lhs.tip.id < rhs.tip.id
        }
    }

    /// "3 things to try next", personalised.
    static func next(_ tips: [LearnTip], answers: LearnAnswers) -> [LearnPersonalTip] {
        Array(personalize(tips, answers: answers).filter { $0.tip.kind != .goingWell }.prefix(3))
    }

    /// Skills to practise, weakest measured first, then the ones that matter most to you.
    static func skillsToPractise(_ answers: LearnAnswers) -> [LearnQuizSkill] {
        let skills = answers.skills
        let interests = LearnPractice.interests(answers)
        return LearnQuizSkill.allCases.sorted { lhs, rhs in
            let l = LearnPractice.need(skills.level(lhs), interest: interests[lhs] ?? 0)
            let r = LearnPractice.need(skills.level(rhs), interest: interests[rhs] ?? 0)
            return l != r ? l > r : lhs.rawValue < rhs.rawValue
        }
    }
}
