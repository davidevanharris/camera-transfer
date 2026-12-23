import Foundation

// Cull with species results (only when identification is on and stored a result; nothing here runs the model):
// which bursts are the only ones of their species or genus in the session, a guard so Accept Suggestions never
// rejects all of such a burst by itself, and narrowing the list to one kind or one species. Pure and unit-tested.

enum RareSighting {
    /// On the burst row and in the review label.
    static let note = "Only photos of this species in this cull"

    /// A species or genus key ("species|Ardea alba"); nil for a family or coarser (too broad to call rare).
    static func key(_ evidence: SpeciesEvidence?) -> String? {
        guard let evidence, let rank = evidence.rank, rank >= .genus, let name = evidence.name, !name.isEmpty else { return nil }
        return "\(rank.noun)|\(name)"
    }

    /// The bursts whose key no other burst of the session has.
    static func lone(_ keys: [CullContentID: String]) -> Set<CullContentID> {
        var counts: [String: Int] = [:]
        for key in keys.values { counts[key, default: 0] += 1 }
        return Set(keys.filter { counts[$0.value] == 1 }.map(\.key))
    }

    /// Accept Suggestions on such a burst: when the suggestions (with the person's own marks) would leave every frame
    /// rejected, the best frame is left undecided instead. Only the suggestion changes; the person can still reject it.
    static func guarded(_ changes: [CullContentID: CullDecision], frameIDs: [CullContentID],
                        decisions: [CullContentID: CullDecision], best: CullContentID) -> [CullContentID: CullDecision] {
        let allRejected = !frameIDs.isEmpty && frameIDs.allSatisfy { (changes[$0] ?? decisions[$0] ?? .undecided) == .reject }
        guard allRejected, changes[best] == .reject else { return changes }
        var kept = changes
        kept[best] = nil
        return kept
    }

    /// Finish: "1 burst you rejected is the only one of its species in this cull." nil for none.
    static func finishLine(count: Int) -> String? {
        guard count > 0 else { return nil }
        return count == 1
            ? "1 burst you rejected is the only one of its species in this cull."
            : "\(count.formatted()) bursts you rejected are the only ones of their species in this cull."
    }
}

/// Narrowing the Cull list inside "Wildlife and plants": one general kind, or one species (or genus).
enum CullWildlifeNarrow: Hashable, Sendable {
    case kind(WildlifeKind)
    /// A key from `RareSighting.key`, with the words to show.
    case species(key: String, name: String)

    /// "Birds", "Great blue heron"
    var title: String {
        switch self {
        case .kind(let kind): return kind.plural
        case .species(_, let name): return name
        }
    }

    /// The choices for a session: each kind present, then each species or genus present (most bursts first, at most
    /// `limit`). `bursts`: per burst its kind (if any) and its species key and words (if any).
    static func choices(_ bursts: [(kind: WildlifeKind?, species: (key: String, name: String)?)], limit: Int = 8) -> [(choice: CullWildlifeNarrow, count: Int)] {
        var kinds: [WildlifeKind: Int] = [:]
        var species: [String: (name: String, count: Int)] = [:]
        for burst in bursts {
            if let kind = burst.kind, kind != .unclear { kinds[kind, default: 0] += 1 }
            if let s = burst.species { species[s.key, default: (s.name, 0)].count += 1 }
        }
        var result: [(choice: CullWildlifeNarrow, count: Int)] = WildlifeKind.allCases.compactMap { kind in
            kinds[kind].map { (choice: .kind(kind), count: $0) }
        }
        let ordered = species.sorted { $0.value.count != $1.value.count ? $0.value.count > $1.value.count : $0.value.name < $1.value.name }
        result += ordered.prefix(limit).map { (choice: .species(key: $0.key, name: $0.value.name), count: $0.value.count) }
        return result
    }

    func matches(kind: WildlifeKind?, speciesKey: String?) -> Bool {
        switch self {
        case .kind(let wanted): return kind == wanted
        case .species(let key, _): return speciesKey == key
        }
    }
}
