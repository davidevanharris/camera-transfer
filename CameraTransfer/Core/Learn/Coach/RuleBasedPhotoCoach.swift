import Foundation

// The app's own coach: the same facts, fixed wording, no language model. Used whenever Apple's on-device
// model cannot run (older devices, Apple Intelligence not ready, iOS before 26), and line by line in place of
// any model line that fails the check. Deterministic and pure.

struct RuleBasedPhotoCoach: PhotoCoach {
    /// Why the rules wrote this (shown under the advice), or nil.
    var note: String?

    init(note: String? = nil) {
        self.note = note
    }

    func advice(for facts: PhotoCoachFacts) async -> PhotoAdvice {
        Self.advice(facts, note: note)
    }

    func review(of facts: BodyOfWorkFacts) async -> BodyOfWorkReview {
        Self.review(facts, note: note)
    }

    // MARK: One photo

    static func advice(_ facts: PhotoCoachFacts, note: String? = nil) -> PhotoAdvice {
        let findings = PhotoCoachFindings.find(facts)
        let doneWell = findings.strengths.prefix(PhotoCoachLimits.doneWell).compactMap { strength($0, facts) }
        let changeNext = findings.faults.prefix(PhotoCoachLimits.changeNext).compactMap { change($0, facts) }
        let advice = PhotoAdvice(doneWell: Array(doneWell), changeNext: Array(changeNext), edit: edit(facts, findings),
                                 authorship: .rules(reason: note))
        return advice
    }

    static func strength(_ finding: PhotoCoachFinding, _ facts: PhotoCoachFacts) -> CoachItem? {
        let noun = facts.noun
        let text: String
        var reason: String?
        switch finding {
        case .sharpSubject:
            text = "The \(noun) is sharp."
            reason = facts.exposureTime.map { "No motion blur at \(LearnText.shutter($0)), and focus landed on the \(noun)." }
                ?? "No motion blur, and focus landed on the \(noun)."
        case .sharpHead:
            text = "The head is the sharpest part."
            reason = "That is where people look first."
        case .eyesOpen:
            text = "The eyes are open."
            reason = "Open eyes make a portrait of a person or an animal feel alive."
        case .cleanExposure:
            text = "The exposure kept detail."
            reason = "No large areas of the subject are pure white or pure black."
        case .levelHorizon:
            text = "The horizon is level."
        case .goodSubjectSize:
            text = "The \(noun) is a good size in the frame."
            reason = facts.subjectArea.map { "It covers \(LearnText.percent($0)) of the frame and is not cut off." }
        case .fastShutter:
            text = "A fast shutter speed froze the movement."
            reason = facts.exposureTime.map { "\(LearnText.shutter($0)) is fast enough for most animals." }
        default:
            return nil
        }
        return CoachItem(text: text, reason: reason, setting: nil, author: .appRules)
    }

    static func change(_ finding: PhotoCoachFinding, _ facts: PhotoCoachFacts) -> CoachItem? {
        let noun = facts.noun
        let setting = guideSetting(for: finding, facts)
        switch finding {
        case .motionBlur:
            let used = facts.exposureTime.map { " at \(LearnText.shutter($0))" } ?? ""
            let faster = CoachSuggest.shutter(for: facts).map { "Use \(LearnText.shutter($0)) or faster." } ?? "Use a faster shutter speed."
            return CoachItem(text: faster,
                             reason: "The \(noun) moved during the exposure\(used). A shorter exposure freezes it; raise ISO to make up the light.",
                             setting: setting, author: .appRules)
        case .missedFocus:
            return CoachItem(text: "Put the focus point on the \(noun).",
                             reason: "Something else in the frame is sharper than the \(noun), so focus landed behind or in front of it. A small focus area or subject detection keeps it on the \(noun).",
                             setting: setting, author: .appRules)
        case .eyesClosed:
            let burst = (facts.burstLength ?? 1) > 1 ? "" : " Take a short burst of a few frames so one has open eyes."
            return CoachItem(text: "Wait for open eyes.", reason: "The eyes were closed in this frame.\(burst)",
                             setting: setting, author: .appRules)
        case .clippedHighlights:
            let ev = CoachSuggest.ev(CoachSuggest.compensation(for: facts))
            let share = facts.clippedHighlights.map { "\(LearnText.percent($0)) of the subject is pure white. " } ?? ""
            return CoachItem(text: "Dial exposure compensation to \(ev) on bright subjects.",
                             reason: "\(share)Lost highlights cannot be brought back, even from RAW. Turn on the highlight warning to see them.",
                             setting: setting, author: .appRules)
        case .crushedShadows:
            let share = facts.clippedShadows.map { "\(LearnText.percent($0)) of the subject is pure black. " } ?? ""
            return CoachItem(text: "Give the shadows a little more light.",
                             reason: "\(share)Shoot RAW, or brighten a little and protect the highlights, so the dark parts keep detail.",
                             setting: setting, author: .appRules)
        case .tiltedHorizon:
            let degrees = facts.horizonTilt.map { " by \(CoachSuggest.degrees($0))" } ?? ""
            return CoachItem(text: "Level the horizon when you shoot.",
                             reason: "It is tilted\(degrees). Turn on the level or grid in the viewfinder.",
                             setting: setting, author: .appRules)
        case .leaningVerticals:
            return CoachItem(text: "Keep the camera upright for buildings.",
                             reason: "Vertical lines lean when the camera tilts up or down. Step back or keep the camera level and crop later.",
                             setting: setting, author: .appRules)
        case .tinySubject:
            let area = facts.subjectArea.map { " It covers only \(LearnText.percent($0)) of the frame." } ?? ""
            return CoachItem(text: "Get closer or zoom in.",
                             reason: "The \(noun) is small.\(area) A larger subject shows more detail and holds focus better.",
                             setting: setting, author: .appRules)
        case .cutOff:
            return CoachItem(text: "Leave space around the \(noun).",
                             reason: "It touches the edge of the frame. Zoom out a little or step back, and crop later if you want it tight.",
                             setting: setting, author: .appRules)
        case .occluded:
            return CoachItem(text: "Move to see the \(noun) clearly.",
                             reason: "Something is in front of part of it. A small step to the side often clears branches or grass.",
                             setting: setting, author: .appRules)
        default:
            return nil
        }
    }

    /// The first guide setting line about the finding's topic, from the setups that answer its rules.
    static func guideSetting(for finding: PhotoCoachFinding, _ facts: PhotoCoachFacts) -> String? {
        let rules = Set(finding.ruleIDs)
        let words: [String]
        switch finding {
        case .motionBlur: words = ["shutter"]
        case .missedFocus, .tinySubject: words = ["af", "focus"]
        case .clippedHighlights, .crushedShadows: words = ["exposure", "compensation", "highlight"]
        case .eyesClosed: words = ["drive", "burst", "sequential"]
        case .tiltedHorizon, .leaningVerticals: words = ["level", "grid"]
        default: words = []
        }
        guard !words.isEmpty else { return nil }
        for setup in facts.guideSetups where !rules.isDisjoint(with: setup.ruleIDs) {
            if let line = setup.settings.first(where: { line in
                let name = line.split(separator: ":").first.map { $0.lowercased() } ?? ""
                return words.contains { name.contains($0) }
            }) {
                return line
            }
        }
        return nil
    }

    static func edit(_ facts: PhotoCoachFacts, _ findings: PhotoCoachFindings) -> CoachItem? {
        guard facts.analysed else { return nil }
        if findings.faults.contains(.tiltedHorizon), let tilt = facts.horizonTilt {
            return CoachItem(text: "Straighten by \(CoachSuggest.degrees(tilt)).",
                             reason: "A level horizon looks deliberate; the crop loses only a little of the edges.", setting: nil, author: .appRules)
        }
        if findings.faults.contains(.clippedHighlights) {
            let raw = facts.format.hasRAW ? "Lower the highlights in the RAW file to bring back what is left." : "Lower the highlights a little; pure white areas will stay white."
            return CoachItem(text: "Pull the highlights down.", reason: raw, setting: nil, author: .appRules)
        }
        if findings.faults.contains(.crushedShadows) {
            return CoachItem(text: "Lift the shadows a little.", reason: "It brings back what detail is left in the dark parts.", setting: nil, author: .appRules)
        }
        if findings.faults.contains(.tinySubject) {
            return CoachItem(text: "Crop closer to the \(facts.noun).", reason: "A tighter crop makes the subject the clear point of the photo.", setting: nil, author: .appRules)
        }
        if let iso = facts.iso, iso >= CoachThresholds.highISO {
            return CoachItem(text: "Apply noise reduction.", reason: "ISO \(iso) adds grain, most visible in smooth areas like sky.", setting: nil, author: .appRules)
        }
        if facts.subjectFound, !facts.isScene, let x = facts.subjectCentreX, let y = facts.subjectCentreY,
           abs(x - 0.5) < CoachThresholds.centred, abs(y - 0.5) < CoachThresholds.centred {
            return CoachItem(text: "Try a crop that moves the \(facts.noun) off centre.",
                             reason: "Leaving space on the side the \(facts.noun) faces often gives a calmer, more natural picture.", setting: nil, author: .appRules)
        }
        return CoachItem(text: "Add a little contrast and check the white balance.",
                         reason: "Small changes like these usually help more than heavy edits.", setting: nil, author: .appRules)
    }

    // MARK: Body of work

    static func review(_ facts: BodyOfWorkFacts, note: String? = nil) -> BodyOfWorkReview {
        var strengths = facts.strengths.prefix(PhotoCoachLimits.strengths).map { tip in
            CoachItem(text: tip.title, reason: tip.finding, setting: nil, author: .appRules)
        }
        if strengths.count < PhotoCoachLimits.strengths {
            for trend in facts.trends where trend.trend == .improving && strengths.count < PhotoCoachLimits.strengths {
                strengths.append(CoachItem(text: "\(trend.title): getting better.",
                                           reason: "\(LearnText.percent(trend.recent)) in the last four weeks, down from \(LearnText.percent(trend.earlier)).",
                                           setting: nil, author: .appRules))
            }
        }
        let habits = facts.habits.prefix(PhotoCoachLimits.habits).map { habit in
            CoachItem(text: habit.title, reason: "\(habit.finding) \(habit.tryThis)",
                      setting: setting(forRule: habit.ruleID, in: facts.guideSetups), author: .appRules)
        }
        var plan: [CoachItem] = []
        if let drill = facts.drill {
            plan.append(CoachItem(text: "Practise: \(drill.title.lowercased()).", reason: drill.steps, setting: nil, author: .appRules))
        }
        if let setup = facts.guideSetups.first {
            let slot = setup.slot.isEmpty ? "" : " and save it to \(setup.slot)"
            plan.append(CoachItem(text: "Before you go, set up \(setup.title.lowercased())\(slot).",
                                  reason: setup.settings.prefix(3).joined(separator: "; "), setting: nil, author: .appRules))
        }
        if let first = facts.habits.first, facts.drill == nil {
            plan.append(CoachItem(text: "On the outing, work on one thing: \(first.title.lowercased()).", reason: first.tryThis,
                                  setting: nil, author: .appRules))
        }
        if !plan.isEmpty {
            plan.append(CoachItem(text: "Afterwards, cull the photos and open Learn again.",
                                  reason: "Learn compares the new photos with your usual numbers, so you can see whether it worked.",
                                  setting: nil, author: .appRules))
        }
        return BodyOfWorkReview(strengths: Array(strengths), habits: Array(habits), practicePlan: Array(plan.prefix(PhotoCoachLimits.practiceSteps)),
                                authorship: .rules(reason: note), basis: facts.basis)
    }

    static func setting(forRule ruleID: String, in setups: [CoachGuideSetup]) -> String? {
        guard let setup = setups.first(where: { $0.ruleIDs.contains(ruleID) }), let line = setup.settings.first else { return nil }
        return setup.slot.isEmpty ? line : "\(line) (saved in \(setup.slot))"
    }
}
