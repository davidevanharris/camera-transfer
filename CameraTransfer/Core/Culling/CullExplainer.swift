import Foundation

/// Plain-language "why" for a frame, built only from the measured facts in `CullWhy`.
/// Picks and keep candidates get one or two full sentences; other frames get one short reason.
/// An uncertain eye is never described as open or closed.
enum CullExplainer {
    /// The caption to show for a frame, or nil when there is nothing to say yet (analysing, failed).
    static func caption(why: CullWhy,
                        suggestion: CullSuggestion,
                        decision: CullDecision,
                        name: (CullContentID) -> String? = { _ in nil }) -> String? {
        let suggestedKeep = suggestion == .best || suggestion == .keep
        switch decision {
        case .keep where !suggestedKeep:
            return "Picked by you."
        case .reject where suggestedKeep:
            return "Rejected by you."
        default:
            break
        }
        if suggestedKeep { return pickExplanation(why, suggestion: suggestion) }
        return rejectReason(why, suggestion: suggestion, name: name)
    }

    /// One or two sentences for a best pick or keep candidate.
    static func pickExplanation(_ why: CullWhy, suggestion: CullSuggestion) -> String {
        let place = why.noSubject ? "in the centre of the frame (no subject was found)" : "on the subject"
        var first: String
        if why.burstSize <= 1 {
            first = "The only frame of this moment"
        } else if why.sharpnessRank == 1 {
            first = "Sharpest \(place) of the \(why.burstSize) frames in this burst"
        } else {
            let percent = Int((why.relativeSharpness * 100).rounded(.down))
            if percent >= 99 {
                first = "As sharp \(place) as the sharpest of the \(why.burstSize) frames in this burst"
            } else {
                first = "\(percent)% as sharp \(place) as the sharpest of the \(why.burstSize) frames in this burst"
            }
        }
        switch why.eye {
        case .open?:
            if why.sharperWithClosedEye > 0 && why.sharpnessRank > 1 {
                let others = why.sharperWithClosedEye == 1 ? "the sharper frame has its eye closed"
                    : "the \(why.sharperWithClosedEye) sharper frames have the eye closed"
                first += ", chosen because the eye is open while \(others)"
            } else {
                first += ", and the eye is open"
            }
        case .closed?:
            first += ", although the eye looks closed"
        case .uncertain?, nil:
            if why.burstSize <= 1 { first += ", and nothing in it measured as unusable" }
        }
        first += "."

        var second: String?
        if why.similarSofter > 0 {
            second = why.similarSofter == 1 ? "One similar frame was slightly softer."
                : "\(why.similarSofter) similar frames were slightly softer."
        } else if why.penalties.contains(.cutOff) {
            second = "The subject touches the frame edge."
        } else if why.penalties.contains(.motionBlur) {
            second = "It may show some motion blur."
        } else if suggestion == .keep {
            second = "Kept as a candidate close to the best pick."
        } else if why.penalties.contains(.smallPreview) {
            second = "Judged from a small preview, so check it at 100%."
        }
        return [first, second].compactMap { $0 }.joined(separator: " ")
    }

    /// One short reason for a frame that is not suggested as a keeper; nil while analysing.
    static func rejectReason(_ why: CullWhy, suggestion: CullSuggestion, name: (CullContentID) -> String? = { _ in nil }) -> String? {
        switch suggestion {
        case .pending, .failed:
            return nil
        case .best, .keep:
            return nil
        case .unusable:
            return (why.unusable ?? "Unusable") + "."
        case .nearDuplicate, .soft:
            break
        }
        if why.penalties.contains(.eyeClosed) {
            return "Eye closed."
        }
        if suggestion == .nearDuplicate {
            let pick = why.duplicateOf.flatMap(name).map { "of \($0)" } ?? "of the pick"
            return "Near-duplicate \(pick), slightly softer."
        }
        if why.penalties.contains(.noSubject) {
            return "No subject found."
        }
        if why.penalties.contains(.motionBlur) {
            return "Possible motion blur."
        }
        if let relative = why.relativeToPick, relative < 0.95 {
            return "Softer than the pick (\(Int((relative * 100).rounded()))% of its sharpness)."
        }
        if let penalty = why.penalties.first {
            return penalty.text + "."
        }
        return "Scored below the picks."
    }

    /// Sentences in a caption (for tests and layout checks): counts ". " separators plus the final period.
    static func sentenceCount(_ text: String) -> Int {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return 0 }
        return trimmed.components(separatedBy: ". ").count
    }
}
