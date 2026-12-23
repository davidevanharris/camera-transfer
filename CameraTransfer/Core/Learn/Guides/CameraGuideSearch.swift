import Foundation

/// Search across every guide: tips, quick-start items, situations (title, summary and settings), looks and
/// the save-and-load options. Every word typed must appear (ignoring case and accents); titles rank first.
enum CameraGuideSearch {
    struct Hit: Hashable, Identifiable {
        enum Kind: String, Hashable {
            case quickStart, tip, situation, look, transfer

            var label: String {
                switch self {
                case .quickStart: return "Set first"
                case .tip: return "Tip"
                case .situation: return "Setup"
                case .look: return "Look"
                case .transfer: return "Save and load"
                }
            }
        }

        var guideID: String
        var camera: String
        var kind: Kind
        /// The item's id in its guide.
        var itemID: String
        var title: String
        var snippet: String
        /// Higher is better.
        var score: Int

        var id: String { "\(guideID)|\(kind.rawValue)|\(itemID)" }
    }

    /// Hits for `query` in `guides` (all when `guideID` is nil), best first. Empty for a blank query.
    static func search(_ query: String, in guides: [CameraGuide], guideID: String? = nil, limit: Int = 100) -> [Hit] {
        let words = terms(query)
        guard !words.isEmpty else { return [] }
        var hits: [Hit] = []
        for guide in guides where guideID == nil || guide.id == guideID {
            func consider(_ kind: Hit.Kind, _ itemID: String, title: String, body: [String], snippet: String) {
                let folded = fold(title)
                let all = ([folded] + body.map(fold)).joined(separator: " ")
                guard words.allSatisfy({ all.contains($0) }) else { return }
                var score = words.filter { folded.contains($0) }.count * 10
                if folded.hasPrefix(words[0]) { score += 5 }
                if kind == .situation { score += 2 }
                hits.append(Hit(guideID: guide.id, camera: guide.shortName, kind: kind, itemID: itemID,
                                title: title, snippet: snippet, score: score))
            }
            for item in guide.quickStart {
                consider(.quickStart, item.id, title: item.title, body: [item.detail, item.menu ?? ""], snippet: item.detail)
            }
            for item in guide.tips {
                consider(.tip, item.id, title: item.title,
                         body: [item.detail, item.menu ?? ""] + item.genres.map(\.title), snippet: item.detail)
            }
            for situation in guide.situations {
                let settings = situation.settings.flatMap { [$0.name, $0.value, $0.menu ?? ""] }
                consider(.situation, situation.id, title: situation.title,
                         body: [situation.summary, situation.why, situation.genre.title] + settings + situation.watchFor,
                         snippet: situation.summary)
            }
            for look in guide.looks {
                consider(.look, look.id, title: look.name,
                         body: [look.base, look.description] + look.parameters.map { "\($0.name) \($0.value)" },
                         snippet: look.description)
            }
            for option in guide.settingsTransfer.options {
                consider(.transfer, option.id, title: option.title, body: option.steps + [option.limits],
                         snippet: option.limits)
            }
        }
        let order = Dictionary(uniqueKeysWithValues: CameraGuideLibrary.order.enumerated().map { ($1, $0) })
        return Array(hits.sorted { lhs, rhs in
            if lhs.score != rhs.score { return lhs.score > rhs.score }
            let l = order[lhs.guideID] ?? Int.max, r = order[rhs.guideID] ?? Int.max
            if l != r { return l < r }
            return lhs.title < rhs.title
        }.prefix(limit))
    }

    /// Lower-cased, accent-free words of at least 2 characters.
    static func terms(_ query: String) -> [String] {
        fold(query).split(whereSeparator: { !$0.isLetter && !$0.isNumber && $0 != "-" && $0 != "/" })
            .map(String.init)
            .filter { $0.count >= 2 }
    }

    static func fold(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    }
}
