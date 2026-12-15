import Foundation

/// "This week's family photos": the best photos with people from the last 7 days, spread over the
/// week (one per burst, a few per day, not two from the same minutes), ready for the Shared Album share
/// sheet. Only face detection is used (how many faces, smiles, eyes open, how flattering); nobody is
/// recognised or named.
enum CullWeeklyPicks {
    struct Candidate: Equatable, Sendable {
        var id: CullContentID
        var captureDate: Date?
        var burstID: CullContentID?
        var faces: Int
        var smilingEyesOpen: Int
        /// "Most flattering" mean over the faces (0...1, `CullPeopleScoring`).
        var flattering: Double
        var suggestion: CullSuggestion?
        var decision: CullDecision = .undecided
        var isFavorite = false
    }

    struct Rules: Equatable, Sendable {
        var days = 7
        var limit = 12
        var perDay = 3
        /// Two picks are at least this far apart (seconds).
        var minimumGap: TimeInterval = 15 * 60
    }

    static func quality(_ candidate: Candidate) -> Double {
        var value = candidate.flattering * 2
        if candidate.faces > 0 {
            value += Double(candidate.smilingEyesOpen) / Double(candidate.faces)
        }
        if candidate.isFavorite { value += 1.5 }
        if candidate.decision == .keep { value += 0.5 }
        if candidate.suggestion == .best { value += 0.5 }
        if candidate.suggestion == .soft || candidate.suggestion == .unusable { value -= 1 }
        return value
    }

    /// The picks, in capture order.
    static func select(_ candidates: [Candidate], now: Date, rules: Rules = Rules(),
                       calendar: Calendar = .current) -> [CullContentID] {
        let start = now.addingTimeInterval(-Double(rules.days) * 86_400)
        let eligible = candidates.filter { candidate in
            guard let date = candidate.captureDate, date >= start, date <= now else { return false }
            return candidate.faces > 0 && candidate.decision != .reject
        }
        let ranked = eligible.sorted { a, b in
            let qa = quality(a), qb = quality(b)
            if qa != qb { return qa > qb }
            return a.id < b.id
        }
        var chosen: [Candidate] = []
        var bursts = Set<CullContentID>()
        var perDay: [DateComponents: Int] = [:]
        for candidate in ranked {
            guard chosen.count < rules.limit, let date = candidate.captureDate else { continue }
            if let burst = candidate.burstID, bursts.contains(burst) { continue }
            let day = calendar.dateComponents([.year, .month, .day], from: date)
            if perDay[day, default: 0] >= rules.perDay { continue }
            if chosen.contains(where: { abs(($0.captureDate ?? .distantPast).timeIntervalSince(date)) < rules.minimumGap }) { continue }
            chosen.append(candidate)
            if let burst = candidate.burstID { bursts.insert(burst) }
            perDay[day, default: 0] += 1
        }
        return chosen.sorted { ($0.captureDate ?? .distantPast) < ($1.captureDate ?? .distantPast) }.map(\.id)
    }
}
