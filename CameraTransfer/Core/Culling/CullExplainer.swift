import Foundation

/// Plain-language "why" for a frame, built only from the measured facts in `CullWhy`.
/// Picks and keep candidates get one or two full sentences; other frames get one short reason.
/// An uncertain eye is never described as open or closed.
enum CullExplainer {
    /// The caption to show for a frame, or nil when there is nothing to say yet (analysing, failed).
    static func caption(why: CullWhy,
                        suggestion: CullSuggestion,
                        decision: CullDecision,
                        selfName: String? = nil,
                        name: (CullContentID) -> String? = { _ in nil }) -> String? {
        let suggestedKeep = suggestion == .best || suggestion == .keep
        switch decision {
        case .keep where !suggestedKeep:
            return "Kept by you."
        case .reject where suggestedKeep:
            return "Rejected by you."
        default:
            break
        }
        if suggestedKeep { return pickExplanation(why, suggestion: suggestion) }
        return rejectReason(why, suggestion: suggestion, selfName: selfName, name: name)
    }

    /// One or two sentences for a best pick or keep candidate.
    static func pickExplanation(_ why: CullWhy, suggestion: CullSuggestion) -> String {
        if let stack = why.stack { return stackExplanation(stack) }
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
        if let blur = why.blur, blur.kind != .headSoft, let sentence = blur.sentence {
            second = sentence
        } else if let people = why.people, let sentence = CullPeopleScoring.sentence(people) {
            second = sentence
        } else if why.similarSofter > 0 {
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

    /// One or two sentences for a kept frame of a focus stack: that it is a stack and which option applied.
    static func stackExplanation(_ stack: CullStackWhy) -> String {
        let set: String
        switch stack.evidence {
        case .cameraMode: set = "a focus stack of \(stack.count) frames (the camera recorded focus bracketing)"
        case .metadata: set = "a focus stack of \(stack.count) frames (focus distance steps in the metadata)"
        case .heuristic: set = "what looks like a focus stack of \(stack.count) frames"
        case .manual: set = "a focus stack of \(stack.count) frames (marked by you)"
        }
        let first: String
        if stack.isResult {
            first = (stack.resultCertain ? "Stacked result of " : "Probably the stacked result (last and most evenly sharp frame) of ") + set + "."
        } else if stack.isBestSource {
            first = "Best source frame (sharpest on the subject) of " + set + "."
        } else {
            first = "Source frame of " + set + "."
        }
        let second: String
        switch stack.option {
        case .keepAll:
            second = stack.hasResult ? "All source frames and the stacked result are kept." : "All its frames are kept."
        case .resultAndBest:
            second = stack.hasResult ? "Only the stacked result and the best source frame are kept."
                : "No stacked result was found, so only the best source frame is kept."
        }
        return first + " " + second
    }

    /// One short reason for a frame that is not suggested as a keeper; nil while analysing.
    static func rejectReason(_ why: CullWhy, suggestion: CullSuggestion, selfName: String? = nil,
                             name: (CullContentID) -> String? = { _ in nil }) -> String? {
        switch suggestion {
        case .pending, .failed:
            return nil
        case .best, .keep:
            return nil
        case .unusable:
            return (why.unusable ?? "Unusable") + "."
        case .stackExtra:
            let kept = why.stack?.hasResult == false ? "only the best source frame is kept" : "only the stacked result and the best source frame are kept"
            return "Other source frame of a focus stack (\(kept))."
        case .nearDuplicate, .soft:
            break
        }
        if why.penalties.contains(.eyeClosed) {
            return "Eye closed."
        }
        if let people = why.people, people.faces >= 2, people.smilingEyesOpen < people.bestInBurst {
            return "Fewer people smiling with eyes open (\(people.smilingEyesOpen) of \(people.faces); another frame has \(people.bestInBurst))."
        }
        if suggestion == .nearDuplicate {
            let other = why.duplicateOf.flatMap(name)
            // Two items with the same file name are the same shot stored twice in Photos (for example a
            // field JPEG and the RAW + JPEG that replaced it); never call a photo a duplicate of itself.
            if let other, let selfName, other.caseInsensitiveCompare(selfName) == .orderedSame {
                return "Another copy of \(other) is also in this group, so this one is probably a second copy of the same photo."
            }
            let pick = other.map { "of \($0)" } ?? "of the pick"
            return "Near-duplicate \(pick), slightly softer."
        }
        if why.penalties.contains(.noSubject) {
            return "No subject found."
        }
        if let blur = why.blur, blur.kind == .headSoft, let relative = why.relativeToPick, relative < 0.95 {
            let part = blur.headSource == .sharpestPatch ? "Sharpest part of the subject" : "Head / eye region"
            return "\(part) softer than the pick (\(Int((relative * 100).rounded()))% of its sharpness)."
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
