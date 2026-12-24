import Foundation

// Life list for the Wildlife Log: each species once, with the date it was first seen, the number of outings
// (local days) it was seen on, and the best frame of the first sighting. Only species the person named count:
// the model's estimates are listed apart as "Probable" and are never firsts. A small ledger on this device keeps
// every named sighting (entry, capture date, bursts) and each taxon's first; the ledger is always the same pure
// function of the sightings, so rebuilding it gives the same answer. Firsts go by the photos' capture dates, never
// by the device clock. Pure and unit-tested; the store reads and writes off the main thread.

/// One entry the person named a species for.
struct WildlifeSighting: Codable, Hashable, Sendable {
    /// The log entry (its first burst's id; the notes store's key).
    var entryID: String
    /// The life list key as worked out when it was named ("species|Ardea herodias", "genus|Larus", "name|egret").
    var key: String
    /// The name the person gave.
    var name: String
    /// Capture date of the entry.
    var date: Date
    /// The entry's bursts (for badging a burst elsewhere).
    var burstIDs: [String]
    /// The entry's best frame ("P|…").
    var bestFrame: String?
}

/// The first sighting of one taxon.
struct WildlifeFirst: Codable, Hashable, Sendable {
    var key: String
    var name: String
    var date: Date
    var entryID: String
    var burstIDs: [String]
    var bestFrame: String?

    /// Species and the person's own names count as species; a genus does not (it may be a species already listed).
    var countsAsSpecies: Bool { !key.hasPrefix("genus|") }
}

/// One row of the life list.
struct WildlifeLifeRow: Hashable, Sendable, Identifiable {
    var key: String
    var name: String
    var firstSeen: Date
    var firstEntryID: String
    var bestFrame: String?
    /// Local days with a named sighting (in the dates asked for, when there are dates).
    var outings: Int
    var countsAsSpecies: Bool
    /// The first sighting falls in the dates asked for (always true for the whole list).
    var firstInDates: Bool

    var id: String { key }

    /// "First seen Mar 3, 2026 · 4 outings"
    func detail(calendar: Calendar = .current) -> String {
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.locale = calendar.locale ?? Locale.current
        formatter.dateStyle = .medium
        formatter.timeStyle = .none
        var line = "First seen \(formatter.string(from: firstSeen)) \u{00B7} \(outings == 1 ? "1 outing" : "\(outings) outings")"
        if !countsAsSpecies { line += " \u{00B7} genus only" }
        return line
    }
}

/// The ledger file: every named sighting and each taxon's first.
struct WildlifeLifeListFile: Codable, Hashable, Sendable {
    var version = 1
    /// By entry id.
    private(set) var sightings: [String: WildlifeSighting] = [:]
    /// By resolved key; always `WildlifeLifeList.ledger(sightings)`.
    private(set) var ledger: [String: WildlifeFirst] = [:]

    init(sightings: [WildlifeSighting] = []) {
        for sighting in sightings { self.sightings[sighting.entryID] = sighting }
        ledger = WildlifeLifeList.ledger(Array(self.sightings.values))
    }

    var allSightings: [WildlifeSighting] { Array(sightings.values) }

    func sighting(for entryID: String) -> WildlifeSighting? { sightings[entryID] }

    /// Adds or replaces the sighting of an entry.
    mutating func record(_ sighting: WildlifeSighting) {
        sightings[sighting.entryID] = sighting
        ledger = WildlifeLifeList.ledger(Array(sightings.values))
    }

    /// The person took the name away (or marked the entry not an animal).
    mutating func remove(entryID: String) {
        guard sightings.removeValue(forKey: entryID) != nil else { return }
        ledger = WildlifeLifeList.ledger(Array(sightings.values))
    }

    /// Many changes at once, the ledger worked out once (a whole log reconciled after a long outing).
    mutating func apply(recording: [WildlifeSighting], removing: [String]) {
        var changed = false
        for id in removing where sightings.removeValue(forKey: id) != nil { changed = true }
        for sighting in recording where sightings[sighting.entryID] != sighting {
            sightings[sighting.entryID] = sighting
            changed = true
        }
        if changed { ledger = WildlifeLifeList.ledger(Array(sightings.values)) }
    }

    private enum CodingKeys: String, CodingKey { case version, sightings, ledger }

    /// Tolerant: an unreadable sighting or first is skipped, not the whole file; a first whose sighting was lost
    /// is kept as a sighting so a first date is never forgotten.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        version = (try? container.decode(Int.self, forKey: .version)) ?? 1
        let read = (try? container.decode([Lossy<WildlifeSighting>].self, forKey: .sightings))?.compactMap(\.value) ?? []
        let firsts = (try? container.decode([Lossy<WildlifeFirst>].self, forKey: .ledger))?.compactMap(\.value) ?? []
        var byEntry: [String: WildlifeSighting] = [:]
        for sighting in read { byEntry[sighting.entryID] = sighting }
        for first in firsts where byEntry[first.entryID] == nil {
            byEntry[first.entryID] = WildlifeSighting(entryID: first.entryID, key: first.key, name: first.name, date: first.date,
                                                      burstIDs: first.burstIDs, bestFrame: first.bestFrame)
        }
        sightings = byEntry
        ledger = WildlifeLifeList.ledger(Array(byEntry.values))
    }

    /// Stored as arrays in a fixed order (stable files, easy to read).
    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(version, forKey: .version)
        try container.encode(sightings.values.sorted { $0.entryID < $1.entryID }, forKey: .sightings)
        try container.encode(ledger.values.sorted { $0.key < $1.key }, forKey: .ledger)
    }

    static func == (a: WildlifeLifeListFile, b: WildlifeLifeListFile) -> Bool { a.sightings == b.sightings }
    func hash(into hasher: inout Hasher) { hasher.combine(sightings) }
}

/// Decodes to nil instead of failing.
private struct Lossy<T: Decodable>: Decodable {
    var value: T?
    init(from decoder: Decoder) throws { value = try? T(from: decoder) }
}

enum WildlifeLifeList {
    // MARK: Keys

    /// The life list key of a name the person gave, helped by the model's result for the entry:
    /// "Great blue heron (Ardea herodias)" and "Ardea herodias" → "species|Ardea herodias"; "Gull (genus Larus)",
    /// "Larus sp." → "genus|Larus"; a common name among the model's candidates → that species; anything else
    /// "name|<lowercased words>". The same species under two names meets again in `resolve`.
    /// A Latin binomial typed alone ("Ardea herodias": capitalised genus, lowercase species) is a species when it
    /// is the model's result or one of its candidates for this entry, or a species already in the ledger (`known`,
    /// the ledger's keys); otherwise it cannot be told from a common name ("Great egret") and stays a name.
    static func key(named raw: String, taxon: WildlifeTaxon?, known: Set<String> = []) -> String {
        let name = collapse(raw)
        // "Common (Latin)" or "Group (genus Latin)"
        if name.hasSuffix(")"), let open = name.lastIndex(of: "(") {
            let inner = collapse(String(name[name.index(after: open)..<name.index(before: name.endIndex)]))
            let lower = inner.lowercased()
            if lower.hasPrefix("genus "), let genus = latinWord(String(inner.dropFirst(6))) { return "genus|\(genus)" }
            if let species = binomial(inner) { return "species|\(species)" }
        }
        // "Larus sp."
        let words = name.split(separator: " ").map(String.init)
        if words.count == 2, ["sp", "sp."].contains(words[1].lowercased()), let genus = latinWord(words[0]) { return "genus|\(genus)" }
        let lower = name.lowercased()
        if let typed = typedBinomial(name) {
            let wanted = "species|\(typed)"
            if known.contains(wanted) { return wanted }
            if let taxon {
                let offered = taxon.candidates.map(\.name) + (taxon.rank == .species ? [taxon.name] : [])
                if offered.contains(where: { binomial($0) == typed }) { return wanted }
            }
        }
        if let taxon {
            for candidate in taxon.candidates where candidate.name.lowercased() == lower || (!candidate.common.isEmpty && candidate.common.lowercased() == lower) {
                if let species = binomial(candidate.name) { return "species|\(species)" }
            }
            if let key = taxon.key, taxon.name.lowercased() == lower || (!taxon.common.isEmpty && taxon.common.lowercased() == lower)
                || (taxon.groupNoun.map { !$0.isEmpty && $0.lowercased() == lower } ?? false) {
                return key
            }
        }
        // Anything else, a Latin name typed alone included ("Ardea herodias" cannot be told from "Great egret"):
        // `resolve` joins it to a species when another sighting gives that name in full.
        return "name|\(lower)"
    }

    /// The same species under two names: a "name|…" key whose words are the Latin or the common name of a species
    /// someone named in full ("Great blue heron (Ardea herodias)") joins that species.
    static func resolve(_ sightings: [WildlifeSighting]) -> [WildlifeSighting] {
        var aliases: [String: String] = [:]
        for sighting in sightings where sighting.key.hasPrefix("species|") || sighting.key.hasPrefix("genus|") {
            let latin = String(sighting.key.drop { $0 != "|" }.dropFirst())
            aliases[latin.lowercased()] = sighting.key
            let name = collapse(sighting.name)
            if let open = name.lastIndex(of: "(") {
                let common = collapse(String(name[..<open])).lowercased()
                if !common.isEmpty { aliases[common] = sighting.key }
            }
        }
        return sightings.map { sighting in
            guard sighting.key.hasPrefix("name|") else { return sighting }
            var resolved = sighting
            let words = String(sighting.key.dropFirst(5))
            if let key = aliases[words] { resolved.key = key }
            return resolved
        }
    }

    // MARK: Ledger

    /// Each taxon's first sighting: the earliest capture date (ties: the smaller entry id), so the answer depends
    /// only on the sightings, not on the order they were named or the device clock.
    static func ledger(_ sightings: [WildlifeSighting]) -> [String: WildlifeFirst] {
        let resolved = resolve(sightings)
        // The name shown: the first sighting's, unless a later one gives the name in full ("Common (Latin)").
        var names: [String: String] = [:]
        for sighting in resolved.sorted(by: { earlier($0, than: $1) }) {
            let current = names[sighting.key]
            if current == nil || (current?.contains("(") == false && sighting.name.contains("(")) {
                names[sighting.key] = collapse(sighting.name)
            }
        }
        var result: [String: WildlifeFirst] = [:]
        for sighting in resolved {
            if let current = result[sighting.key], !earlier(sighting, than: current) { continue }
            result[sighting.key] = WildlifeFirst(key: sighting.key, name: names[sighting.key] ?? sighting.name, date: sighting.date,
                                                 entryID: sighting.entryID, burstIDs: sighting.burstIDs, bestFrame: sighting.bestFrame)
        }
        return result
    }

    private static func earlier(_ a: WildlifeSighting, than b: WildlifeSighting) -> Bool {
        a.date != b.date ? a.date < b.date : a.entryID < b.entryID
    }

    private static func earlier(_ a: WildlifeSighting, than b: WildlifeFirst) -> Bool {
        a.date != b.date ? a.date < b.date : a.entryID < b.entryID
    }

    // MARK: From the log

    /// The sighting an entry stands for: only when the person named a species and did not mark it not an animal.
    static func sighting(_ entry: WildlifeEntry, note: WildlifeNote?, known: Set<String> = []) -> WildlifeSighting? {
        guard let note, !note.notAnimal, let name = note.namedSpecies, !entry.id.isEmpty else { return nil }
        return WildlifeSighting(entryID: entry.id, key: key(named: name, taxon: WildlifeLog.clearestTaxon(entry, note: note), known: known),
                                name: name, date: entry.date, burstIDs: entry.bursts.map(\.id), bestFrame: entry.bestFrame)
    }

    /// The file brought in line with the entries shown and the person's notes: named entries recorded, names taken
    /// away removed. Entries outside the dates shown are left as they are.
    static func reconcile(_ file: WildlifeLifeListFile, entries: [WildlifeEntry], notes: [String: WildlifeNote]) -> WildlifeLifeListFile {
        var file = file
        let known = Set(file.ledger.keys)
        var recording: [WildlifeSighting] = []
        var removing: [String] = []
        for entry in entries {
            if let wanted = sighting(entry, note: notes[entry.id], known: known) {
                if file.sighting(for: entry.id) != wanted { recording.append(wanted) }
            } else if file.sighting(for: entry.id) != nil {
                removing.append(entry.id)
            }
        }
        file.apply(recording: recording, removing: removing)
        return file
    }

    /// The same for one entry whose note changed (the entry may be the only one known).
    static func updating(_ file: WildlifeLifeListFile, entry: WildlifeEntry, note: WildlifeNote?) -> WildlifeLifeListFile {
        var file = file
        if let wanted = sighting(entry, note: note, known: Set(file.ledger.keys)) {
            if file.sighting(for: entry.id) != wanted { file.record(wanted) }
        } else {
            file.remove(entryID: entry.id)
        }
        return file
    }

    // MARK: The list

    /// The life list, newest first sighting first. With `dates` ([start, end)), only taxa named in those dates, the
    /// outings counted in them, and `firstInDates` saying whether the first sighting was in them.
    static func rows(_ file: WildlifeLifeListFile, dates: Range<Date>? = nil, calendar: Calendar = .current) -> [WildlifeLifeRow] {
        let resolved = resolve(file.allSightings)
        var days: [String: Set<Date>] = [:]
        for sighting in resolved where dates?.contains(sighting.date) ?? true {
            days[sighting.key, default: []].insert(calendar.startOfDay(for: sighting.date))
        }
        return file.ledger.values.compactMap { first -> WildlifeLifeRow? in
            guard let outings = days[first.key]?.count, outings > 0 else { return nil }
            return WildlifeLifeRow(key: first.key, name: first.name, firstSeen: first.date, firstEntryID: first.entryID,
                                   bestFrame: first.bestFrame, outings: outings, countsAsSpecies: first.countsAsSpecies,
                                   firstInDates: dates?.contains(first.date) ?? true)
        }
        .sorted { $0.firstSeen != $1.firstSeen ? $0.firstSeen > $1.firstSeen : $0.name < $1.name }
    }

    /// "48 species" (a genus alone is not counted); "1 species".
    static func speciesLine(_ rows: [WildlifeLifeRow]) -> String {
        let count = rows.filter(\.countsAsSpecies).count
        return "\(count.formatted()) species"
    }

    /// Species whose first sighting is one of these entries ("2 new species" in the log).
    static func newSpecies(in entries: [WildlifeEntry], ledger: [String: WildlifeFirst]) -> [WildlifeFirst] {
        let ids = Set(entries.map(\.id))
        return ledger.values.filter { $0.countsAsSpecies && ids.contains($0.entryID) }.sorted { $0.date < $1.date }
    }

    /// "2 new species"; nil for none.
    static func newSpeciesLine(_ count: Int) -> String? {
        count <= 0 ? nil : "\(count.formatted()) new species"
    }

    /// The badge text an entry carries; nil when it is not a species' first sighting.
    static func badge(entryID: String, ledger: [String: WildlifeFirst]) -> String? {
        ledger.values.contains { $0.countsAsSpecies && $0.entryID == entryID } ? firstSightingBadge : nil
    }

    static let firstSightingBadge = "First sighting"

    /// For the Cull screens (Burst Review, Cull): the species a burst is the first sighting of, or nil. Pure; pass
    /// `WildlifeLifeListStore.load()`'s `ledger`.
    static func firstSighting(burstID: String, ledger: [String: WildlifeFirst]) -> WildlifeFirst? {
        ledger.values.filter { $0.countsAsSpecies && $0.burstIDs.contains(burstID) }.min { $0.date < $1.date }
    }

    /// The model's estimates in these entries for taxa nobody named yet (anywhere), most seen first: "Probable".
    static func probable(_ entries: [WildlifeEntry], notes: [String: WildlifeNote], file: WildlifeLifeListFile)
        -> [(name: String, count: Int)] {
        let named = Set(file.ledger.keys)
        var aliases = Set<String>()
        for first in file.ledger.values {
            let name = collapse(first.name)
            aliases.insert(name.lowercased())
            if let open = name.lastIndex(of: "(") { aliases.insert(collapse(String(name[..<open])).lowercased()) }
        }
        var counts: [String: Int] = [:]
        for entry in entries {
            let note = notes[entry.id]
            if note?.notAnimal == true || note?.namedSpecies != nil { continue }
            guard let taxon = WildlifeLog.clearestTaxon(entry, note: note), let key = taxon.key, let name = taxon.summaryName else { continue }
            if named.contains(key) || aliases.contains(name.lowercased()) || (!taxon.common.isEmpty && aliases.contains(taxon.common.lowercased())) { continue }
            counts[name, default: 0] += 1
        }
        return counts.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }.map { (name: $0.key, count: $0.value) }
    }

    // MARK: Words

    private static func collapse(_ text: String) -> String {
        text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    /// "ardea HERODIAS" → "Ardea herodias"; nil unless two or three words of letters (a trinomial keeps its species).
    static func binomial(_ text: String) -> String? {
        let words = collapse(text).split(separator: " ").map(String.init)
        guard (2...3).contains(words.count), words.allSatisfy({ !$0.isEmpty && $0.allSatisfy { $0.isLetter || $0 == "-" } }) else { return nil }
        guard let genus = latinWord(words[0]) else { return nil }
        return "\(genus) \(words[1].lowercased())"
    }

    /// "Ardea herodias" or "Pachyptila novae-hollandiae" exactly as a Latin name is written (capitalised genus,
    /// lowercase species, nothing else); nil for anything else, "great egret" and "ARDEA HERODIAS" included.
    static func typedBinomial(_ text: String) -> String? {
        let words = collapse(text).split(separator: " ").map(String.init)
        guard words.count == 2, let genus = words.first, let species = words.last,
              let head = genus.first, head.isUppercase, genus.count >= 2,
              genus.dropFirst().allSatisfy({ $0.isLetter && $0.isLowercase }),
              species.count >= 2, species.first?.isLetter == true,
              species.allSatisfy({ ($0.isLetter && $0.isLowercase) || $0 == "-" }) else { return nil }
        return "\(genus) \(species)"
    }

    /// "LARUS" → "Larus"; nil unless one word of letters.
    static func latinWord(_ text: String) -> String? {
        let word = collapse(text)
        guard !word.isEmpty, !word.contains(" "), word.allSatisfy(\.isLetter) else { return nil }
        return word.prefix(1).uppercased() + word.dropFirst().lowercased()
    }
}

/// The ledger on this device (Application Support, beside the Wildlife Log's notes). Reads and writes run on its
/// own queue, never the main thread, one at a time and in order.
final class WildlifeLifeListStore: @unchecked Sendable {
    static let shared = WildlifeLifeListStore()
    let url: URL
    private let queue = DispatchQueue(label: "WildlifeLifeListStore", qos: .utility)

    init(directory: URL? = nil) {
        let base = directory ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        url = base.appendingPathComponent("WildlifeLifeList.json")
    }

    func load() async -> WildlifeLifeListFile {
        await withCheckedContinuation { continuation in
            queue.async { continuation.resume(returning: self.read()) }
        }
    }

    func save(_ file: WildlifeLifeListFile) {
        queue.async { self.write(file) }
    }

    /// Waits until earlier saves are written (tests).
    func flush() async {
        await withCheckedContinuation { continuation in queue.async { continuation.resume() } }
    }

    private func read() -> WildlifeLifeListFile {
        guard let data = try? Data(contentsOf: url), !data.isEmpty else { return WildlifeLifeListFile() }
        if let file = try? JSONDecoder.lifeList.decode(WildlifeLifeListFile.self, from: data) { return file }
        // Not readable at all: kept aside once so the next save does not lose it.
        let aside = url.deletingPathExtension().appendingPathExtension("unreadable.json")
        if !FileManager.default.fileExists(atPath: aside.path) { try? data.write(to: aside, options: .atomic) }
        return WildlifeLifeListFile()
    }

    private func write(_ file: WildlifeLifeListFile) {
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let data = try? JSONEncoder.lifeList.encode(file) { try? data.write(to: url, options: .atomic) }
    }
}

private extension JSONEncoder {
    static var lifeList: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        encoder.outputFormatting = [.sortedKeys]
        return encoder
    }
}

private extension JSONDecoder {
    static var lifeList: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        return decoder
    }
}
