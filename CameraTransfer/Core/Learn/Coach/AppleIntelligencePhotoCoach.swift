import Foundation
#if canImport(FoundationModels)
import FoundationModels
#endif

// The coach that asks Apple's on-device language model (Foundation Models, `SystemLanguageModel`). It runs
// entirely on this device: the app never uses `PrivateCloudComputeLanguageModel` or any server model. The
// model gets only the facts the app measured (no pixels), answers into a fixed structure (guided generation),
// and every line is checked against those facts (`CoachCheck`). A line that fails is replaced by the rules'
// line; when the model cannot run, the whole answer comes from the rules and says why.

/// What the coach needs from a language model. The real one is `SystemCoachModel`; tests use a fake.
protocol CoachLanguageModel: Sendable {
    /// nil when the model can run now; otherwise why not, in words for people.
    func unavailableReason() -> String?
    func photoDraft(instructions: String, prompt: String) async throws -> CoachPhotoDraft
    func reviewDraft(instructions: String, prompt: String) async throws -> CoachReviewDraft
}

enum CoachModelError: Error {
    case unavailable
}

/// One line as the model wrote it, before the check.
struct CoachDraftLine: Sendable, Equatable {
    var text: String
    var reason: String
    var setting: String

    init(text: String, reason: String = "", setting: String = "") {
        self.text = text
        self.reason = reason
        self.setting = setting
    }
}

struct CoachPhotoDraft: Sendable, Equatable {
    var doneWell: [CoachDraftLine]
    var changeNext: [CoachDraftLine]
    var edit: CoachDraftLine?
}

struct CoachReviewDraft: Sendable, Equatable {
    var strengths: [CoachDraftLine]
    var habits: [CoachDraftLine]
    var practicePlan: [CoachDraftLine]
}

struct AppleIntelligencePhotoCoach: PhotoCoach {
    var model: any CoachLanguageModel = SystemCoachModel()

    init(model: any CoachLanguageModel = SystemCoachModel()) {
        self.model = model
    }

    static let modelFailed = "Apple Intelligence could not write advice this time."

    func advice(for facts: PhotoCoachFacts) async -> PhotoAdvice {
        if let reason = model.unavailableReason() {
            return RuleBasedPhotoCoach.advice(facts, note: reason)
        }
        let rules = RuleBasedPhotoCoach.advice(facts)
        do {
            let draft = try await model.photoDraft(instructions: CoachPrompt.photoInstructions, prompt: CoachPrompt.photoPrompt(facts))
            return Self.checked(draft, facts: facts, rules: rules)
        } catch {
            return RuleBasedPhotoCoach.advice(facts, note: Self.modelFailed)
        }
    }

    func review(of facts: BodyOfWorkFacts) async -> BodyOfWorkReview {
        if let reason = model.unavailableReason() {
            return RuleBasedPhotoCoach.review(facts, note: reason)
        }
        let rules = RuleBasedPhotoCoach.review(facts)
        // Nothing found to change: the model has nothing honest to add.
        guard !facts.habits.isEmpty else { return RuleBasedPhotoCoach.review(facts) }
        do {
            let habits = min(PhotoCoachLimits.habits, facts.habits.count)
            let draft = try await model.reviewDraft(instructions: CoachPrompt.reviewInstructions,
                                                    prompt: CoachPrompt.reviewPrompt(facts, habits: habits))
            return Self.checked(draft, facts: facts, rules: rules)
        } catch {
            return RuleBasedPhotoCoach.review(facts, note: Self.modelFailed)
        }
    }

    // MARK: The check (pure, tested)

    static func checked(_ draft: CoachPhotoDraft, facts: PhotoCoachFacts, rules: PhotoAdvice) -> PhotoAdvice {
        let lines = CoachPrompt.photoFacts(facts)
        let allowed = CoachCheck.allowedNumbers(lines)
        let guideLines = facts.guideSetups.flatMap(\.settings)
        func check(_ line: CoachDraftLine) -> CoachItem? {
            CoachCheck.item(text: line.text, reason: line.reason, setting: line.setting, allowed: allowed, guideLines: guideLines)
        }
        let doneWell = CoachCheck.merge(model: draft.doneWell.map(check), rules: rules.doneWell, limit: PhotoCoachLimits.doneWell)
        // Faults the facts show must not vanish: the model may word them, not drop them.
        var changeNext = CoachCheck.merge(model: draft.changeNext.map(check), rules: rules.changeNext, limit: PhotoCoachLimits.changeNext)
        // The facts list faults in the rules' order, so a missing line is the rules' line in its place.
        for index in changeNext.count..<max(changeNext.count, min(rules.changeNext.count, PhotoCoachLimits.changeNext))
        where !changeNext.contains(rules.changeNext[index]) {
            changeNext.append(rules.changeNext[index])
        }
        let edit = draft.edit.flatMap(check) ?? rules.edit
        let items = doneWell + changeNext + (edit.map { [$0] } ?? [])
        return PhotoAdvice(doneWell: doneWell, changeNext: changeNext, edit: edit, authorship: CoachAuthorship.of(items))
    }

    static func checked(_ draft: CoachReviewDraft, facts: BodyOfWorkFacts, rules: BodyOfWorkReview) -> BodyOfWorkReview {
        let lines = CoachPrompt.reviewFacts(facts)
        let allowed = CoachCheck.allowedNumbers(lines)
        let guideLines = facts.guideSetups.flatMap(\.settings)
        func check(_ line: CoachDraftLine) -> CoachItem? {
            CoachCheck.item(text: line.text, reason: line.reason, setting: line.setting, allowed: allowed, guideLines: guideLines)
        }
        let strengths = CoachCheck.merge(model: draft.strengths.map(check), rules: rules.strengths, limit: PhotoCoachLimits.strengths)
        var habits = CoachCheck.merge(model: draft.habits.map(check), rules: rules.habits, limit: PhotoCoachLimits.habits)
        for index in habits.count..<max(habits.count, min(rules.habits.count, PhotoCoachLimits.habits))
        where !habits.contains(rules.habits[index]) {
            habits.append(rules.habits[index])
        }
        let plan = CoachCheck.merge(model: draft.practicePlan.map(check), rules: rules.practicePlan, limit: PhotoCoachLimits.practiceSteps)
        return BodyOfWorkReview(strengths: strengths, habits: habits, practicePlan: plan,
                                authorship: CoachAuthorship.of(strengths + habits + plan), basis: rules.basis)
    }
}

// MARK: - Apple's on-device model

/// Apple's on-device model through Foundation Models (iOS 26 and later). Never the Private Cloud Compute model.
struct SystemCoachModel: CoachLanguageModel {
    static let needsNewerSystem = "Advice from Apple Intelligence needs iOS 26 or later."

    func unavailableReason() -> String? {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, *) {
            switch SystemLanguageModel.default.availability {
            case .available:
                return nil
            case .unavailable(let reason):
                switch reason {
                case .deviceNotEligible: return "This device cannot run Apple Intelligence."
                case .appleIntelligenceNotEnabled: return "Apple Intelligence is off in Settings."
                case .modelNotReady: return "Apple Intelligence is still getting ready on this device. Try again later."
                @unknown default: return "Apple Intelligence is not available right now."
                }
            @unknown default:
                return "Apple Intelligence is not available right now."
            }
        }
        #endif
        return Self.needsNewerSystem
    }

    func photoDraft(instructions: String, prompt: String) async throws -> CoachPhotoDraft {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, *) {
            let session = LanguageModelSession(model: SystemLanguageModel.default, instructions: instructions)
            let response = try await session.respond(to: prompt, generating: CoachGeneratedPhotoAdvice.self,
                                                     options: GenerationOptions(samplingMode: .greedy))
            let content = response.content
            return CoachPhotoDraft(doneWell: content.doneWell.map(\.line), changeNext: content.changeNext.map(\.line),
                                   edit: CoachDraftLine(text: content.edit, reason: content.editReason))
        }
        #endif
        throw CoachModelError.unavailable
    }

    func reviewDraft(instructions: String, prompt: String) async throws -> CoachReviewDraft {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, *) {
            let session = LanguageModelSession(model: SystemLanguageModel.default, instructions: instructions)
            let response = try await session.respond(to: prompt, generating: CoachGeneratedReview.self,
                                                     options: GenerationOptions(samplingMode: .greedy))
            let content = response.content
            return CoachReviewDraft(strengths: content.strengths.map(\.line), habits: content.habits.map(\.line),
                                    practicePlan: content.practicePlan.map { CoachDraftLine(text: $0) })
        }
        #endif
        throw CoachModelError.unavailable
    }
}

#if canImport(FoundationModels)
@available(iOS 26.0, *)
@Generable
struct CoachGeneratedPoint {
    @Guide(description: "What worked or what to do, one short sentence under 15 words")
    var text: String
    @Guide(description: "Why, from the facts, one short sentence; use only numbers written in the facts")
    var reason: String
    @Guide(description: "One line copied exactly from a Camera setup fact, or empty")
    var setting: String

    var line: CoachDraftLine { CoachDraftLine(text: text, reason: reason, setting: setting) }
}

@available(iOS 26.0, *)
@Generable
struct CoachGeneratedPhotoAdvice {
    @Guide(description: "Things done well in this photo, from the facts", .maximumCount(3))
    var doneWell: [CoachGeneratedPoint]
    @Guide(description: "Things to change next time, most important first, from the facts", .maximumCount(3))
    var changeNext: [CoachGeneratedPoint]
    @Guide(description: "One edit to try on this photo now, one short sentence")
    var edit: String
    @Guide(description: "Why the edit helps, one short sentence")
    var editReason: String
}

@available(iOS 26.0, *)
@Generable
struct CoachGeneratedReview {
    @Guide(description: "Strengths shown by the facts", .maximumCount(3))
    var strengths: [CoachGeneratedPoint]
    @Guide(description: "Habits to change, each from a Habit found fact, most important first", .maximumCount(3))
    var habits: [CoachGeneratedPoint]
    @Guide(description: "Steps for the next outing, each one short sentence", .maximumCount(4))
    var practicePlan: [String]
}
#endif
