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
        // Every frame missed focus on the subject: say so instead of praising the least soft one.
        if why.allMissedFocus { return MissedFocus.allMissedSentence(noun: why.subjectNoun, burstSize: why.burstSize) }
        if why.noSubjectSearched { return noSubjectSearchedExplanation(why) }
        let words = why.words
        let place: String
        if why.noSubject {
            place = "in the centre of the frame (no subject was found)"
        } else if !why.subjectConfident {
            place = "overall"  // not sure the plant (or object) is the subject: do not name it
        } else {
            place = words.place
        }
        var first: String
        if why.burstSize <= 1 {
            first = "The only frame of this moment"
        } else if why.sharpnessRank == 1 {
            first = "Sharpest \(place) of the \(why.burstSize) frames in this burst"
        } else {
            let percent = CullPercent.of(why.relativeSharpness, rounding: .down)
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
            if why.kind?.cleanestSeparation == true, !why.focusMissed, why.subjectConfident {
                first += ", with the cleanest background blur"
            } else if why.burstSize <= 1 {
                first += ", and nothing in it measured as unusable"
            }
        }
        first += "."

        var second: String?
        if let taste = why.taste, suggestion == .best {
            second = TasteText.reason(taste)
        } else if let found = why.secondLook {
            second = secondLookSentence(found, noun: why.subjectNoun)
        } else if let blur = why.blur, blur.kind != .headSoft, let sentence = blur.sentence {
            second = sentence
        } else if let people = why.people, let sentence = CullPeopleScoring.sentence(people) {
            second = sentence
        } else if let kind = why.kind, let sentence = kindSentence(kind) {
            second = sentence
        } else if why.similarSofter > 0 {
            second = why.similarSofter == 1 ? "One similar frame was slightly softer."
                : "\(why.similarSofter) similar frames were slightly softer."
        } else if why.penalties.contains(.cutOff) {
            second = why.kind?.kind == .plant && why.subjectConfident ? "The \(words.noun ?? "plant") touches the frame edge." : "The subject touches the frame edge."
        } else if why.penalties.contains(.motionBlur) {
            second = "It may show some motion blur."
        } else if suggestion == .keep {
            second = "Kept as a candidate close to the best pick."
        } else if why.penalties.contains(.smallPreview) {
            second = "Judged from a small preview, so check it at 100%."
        }
        return [first, second].compactMap { $0 }.joined(separator: " ")
    }

    /// A burst searched for a small moving subject with nothing found: says so, and that the frames were compared
    /// across the whole frame, without praising the frame as a best pick.
    static func noSubjectSearchedExplanation(_ why: CullWhy) -> String {
        let lead = "No subject was found in this burst, so the frames were compared across the whole frame"
        let first: String
        if why.burstSize <= 1 || why.sharpnessRank == 1 {
            first = lead + ": this is the sharpest of the \(why.burstSize)."
        } else {
            first = lead + ": this one is \(CullPercent.of(why.relativeSharpness, rounding: .down))% as sharp as the sharpest of the \(why.burstSize)."
        }
        return first + " Check it yourself before keeping it."
    }

    /// How a small subject was found on the burst's second look (lower confidence than the frame's own detection).
    static func secondLookSentence(_ source: SecondLook.Source, noun: String) -> String {
        switch source {
        case .tiles:
            return "The \(noun) is small in the frame and was found on a closer look."
        case .motion:
            return "The subject was found by its movement across the burst, so this pick is less certain."
        case .carried:
            return "The subject was not found in this frame itself; its place was taken from the frames around it, so this pick is less certain."
        }
    }

    /// Landscape and architecture: "Level horizon and no clipped sky; the others tilt slightly." Only from
    /// measured facts; nil when nothing was measured.
    static func kindSentence(_ why: CullKindWhy) -> String? {
        switch why.kind {
        case .landscape:
            var parts: [String] = []
            if why.level == true { parts.append("level horizon") }
            if why.skyClean == true { parts.append("no clipped sky") }
            guard !parts.isEmpty else { return nil }
            var text = parts.joined(separator: " and ")
            text = text.prefix(1).uppercased() + text.dropFirst()
            if why.level == true, why.othersMeasured > 0, why.othersTilted == why.othersMeasured {
                text += why.othersMeasured == 1 ? "; the other frame tilts slightly" : "; the others tilt slightly"
            }
            return text + "."
        case .architecture:
            if why.verticalsStraight == true {
                var text = "Straight verticals"
                if why.othersMeasured > 0, why.othersTilted == why.othersMeasured {
                    text += why.othersMeasured == 1 ? "; the other frame leans slightly" : "; the others lean slightly"
                }
                return text + "."
            }
            if why.level == true { return "The building's lines are level." }
            return nil
        default:
            return nil
        }
    }

    /// One or two sentences for a kept frame of a focus stack: that it is a stack and which option applied.
    static func stackExplanation(_ stack: CullStackWhy) -> String {
        if let bracket = CaptureGroupWording.bracketExplanation(stack) { return bracket }
        let set: String
        switch stack.evidence {
        case .metadata: set = "a focus stack of \(stack.count) frames (focus distance steps in the metadata)"
        case .heuristic: set = "what looks like a focus stack of \(stack.count) frames"
        case .manual: set = "a focus stack of \(stack.count) frames (marked by you)"
        case .camera: set = "a focus stack of \(stack.count) frames (recorded by the camera)"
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
            if let bracket = CaptureGroupWording.bracketRejectReason(why.stack) { return bracket }
            let kept = why.stack?.hasResult == false ? "only the best source frame is kept" : "only the stacked result and the best source frame are kept"
            return "Other source frame of a focus stack (\(kept))."
        case .nearDuplicate, .soft:
            break
        }
        if why.focusMissed {
            return MissedFocus.rejectReason(noun: why.subjectNoun)
        }
        if why.penalties.contains(.eyeClosed), why.words.allowsAnatomy {
            return "Eye closed."
        }
        if let people = why.people, let group = people.group, let best = people.bestGroup {
            if let reason = GroupPeopleText.rejectReason(group, best: best) { return reason }
        } else if let people = why.people, people.faces >= 2, people.smilingEyesOpen < people.bestInBurst {
            return "Fewer people smiling with eyes open (\(people.smilingEyesOpen) of \(people.faces); another frame has \(people.bestInBurst))."
        }
        if suggestion == .nearDuplicate {
            let other = why.duplicateOf.flatMap(name)
            // Two items with the same file name are the same shot stored twice in Photos (for example a
            // field JPEG and the RAW + JPEG that replaced it); never call a photo a duplicate of itself.
            if let other, let selfName, other.caseInsensitiveCompare(selfName) == .orderedSame {
                return "Another copy of \(other) is also in this group, so this one is probably a second copy of the same photo."
            }
            if why.sameShot {
                return "Looks like \(other ?? "the pick"), which scored higher."
            }
            let pick = other.map { "of \($0)" } ?? "of the pick"
            return "Near-duplicate \(pick), slightly softer."
        }
        if why.penalties.contains(.noSubject) {
            return "No subject found."
        }
        if let blur = why.blur, blur.kind == .headSoft, let relative = why.relativeToPick, relative < 0.95 {
            let part = blur.headSource == .sharpestPatch || !why.words.allowsAnatomy ? "Sharpest part of the subject" : "Head / eye region"
            return "\(part) softer than the pick (\(CullPercent.of(relative))% of its sharpness)."
        }
        if why.penalties.contains(.motionBlur) {
            return "Possible motion blur."
        }
        if why.penalties.contains(.focusShifted) {
            return "Focus landed on a different spot than in most frames of this burst."
        }
        if why.penalties.contains(.tilted), let tilt = why.kind?.tilt {
            let what = why.kind?.kind == .architecture ? "Verticals lean" : "Horizon tilted"
            return "\(what) by about \(String(format: "%.1f", abs(tilt)))°."
        }
        if why.penalties.contains(.convergingVerticals), let convergence = why.kind?.convergence {
            return "Verticals converge by about \(String(format: "%.1f", convergence))° (camera tilted up or down)."
        }
        if why.penalties.contains(.skyClipped), let sky = why.kind?.skyClipped {
            return "Part of the sky is clipped to white (\(max(1, CullPercent.of(sky)))% of the top third)."
        }
        if let relative = why.relativeToPick, relative < 0.95, why.kind?.kind.isScene == true {
            return "Less sharp across the frame than the pick (\(CullPercent.of(relative))% of its sharpness)."
        }
        if let relative = why.relativeToPick, relative < 0.95 {
            return "Softer than the pick (\(CullPercent.of(relative))% of its sharpness)."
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
