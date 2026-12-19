import Foundation

// Wildlife Log (screen 43): bursts with possible animals, as general kinds only (bird, mammal, reptile,
// amphibian, fish, insect). Species are not identified. A kind stays "possible" until the person confirms
// or changes it. No location is kept or shown by default. Pure and unit-tested; confirmations are stored
// on this device.

enum WildlifeKind: String, Codable, CaseIterable, Identifiable, Hashable, Sendable {
    case bird, mammal, reptile, amphibian, fish, insect, unclear

    var id: String { rawValue }
    var noun: String { self == .unclear ? "animal" : rawValue }
    var plural: String {
        switch self {
        case .bird: return "Birds"
        case .mammal: return "Mammals"
        case .reptile: return "Reptiles"
        case .amphibian: return "Amphibians"
        case .fish: return "Fish"
        case .insect: return "Insects"
        case .unclear: return "Unclear"
        }
    }

    /// Classifier label words for each kind (Vision's image classifier, on the device).
    static let words: [(WildlifeKind, [String])] = [
        (.bird, ["bird", "raptor", "owl", "parrot", "duck", "goose", "swan", "heron", "egret", "gull", "eagle", "hawk", "falcon",
                 "penguin", "pelican", "hummingbird", "songbird", "waterfowl", "shorebird", "woodpecker", "flamingo", "crow", "pigeon", "ostrich"]),
        (.mammal, ["mammal", "cat", "dog", "deer", "bear", "fox", "wolf", "horse", "cow", "sheep", "goat", "elephant", "giraffe", "zebra",
                   "monkey", "ape", "primate", "lion", "tiger", "leopard", "squirrel", "rabbit", "rodent", "bat", "whale", "dolphin",
                   "seal", "otter", "raccoon", "moose", "elk", "bison", "antelope", "kangaroo"]),
        (.reptile, ["reptile", "lizard", "snake", "turtle", "tortoise", "crocodile", "alligator", "iguana", "gecko", "chameleon"]),
        (.amphibian, ["amphibian", "frog", "toad", "salamander", "newt"]),
        (.fish, ["fish", "shark", "ray", "trout", "salmon", "koi", "goldfish"]),
        (.insect, ["insect", "butterfly", "moth", "bee", "wasp", "beetle", "dragonfly", "ant", "grasshopper", "ladybug", "spider", "arthropod"])
    ]

    /// The general kind from classifier labels (best confidence wins); `.unclear` when none matches.
    static func from(labels: [(identifier: String, confidence: Double)], minimum: Double = 0.2) -> (kind: WildlifeKind, confidence: Double) {
        var best: (WildlifeKind, Double) = (.unclear, 0)
        for label in labels where label.confidence >= minimum {
            let tokens = Set(label.identifier.lowercased().split(whereSeparator: { !$0.isLetter }).map(String.init))
            for (kind, keywords) in Self.words where !tokens.isDisjoint(with: keywords) && label.confidence > best.1 {
                best = (kind, label.confidence)
            }
        }
        return best
    }
}

/// One burst with a possible animal.
struct WildlifeBurst: Hashable, Sendable, Identifiable {
    var id: String
    var date: Date
    var frames: Int
    var kept: Int
    var kind: WildlifeKind
    var bestFrame: String
    /// The species words for this burst ("Probably a red fox (Vulpes vulpes)"), when identification is on and it ran.
    var species: String? = nil
}

/// Bursts of the same kind close in time, as one log entry.
struct WildlifeEntry: Hashable, Sendable, Identifiable {
    var bursts: [WildlifeBurst]
    var kind: WildlifeKind

    var id: String { bursts.first?.id ?? "" }
    var date: Date { bursts.first?.date ?? .distantPast }
    var frames: Int { bursts.reduce(0) { $0 + $1.frames } }
    var kept: Int { bursts.reduce(0) { $0 + $1.kept } }
    var bestFrame: String? { bursts.max { $0.frames < $1.frames }?.bestFrame }

    /// "3 bursts · 212 photos · 9 kept"
    var counts: String {
        var parts = [bursts.count == 1 ? "1 burst" : "\(bursts.count) bursts", frames == 1 ? "1 photo" : "\(frames) photos"]
        if kept > 0 { parts.append("\(kept) kept") }
        return parts.joined(separator: " \u{00B7} ")
    }
}

/// What the person said about an entry.
struct WildlifeNote: Codable, Hashable, Sendable {
    var kind: WildlifeKind?
    var notAnimal = false
    var notes = ""
}

enum WildlifeLog {
    /// Consecutive bursts of one kind less than `gap` apart become one entry.
    static func entries(_ bursts: [WildlifeBurst], notes: [String: WildlifeNote] = [:], gap: TimeInterval = 15 * 60) -> [WildlifeEntry] {
        var result: [WildlifeEntry] = []
        for burst in bursts.sorted(by: { $0.date < $1.date }) {
            if let last = result.last, last.kind == burst.kind, let lastDate = last.bursts.last?.date,
               burst.date.timeIntervalSince(lastDate) <= gap, notes[burst.id] == nil {
                result[result.count - 1].bursts.append(burst)
            } else {
                result.append(WildlifeEntry(bursts: [burst], kind: burst.kind))
            }
        }
        // The person's kind wins; "Not an animal" entries leave the log.
        return result.compactMap { entry in
            guard let note = notes[entry.id] else { return entry }
            if note.notAnimal { return nil }
            var entry = entry
            if let kind = note.kind { entry.kind = kind }
            return entry
        }
    }

    /// "Possible bird", "Bird ✓ Confirmed by you", "Possible animal, kind unclear"
    static func wording(_ entry: WildlifeEntry, note: WildlifeNote?) -> String {
        if let kind = note?.kind { return "\(kind.noun.capitalizedFirst) \u{2713} Confirmed by you" }
        return entry.kind == .unclear ? "Possible animal, kind unclear" : "Possible \(entry.kind.noun)"
    }

    /// The species line of an entry: the clearest burst's words, unless the person changed the kind (their own
    /// choice wins: the words were for the kind the app saw) or marked it as not an animal.
    static func speciesLine(_ entry: WildlifeEntry, note: WildlifeNote?) -> String? {
        if note?.notAnimal == true { return nil }
        let candidates = entry.bursts.filter { burst in note?.kind == nil || note?.kind == burst.kind }
        return candidates.compactMap(\.species).first { $0 != "Species unclear" } ?? candidates.compactMap(\.species).first
    }

    /// Chip counts: All, then each kind present.
    static func counts(_ entries: [WildlifeEntry]) -> [(kind: WildlifeKind?, count: Int)] {
        var result: [(WildlifeKind?, Int)] = [(nil, entries.count)]
        for kind in WildlifeKind.allCases {
            let count = entries.filter { $0.kind == kind }.count
            if count > 0 { result.append((kind, count)) }
        }
        return result.map { (kind: $0.0, count: $0.1) }
    }

    /// The log as text for sharing (no location).
    static func text(_ entries: [WildlifeEntry], notes: [String: WildlifeNote], calendar: Calendar = .current) -> String {
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.locale = calendar.locale ?? Locale.current
        formatter.setLocalizedDateFormatFromTemplate("EEEMMMdjmm")
        var lines = ["Wildlife Log"]
        var anySpecies = false
        for entry in entries {
            var line = "\(formatter.string(from: entry.date)): \(wording(entry, note: notes[entry.id]))"
            if let species = speciesLine(entry, note: notes[entry.id]) {
                line += "; \(species)"
                anySpecies = true
            }
            line += " (\(entry.counts))"
            if let text = notes[entry.id]?.notes, !text.isEmpty { line += " \u{2014} \(text)" }
            lines.append(line)
        }
        lines.append(anySpecies ? "Kinds are estimates and general. Species are estimated on this device and can be wrong."
                                : "Kinds are estimates and general; species are not identified.")
        return lines.joined(separator: "\n")
    }
}

/// Confirmations and notes, on this device (Application Support).
final class WildlifeLogStore: @unchecked Sendable {
    static let shared = WildlifeLogStore()
    let url: URL
    private let lock = NSLock()

    init(directory: URL? = nil) {
        let base = directory ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        url = base.appendingPathComponent("WildlifeLog.json")
    }

    func all() -> [String: WildlifeNote] {
        lock.lock()
        defer { lock.unlock() }
        guard let data = try? Data(contentsOf: url) else { return [:] }
        return (try? JSONDecoder().decode([String: WildlifeNote].self, from: data)) ?? [:]
    }

    func set(_ note: WildlifeNote?, for id: String) {
        lock.lock()
        defer { lock.unlock() }
        var notes = (try? Data(contentsOf: url)).flatMap { try? JSONDecoder().decode([String: WildlifeNote].self, from: $0) } ?? [:]
        notes[id] = note
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(notes) { try? data.write(to: url, options: .atomic) }
    }
}
