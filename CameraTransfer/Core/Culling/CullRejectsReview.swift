import Foundation

/// "Rejects: last look" before rejects are moved, put in an album or deleted: every reject, the ones
/// most likely rejected by mistake first, each with the reason it is near the top. Pure, so the order
/// can be tested; rescuing is the ordinary Keep decision.
enum CullRejectsReview {
    struct Candidate: Equatable, Sendable {
        var id: CullContentID
        var captureDate: Date?
        var suggestion: CullSuggestion?
        /// Sharpness relative to the sharpest frame of its burst (0...1).
        var relativeSharpness: Double?
        var sharpnessRank: Int?
        var burstCount: Int = 1
        /// Every frame of its burst is rejected: nothing is kept from that moment.
        var wholeBurstRejected = false
        var eye: EyeState?
        /// Faces smiling with eyes open.
        var smilingEyesOpen = 0
        var isFavorite = false
    }

    struct Entry: Equatable, Sendable {
        var id: CullContentID
        var score: Double
        /// Up to two short reasons ("Suggested best of its burst").
        var reasons: [String]
    }

    static func score(_ candidate: Candidate) -> Entry {
        var score = 0.0
        var reasons: [(Double, String)] = []
        func add(_ value: Double, _ reason: String?) {
            score += value
            if let reason, value > 0 { reasons.append((value, reason)) }
        }
        if candidate.isFavorite { add(3, "Marked Favorite") }
        switch candidate.suggestion {
        case .best?: add(3, "Suggested best of its burst")
        case .keep?: add(2, "Suggested keep")
        case .nearDuplicate?: add(0.5, nil)
        case .soft?, .unusable?: add(-1, nil)
        case .stackExtra?: add(0, nil)
        case .pending?, .failed?, nil: add(0.5, nil)
        }
        if let sharp = candidate.relativeSharpness {
            add(min(1, max(0, sharp)), nil)
        }
        if candidate.sharpnessRank == 1 && candidate.burstCount > 1 { add(1, "Sharpest of its burst") }
        if candidate.wholeBurstRejected && candidate.burstCount > 1 { add(1.5, "Nothing kept from this burst") }
        switch candidate.eye {
        case .open?: add(0.5, "Eyes open")
        case .closed?: add(-0.5, nil)
        default: break
        }
        if candidate.smilingEyesOpen > 0 { add(0.5, "Smiling, eyes open") }
        let top = reasons.sorted { $0.0 > $1.0 }.prefix(2).map(\.1)
        return Entry(id: candidate.id, score: score, reasons: Array(top))
    }

    /// Most likely mistakes first; equal scores in capture order.
    static func order(_ candidates: [Candidate]) -> [Entry] {
        let dates = Dictionary(candidates.map { ($0.id, $0.captureDate) }, uniquingKeysWith: { first, _ in first })
        return candidates.map(score).sorted { a, b in
            if a.score != b.score { return a.score > b.score }
            switch (dates[a.id] ?? nil, dates[b.id] ?? nil) {
            case let (l?, r?) where l != r: return l < r
            default: return a.id < b.id
            }
        }
    }
}
