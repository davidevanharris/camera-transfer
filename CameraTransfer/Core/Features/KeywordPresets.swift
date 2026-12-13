import Foundation

// Keyword / species presets: stored lists of keywords, most recently used first, and planning which
// keywords change on a selection. The write is done by a `KeywordApplier`.

struct KeywordPreset: Codable, Identifiable, Equatable, Sendable {
    var id: UUID
    var name: String
    var keywords: [String]
    var lastUsed: Date?
    var useCount: Int

    init(id: UUID = UUID(), name: String, keywords: [String], lastUsed: Date? = nil, useCount: Int = 0) {
        self.id = id
        self.name = name
        self.keywords = KeywordText.normalize(keywords)
        self.lastUsed = lastUsed
        self.useCount = useCount
    }
}

enum KeywordText {
    /// Separator of hierarchical keywords, as Lightroom writes them ("Birds|Raptors|Osprey").
    static let hierarchySeparator: Character = "|"

    /// Trims, collapses inner whitespace, trims around "|", drops empties and case-insensitive
    /// duplicates (the first spelling wins), keeps order.
    static func normalize(_ keywords: [String]) -> [String] {
        var seen: Set<String> = []
        var result: [String] = []
        for keyword in keywords {
            let levels = keyword.split(separator: hierarchySeparator, omittingEmptySubsequences: true)
                .map { $0.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ") }
                .filter { !$0.isEmpty }
            let clean = levels.joined(separator: String(hierarchySeparator))
            guard !clean.isEmpty else { continue }
            let key = clean.lowercased()
            if seen.insert(key).inserted { result.append(clean) }
        }
        return result
    }

    /// Splits pasted text on commas, semicolons and new lines.
    static func parse(_ text: String) -> [String] {
        normalize(text.components(separatedBy: CharacterSet(charactersIn: ",;\n\r")))
    }

    /// The last level of a hierarchical keyword ("Birds|Raptors|Osprey" -> "Osprey").
    static func leaf(_ keyword: String) -> String {
        keyword.split(separator: hierarchySeparator).last.map(String.init) ?? keyword
    }
}

/// Presets and recently used keywords, saved in UserDefaults as JSON.
final class KeywordPresetStore {
    static let presetsKey = "features.keywordPresets"
    static let recentKey = "features.recentKeywords"
    static let maxRecent = 30

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    var presets: [KeywordPreset] {
        guard let data = defaults.data(forKey: KeywordPresetStore.presetsKey),
              let list = try? JSONDecoder().decode([KeywordPreset].self, from: data) else { return [] }
        return list
    }

    private func save(_ presets: [KeywordPreset]) {
        if let data = try? JSONEncoder().encode(presets) {
            defaults.set(data, forKey: KeywordPresetStore.presetsKey)
        }
    }

    /// Most recently used first; never-used presets after, by name.
    var recentOrdered: [KeywordPreset] {
        presets.sorted { lhs, rhs in
            switch (lhs.lastUsed, rhs.lastUsed) {
            case let (l?, r?): return l != r ? l > r : lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
            case (.some, .none): return true
            case (.none, .some): return false
            case (.none, .none): return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
            }
        }
    }

    /// Adds or replaces (by id).
    func upsert(_ preset: KeywordPreset) {
        var list = presets
        var clean = preset
        clean.keywords = KeywordText.normalize(preset.keywords)
        clean.name = preset.name.trimmingCharacters(in: .whitespacesAndNewlines)
        if let index = list.firstIndex(where: { $0.id == preset.id }) {
            list[index] = clean
        } else {
            list.append(clean)
        }
        save(list)
    }

    /// Removes a preset (only on the user's explicit delete).
    func remove(id: UUID) {
        save(presets.filter { $0.id != id })
    }

    /// Records a use of a preset and of its keywords.
    func markUsed(id: UUID, now: Date = Date()) {
        var list = presets
        guard let index = list.firstIndex(where: { $0.id == id }) else { return }
        list[index].lastUsed = now
        list[index].useCount += 1
        save(list)
        noteRecent(list[index].keywords)
    }

    /// Recently used single keywords, most recent first.
    var recentKeywords: [String] {
        defaults.stringArray(forKey: KeywordPresetStore.recentKey) ?? []
    }

    func noteRecent(_ keywords: [String]) {
        let fresh = KeywordText.normalize(keywords)
        let freshKeys = Set(fresh.map { $0.lowercased() })
        let rest = recentKeywords.filter { !freshKeys.contains($0.lowercased()) }
        defaults.set(Array((fresh + rest).prefix(KeywordPresetStore.maxRecent)), forKey: KeywordPresetStore.recentKey)
    }

    /// Recent keywords and preset keywords starting with `prefix` (case-insensitive; also matches the
    /// leaf of hierarchical keywords), recent first, at most `limit`.
    func suggestions(prefix: String, limit: Int = 10) -> [String] {
        let needle = prefix.trimmingCharacters(in: .whitespaces).lowercased()
        guard !needle.isEmpty else { return Array(recentKeywords.prefix(limit)) }
        let all = KeywordText.normalize(recentKeywords + recentOrdered.flatMap(\.keywords))
        return Array(all.filter {
            $0.lowercased().hasPrefix(needle) || KeywordText.leaf($0).lowercased().hasPrefix(needle)
        }.prefix(limit))
    }
}

/// One item's keyword change.
struct KeywordChange: Equatable, Sendable {
    var itemID: String
    var before: [String]
    var after: [String]
    var added: [String]
    var removed: [String]
}

/// Writes keyword changes (Photos, sidecars). Not implemented here.
protocol KeywordApplier {
    func apply(_ changes: [KeywordChange]) async throws
}

enum KeywordApplication {
    /// Changes for the selection: `add` is appended where missing, `remove` taken out (both compared
    /// case-insensitively). Items whose keywords would not change are left out.
    static func plan(selection: [String], existing: [String: [String]], add: [String], remove: [String] = []) -> [KeywordChange] {
        let addList = KeywordText.normalize(add)
        let removeKeys = Set(KeywordText.normalize(remove).map { $0.lowercased() })
        var changes: [KeywordChange] = []
        var seenItems: Set<String> = []
        for id in selection where seenItems.insert(id).inserted {
            let before = existing[id] ?? []
            var after = before.filter { !removeKeys.contains($0.lowercased()) }
            var present = Set(after.map { $0.lowercased() })
            for keyword in addList where !removeKeys.contains(keyword.lowercased()) && !present.contains(keyword.lowercased()) {
                after.append(keyword)
                present.insert(keyword.lowercased())
            }
            guard after != before else { continue }
            let afterKeys = Set(after.map { $0.lowercased() })
            let beforeKeys = Set(before.map { $0.lowercased() })
            changes.append(KeywordChange(itemID: id, before: before, after: after,
                                         added: after.filter { !beforeKeys.contains($0.lowercased()) },
                                         removed: before.filter { !afterKeys.contains($0.lowercased()) }))
        }
        return changes
    }
}
