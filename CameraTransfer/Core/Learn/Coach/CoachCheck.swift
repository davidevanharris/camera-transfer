import Foundation

// The check on the on-device model's answer. A line passes only when every number in it appears in the facts
// the model was given, it spells out no larger number in words, any camera setting it names is one of the
// guide's own setting lines, and it is short and not empty. A line that fails is replaced by the rules' line
// in the same place. Pure.

enum CoachCheck {
    /// Why a line failed (for tests and the debug log; never shown to people).
    enum Failure: Equatable, Sendable {
        case empty
        case tooLong
        case inventedNumber(String)
        case spelledNumber(String)
        case unknownSetting
    }

    /// Spelled-out numbers the model might use to slip a figure past the digit check. "One", "two" and "three"
    /// are allowed: plain speech uses them ("one stop", "two or three frames") and they claim no measurement.
    static let numberWords: Set<String> = [
        "four", "five", "six", "seven", "eight", "nine", "ten", "eleven", "twelve", "thirteen", "fourteen", "fifteen",
        "sixteen", "seventeen", "eighteen", "nineteen", "twenty", "thirty", "forty", "fifty", "sixty", "seventy",
        "eighty", "ninety", "hundred", "thousand", "million", "dozen", "percent"
    ]

    /// Every number written in `text`, normalised: "1,240" -> "1240", "5.60" -> "5.6", "−0.7" -> "0.7",
    /// "1/250" -> "1" and "250".
    static func numbers(in text: String) -> [String] {
        var result: [String] = []
        let scalars = Array(text)
        var index = 0
        while index < scalars.count {
            guard scalars[index].isASCII, scalars[index].isNumber else { index += 1; continue }
            var token = ""
            var cursor = index
            while cursor < scalars.count {
                let character = scalars[cursor]
                if character.isASCII, character.isNumber {
                    token.append(character)
                    cursor += 1
                } else if (character == "." || character == ","), cursor + 1 < scalars.count,
                          scalars[cursor + 1].isASCII, scalars[cursor + 1].isNumber {
                    token.append(character)
                    cursor += 1
                } else {
                    break
                }
            }
            result.append(normalise(token))
            index = cursor
        }
        return result
    }

    /// "1,240" -> "1240" (thousands); "5,6" -> "5.6" (decimal comma); "5.60" -> "5.6"; "007" -> "7".
    static func normalise(_ token: String) -> String {
        var text = token
        let groups = text.split(separator: ",", omittingEmptySubsequences: false)
        if groups.count > 1 {
            let thousands = groups.dropFirst().allSatisfy { $0.count == 3 } && !(groups.first?.isEmpty ?? true)
            text = thousands ? groups.joined() : groups.joined(separator: ".")
        }
        if let dot = text.firstIndex(of: ".") {
            var whole = String(text[..<dot])
            var fraction = String(text[text.index(after: dot)...]).replacingOccurrences(of: ".", with: "")
            while fraction.hasSuffix("0") { fraction.removeLast() }
            while whole.count > 1, whole.hasPrefix("0") { whole.removeFirst() }
            return fraction.isEmpty ? whole : "\(whole).\(fraction)"
        }
        while text.count > 1, text.hasPrefix("0") { text.removeFirst() }
        return text
    }

    /// The numbers the facts allow (every number written anywhere in them).
    static func allowedNumbers(_ facts: [String]) -> Set<String> {
        Set(facts.flatMap(numbers(in:)))
    }

    /// The first failure in `text`, or nil when it passes.
    static func failure(_ text: String, allowed: Set<String>) -> Failure? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return .empty }
        guard trimmed.count <= PhotoCoachLimits.itemCharacters else { return .tooLong }
        for number in numbers(in: trimmed) where !allowed.contains(number) {
            return .inventedNumber(number)
        }
        let words = trimmed.lowercased().split { !$0.isLetter }.map(String.init)
        if let word = words.first(where: numberWords.contains) { return .spelledNumber(word) }
        return nil
    }

    /// A setting the model names must be one of the guide's lines (or contain one, or be contained in one):
    /// the model may shorten "Shutter: 1/2000 s (Menu > ...)" to "Shutter: 1/2000 s", never make one up.
    static func settingMatches(_ setting: String, guideLines: [String]) -> Bool {
        let wanted = fold(setting)
        guard !wanted.isEmpty else { return false }
        return guideLines.contains { line in
            let folded = fold(line)
            return folded.contains(wanted) || (wanted.count >= 12 && wanted.contains(folded))
        }
    }

    static func nonEmpty(_ text: String?) -> String? {
        guard let trimmed = text?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else { return nil }
        return trimmed
    }

    static func fold(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_US"))
            .replacingOccurrences(of: "\u{2212}", with: "-")
            .split { $0.isWhitespace }.joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
    }

    /// A model line made into an item, or nil when any part fails. An empty setting is fine (not every change
    /// needs one); a setting that is not in the guide drops the line.
    static func item(text: String, reason: String?, setting: String?, allowed: Set<String>,
                     guideLines: [String]) -> CoachItem? {
        let cleanText = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanReason = nonEmpty(reason)
        let cleanSetting = nonEmpty(setting)
        guard failure(cleanText, allowed: allowed) == nil else { return nil }
        if let cleanReason, failure(cleanReason, allowed: allowed) != nil { return nil }
        if let cleanSetting {
            guard failure(cleanSetting, allowed: allowed) == nil, settingMatches(cleanSetting, guideLines: guideLines) else { return nil }
        }
        return CoachItem(text: cleanText, reason: cleanReason, setting: cleanSetting, author: .onDeviceModel)
    }

    /// The model's lines where they pass, the rules' line in the same place where they do not. When the model
    /// gave fewer lines than the rules, the list is as long as the model's (at least one, if the rules have
    /// one); never longer than `limit`.
    static func merge(model: [CoachItem?], rules: [CoachItem], limit: Int) -> [CoachItem] {
        var result: [CoachItem] = []
        for (index, candidate) in model.prefix(limit).enumerated() {
            if let candidate {
                if !result.contains(where: { $0.text == candidate.text }) { result.append(candidate) }
            } else if index < rules.count, !result.contains(where: { $0.text == rules[index].text }) {
                result.append(rules[index])
            }
        }
        if result.isEmpty { return Array(rules.prefix(limit)) }
        return Array(result.prefix(limit))
    }
}

