import Foundation

// Results sync: how two documents combine. Pure and unit-tested (ResultsMergeTests).
//
// Every section is a map; a key present on either side is present in the result (a merge never deletes),
// and where both sides have a key the result is the greater entry in one fixed total order. Taking the
// greater of a total order is commutative, associative and idempotent, so devices that exchange documents
// in any order, any number of times, end with the same results.
//
// - Marks: the later time wins, whatever the mark. A clear ("undecided": the person set a photo back to
//   undecided, or chose Forget All Decisions) is an entry with its own time like a keep or a reject, so a
//   clear made later beats an older mark and a mark made later beats an older clear. Equal times go by the
//   writer's install ID, then by the mark, so the order is total. Times come from each device's hybrid
//   clock (ResultsDecisionLedger): a mark made after seeing another device's mark or clear is always
//   stamped later than it, even when this device's clock is behind. A mark with no known time (made before
//   the ledger existed) has time 0, the oldest.
// - Analyses: the newer analysis version (algorithm) wins; equal versions compare the saved result itself,
//   then the writer, so both devices keep the same one.
// - Best Photos days: the later run wins; Past culls: the later opening wins (ties as above).
//
// A merge only changes the document. Applying it to this device (ResultsApplier) only adds marks, results,
// days and list rows, and takes back a mark where a later clear arrived: it never deletes a photo, a file
// or a result, or does anything else destructive. A Reject stays a mark until the person finishes a cull on
// this device.
enum ResultsMerge {
    /// The merge of two documents. `device` names the result's writer (defaults to the greater of the two,
    /// so the merge of two documents does not depend on their order).
    static func merge(_ a: ResultsDocument, _ b: ResultsDocument, device: String? = nil) -> ResultsDocument {
        var result = ResultsDocument(device: device ?? max(a.device, b.device))
        result.decisions = mergeMap(a.decisions, b.decisions, wins: decisionWins)
        result.analyses = mergeMap(a.analyses, b.analyses, wins: analysisWins)
        result.bestDays = mergeMap(a.bestDays, b.bestDays, wins: bestDayWins)
        result.sessions = mergeMap(a.sessions, b.sessions, wins: sessionWins)
        return result
    }

    /// Merges any number of documents (empty: an empty document of `device`).
    static func merge(_ documents: [ResultsDocument], device: String) -> ResultsDocument {
        var result = ResultsDocument(device: device)
        for document in documents { result = merge(result, document, device: device) }
        return result
    }

    static func mergeMap<V>(_ a: [String: V], _ b: [String: V], wins: (V, V) -> Bool) -> [String: V] {
        var result = a
        for (key, value) in b {
            if let existing = result[key] {
                result[key] = wins(value, existing) ? value : existing
            } else {
                result[key] = value
            }
        }
        return result
    }

    /// The greater of two entries in the order of `wins` (either when equal).
    static func winner<V>(_ a: V, _ b: V, wins: (V, V) -> Bool) -> V { wins(b, a) ? b : a }

    // MARK: Orders (strict "greater than"; each is total over distinct values)

    static func decisionWins(_ x: ResultsDecisionEntry, over y: ResultsDecisionEntry) -> Bool {
        if x.at != y.at { return x.at > y.at }
        if x.by != y.by { return x.by > y.by }
        // The same time from the same device: a mark wins over a clear. A device whose decisions file could not be
        // read sends its marks' times as clears; by name alone "undecided" sorted last and took the mark back on
        // every device.
        let undecided = CullDecision.undecided.rawValue
        if (x.decision == undecided) != (y.decision == undecided) { return y.decision == undecided }
        return x.decision > y.decision
    }

    static func analysisWins(_ x: ResultsAnalysisEntry, over y: ResultsAnalysisEntry) -> Bool {
        if x.version != y.version { return x.version > y.version }
        if x.json != y.json { return x.json > y.json }
        if x.by != y.by { return x.by > y.by }
        return x.detector > y.detector
    }

    static func bestDayWins(_ x: ResultsBestDayEntry, over y: ResultsBestDayEntry) -> Bool {
        if x.ranAt != y.ranAt { return x.ranAt > y.ranAt }
        if x.by != y.by { return x.by > y.by }
        if x.analysisVersion != y.analysisVersion { return x.analysisVersion > y.analysisVersion }
        if x.photoCount != y.photoCount { return x.photoCount > y.photoCount }
        return x.picks.joined(separator: ",") > y.picks.joined(separator: ",")
    }

    static func sessionWins(_ x: ResultsSessionEntry, over y: ResultsSessionEntry) -> Bool {
        if x.lastOpened != y.lastOpened { return x.lastOpened > y.lastOpened }
        if x.by != y.by { return x.by > y.by }
        return canonical(x) > canonical(y)
    }

    /// A text that differs whenever two session entries differ (the last tie-break).
    static func canonical(_ s: ResultsSessionEntry) -> String {
        [s.kind, s.firstDay, s.lastDay, s.excludeFavorites ? "1" : "0", String(s.photoCount),
         s.burstsToReview.map(String.init) ?? "-", s.analysisComplete ? "1" : "0", String(s.analysisVersion)]
            .joined(separator: "|")
    }

    // MARK: What a merge added

    /// What `incoming` brought that `base` did not have (new keys or entries that won), for the words after
    /// an import ("412 marks and 3 Best Photos days arrived").
    struct Changes: Equatable, Sendable {
        var decisions: Set<String> = []
        var analyses: Set<String> = []
        var bestDays: Set<String> = []
        var sessions: Set<String> = []

        var isEmpty: Bool { decisions.isEmpty && analyses.isEmpty && bestDays.isEmpty && sessions.isEmpty }
    }

    static func changes(from base: ResultsDocument, to merged: ResultsDocument) -> Changes {
        Changes(decisions: changedKeys(base.decisions, merged.decisions),
                analyses: changedKeys(base.analyses, merged.analyses),
                bestDays: changedKeys(base.bestDays, merged.bestDays),
                sessions: changedKeys(base.sessions, merged.sessions))
    }

    private static func changedKeys<V: Equatable>(_ before: [String: V], _ after: [String: V]) -> Set<String> {
        Set(after.compactMap { key, value in before[key] == value ? nil : key })
    }
}
