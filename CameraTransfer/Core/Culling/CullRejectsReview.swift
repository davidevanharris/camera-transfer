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
        /// Up to two short reasons, strongest first ("Sharpest frame of its burst").
        var reasons: [String]
        /// One line of detail for the strongest reason.
        var detail: String?
        /// Shown under "Worth a Second Look".
        var worthASecondLook: Bool { !reasons.isEmpty && score >= 2 }
    }

    /// Reasons never mention faces, eyes or smiles (design spec), only what the photo's standing is.
    static func score(_ candidate: Candidate) -> Entry {
        var score = 0.0
        var reasons: [(Double, String, String?)] = []
        func add(_ value: Double, _ reason: String? = nil, _ detail: String? = nil) {
            score += value
            if let reason, value > 0 { reasons.append((value, reason, detail)) }
        }
        if candidate.isFavorite { add(3, "Marked Favorite", "You marked it Favorite.") }
        switch candidate.suggestion {
        case .best?, .keep?: add(candidate.suggestion == .best ? 3 : 2, "Suggested", "The app suggested keeping it.")
        case .nearDuplicate?: add(0.5)
        case .soft?, .unusable?: add(-1)
        case .stackExtra?: add(0)
        case .pending?, .failed?, nil: add(0.5)
        }
        if let sharp = candidate.relativeSharpness {
            add(min(1, max(0, sharp)))
        }
        if candidate.burstCount <= 1 {
            add(1, "Only frame found in this group", "No other frame of this moment was found.")
        } else if candidate.sharpnessRank == 1 {
            add(candidate.wholeBurstRejected ? 2.5 : 1,
                candidate.wholeBurstRejected ? "Appears sharpest of a rejected burst" : "Appears sharpest of its burst",
                candidate.wholeBurstRejected
                    ? "All \(candidate.burstCount.formatted()) frames of its burst are rejected."
                    : (candidate.burstCount == 2 ? "Measured against the other frame." : "Measured against the other \((candidate.burstCount - 1).formatted()) frames."))
        } else if candidate.wholeBurstRejected {
            add(1.5, "Whole burst rejected", "All \(candidate.burstCount.formatted()) frames of its burst.")
        }
        switch candidate.eye {
        case .open?: add(0.5)
        case .closed?: add(-0.5)
        default: break
        }
        if candidate.smilingEyesOpen > 0 { add(0.5) }
        let top = reasons.sorted { $0.0 > $1.0 }.prefix(2)
        return Entry(id: candidate.id, score: score, reasons: top.map(\.1), detail: top.first?.2)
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
