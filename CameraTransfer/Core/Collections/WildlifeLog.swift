import Foundation

// Wildlife Log (screen 43): bursts with possible animals, by general kind (bird, mammal, reptile, amphibian,
// fish, insect) and, when species identification is on, by the species (or genus, family, order) the on-device
// model estimates. With a species result the kind comes from the model's taxonomy; Vision's classifier words are
// the fallback. A kind or species stays an estimate until the person confirms or changes it. No location is kept
// or shown by default. Pure and unit-tested; confirmations are stored on this device.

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
    /// The species result behind those words, when there is one.
    var taxon: WildlifeTaxon? = nil
}

/// What the species model said about a burst, as the log needs it.
struct WildlifeTaxon: Hashable, Sendable {
    /// "Probably a great blue heron (Ardea herodias)" (the stored words).
    var text: String
    /// The finest rank that was clear; nil when not even the class was.
    var rank: SpeciesRank?
    /// Latin name at that rank.
    var name: String
    /// English common name (species only; may be empty).
    var common: String
    /// A plain word for a genus, family or order ("gull").
    var groupNoun: String?
    var probability: Double
    /// The general kind from the taxonomy; nil when it names none (or for a plant).
    var kind: WildlifeKind?
    /// The five likeliest species.
    var candidates: [SpeciesEvidence.Candidate]

    init(text: String, rank: SpeciesRank?, name: String, common: String = "", groupNoun: String? = nil,
         probability: Double, kind: WildlifeKind?, candidates: [SpeciesEvidence.Candidate] = []) {
        self.text = text
        self.rank = rank
        self.name = name
        self.common = common
        self.groupNoun = groupNoun
        self.probability = probability
        self.kind = kind
        self.candidates = candidates
    }

    /// From a stored result; nil when it has no words. Plants get no kind.
    init?(evidence: SpeciesEvidence?) {
        guard let evidence, let text = evidence.text else { return nil }
        let kind = evidence.rank == nil || evidence.matrix == .plants ? nil : evidence.lineage.flatMap(WildlifeKind.from(lineage:))
        self.init(text: text, rank: evidence.rank, name: evidence.name ?? "", common: evidence.common ?? "",
                  groupNoun: evidence.groupNoun, probability: evidence.probability ?? 0, kind: kind,
                  candidates: evidence.candidates ?? [])
    }

    /// Bursts with different keys are different animals: species and genus only (a family is too broad to say).
    var key: String? {
        guard let rank, rank >= .genus, !name.isEmpty else { return nil }
        return "\(rank.noun)|\(name)"
    }

    /// How clear it is (finer rank and higher probability first), for picking an entry's clearest burst.
    var clarity: Double {
        guard let rank else { return -1 }
        return Double(rank.rawValue) + probability
    }

    /// The name in the species summary: "Great blue heron", "Ardea herodias", "Gull (genus Larus)", "Genus Larus";
    /// nil for a family or coarser (too broad to count as a species seen).
    var summaryName: String? {
        guard let rank, !name.isEmpty else { return nil }
        switch rank {
        case .species: return common.isEmpty ? name : common.capitalizedFirst
        case .genus:
            if let groupNoun { return "\(groupNoun.capitalizedFirst) (genus \(name))" }
            return "Genus \(name)"
        default: return nil
        }
    }

    /// "Great blue heron (Ardea herodias)" for a candidate.
    static func candidateName(_ candidate: SpeciesEvidence.Candidate) -> String {
        candidate.common.isEmpty ? candidate.name : "\(candidate.common.capitalizedFirst) (\(candidate.name))"
    }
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
    /// The species the person named ("Great blue heron (Ardea herodias)", or their own words); nil when they did not.
    var species: String? = nil
    /// How many individuals the person counted; nil when not counted. Older files have none.
    var count: Int? = nil
    /// The bursts the entry held when the person saved this note, kept together in later groupings (species
    /// results that arrive later do not move them out). Older files have none.
    var bursts: [String]? = nil

    /// The named species, trimmed; nil when empty.
    var namedSpecies: String? {
        let trimmed = species?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty ? nil : trimmed
    }
}

extension WildlifeNote {
    /// Tolerant: a missing or unreadable field gets its default instead of losing every note in the file.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        kind = try? c.decodeIfPresent(WildlifeKind.self, forKey: .kind)
        notAnimal = (try? c.decodeIfPresent(Bool.self, forKey: .notAnimal)) ?? false
        notes = (try? c.decodeIfPresent(String.self, forKey: .notes)) ?? ""
        species = try? c.decodeIfPresent(String.self, forKey: .species)
        count = WildlifeCount.clamped(try? c.decodeIfPresent(Int.self, forKey: .count))
        bursts = try? c.decodeIfPresent([String].self, forKey: .bursts)
    }
}

enum WildlifeLog {
    /// Consecutive bursts of one kind less than `gap` apart become one entry, unless the species model names a
    /// different species (or genus) for them.
    static func entries(_ bursts: [WildlifeBurst], notes: [String: WildlifeNote] = [:], gap: TimeInterval = 15 * 60) -> [WildlifeEntry] {
        var result: [WildlifeEntry] = []
        for burst in bursts.sorted(by: { $0.date < $1.date }) {
            // A burst the person's note covered stays in that note's entry.
            if let last = result.last, notes[burst.id] == nil, notes[last.id]?.bursts?.contains(burst.id) == true {
                result[result.count - 1].bursts.append(burst)
            } else if let last = result.last, last.kind == burst.kind, let lastDate = last.bursts.last?.date,
               burst.date.timeIntervalSince(lastDate) <= gap, notes[burst.id] == nil,
               !differentAnimals(last.bursts.last?.taxon, burst.taxon) {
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

    /// The note, remembering the bursts the entry holds now (they stay together in later groupings).
    static func covering(_ note: WildlifeNote, _ entry: WildlifeEntry) -> WildlifeNote {
        var note = note
        note.bursts = entry.bursts.map(\.id)
        return note
    }

    /// The note with the typed notes and species name, or nil when they are what is saved already (nothing to
    /// save). Used by Done and when the entry sheet is swiped away, so typing is never dropped.
    static func typed(_ saved: WildlifeNote?, notes: String, species: String) -> WildlifeNote? {
        var note = saved ?? WildlifeNote()
        let name = species.trimmingCharacters(in: .whitespacesAndNewlines)
        guard note.notes != notes || (note.namedSpecies ?? "") != name else { return nil }
        note.notes = notes
        note.species = name.isEmpty ? nil : name
        return note
    }

    /// Whether two results name different species or genera (unknown counts as the same).
    static func differentAnimals(_ a: WildlifeTaxon?, _ b: WildlifeTaxon?) -> Bool {
        guard let ka = a?.key, let kb = b?.key else { return false }
        return ka != kb
    }

    /// The general kind of a burst: the species model's taxonomy when it has a result, else Vision's words.
    static func kind(taxon: WildlifeTaxon?, labels fallback: WildlifeKind) -> WildlifeKind {
        taxon?.kind ?? fallback
    }

    /// "Possible bird", "Bird ✓ Confirmed by you", "Possible animal, kind unclear"; just "Bird" when the kind came
    /// from the species model and the species line under it says "Probably …" (so the two never disagree; the tick
    /// stays for the person's own confirmation).
    static func wording(_ entry: WildlifeEntry, note: WildlifeNote?) -> String {
        if let kind = note?.kind { return "\(kind.noun.capitalizedFirst) \u{2713} Confirmed by you" }
        if entry.kind == .unclear { return "Possible animal, kind unclear" }
        if speciesLineIsProbable(entry, note: note) { return entry.kind.noun.capitalizedFirst }
        return "Possible \(entry.kind.noun)"
    }

    /// Whether the entry's species line is the model's own "Probably …" words, from a result whose taxonomy gave
    /// the entry its kind (not the person's named species, not "Possibly …").
    static func speciesLineIsProbable(_ entry: WildlifeEntry, note: WildlifeNote?) -> Bool {
        guard note?.notAnimal != true, note?.namedSpecies == nil,
              let taxon = clearestTaxon(entry, note: note), taxon.kind == entry.kind,
              speciesLine(entry, note: note) == taxon.text else { return false }
        return taxon.text.hasPrefix("Probably ")
    }

    /// The species line of an entry: the clearest burst's words, unless the person changed the kind (their own
    /// choice wins: the words were for the kind the app saw) or marked it as not an animal.
    /// A species the person named wins, without hedge words: "Great blue heron ✓ Named by you".
    static func speciesLine(_ entry: WildlifeEntry, note: WildlifeNote?) -> String? {
        if note?.notAnimal == true { return nil }
        if let named = note?.namedSpecies { return "\(named) \u{2713} Named by you" }
        let candidates = entry.bursts.filter { burst in note?.kind == nil || note?.kind == burst.kind }
        if let clearest = clearestTaxon(entry, note: note) { return clearest.text }
        return candidates.compactMap(\.species).first { $0 != "Species unclear" } ?? candidates.compactMap(\.species).first
    }

    /// The clearest species result of an entry's bursts (those that agree with the person's kind).
    static func clearestTaxon(_ entry: WildlifeEntry, note: WildlifeNote?) -> WildlifeTaxon? {
        entry.bursts.filter { note?.kind == nil || note?.kind == $0.kind }
            .compactMap(\.taxon).filter { $0.rank != nil }
            .max { $0.clarity < $1.clarity }
    }

    /// Names to pick from when confirming the species: the likeliest five of the clearest result.
    static func choices(_ entry: WildlifeEntry, note: WildlifeNote?) -> [String] {
        guard let taxon = clearestTaxon(entry, note: note) else { return [] }
        var seen = Set<String>()
        return taxon.candidates.map(WildlifeTaxon.candidateName).filter { seen.insert($0).inserted }
    }

    /// Species seen with the number of entries each, the person's names and the estimates kept apart; most seen
    /// first. Estimates count species and genera only; an entry the person named counts only as named.
    static func speciesSummary(_ entries: [WildlifeEntry], notes: [String: WildlifeNote])
        -> (named: [(name: String, count: Int)], estimated: [(name: String, count: Int)]) {
        var named: [String: Int] = [:]
        var estimated: [String: Int] = [:]
        for entry in entries {
            let note = notes[entry.id]
            if note?.notAnimal == true { continue }
            if let name = note?.namedSpecies {
                named[name, default: 0] += 1
            } else if let name = clearestTaxon(entry, note: note)?.summaryName {
                estimated[name, default: 0] += 1
            }
        }
        func ordered(_ counts: [String: Int]) -> [(name: String, count: Int)] {
            counts.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }.map { (name: $0.key, count: $0.value) }
        }
        return (ordered(named), ordered(estimated))
    }

    /// "Identifying species: 3 of 20"
    static func identifyingLine(done: Int, total: Int) -> String {
        "Identifying species: \(min(done, total).formatted()) of \(total.formatted())"
    }

    /// While the model is prepared (first use: about 300 MB unpacked and compiled) and loaded.
    static let preparingLine = "Preparing species model\u{2026}"

    /// Under the Identify Species button: what it costs.
    static let identifyCostLine = "Names the species on this device. It needs a lot of memory and time, and on this device it can make the app close; it is off until you turn it on."

    /// The footer of the log for each state of species identification.
    static func footer(species: Bool, modelInBuild: Bool) -> String {
        if species {
            return "Kinds and species are estimated on this device and can be wrong. Open an entry to confirm or change them."
        }
        if !modelInBuild {
            return "Kinds are estimates and general. \(SpeciesSettings.modelMissingLine) Open an entry to confirm or change its kind."
        }
        return "Kinds are estimates and general. Open an entry to confirm or change its kind."
    }

    /// "Great blue heron 3 · Mallard 1"
    static func summaryLine(_ list: [(name: String, count: Int)]) -> String {
        list.map { "\($0.name) \($0.count)" }.joined(separator: " \u{00B7} ")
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
        let summary = speciesSummary(entries, notes: notes)
        if !summary.named.isEmpty {
            lines.append("Species named by you: " + summary.named.map { "\($0.name) (\($0.count))" }.joined(separator: ", "))
        }
        if !summary.estimated.isEmpty {
            lines.append("Species estimated: " + summary.estimated.map { "\($0.name) (\($0.count))" }.joined(separator: ", "))
        }
        lines.append(anySpecies ? "Kinds and species are estimated on this device and can be wrong, except names marked as yours."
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
        return load().notes
    }

    func set(_ note: WildlifeNote?, for id: String) {
        lock.lock()
        defer { lock.unlock() }
        let loaded = load()
        if let unreadable = loaded.unreadable {
            // Not readable at all: kept aside once so this save does not lose it. If an earlier unreadable file
            // is already kept aside, nothing is written, so neither is lost.
            let aside = url.deletingPathExtension().appendingPathExtension("unreadable.json")
            // A file that exists but could not be read now (empty bytes here) is never written over.
            guard !unreadable.isEmpty, !FileManager.default.fileExists(atPath: aside.path),
                  (try? unreadable.write(to: aside, options: .atomic)) != nil else { return }
        }
        var notes = loaded.notes
        notes[id] = note
        var objects = loaded.damaged
        if let encoded = try? JSONEncoder().encode(notes),
           let readable = (try? JSONSerialization.jsonObject(with: encoded)) as? [String: Any] {
            objects.merge(readable) { _, new in new }
        } else {
            return
        }
        if note == nil { objects[id] = nil }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let data = try? JSONSerialization.data(withJSONObject: objects) { try? data.write(to: url, options: .atomic) }
    }

    private struct Loaded {
        var notes: [String: WildlifeNote] = [:]
        /// Notes this build cannot read, written back as they are.
        var damaged: [String: Any] = [:]
        /// The file's bytes when it exists but is not a set of notes.
        var unreadable: Data?
    }

    /// Note by note, so one this build can't read does not lose the others.
    private func load() -> Loaded {
        guard FileManager.default.fileExists(atPath: url.path) else { return Loaded() }
        guard let data = try? Data(contentsOf: url) else { return Loaded(unreadable: Data()) }
        guard !data.isEmpty else { return Loaded() }
        guard let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            return Loaded(unreadable: data)
        }
        var result = Loaded()
        for (key, value) in object {
            if JSONSerialization.isValidJSONObject(value),
               let valueData = try? JSONSerialization.data(withJSONObject: value),
               let note = try? JSONDecoder().decode(WildlifeNote.self, from: valueData) {
                result.notes[key] = note
            } else {
                result.damaged[key] = value
            }
        }
        return result
    }
}
