import Foundation
#if canImport(FoundationModels)
import FoundationModels
#endif

// Apple's on-device language model (Foundation Models framework, iOS/iPadOS 26+ with Apple
// Intelligence on). It only ever sees compact text: candidate ids, times, a short transcript line and
// a few visual tags. Its answer is structured (guided generation), then validated strictly by
// StoryValidator; any failure means the built-in story is used instead. The app uses
// SystemLanguageModel.default, which runs on this device; nothing is sent to a server.

/// A selection from any planner, before validation.
struct StoryModelSelection: Hashable, Sendable {
    struct Pick: Hashable, Sendable {
        var id: Int
        var reason: String
    }
    var summary: String
    var picks: [Pick]
}

/// What the free-text box asked for, as understood by the model.
struct StoryModelIntent: Hashable, Sendable {
    /// One of: shorter, longer, moreTalking, moreAction, differentOpening, removeMentioning, startWith, none
    var action: String
    var subject: String
}

/// Pure: the compact prompt and the mapping of the model's answer.
enum StoryModelPrompt {
    /// Most candidate lines sent (the model's context is small).
    static let maxLines = 50

    static let instructions = """
    You are a video editor. You choose moments from someone's videos to make one short story edit. \
    Choose moments that make a clear story: an opening that sets the scene, moments that move it on, \
    a high point, and an ending. Prefer clear speech and lively, steady footage. Keep the order the \
    story needs, usually the order things happened. Use only the ids given.
    """

    /// The candidates the prompt shows: all of them, or the best `maxLines` kept in time order.
    static func shown(_ candidates: [StoryCandidate]) -> [StoryCandidate] {
        guard candidates.count > maxLines else { return candidates.sorted(by: StoryCandidates.chronological) }
        let best = Set(candidates.sorted { $0.score != $1.score ? $0.score > $1.score : $0.id < $1.id }.prefix(maxLines).map(\.id))
        return candidates.filter { best.contains($0.id) }.sorted(by: StoryCandidates.chronological)
    }

    /// "c12 v3 0:41-0:49 talk "we made it to the top" [faces, steady]"
    static func line(_ c: StoryCandidate) -> String {
        var line = "c\(c.id) \(c.videoID) \(StoryText.clock(c.range.start))-\(StoryText.clock(c.range.end)) "
        line += c.kind == .speech ? "talk \"\(StoryText.shorten(c.text.replacingOccurrences(of: "\"", with: "'"), limit: 70))\"" : "no talking"
        let tags = c.tags.prefix(3)
        if !tags.isEmpty { line += " [\(tags.joined(separator: ", "))]" }
        line += String(format: " score %.1f", c.score)
        return line
    }

    static func prompt(_ candidates: [StoryCandidate], settings: StoryPlannerSettings) -> String {
        let limits = settings.limits
        var text = "Make an edit of about \(Int(settings.target)) seconds (at most \(Int(limits.maxTotal)) seconds, at most \(limits.maxItems) moments). "
        if settings.talkBias > 0.65 { text += "Favour talking. " }
        if settings.talkBias < 0.35 { text += "Favour action and moments without talking. " }
        if !settings.includeBRoll { text += "Use only talking moments. " }
        text += "Moments (id, video, start-end, content):\n"
        text += shown(candidates).map(line).joined(separator: "\n")
        text += "\nAnswer with the chosen ids in story order, a reason of under 12 words for each, and a one-line summary of the story."
        return text
    }

    static let feedbackInstructions = """
    You turn a viewer's comment on a video edit into one action. Actions: shorter, longer, moreTalking, \
    moreAction, differentOpening, removeMentioning (subject = a word from the moment to remove), \
    startWith (subject = a word from the moment to start with), none.
    """

    static func change(_ intent: StoryModelIntent) -> StoryChange? {
        let subject = intent.subject.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        switch intent.action.trimmingCharacters(in: .whitespaces) {
        case "shorter": return .shorter
        case "longer": return .longer
        case "moreTalking": return .moreTalking
        case "moreAction": return .moreAction
        case "differentOpening": return .differentOpening
        case "removeMentioning": return subject.isEmpty ? nil : .removeMentioning(subject)
        case "startWith": return subject.isEmpty ? nil : .startWith(subject)
        default: return nil
        }
    }

    /// Validates a selection and makes the plan. Over-long selections are first shortened by dropping
    /// their weakest middle moments (the model rarely adds durations exactly); everything else that
    /// fails is refused.
    static func plan(from selection: StoryModelSelection, candidates: [StoryCandidate], settings: StoryPlannerSettings) throws -> StoryPlan {
        let limits = settings.limits
        let allowed = candidates.filter { !settings.excluded.contains($0.id) }
        var ids = selection.picks.map(\.id)
        let byID = Dictionary(allowed.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        // Repair only length: drop weakest middle picks while too long (ids must still all be valid).
        if ids.allSatisfy({ byID[$0] != nil }), Set(ids).count == ids.count {
            while ids.count > 2, ids.compactMap({ byID[$0]?.duration }).reduce(0, +) > limits.maxTotal {
                let middle = ids.indices.dropFirst().dropLast()
                guard let weakest = middle.min(by: { (byID[ids[$0]]?.score ?? 0) < (byID[ids[$1]]?.score ?? 0) }) else { break }
                ids.remove(at: weakest)
            }
        }
        let chosen = try StoryValidator.validate(ids, candidates: allowed, limits: limits)
        let reasons = Dictionary(selection.picks.map { ($0.id, $0.reason) }, uniquingKeysWith: { first, _ in first })
        let items = chosen.map { c -> StoryItem in
            let reason = (reasons[c.id] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            return StoryItem(c, reason: reason.isEmpty ? StoryPlanner.reason(c, role: .development) : StoryText.shorten(reason, limit: 90))
        }
        let summary = selection.summary.trimmingCharacters(in: .whitespacesAndNewlines)
        return StoryPlan(items: items, summary: summary.isEmpty ? "Your story" : StoryText.shorten(summary, limit: 120), source: .onDeviceModel)
    }
}

/// Whether Apple's on-device model can be used, with a plain reason when not.
enum StoryModelAvailability: Equatable, Sendable {
    case available
    case unavailable(String)

    var isAvailable: Bool { self == .available }
}

/// The on-device model seam (tests use a fake).
protocol StoryLanguageModel: Sendable {
    func availability() -> StoryModelAvailability
    func select(_ candidates: [StoryCandidate], settings: StoryPlannerSettings) async throws -> StoryModelSelection
    func interpret(_ comment: String, items: [StoryItem]) async throws -> StoryModelIntent
}

enum StoryModelError: Error { case unavailable }

/// Apple's Foundation Models when the SDK and the device have it; otherwise always unavailable.
struct StoryAppleModel: StoryLanguageModel {
    func availability() -> StoryModelAvailability {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, *) {
            switch SystemLanguageModel.default.availability {
            case .available:
                return .available
            case .unavailable(let reason):
                switch reason {
                case .deviceNotEligible: return .unavailable("This device does not support Apple Intelligence.")
                case .appleIntelligenceNotEnabled: return .unavailable("Apple Intelligence is off in Settings.")
                case .modelNotReady: return .unavailable("Apple Intelligence is still getting ready on this device.")
                @unknown default: return .unavailable("Apple Intelligence is not available right now.")
                }
            @unknown default:
                return .unavailable("Apple Intelligence is not available right now.")
            }
        }
        #endif
        return .unavailable("Apple Intelligence needs iOS 26 or later.")
    }

    func select(_ candidates: [StoryCandidate], settings: StoryPlannerSettings) async throws -> StoryModelSelection {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, *), availability().isAvailable {
            return try await StoryFoundationModels.select(candidates, settings: settings)
        }
        #endif
        throw StoryModelError.unavailable
    }

    func interpret(_ comment: String, items: [StoryItem]) async throws -> StoryModelIntent {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, *), availability().isAvailable {
            return try await StoryFoundationModels.interpret(comment, items: items)
        }
        #endif
        throw StoryModelError.unavailable
    }
}

#if canImport(FoundationModels)
@available(iOS 26.0, *)
@Generable
struct StoryGeneratedPick {
    @Guide(description: "The number of a moment id, for example 12 for c12")
    var id: Int
    @Guide(description: "Why this moment is in the edit, under 12 words")
    var reason: String
}

@available(iOS 26.0, *)
@Generable
struct StoryGeneratedEdit {
    @Guide(description: "One line describing the story, under 15 words")
    var summary: String
    @Guide(description: "The chosen moments in story order")
    var picks: [StoryGeneratedPick]
}

@available(iOS 26.0, *)
@Generable
struct StoryGeneratedIntent {
    @Guide(description: "One of: shorter, longer, moreTalking, moreAction, differentOpening, removeMentioning, startWith, none")
    var action: String
    @Guide(description: "For removeMentioning or startWith: one word from the moment meant; otherwise empty")
    var subject: String
}

@available(iOS 26.0, *)
enum StoryFoundationModels {
    static func select(_ candidates: [StoryCandidate], settings: StoryPlannerSettings) async throws -> StoryModelSelection {
        let session = LanguageModelSession(model: SystemLanguageModel.default, instructions: StoryModelPrompt.instructions)
        let options = GenerationOptions(samplingMode: .greedy)
        let response = try await session.respond(to: StoryModelPrompt.prompt(candidates, settings: settings),
                                                 generating: StoryGeneratedEdit.self, options: options)
        let edit = response.content
        return StoryModelSelection(summary: edit.summary,
                                   picks: edit.picks.map { StoryModelSelection.Pick(id: $0.id, reason: $0.reason) })
    }

    static func interpret(_ comment: String, items: [StoryItem]) async throws -> StoryModelIntent {
        let session = LanguageModelSession(model: SystemLanguageModel.default, instructions: StoryModelPrompt.feedbackInstructions)
        let lines = items.prefix(20).enumerated().map { index, item in
            "\(index + 1). " + (item.text.isEmpty ? "(no talking)" : "\"\(StoryText.shorten(item.text, limit: 60))\"")
        }.joined(separator: "\n")
        let prompt = "The edit's moments:\n\(lines)\nThe viewer said: \"\(StoryText.shorten(comment, limit: 300))\""
        let response = try await session.respond(to: prompt, generating: StoryGeneratedIntent.self,
                                                 options: GenerationOptions(samplingMode: .greedy))
        return StoryModelIntent(action: response.content.action, subject: response.content.subject)
    }
}
#endif
