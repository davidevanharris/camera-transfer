import Foundation

// Cull: the burst list grouped by species (one choice in the list's Show chooser). Only offered when species
// identification is in use and at least two different names are present. Each burst's name is the one Best Photos
// uses (`BestSpeciesVariety.key`: the species, else the genus, else the family); groups are in name order, bursts
// within a group by time; bursts with no name come last in the order they had. Pure and unit-tested; nothing here
// runs the model.

enum CullSpeciesOrder {
    /// The chooser entry.
    static let choiceTitle = "Group by species"
    /// The header over bursts with no species named.
    static let unnamedTitle = "No species named"

    /// One burst as the order needs it.
    struct Item: Hashable, Sendable {
        var id: CullContentID
        var key: BestSpeciesKey?
        /// The header words for its key ("Great blue heron", "Gull (genus Larus)").
        var name: String?
        var time: Date?
    }

    /// One header and the bursts under it.
    struct Section: Hashable, Sendable, Identifiable {
        var title: String
        var ids: [CullContentID]
        var id: String { ids.first?.rawValue ?? title }
    }

    /// Offered only with identification in use and two or more different names among the bursts.
    static func isOffered(speciesInUse: Bool, keys: [BestSpeciesKey?]) -> Bool {
        speciesInUse && Set(keys.compactMap { $0 }).count >= 2
    }

    /// The groups in order: named groups by their header (then rank and Latin name, so the order is stable), each by
    /// time (undated last, then the order given); then the bursts with no name, in the order given.
    static func sections(_ items: [Item]) -> [Section] {
        var groups: [BestSpeciesKey: [(index: Int, item: Item)]] = [:]
        var unnamed: [CullContentID] = []
        for (index, item) in items.enumerated() {
            if let key = item.key { groups[key, default: []].append((index, item)) } else { unnamed.append(item.id) }
        }
        let named = groups.map { key, members -> (key: BestSpeciesKey, title: String, members: [(index: Int, item: Item)]) in
            let title = members.lazy.compactMap(\.item.name).first ?? title(for: key)
            return (key, title, members)
        }
        .sorted { a, b in
            let order = a.title.localizedStandardCompare(b.title)
            if order != .orderedSame { return order == .orderedAscending }
            if a.key.rank != b.key.rank { return a.key.rank > b.key.rank }
            return a.key.name < b.key.name
        }
        var result = named.map { group in
            Section(title: group.title, ids: group.members.sorted { a, b in
                switch (a.item.time, b.item.time) {
                case let (x?, y?) where x != y: return x < y
                case (_?, nil): return true
                case (nil, _?): return false
                default: return a.index < b.index
                }
            }.map(\.item.id))
        }
        if !unnamed.isEmpty { result.append(Section(title: unnamedTitle, ids: unnamed)) }
        return result
    }

    /// The bursts in grouped order.
    static func ordered(_ items: [Item]) -> [CullContentID] {
        sections(items).flatMap(\.ids)
    }

    /// The header words for a stored result: the common name of a species (else its Latin name), "Gull (genus
    /// Larus)" or "Genus Larus", "Heron (family Ardeidae)" or "Family Ardeidae". nil when it has no key.
    static func name(_ evidence: SpeciesEvidence?) -> String? {
        guard let key = BestSpeciesVariety.key(evidence) else { return nil }
        if let taxon = WildlifeTaxon(evidence: evidence), let summary = taxon.summaryName { return summary }
        if let noun = evidence?.groupNoun, !noun.isEmpty { return "\(noun.capitalizedFirst) (\(key.rank.noun) \(key.name))" }
        return title(for: key)
    }

    /// "Genus Larus", "Family Ardeidae", or the Latin name of a species.
    static func title(for key: BestSpeciesKey) -> String {
        key.rank == .species ? key.name : "\(key.rank.noun.capitalizedFirst) \(key.name)"
    }
}
