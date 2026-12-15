import Foundation
import NaturalLanguage
#if canImport(FoundationModels)
import FoundationModels
#endif

// Caption Drafts (screen 52): three short drafts for something about to be shared, written on this
// device. Built only from the date, the time of day, the kind of scene, counts, confirmed wildlife kinds
// and words heard (quoted). Nobody is named: drafts that contain a personal name are not offered.

/// What a caption may be built from.
struct CaptionFacts: Hashable, Sendable {
    var date: Date?
    var photos = 0
    var videos = 0
    /// Kinds of scene ("water", "beach"), from the on-device image classifier.
    var scenes: [String] = []
    /// Confirmed wildlife kinds ("heron").
    var wildlife: [String] = []
    /// A line that was heard, used only in quotes.
    var heard: String?

    /// "9 items" / "1 video"
    var itemsText: String {
        let total = photos + videos
        if photos == 0 { return videos == 1 ? "1 video" : "\(videos) videos" }
        if videos == 0 { return photos == 1 ? "1 photo" : "\(photos) photos" }
        return "\(total) items"
    }

    /// "8 photos, 1 video"
    var countsText: String {
        [photos > 0 ? (photos == 1 ? "1 photo" : "\(photos) photos") : nil,
         videos > 0 ? (videos == 1 ? "1 video" : "\(videos) videos") : nil].compactMap { $0 }.joined(separator: ", ")
    }
}

enum CaptionStyle: String, CaseIterable, Identifiable, Hashable, Sendable {
    case short, warm, details

    var id: String { rawValue }
    var label: String {
        switch self {
        case .short: return "Short"
        case .warm: return "Warm"
        case .details: return "With Details"
        }
    }
}

struct CaptionDraft: Identifiable, Hashable, Sendable {
    var style: CaptionStyle
    var text: String
    var id: CaptionStyle { style }
}

/// Pure: plain drafts without a language model, the prompt, and checks on model output.
enum CaptionWriter {
    static func weekday(_ date: Date, calendar: Calendar) -> String {
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.locale = calendar.locale ?? Locale.current
        formatter.setLocalizedDateFormatFromTemplate("EEEE")
        return formatter.string(from: date)
    }

    static func shortDate(_ date: Date, calendar: Calendar) -> String {
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.locale = calendar.locale ?? Locale.current
        formatter.setLocalizedDateFormatFromTemplate("EEEMMMd")
        return formatter.string(from: date)
    }

    /// A plain, factual line (offered when Apple Intelligence is off).
    static func plain(_ facts: CaptionFacts, calendar: Calendar = .current) -> String {
        var parts: [String] = []
        if let date = facts.date {
            parts.append("\(shortDate(date, calendar: calendar)), \(StorySuggester.partOfDay(date, calendar: calendar))")
        }
        if let scene = facts.scenes.first { parts.append(scene) }
        if !facts.wildlife.isEmpty { parts.append(facts.wildlife.prefix(3).joined(separator: ", ")) }
        var text = parts.isEmpty ? facts.countsText.capitalizedFirst : parts.joined(separator: " \u{00B7} ").capitalizedFirst
        if let heard = facts.heard, !heard.isEmpty { text += ". \u{201C}\(StoryText.shorten(heard, limit: 80))\u{201D}" }
        return text.hasSuffix(".") || text.hasSuffix("\u{201D}") ? text : text + "."
    }

    /// Three drafts without a language model (used in tests and as a fallback).
    static func templates(_ facts: CaptionFacts, calendar: Calendar = .current) -> [CaptionDraft] {
        let day = facts.date.map { weekday($0, calendar: calendar) }
        let scene = facts.scenes.first
        let short: String
        if let day, let scene { short = "\(day) by the \(scene)." } else if let day { short = "\(day)." } else { short = "\(facts.countsText.capitalizedFirst)." }
        var warm = scene.map { "A good \(facts.date.map { StorySuggester.partOfDay($0, calendar: calendar) } ?? "day") by the \($0)." } ?? "A day worth keeping."
        if let animal = facts.wildlife.first { warm = "A \(animal), and a day worth keeping." }
        return [CaptionDraft(style: .short, text: short),
                CaptionDraft(style: .warm, text: warm),
                CaptionDraft(style: .details, text: plain(facts, calendar: calendar))]
    }

    static func prompt(_ facts: CaptionFacts, calendar: Calendar = .current) -> String {
        var lines: [String] = []
        if let date = facts.date {
            lines.append("Date: \(shortDate(date, calendar: calendar)), \(StorySuggester.partOfDay(date, calendar: calendar))")
        }
        lines.append("Items: \(facts.countsText)")
        if !facts.scenes.isEmpty { lines.append("Kind of scene: \(facts.scenes.prefix(4).joined(separator: ", "))") }
        if !facts.wildlife.isEmpty { lines.append("Wildlife seen: \(facts.wildlife.prefix(4).joined(separator: ", "))") }
        if let heard = facts.heard { lines.append("Words heard (quote exactly if used): \"\(StoryText.shorten(heard, limit: 100))\"") }
        return lines.joined(separator: "\n")
    }

    static let instructions = """
    You write captions for photos and videos someone is about to share with family. Use only the facts \
    given. Never name or describe a person, never guess a place name, never invent events. Short: under 8 \
    words. Warm: one friendly sentence under 18 words. With details: one or two sentences that may use the \
    date and quote the words heard exactly.
    """

    /// A draft is offered only when it is short enough, not empty, and names nobody.
    static func acceptable(_ text: String, style: CaptionStyle) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        let limit = style == .short ? 60 : (style == .warm ? 140 : 260)
        guard trimmed.count <= limit else { return false }
        return !containsPersonalName(trimmed)
    }

    static func containsPersonalName(_ text: String) -> Bool {
        let tagger = NLTagger(tagSchemes: [.nameType])
        tagger.string = text
        let language = NLLanguageRecognizer.dominantLanguage(for: text) ?? .english
        tagger.setLanguage(language, range: text.startIndex..<text.endIndex)
        var found = false
        tagger.enumerateTags(in: text.startIndex..<text.endIndex, unit: .word, scheme: .nameType,
                             options: [.omitWhitespace, .omitPunctuation, .joinNames]) { tag, _ in
            if tag == .personalName { found = true; return false }
            return true
        }
        return found
    }
}

/// Apple's on-device model writes the drafts; checked by CaptionWriter.acceptable.
enum CaptionModel {
    static var isAvailable: Bool { StoryAppleModel().availability().isAvailable }

    /// `attempt` > 0 asks for different wording ("New").
    static func drafts(_ facts: CaptionFacts, attempt: Int = 0) async throws -> [CaptionDraft] {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, *), isAvailable {
            let session = LanguageModelSession(model: SystemLanguageModel.default, instructions: CaptionWriter.instructions)
            let prompt = CaptionWriter.prompt(facts) + (attempt > 0 ? "\nWrite different captions from before (try \(attempt + 1))." : "")
            let response = try await session.respond(to: prompt, generating: CaptionGenerated.self,
                                                     options: GenerationOptions(samplingMode: .greedy))
            let content = response.content
            let drafts = [CaptionDraft(style: .short, text: content.short),
                          CaptionDraft(style: .warm, text: content.warm),
                          CaptionDraft(style: .details, text: content.withDetails)]
                .map { CaptionDraft(style: $0.style, text: $0.text.trimmingCharacters(in: .whitespacesAndNewlines)) }
            let fallback = CaptionWriter.templates(facts)
            return drafts.map { draft in
                CaptionWriter.acceptable(draft.text, style: draft.style) ? draft : (fallback.first { $0.style == draft.style } ?? draft)
            }
        }
        #endif
        throw StoryModelError.unavailable
    }
}

#if canImport(FoundationModels)
@available(iOS 26.0, *)
@Generable
struct CaptionGenerated {
    @Guide(description: "A short caption, under 8 words")
    var short: String
    @Guide(description: "A warm caption, one sentence under 18 words")
    var warm: String
    @Guide(description: "A caption with details: the date and, if given, the words heard in quotes")
    var withDetails: String
}
#endif
