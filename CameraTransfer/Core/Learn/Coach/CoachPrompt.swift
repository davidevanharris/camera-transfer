import Foundation

// What the on-device model is told. The facts are plain lines with the numbers written the way people read
// them; the same lines decide which numbers the model may use (`CoachCheck`). The prompt is kept well under
// the smallest context Apple documents for the on-device model (4,096 tokens), so it never needs the
// larger model in Private Cloud Compute, which this app never uses. Pure.

enum CoachPrompt {
    /// About 1,500 tokens at four characters a token: room for the instructions, the answer and its schema.
    static let maxFactCharacters = 6_000

    static let photoInstructions = """
    You are a friendly, expert photography coach for an experienced wildlife and travel photographer. \
    You give advice about one photo, using only the facts given. Rules: \
    Never state a number that is not written in the facts. \
    Name a camera setting only by copying one line from the "Camera setup" facts; otherwise leave the setting empty. \
    Never guess what the photo shows beyond the facts. Never describe or name a person. \
    Write short, plain sentences in sentence case. Say what to do and why it helps. \
    Give at most three things done well, at most three things to change next time, and one edit to try now.
    """

    static let reviewInstructions = """
    You are a friendly, expert photography coach for an experienced wildlife and travel photographer. \
    You review all of their photos from the counts given, to help them improve their technique. Rules: \
    Never state a number that is not written in the facts. \
    Name a camera setting only by copying one line from the "Camera setup" facts; otherwise leave the setting empty. \
    Each habit to change must come from a "Habit found" fact. Never invent photos, places or people. \
    Write short, plain sentences in sentence case. Say what to do and why it helps. \
    Give at most three strengths, exactly the habits asked for, and a practice plan of up to four steps for the next outing.
    """

    // MARK: One photo

    /// The facts as lines, most important first.
    static func photoFacts(_ facts: PhotoCoachFacts) -> [String] {
        var lines: [String] = []
        if let name = facts.cameraName { lines.append("Camera: \(name)") }
        if let lens = facts.lens, !lens.isEmpty { lines.append("Lens: \(lens)") }
        if let focal = facts.focalLength {
            if let equivalent = facts.equivalentFocal, abs(equivalent - focal) > 1 {
                lines.append("Focal length: \(LearnText.millimetres(focal)) (\(LearnText.millimetres(equivalent)) 35 mm equivalent)")
            } else {
                lines.append("Focal length: \(LearnText.millimetres(focal))")
            }
        }
        if let exposure = facts.exposureTime { lines.append("Shutter speed: \(LearnText.shutter(exposure))") }
        if let f = facts.fNumber { lines.append("Aperture: \(LearnText.fNumber(f))") }
        if let iso = facts.iso { lines.append("ISO: \(iso)") }
        if facts.program != .unknown { lines.append("Exposure mode: \(modeName(facts.program))") }
        if let bias = facts.exposureBias { lines.append("Exposure compensation: \(CoachSuggest.ev(bias))") }
        if let flash = facts.flashFired { lines.append(flash ? "Flash: fired" : "Flash: did not fire") }
        if facts.format != .unknown { lines.append("Saved as: \(formatName(facts.format))") }
        if let drive = facts.driveMode { lines.append("Drive mode: \(drive)") }
        if let focus = facts.focusMode { lines.append("Focus mode: \(focus)") }
        if let burst = facts.burstLength { lines.append(burst > 1 ? "Part of a burst of \(burst) frames" : "A single frame, not a burst") }

        if facts.analysed {
            lines.append("Subject: \(facts.subjectFound ? facts.noun : "no clear subject found")")
            if let area = facts.subjectArea { lines.append("Subject covers \(LearnText.percent(area)) of the frame") }
            if facts.subjectTouchesEdge { lines.append("The subject touches the edge of the frame") }
            if let x = facts.subjectCentreX, let y = facts.subjectCentreY { lines.append("Subject position: \(position(x: x, y: y))") }
            lines.append(facts.motionBlurred ? "Motion blur: yes, the subject is blurred by movement" : "Motion blur: none found")
            if facts.missedFocus {
                lines.append("Focus: missed, something else in the frame is sharper than the subject")
            } else if facts.subjectFound, !facts.isScene {
                lines.append("Focus: on the subject")
            }
            if let ratio = facts.subjectFocusRatio, facts.missedFocus {
                lines.append("Subject detail is \(LearnText.percent(min(ratio, 1))) of the sharpest area elsewhere")
            }
            if let head = facts.headToBody, facts.isCreature { lines.append(head >= 1 ? "The head is the sharpest part of the subject" : "The head is softer than the body") }
            switch facts.eyes {
            case .open: if facts.isCreature { lines.append("Eyes: open") }
            case .closed: lines.append("Eyes: closed")
            case .notFound: break
            }
            if let clipped = facts.clippedHighlights {
                lines.append(clipped > CoachThresholds.clipped
                             ? "Highlights: \(LearnText.percent(clipped)) of the subject is pure white with no detail"
                             : "Highlights: kept")
            }
            if let shadows = facts.clippedShadows, shadows > CoachThresholds.crushedShadows {
                lines.append("Shadows: \(LearnText.percent(shadows)) of the subject is pure black")
            }
            if let tilt = facts.horizonTilt {
                lines.append(abs(tilt) > CoachThresholds.horizonTilt
                             ? "Horizon: tilted \(CoachSuggest.degrees(tilt)) (\(tilt > 0 ? "right side higher" : "left side higher"))"
                             : "Horizon: level")
            }
            if facts.isScene, let lean = facts.verticalTilt, abs(lean) > CoachThresholds.verticalTilt {
                lines.append("Vertical lines lean \(CoachSuggest.degrees(lean))")
            }
            if let occlusion = facts.occlusion, occlusion >= CoachThresholds.modelScore {
                lines.append("Something is in front of part of the subject")
            }
        } else {
            lines.append("This photo has not been analysed by Cull, so sharpness and exposure are not known")
        }

        let findings = PhotoCoachFindings.find(facts)
        if findings.faults.contains(.motionBlur), let shutter = CoachSuggest.shutter(for: facts) {
            lines.append("Suggested shutter speed to freeze it: \(LearnText.shutter(shutter)) or faster")
        }
        if findings.faults.contains(.clippedHighlights) {
            lines.append("Suggested exposure compensation for bright subjects: \(CoachSuggest.ev(CoachSuggest.compensation(for: facts)))")
        }
        for setup in facts.guideSetups {
            lines.append("Camera setup \(setup.heading): " + setup.settings.joined(separator: "; "))
        }
        for tip in facts.cameraTips.prefix(3) where tip.kind != .goingWell {
            lines.append("Pattern across all \(tip.cameraName) photos: \(tip.finding)")
        }
        return trimmed(lines)
    }

    static func photoPrompt(_ facts: PhotoCoachFacts) -> String {
        "Facts about the photo:\n" + photoFacts(facts).map { "- \($0)" }.joined(separator: "\n")
            + "\n\nWrite the advice."
    }

    // MARK: Body of work

    static func reviewFacts(_ facts: BodyOfWorkFacts) -> [String] {
        var lines: [String] = ["Photos read: \(LearnText.count(facts.photosRead))"]
        lines += facts.cameras.flatMap(\.lines)
        if facts.decided >= 20 {
            lines.append("Kept \(LearnText.of(facts.kept, facts.decided)) photos decided in Cull (\(LearnText.percent(LearnCameraProfile.share(facts.kept, facts.decided))))")
        }
        lines += facts.genres.map(\.line)
        lines += facts.metrics.map(\.line)
        lines += facts.trends.map(\.line)
        for habit in facts.habits {
            lines.append("Habit found (\(habit.cameraName)): \(habit.title). \(habit.finding) The app's advice: \(habit.tryThis)")
        }
        for strength in facts.strengths {
            lines.append("Going well (\(strength.cameraName)): \(strength.title). \(strength.finding)")
        }
        if let drill = facts.drill { lines.append("Practice drill (\(drill.cameraName)): \(drill.title). \(drill.steps)") }
        for setup in facts.guideSetups {
            lines.append("Camera setup \(setup.heading): " + setup.settings.joined(separator: "; "))
        }
        if let goal = facts.goal { lines.append(goal) }
        return trimmed(lines)
    }

    static func reviewPrompt(_ facts: BodyOfWorkFacts, habits: Int) -> String {
        "Facts about all the photos:\n" + reviewFacts(facts).map { "- \($0)" }.joined(separator: "\n")
            + "\n\nWrite the review with \(habits == 1 ? "one habit" : habits == 2 ? "two habits" : "three habits") to change."
    }

    // MARK: Helpers

    /// Lines in order until the budget is spent (the least important come last and go first).
    static func trimmed(_ lines: [String], budget: Int = maxFactCharacters) -> [String] {
        var used = 0
        var result: [String] = []
        for line in lines {
            used += line.count + 3
            if used > budget { break }
            result.append(line)
        }
        return result
    }

    static func modeName(_ program: LearnExposureProgram) -> String {
        switch program {
        case .manual: return "manual (M)"
        case .program: return "program (P)"
        case .aperturePriority: return "aperture priority (A)"
        case .shutterPriority: return "shutter priority (S)"
        case .auto: return "automatic"
        case .scene: return "a scene mode"
        case .unknown: return "not recorded"
        }
    }

    static func formatName(_ format: LearnFileFormat) -> String {
        switch format {
        case .jpeg: return "JPEG only"
        case .heif: return "HEIF only"
        case .raw: return "RAW"
        case .rawPlusJPEG: return "RAW and JPEG"
        case .unknown: return "not known"
        }
    }

    /// "centred", "left third, upper half". Words, so no new numbers reach the model.
    static func position(x: Double, y: Double) -> String {
        if abs(x - 0.5) < CoachThresholds.centred, abs(y - 0.5) < CoachThresholds.centred { return "centred" }
        let horizontal = x < 0.42 ? "left" : (x > 0.58 ? "right" : "middle")
        let vertical = y < 0.42 ? "upper part" : (y > 0.58 ? "lower part" : "middle height")
        return "\(horizontal), \(vertical) of the frame"
    }
}
