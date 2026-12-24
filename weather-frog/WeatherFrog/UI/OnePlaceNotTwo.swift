import Foundation

/// One place, not two: the Forecast screen has one weather place (the header and the Places tab).
/// Where the animals live is said in plain words, never with a map pin and never as a second header.
enum AnimalHomeWording {
    /// The plain sentence under "Meet today's animals", made from a landscape's `place`.
    /// "Chocó-Andean cloud forest of northwestern Ecuador" becomes
    /// "They live in the Chocó-Andean cloud forest of northwestern Ecuador."
    /// Nothing comes back for an empty place, so the card shows no line at all.
    static func homeSentence(place: String) -> String {
        var text = place.trimmingCharacters(in: .whitespacesAndNewlines)
        while let last = text.last, ".!?".contains(last) { text.removeLast() }
        guard !text.isEmpty else { return "" }
        let lower = text.lowercased()
        let hasArticle = ["a ", "an ", "the "].contains { lower.hasPrefix($0) }
        // The main thing named, before "of", "on", "off" or a comma: "a tiny rocky islet", "Round Island".
        var head = lower
        for stop in [",", " of ", " on ", " off "] {
            if let cut = head.range(of: stop) { head = String(head[..<cut.lowerBound]) }
        }
        let headWords = head.split(separator: " ")
        let onAnIsland = headWords.contains { $0.hasPrefix("island") || $0.hasPrefix("islet") }
        // A name made only of capital words ("Round Island, Mauritius") takes no "the".
        let words = text.split(separator: " ")
        let properName = words.allSatisfy { $0.first.map { $0.isUppercase } ?? false }
        let article = hasArticle || properName ? "" : "the "
        // A place with its own story ("..., where ʻalalā once lived") may not be where they live today,
        // so it is called their home instead.
        if lower.contains(", where ") { return "Their home is \(article)\(text)." }
        return "They live \(onAnIsland ? "on" : "in") \(article)\(text)."
    }

    /// The one small caption over the animal picture: where the animals are from and the secret spots found.
    /// With no spots in the picture it only says where the animals are from.
    static func sceneCaption(title: String, found: Int, spots: Int) -> String {
        let from = "Animals from \(title)"
        guard spots > 0 else { return from }
        return "\(from) · Secret spots \(min(max(found, 0), spots)) of \(spots)"
    }

    /// What VoiceOver says for the caption: the same full words as before the two pills were merged.
    static func sceneCaptionSpoken(title: String, found: Int, spots: Int) -> String {
        let from = "Today's animals come from \(title)."
        guard spots > 0 else { return from }
        return "\(from) Secret spots found: \(min(max(found, 0), spots)) of \(spots)."
    }
}
