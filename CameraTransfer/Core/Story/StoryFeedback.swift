import Foundation

/// One change the user asks for after watching a version.
enum StoryChange: Hashable, Codable, Sendable {
    case shorter
    case longer
    case moreTalking
    case moreAction
    case differentOpening
    case remove(candidateID: Int)
    /// Drag to reorder: item at `from` moves to `to` (indices in the current order, `to` as in Array.move).
    case move(from: Int, to: Int)
    /// Removes every moment whose words mention this.
    case removeMentioning(String)
    /// Puts the moment that mentions this first.
    case startWith(String)
    case setLength(StoryLength)

    var label: String {
        switch self {
        case .shorter: return "Shorter"
        case .longer: return "Longer"
        case .moreTalking: return "More talking"
        case .moreAction: return "More action"
        case .differentOpening: return "Different opening"
        case .remove: return "Removed a clip"
        case .move: return "Changed the order"
        case .removeMentioning(let word): return "Removed \u{201C}\(word)\u{201D}"
        case .startWith(let word): return "Starts with \u{201C}\(word)\u{201D}"
        case .setLength(let length): return "Length \(length.label)"
        }
    }
}

/// The state an edit is made from.
struct StoryEditState: Hashable, Sendable {
    var plan: StoryPlan
    var settings: StoryPlannerSettings
}

/// Pure: applies a change to the current version. The result keeps every moment the user did not ask
/// to change, in the order they had it.
enum StoryEditor {
    static func apply(_ change: StoryChange, to state: StoryEditState, candidates: [StoryCandidate],
                      analyzer: StoryTextAnalyzing = StoryWordOverlapAnalyzer()) -> StoryEditState {
        var settings = state.settings
        var items = state.plan.items
        let byID = Dictionary(candidates.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let current = state.plan.duration
        func value(_ item: StoryItem) -> Double { byID[item.candidateID]?.score ?? 0 }
        func unused() -> [StoryCandidate] {
            let used = Set(items.map(\.candidateID))
            return candidates.filter { c in
                !used.contains(c.id) && !settings.excluded.contains(c.id)
                    && !items.contains { $0.videoID == c.videoID && $0.range.start < c.range.end - 0.05 && c.range.start < $0.range.end - 0.05 }
                    && c.duration >= settings.limits.minItem && c.duration <= settings.limits.maxItem
            }
        }
        /// Inserts in time order between the first and the last moment (the opening and closing stay).
        func insertChronologically(_ c: StoryCandidate, reason: String) {
            let item = StoryItem(c, reason: reason)
            guard items.count >= 2 else { items.append(item); return }
            var index = items.count - 1
            for i in 1..<(items.count - 1) {
                if let key = byID[items[i].candidateID], StoryCandidates.chronological(c, key) { index = i; break }
            }
            items.insert(item, at: index)
        }
        /// Removes the weakest middle moments (never the first or last) until `limit` is met.
        func trim(to limit: Double, keepAtLeast: Int = 2) {
            while items.reduce(0, { $0 + $1.duration }) > limit, items.count > keepAtLeast {
                let middle = items.indices.dropFirst().dropLast()
                guard let weakest = middle.min(by: { value(items[$0]) != value(items[$1]) ? value(items[$0]) < value(items[$1]) : items[$0].candidateID > items[$1].candidateID }) else {
                    items.removeLast()
                    continue
                }
                items.remove(at: weakest)
            }
        }

        switch change {
        case .shorter:
            let goal = max(10, current * 0.7)
            settings.target = max(10, settings.target * 0.7)
            trim(to: goal)
        case .longer:
            let goal = current * 1.4 + 1
            settings.target = max(settings.target, goal)
            let pool = unused().sorted { $0.score != $1.score ? $0.score > $1.score : $0.id < $1.id }
            for c in pool where items.reduce(0, { $0 + $1.duration }) + c.duration <= goal * settings.limits.overshoot {
                insertChronologically(c, reason: StoryPlanner.reason(c, role: .development))
                if items.reduce(0, { $0 + $1.duration }) >= goal { break }
            }
        case .moreTalking, .moreAction:
            let wanted: StoryMomentKind = change == .moreTalking ? .speech : .action
            settings.talkBias = max(0, min(1, settings.talkBias + (wanted == .speech ? 0.25 : -0.25)))
            if wanted == .action { settings.includeBRoll = true }
            // Swap up to a third of the other kind (weakest first) for the best unused moments of this kind.
            let others = items.indices.filter { items[$0].kind != wanted }
                .sorted { value(items[$0]) < value(items[$1]) }
            let swaps = max(1, others.count / 3)
            var swapped = 0
            for index in others.prefix(swaps).sorted(by: >) {
                let removed = items.remove(at: index)
                let pool = unused().filter { $0.kind == wanted }.sorted { $0.score != $1.score ? $0.score > $1.score : $0.id < $1.id }
                let budget = removed.duration + max(0, settings.limits.maxTotal - items.reduce(0, { $0 + $1.duration }) - removed.duration)
                if let pick = pool.first(where: { $0.duration <= budget + 2 }) {
                    insertChronologically(pick, reason: StoryPlanner.reason(pick, role: .development))
                    swapped += 1
                } else {
                    items.insert(removed, at: min(index, items.count))
                }
            }
            if swapped == 0 {
                // Nothing to swap: add one more of this kind if it fits.
                if let pick = unused().filter({ $0.kind == wanted }).max(by: { $0.score < $1.score }),
                   items.reduce(0, { $0 + $1.duration }) + pick.duration <= settings.limits.maxTotal {
                    insertChronologically(pick, reason: StoryPlanner.reason(pick, role: .development))
                }
            }
        case .differentOpening:
            if let first = items.first { settings.avoidOpenings.insert(first.candidateID) }
            let replanned = StoryPlanner.plan(candidates.filter { c in !items.dropFirst().contains { $0.candidateID == c.id } },
                                              settings: settings, analyzer: analyzer)
            if let newOpening = replanned.items.first, let candidate = byID[newOpening.candidateID],
               !settings.avoidOpenings.contains(candidate.id),
               !items.dropFirst().contains(where: { $0.videoID == candidate.videoID && $0.range.start < candidate.range.end - 0.05 && candidate.range.start < $0.range.end - 0.05 }) {
                if !items.isEmpty { items.removeFirst() }
                items.insert(StoryItem(candidate, reason: StoryPlanner.reason(candidate, role: .opening)), at: 0)
                trim(to: settings.limits.maxTotal)
            }
        case .remove(let id):
            settings.excluded.insert(id)
            items.removeAll { $0.candidateID == id }
        case .move(let from, let to):
            guard items.indices.contains(from), to >= 0, to <= items.count else { break }
            let item = items.remove(at: from)
            items.insert(item, at: to > from ? to - 1 : to)
        case .removeMentioning(let word):
            let needle = word.lowercased()
            let matches = items.filter { $0.text.lowercased().contains(needle) }
            for match in matches { settings.excluded.insert(match.candidateID) }
            items.removeAll { $0.text.lowercased().contains(needle) }
        case .startWith(let word):
            let needle = word.lowercased()
            if let index = items.firstIndex(where: { $0.text.lowercased().contains(needle) }) {
                items.insert(items.remove(at: index), at: 0)
            } else if let c = unused().first(where: { $0.text.lowercased().contains(needle) }) {
                items.insert(StoryItem(c, reason: StoryPlanner.reason(c, role: .opening)), at: 0)
                trim(to: settings.limits.maxTotal)
            }
        case .setLength(let length):
            settings.target = length.seconds
            if current > settings.limits.maxTotal {
                trim(to: settings.limits.maxTotal)
            } else if current < settings.target * 0.9 {
                return apply(.longer, to: StoryEditState(plan: StoryPlan(items: items, summary: state.plan.summary, source: .yourEdit), settings: settings),
                             candidates: candidates, analyzer: analyzer)
            }
        }
        let plan = StoryPlan(items: items, summary: state.plan.summary, source: .yourEdit)
        return StoryEditState(plan: plan, settings: settings)
    }

    /// Keyword rules for the free-text box when the on-device model is not available. Returns the
    /// changes understood (possibly none).
    static func interpret(_ text: String, items: [StoryItem]) -> [StoryChange] {
        let lower = text.lowercased()
        let words = StoryText.tokens(lower)
        let set = Set(words)
        var changes: [StoryChange] = []
        func has(_ phrases: [String]) -> Bool { phrases.contains { lower.contains($0) } }

        if let seconds = requestedSeconds(lower) {
            let length = StoryLength.allCases.min { abs($0.seconds - seconds) < abs($1.seconds - seconds) } ?? .medium
            changes.append(.setLength(length))
        } else if has(["shorter", "too long", "cut it down", "trim", "tighter", "quicker", "faster"]) {
            changes.append(.shorter)
        } else if has(["longer", "too short", "more of it", "extend"]) {
            changes.append(.longer)
        }
        if has(["more action", "less talk", "fewer words", "less speaking", "more scenery", "more b-roll", "more broll", "less chat"]) {
            changes.append(.moreAction)
        } else if has(["more talk", "more speaking", "more speech", "more dialog", "more of what", "more voice", "more people talking"])
                    || (set.contains("talking") && set.contains("more")) {
            changes.append(.moreTalking)
        }
        if has(["different opening", "different start", "another opening", "change the opening", "change the start", "new opening", "different beginning", "boring start", "boring opening"]) {
            changes.append(.differentOpening)
        }
        // "remove the part about the car", "cut the bit with the dog", "drop the car"
        for marker in ["about ", "with ", "mentioning ", "where ", "of the "] {
            guard has(["remove", "cut", "drop", "delete", "lose", "without"]), let range = lower.range(of: marker) else { continue }
            let rest = StoryText.tokens(String(lower[range.upperBound...])).filter { !StoryText.stopWords.contains($0) }
            if let subject = rest.first, items.contains(where: { $0.text.lowercased().contains(subject) }) {
                changes.append(.removeMentioning(subject))
                break
            }
        }
        // "start with the waterfall", "open with the sunset"
        for marker in ["start with ", "open with ", "begin with ", "starts with ", "opens with "] {
            guard let range = lower.range(of: marker) else { continue }
            let rest = StoryText.tokens(String(lower[range.upperBound...])).filter { !StoryText.stopWords.contains($0) }
            if let subject = rest.first { changes.append(.startWith(subject)) }
            break
        }
        return changes
    }

    /// "make it 45 seconds", "1 minute", "two minutes", "30s"
    static func requestedSeconds(_ text: String) -> Double? {
        let numbers: [String: Double] = ["one": 1, "two": 2, "three": 3, "half": 0.5, "thirty": 30, "forty": 40, "fifty": 50,
                                         "fifteen": 15, "twenty": 20, "sixty": 60, "ninety": 90]
        let tokens = StoryText.tokens(text)
        for (index, token) in tokens.enumerated() {
            var number: Double?
            var unitWord: String?
            if let parsed = Double(token) {
                number = parsed
                unitWord = index + 1 < tokens.count ? tokens[index + 1] : nil
            } else if token.hasSuffix("s"), let parsed = Double(token.dropLast()) {
                number = parsed
                unitWord = "s"
            } else if let parsed = numbers[token] {
                number = parsed
                unitWord = index + 1 < tokens.count ? tokens[index + 1] : nil
                if token == "half", unitWord == "a" || unitWord == "an" { unitWord = index + 2 < tokens.count ? tokens[index + 2] : nil }
            }
            guard let amount = number, let unit = unitWord else { continue }
            if ["s", "sec", "secs", "second", "seconds"].contains(unit) { return amount }
            if ["min", "mins", "minute", "minutes"].contains(unit) { return amount * 60 }
        }
        return nil
    }
}

/// One version of the edit.
struct StoryVersion: Identifiable, Hashable, Sendable {
    var id: Int
    var plan: StoryPlan
    var settings: StoryPlannerSettings
    /// What made this version ("First edit", "Shorter", …).
    var note: String
    /// The version it was made from (nil for the first).
    var parent: Int?
}

/// Every version is kept; Undo returns to the version the current one was made from.
struct StoryVersionHistory: Hashable, Sendable {
    private(set) var versions: [StoryVersion] = []
    private(set) var currentID: Int?

    var current: StoryVersion? { versions.first { $0.id == currentID } }
    var canUndo: Bool { current?.parent != nil }

    @discardableResult
    mutating func add(_ state: StoryEditState, note: String) -> StoryVersion {
        let version = StoryVersion(id: (versions.map(\.id).max() ?? 0) + 1, plan: state.plan, settings: state.settings,
                                   note: note, parent: currentID)
        versions.append(version)
        currentID = version.id
        return version
    }

    mutating func undo() {
        guard let parent = current?.parent else { return }
        currentID = parent
    }

    mutating func select(_ id: Int) {
        if versions.contains(where: { $0.id == id }) { currentID = id }
    }
}
