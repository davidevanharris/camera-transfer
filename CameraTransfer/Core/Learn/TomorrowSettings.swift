import Foundation

// Tomorrow's settings: after a cull is finished (and on the Learn home), one card with the day's most common
// fault in plain words and numbers ("Today 38 of 120 bird frames were blurred by movement, mostly at 1/500 s
// or slower") and ONE matching setup from that camera's guide ("Try the OM-3 “Birds in flight” setup
// tomorrow"). It reads only what the cull already has: the cached analysis (each frame's ranking reasons and
// subject kind), your decisions and the EXIF already read. No new analysis.
//
// It says nothing rather than guess: too few analysed frames gives no card at all, and a fault is named only
// when it is common enough (`Thresholds`). When there were enough frames and nothing was common, the card
// says so ("Nothing stood out today").

enum TomorrowSettings {
    // MARK: Inputs

    /// What a fault is about: decides the words and which setup fits.
    enum Subject: String, Codable, Hashable, Sendable, CaseIterable {
        case bird, animal, person, other

        /// "bird frames", "frames of people".
        var frames: String {
            switch self {
            case .bird: return "bird frames"
            case .animal: return "animal frames"
            case .person: return "frames of people"
            case .other: return "frames"
            }
        }

        /// "the bird", "the person", "the subject".
        var noun: String {
            switch self {
            case .bird: return "the bird"
            case .animal: return "the animal"
            case .person: return "the person"
            case .other: return "the subject"
            }
        }
    }

    /// The faults the card can name, each one measured by the cull's analysis.
    enum Fault: String, Codable, Hashable, Sendable, CaseIterable {
        case motionBlur, missedFocus, clippedHighlights, cutOff, eyesClosed
    }

    /// One analysed frame of the cull, reduced to what the card needs.
    struct Frame: Hashable, Sendable {
        var subject: Subject
        /// Faults the analysis found in this frame (empty: none).
        var faults: Set<Fault>
        /// You kept it: a kept frame's fault does not count (you judged it fine).
        var kept: Bool
        /// EXIF exposure time in seconds, when read.
        var exposureTime: Double?
        /// The camera as the cull shows it ("OM-3", "Sony ILCE-7CR"), nil when unknown.
        var cameraName: String?
        /// When it was taken.
        var captureDate: Date?

        init(subject: Subject, faults: Set<Fault>, kept: Bool = false, exposureTime: Double? = nil,
             cameraName: String? = nil, captureDate: Date? = nil) {
            self.subject = subject
            self.faults = faults
            self.kept = kept
            self.exposureTime = exposureTime
            self.cameraName = cameraName
            self.captureDate = captureDate
        }

        /// The faults that count: none when you kept the frame.
        var countedFaults: Set<Fault> { kept ? [] : faults }
    }

    /// Minimum counts before the card speaks.
    struct Thresholds: Equatable, Sendable {
        /// Analysed frames in the cull before any card (else nothing at all).
        var minFrames = 20
        /// Frames of one subject on one camera before a fault in them can be named.
        var minGroup = 20
        /// Frames with the fault.
        var minCount = 8
        /// Share of that group with the fault.
        var minShare = 0.15
        /// Fault frames with an exposure time before the shutter clause ("mostly at 1/500 s or slower").
        var minShutterSamples = 5
        /// Share of those fault frames at the named speed or slower.
        var shutterShare = 2.0 / 3.0
        /// Share of frames on one day for the card to name that day.
        var sameDayShare = 0.8

        static let standard = Thresholds()
    }

    // MARK: Result

    /// What the card says, kept small enough to save for the Learn home (counts and ids only, no photo details).
    struct Finding: Codable, Equatable, Sendable {
        enum Outcome: String, Codable, Sendable {
            case fault
            case nothingStoodOut
        }

        var outcome: Outcome
        /// The capture day (start of day) when most frames share one; nil for a cull spanning several days.
        var day: Date?
        /// Frames with the fault (fault), or 0.
        var count: Int
        /// Frames of that subject on that camera (fault), or every analysed frame (nothing stood out).
        var total: Int
        var subject: Subject
        var fault: Fault?
        /// The speed most blurred frames were at or slower than, in seconds, snapped to a standard speed.
        var slowShutter: Double?
        /// Names the camera ("OM-3") when the cull had more than one; nil otherwise.
        var cameraLabel: String?
        /// The setup to try, as guide and situation ids (resolved again when shown).
        var guideID: String?
        var situationID: String?
        /// When the card was worked out (the Learn home forgets old ones).
        var madeAt: Date
        /// Identifies this finding for Hide ("2026-12-20|motionBlur|bird|38|120").
        var signature: String {
            let dayKey = day.map { Self.dayKeyFormatter.string(from: $0) } ?? "days"
            return [dayKey, fault?.rawValue ?? outcome.rawValue, subject.rawValue, "\(count)", "\(total)"].joined(separator: "|")
        }

        private static let dayKeyFormatter: DateFormatter = {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.timeZone = TimeZone(identifier: "UTC")
            formatter.dateFormat = "yyyy-MM-dd"
            return formatter
        }()
    }

    // MARK: Tally

    /// One subject on one camera with one fault.
    struct Tally: Equatable, Sendable {
        var camera: String
        var subject: Subject
        var fault: Fault
        var count: Int
        var total: Int
        var share: Double { total > 0 ? Double(count) / Double(total) : 0 }
    }

    /// Counts every fault per camera and subject. Ordered by count, then share, then `Fault` order.
    static func tally(_ frames: [Frame], library: CameraGuideLibrary = .shared) -> [Tally] {
        var totals: [String: Int] = [:]
        var counts: [String: Int] = [:]
        func key(_ camera: String, _ subject: Subject) -> String { camera + "\u{1F}" + subject.rawValue }
        for frame in frames {
            let camera = cameraKey(frame.cameraName, library: library)
            totals[key(camera, frame.subject), default: 0] += 1
            for fault in frame.countedFaults {
                counts[key(camera, frame.subject) + "\u{1F}" + fault.rawValue, default: 0] += 1
            }
        }
        var tallies: [Tally] = []
        for (groupKey, total) in totals {
            let parts = groupKey.components(separatedBy: "\u{1F}")
            guard parts.count == 2, let subject = Subject(rawValue: parts[1]) else { continue }
            for fault in Fault.allCases {
                let count = counts[groupKey + "\u{1F}" + fault.rawValue] ?? 0
                if count > 0 { tallies.append(Tally(camera: parts[0], subject: subject, fault: fault, count: count, total: total)) }
            }
        }
        let order = Fault.allCases
        return tallies.sorted { lhs, rhs in
            if lhs.count != rhs.count { return lhs.count > rhs.count }
            if lhs.share != rhs.share { return lhs.share > rhs.share }
            let l = order.firstIndex(of: lhs.fault) ?? 0
            let r = order.firstIndex(of: rhs.fault) ?? 0
            if l != r { return l < r }
            return (lhs.camera, lhs.subject.rawValue) < (rhs.camera, rhs.subject.rawValue)
        }
    }

    /// True when a tally is common enough to name.
    static func speaks(_ tally: Tally, thresholds: Thresholds = .standard) -> Bool {
        tally.total >= thresholds.minGroup && tally.count >= thresholds.minCount && tally.share >= thresholds.minShare
    }

    /// The finding for a cull, or nil when there were too few analysed frames to say anything.
    static func finding(_ frames: [Frame], library: CameraGuideLibrary = .shared, thresholds: Thresholds = .standard,
                        calendar: Calendar = .current, now: Date = Date()) -> Finding? {
        guard frames.count >= thresholds.minFrames else { return nil }
        let cameras = Set(frames.map { cameraKey($0.cameraName, library: library) })
        guard let top = tally(frames, library: library).first(where: { speaks($0, thresholds: thresholds) }) else {
            return Finding(outcome: .nothingStoodOut, day: day(of: frames, calendar: calendar, thresholds: thresholds),
                           count: 0, total: frames.count, subject: .other, fault: nil, slowShutter: nil,
                           cameraLabel: nil, guideID: nil, situationID: nil, madeAt: now)
        }
        let group = frames.filter { cameraKey($0.cameraName, library: library) == top.camera && $0.subject == top.subject }
        let faulted = group.filter { $0.countedFaults.contains(top.fault) }
        let guide = Self.guide(forCameraName: group.first(where: { $0.cameraName != nil })?.cameraName, library: library)
        let setup = guide.flatMap { Self.setup(for: top.fault, subject: top.subject, in: $0) }
        return Finding(outcome: .fault,
                       day: day(of: group, calendar: calendar, thresholds: thresholds),
                       count: top.count, total: top.total, subject: top.subject, fault: top.fault,
                       slowShutter: top.fault == .motionBlur ? slowShutter(faulted.compactMap(\.exposureTime), thresholds: thresholds) : nil,
                       cameraLabel: cameras.count > 1 ? (guide?.shortName ?? (top.camera == unknownCamera ? nil : top.camera)) : nil,
                       guideID: setup == nil ? nil : guide?.id, situationID: setup?.id, madeAt: now)
    }

    // MARK: Day and shutter

    /// The start of the day most frames were taken on, when at least `sameDayShare` of the dated ones share it.
    static func day(of frames: [Frame], calendar: Calendar, thresholds: Thresholds = .standard) -> Date? {
        let days = frames.compactMap { $0.captureDate.map { calendar.startOfDay(for: $0) } }
        guard !days.isEmpty else { return nil }
        var counts: [Date: Int] = [:]
        for day in days { counts[day, default: 0] += 1 }
        guard let best = counts.max(by: { $0.value == $1.value ? $0.key > $1.key : $0.value < $1.value }),
              Double(best.value) >= thresholds.sameDayShare * Double(days.count) else { return nil }
        return best.key
    }

    /// Standard shutter speeds in seconds, fastest first (third stops from 1/8000 s to 30 s).
    static let standardSpeeds: [Double] = {
        let fractions: [Double] = [8000, 6400, 5000, 4000, 3200, 2500, 2000, 1600, 1250, 1000, 800, 640, 500, 400, 320,
                                   250, 200, 160, 125, 100, 80, 60, 50, 40, 30, 25, 20, 15, 13, 10, 8, 6, 5, 4, 3]
        let seconds: [Double] = [0.4, 0.5, 0.6, 0.8, 1, 1.3, 1.6, 2, 2.5, 3.2, 4, 5, 6, 8, 10, 13, 15, 20, 25, 30]
        return fractions.map { 1 / $0 } + seconds
    }()

    /// The standard speed nearest to `seconds` (compared in stops).
    static func snapped(_ seconds: Double) -> Double {
        guard seconds > 0, seconds.isFinite else { return seconds }
        return standardSpeeds.min { abs(log2($0 / seconds)) < abs(log2($1 / seconds)) } ?? seconds
    }

    /// "1/500 s", "0.5 s", "2 s".
    static func speedText(_ seconds: Double) -> String { LearnText.shutter(seconds) }

    /// The fastest standard speed that most blurred frames were at or slower than; nil with too few samples.
    static func slowShutter(_ times: [Double], thresholds: Thresholds = .standard) -> Double? {
        let valid = times.filter { $0 > 0 && $0.isFinite }.sorted()
        guard valid.count >= thresholds.minShutterSamples else { return nil }
        let needed = Int((thresholds.shutterShare * Double(valid.count)).rounded(.up))
        let index = max(0, min(valid.count - 1, valid.count - needed))
        // Snap down to a standard speed that is not faster than the measured one, so "or slower" stays true.
        let measured = valid[index]
        let near = snapped(measured)
        if near <= measured * 1.0001 { return near }
        return standardSpeeds.last(where: { $0 <= measured * 1.0001 }) ?? near
    }

    // MARK: Cameras, guides and setups

    /// The group key for frames without a camera name (never shown).
    static let unknownCamera = "camera"

    /// Groups frames by guide (so "OM-3" and "OM DIGITAL SOLUTIONS OM-3" are one camera), else by name.
    static func cameraKey(_ name: String?, library: CameraGuideLibrary) -> String {
        if let match = Self.guide(forCameraName: name, library: library) { return match.id }
        let trimmed = (name ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? unknownCamera : trimmed
    }

    /// The guide for a camera name as the cull shows it: the EXIF model ("OM-3"), with the brand in front
    /// ("Sony ILCE-7CR"), or one of the app's own camera names ("Sony A7CR", "OM System OM-5").
    static func guide(forCameraName name: String?, library: CameraGuideLibrary) -> CameraGuide? {
        guard let name = name?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty else { return nil }
        if let guide = library.guide(forModel: name) { return guide }
        let words = name.split(separator: " ")
        for drop in 1..<max(1, words.count) {
            if let guide = library.guide(forModel: words.dropFirst(drop).joined(separator: " ")) { return guide }
        }
        if let camera = CameraModel.allCases.first(where: { $0.displayName.caseInsensitiveCompare(name) == .orderedSame
            || $0.shortName.caseInsensitiveCompare(name) == .orderedSame }) {
            return library.guide(for: camera)
        }
        return nil
    }

    /// Closed eyes are only named for people, and a cut-off subject only when there is a subject.
    static func canName(_ fault: Fault, subject: Subject) -> Bool {
        switch fault {
        case .eyesClosed: return subject == .person
        case .cutOff: return subject != .other
        case .motionBlur, .missedFocus, .clippedHighlights: return true
        }
    }

    /// Learn rule ids that answer a fault, best first, and the genres a setup must be for, preferred first.
    /// A setup for another kind of shooting is never offered ("Mammals" for a bird, "Herons and waders" for a
    /// person, a deliberate long exposure for blur): the card then names no setup.
    static func rules(for fault: Fault, subject: Subject) -> (rules: [String], genres: [Genre]) {
        let people: [Genre] = [.kids, .family, .portrait, .sports]
        let scenes: [Genre] = [.travel, .street, .landscape, .lowLight, .architecture, .general]
        switch (fault, subject) {
        case (.motionBlur, .bird):
            return (["motion.animalShutter", "motion.longLensSlow", "motion.overall"], [.birds])
        case (.motionBlur, .animal):
            return (["motion.longLensSlow", "motion.animalShutter", "motion.overall"], [.wildlife])
        case (.motionBlur, .person):
            return (["motion.fastStillSoft", "motion.peopleIndoor", "motion.handheld"], people)
        case (.motionBlur, .other):
            return (["motion.handheld", "motion.overall"], scenes)
        case (.missedFocus, .bird):
            return (["focus.smallSubjects", "focus.subjectDetection", "focus.missedOverall"], [.birds])
        case (.missedFocus, .animal):
            return (["focus.subjectDetection", "focus.smallSubjects", "focus.missedOverall"], [.wildlife])
        case (.missedFocus, .person):
            return (["focus.subjectDetection", "motion.fastStillSoft"], [.portrait, .kids, .family])
        case (.missedFocus, .other):
            return (["focus.missedOverall", "focus.snapFocus"], scenes)
        case (.clippedHighlights, _):
            let genres: [Genre]
            switch subject {
            case .bird: genres = [.birds]
            case .animal: genres = [.wildlife]
            case .person: genres = [.portrait, .family, .kids, .travel]
            case .other: genres = [.landscape, .travel, .street, .architecture, .general]
            }
            return (["exposure.clippedNoComp", "exposure.clippedDespiteComp", "exposure.patternClipped"], genres)
        case (.cutOff, .bird):
            return (["composition.cutOff"], [.birds])
        case (.cutOff, .animal):
            return (["composition.cutOff"], [.wildlife])
        case (.cutOff, .person):
            return (["composition.cutOff"], people)
        case (.cutOff, .other):
            return (["composition.cutOff"], [])
        case (.eyesClosed, _):
            return (["people.blinks"], [.portrait, .family, .kids])
        }
    }

    /// The one setup in `guide` for a fault: the first rule a setup of a fitting genre lists, in genre order
    /// (any genre when none is named). nil when no such setup exists (no guess).
    static func setup(for fault: Fault, subject: Subject, in guide: CameraGuide) -> CameraGuideSituation? {
        guard canName(fault, subject: subject) else { return nil }
        let wanted = rules(for: fault, subject: subject)
        for rule in wanted.rules {
            let candidates = guide.situations.filter { $0.learnRules.contains(rule) }
            guard !candidates.isEmpty else { continue }
            if wanted.genres.isEmpty { return candidates[0] }
            for genre in wanted.genres {
                if let match = candidates.first(where: { $0.genre == genre }) { return match }
            }
        }
        // No setup is linked to the fault's rules (a guide links each rule to one setup only): a setup for the
        // same kind of shooting whose own settings answer the fault, in genre order.
        guard hasSettingsFallback(fault, subject: subject) else { return nil }
        for genre in wanted.genres {
            if let match = guide.situations.first(where: { $0.genre == genre && settingsAnswer(fault, in: $0) }) { return match }
        }
        return nil
    }

    /// Faults and subjects that may use a setup whose settings answer the fault (`settingsAnswer`) when no
    /// setup is linked to the fault's rules: blurred animals and a subject cut off. Never without a genre for
    /// the subject, so the setup still matches both the fault and the subject.
    static func hasSettingsFallback(_ fault: Fault, subject: Subject) -> Bool {
        switch (fault, subject) {
        case (.motionBlur, .animal): return true
        case (.cutOff, .bird), (.cutOff, .animal), (.cutOff, .person): return true
        default: return false
        }
    }

    /// Words in a focus area setting that mean a wide area, so a moving subject can be framed loosely.
    private static let wideAreaWords: Set<String> = ["all", "large", "wide", "zone", "group"]

    /// Whether a setup's own settings answer a fault: for blur, a shutter speed of 1/1000 s or faster; for a
    /// subject cut off, a wide focus area ("All", "Large", "Wide", "Zone", a target group).
    static func settingsAnswer(_ fault: Fault, in situation: CameraGuideSituation) -> Bool {
        func values(_ names: Set<String>) -> [String] {
            situation.settings.filter { names.contains($0.name.lowercased()) }.map(\.value)
        }
        switch fault {
        case .motionBlur:
            return values(["shutter"]).contains { fastestDenominator($0).map { $0 >= 1000 } ?? false }
        case .cutOff:
            return values(["focus area", "af target"]).contains { value in
                let words = value.lowercased().split(whereSeparator: { !$0.isLetter }).map(String.init)
                return !wideAreaWords.isDisjoint(with: words)
            }
        case .missedFocus, .clippedHighlights, .eyesClosed:
            return false
        }
    }

    /// The largest denominator of a "1/1000 s" speed in a setting value, nil when it names none.
    static func fastestDenominator(_ value: String) -> Int? {
        var best: Int?
        let parts = value.components(separatedBy: "1/")
        for part in parts.dropFirst() {
            let digits = part.prefix(while: \.isNumber)
            if let number = Int(digits), number > 0 { best = max(best ?? 0, number) }
        }
        return best
    }

    /// Setting names worth showing for a fault, in order (the card shows the first three a setup has).
    static func settingNames(for fault: Fault) -> [String] {
        switch fault {
        case .motionBlur: return ["Shutter", "Focus mode", "Subject detection", "Subject recognition", "Stabilisation", "Shake reduction"]
        case .missedFocus: return ["Focus mode", "AF target", "Focus area", "Subject detection", "Subject recognition", "Focus"]
        case .clippedHighlights: return ["Exposure comp", "Metering", "Mode"]
        case .cutOff: return ["Focus area", "AF target", "Drive"]
        case .eyesClosed: return ["Drive", "Subject detection", "Subject recognition", "Shutter"]
        }
    }

    private static let detectionNames: Set<String> = ["subject detection", "subject recognition"]

    /// Up to three settings of a setup for a fault, values shortened for the card.
    static func keySettings(_ situation: CameraGuideSituation, fault: Fault, limit: Int = 3) -> [CameraGuideSetting] {
        var picked: [CameraGuideSetting] = []
        for name in settingNames(for: fault) where picked.count < limit {
            guard let setting = situation.settings.first(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }) else { continue }
            let value = shortValue(setting.value)
            // A detection setting that is off (a camera without that detection) is not a thing to try.
            if detectionNames.contains(setting.name.lowercased()), value.lowercased().contains("off") { continue }
            picked.append(CameraGuideSetting(name: setting.name, value: value))
        }
        return picked
    }

    /// A guide value cut to its first clause: before ";" or " (", and before "," when still long.
    static func shortValue(_ value: String, maxLength: Int = 40) -> String {
        var text = value
        for stop in [";", " ("] {
            if let range = text.range(of: stop) { text = String(text[..<range.lowerBound]) }
        }
        if text.count > maxLength, let range = text.range(of: ",") { text = String(text[..<range.lowerBound]) }
        text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.isEmpty { text = value.trimmingCharacters(in: .whitespacesAndNewlines) }
        if text.count > maxLength { text = String(text.prefix(maxLength - 1)).trimmingCharacters(in: .whitespaces) + "\u{2026}" }
        return text
    }
}

// MARK: - Wording

extension TomorrowSettings {
    /// What the card shows, worded for `now`.
    struct Card: Equatable, Sendable {
        var title: String
        /// "Today 38 of 120 bird frames were blurred by movement, mostly at 1/500 s or slower."
        var headline: String
        /// "Try the OM-3 “Birds in flight” setup tomorrow." nil without a setup.
        var suggestion: String?
        /// The setup's key settings for this fault.
        var settings: [CameraGuideSetting]
        /// "Save it to C2." nil when the setup names no slot.
        var slotNote: String?
        /// The setup to open; nil without one.
        var guideID: String?
        var situationID: String?
        var signature: String

        var hasSetup: Bool { guideID != nil && situationID != nil }
    }

    enum Wording {
        static let tomorrowTitle = "Tomorrow\u{2019}s Settings"
        static let nextTimeTitle = "Settings for Next Time"
        static let openSetup = "Open Setup"
        static let hide = "Hide This Card"

        static func fault(_ fault: Fault, subject: Subject) -> String {
            switch fault {
            case .motionBlur: return "were blurred by movement"
            case .missedFocus: return "missed focus on \(subject.noun)"
            case .clippedHighlights: return "lost detail in the highlights"
            case .cutOff: return "had \(subject.noun) cut off by the frame edge"
            case .eyesClosed: return "caught closed eyes"
            }
        }
    }

    enum When: Equatable, Sendable {
        case today, yesterday, day(String), severalDays

        /// Starts a sentence: "Today", "Yesterday", "On Sat, Dec 20,", "In this cull,".
        var opener: String {
            switch self {
            case .today: return "Today"
            case .yesterday: return "Yesterday"
            case .day(let text): return "On \(text),"
            case .severalDays: return "In this cull,"
            }
        }

        /// Ends a sentence: "today", "yesterday", "on Sat, Dec 20", "in this cull".
        var trailing: String {
            switch self {
            case .today: return "today"
            case .yesterday: return "yesterday"
            case .day(let text): return "on \(text)"
            case .severalDays: return "in this cull"
            }
        }
    }

    static func when(_ day: Date?, now: Date, calendar: Calendar, locale: Locale) -> When {
        guard let day else { return .severalDays }
        let today = calendar.startOfDay(for: now)
        let start = calendar.startOfDay(for: day)
        if start == today { return .today }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: today), start == yesterday { return .yesterday }
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.setLocalizedDateFormatFromTemplate("EEEMMMd")
        return .day(formatter.string(from: start))
    }

    /// The card for a finding, worded for `now`. Its setup is looked up again in `library`.
    static func card(_ finding: Finding, library: CameraGuideLibrary = .shared, now: Date = Date(),
                     calendar: Calendar = .current, locale: Locale = Locale(identifier: "en_US")) -> Card {
        let when = Self.when(finding.day, now: now, calendar: calendar, locale: locale)
        let title = when == .today ? Wording.tomorrowTitle : Wording.nextTimeTitle
        guard finding.outcome == .fault, let fault = finding.fault else {
            return Card(title: title,
                        headline: "Nothing stood out \(when.trailing). No one fault was common enough in your \(LearnText.count(finding.total)) frames to suggest a change.",
                        suggestion: nil, settings: [], slotNote: nil, guideID: nil, situationID: nil,
                        signature: finding.signature)
        }
        var headline = "\(when.opener) \(LearnText.of(finding.count, finding.total)) \(finding.subject.frames)"
        if let camera = finding.cameraLabel { headline += " from the \(camera)" }
        headline += " \(Wording.fault(fault, subject: finding.subject))"
        if let slow = finding.slowShutter { headline += ", mostly at \(speedText(slow)) or slower" }
        headline += "."

        guard let guideID = finding.guideID, let situationID = finding.situationID,
              let guide = library.guide(id: guideID), let situation = guide.situation(situationID) else {
            return Card(title: title, headline: headline, suggestion: nil, settings: [], slotNote: nil,
                        guideID: nil, situationID: nil, signature: finding.signature)
        }
        let time = when == .today ? "tomorrow" : "next time"
        let suggestion = "Try the \(guide.shortName) \u{201C}\(situation.title)\u{201D} setup \(time)."
        let slot = situation.slot.trimmingCharacters(in: .whitespaces)
        return Card(title: title, headline: headline, suggestion: suggestion,
                    settings: keySettings(situation, fault: fault),
                    slotNote: slot.isEmpty ? nil : "Save it to \(slot).",
                    guideID: guide.id, situationID: situation.id, signature: finding.signature)
    }
}

// MARK: - Reading a cull

extension TomorrowSettings {
    /// The subject of a frame: your "Treat as" choice or the burst's kind first, then the frame's own kind, then
    /// the noun the ranking used.
    static func subject(burstKind: SubjectKindEvidence?, frameKind: SubjectKindEvidence?, why: CullWhy?) -> Subject {
        // An unsure burst kind does not hide what the frame's own analysis found.
        if let evidence = [burstKind, frameKind].compactMap({ $0 }).first(where: { $0.kind != .unknown }) {
            switch evidence.kind {
            case .animal: return evidence.noun == "bird" ? .bird : .animal
            case .person: return .person
            default: return .other
            }
        }
        switch why?.subjectNoun {
        case "bird": return .bird
        case "animal": return .animal
        case "person": return .person
        default: return .other
        }
    }

    /// The faults a frame's ranking found. Deliberate blur (sharp head with moving wings, panning, a long
    /// exposure, or blur you marked) is not a fault.
    static func faults(_ rank: FrameRank, subject: Subject) -> Set<Fault> {
        let why = rank.why
        var faults: Set<Fault> = []
        let deliberate: Set<CullBlurKind> = [.partMotion, .panning, .longExposure, .markedByYou]
        if why.penalties.contains(.motionBlur), !(why.blur.map { deliberate.contains($0.kind) } ?? false) {
            faults.insert(.motionBlur)
        }
        if why.focusMissed || why.penalties.contains(.backgroundSharper) { faults.insert(.missedFocus) }
        if why.penalties.contains(.clippedHighlights) || why.penalties.contains(.skyClipped) { faults.insert(.clippedHighlights) }
        if why.penalties.contains(.cutOff), canName(.cutOff, subject: subject) { faults.insert(.cutOff) }
        if why.penalties.contains(.eyeClosed), canName(.eyesClosed, subject: subject) { faults.insert(.eyesClosed) }
        return faults
    }

    /// The analysed frames of a cull: items with a ranking that is not pending or failed.
    /// - Parameters:
    ///   - ranks: every frame's ranking (from each burst).
    ///   - burstKinds: each frame's burst kind (your "Treat as" choice, else detected).
    ///   - frameKinds: each frame's own kind from its cached analysis.
    static func frames(items: [CullItem], ranks: [CullContentID: FrameRank],
                       burstKinds: [CullContentID: SubjectKindEvidence] = [:],
                       frameKinds: [CullContentID: SubjectKindEvidence] = [:],
                       decisions: [CullContentID: CullDecision]) -> [Frame] {
        items.compactMap { item in
            guard let rank = ranks[item.id], rank.suggestion != .pending, rank.suggestion != .failed else { return nil }
            let subject = Self.subject(burstKind: burstKinds[item.id], frameKind: frameKinds[item.id], why: rank.why)
            return Frame(subject: subject, faults: Self.faults(rank, subject: subject), kept: decisions[item.id] == .keep,
                         exposureTime: item.shot?.exposureTime, cameraName: item.cameraName, captureDate: item.captureDate)
        }
    }
}

// MARK: - Saved for the Learn home

/// The latest finding, so the Learn home can show the same card (counts and ids only, no photo details).
struct TomorrowSettingsStore {
    static let key = "learn.tomorrowSettings.latest"
    static let hiddenKey = "learn.tomorrowSettings.hidden"
    /// The Learn home shows a finding this many days after it was made, then forgets it.
    static let keepDays = 7
    let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    /// The saved finding, or nil when there is none, it is older than `keepDays` or it was hidden.
    func latest(now: Date = Date()) -> TomorrowSettings.Finding? {
        guard let data = defaults.data(forKey: Self.key),
              let finding = try? JSONDecoder().decode(TomorrowSettings.Finding.self, from: data),
              !isHidden(finding),
              now.timeIntervalSince(finding.madeAt) <= Double(Self.keepDays) * 86_400 else { return nil }
        return finding
    }

    /// Saves a finding unless it was hidden.
    func save(_ finding: TomorrowSettings.Finding) {
        guard !isHidden(finding), let data = try? JSONEncoder().encode(finding) else { return }
        defaults.set(data, forKey: Self.key)
    }

    /// Hides a finding here and on the Learn home; a later cull with other numbers shows again.
    func hide(signature: String) {
        defaults.set(signature, forKey: Self.hiddenKey)
        if let data = defaults.data(forKey: Self.key),
           let finding = try? JSONDecoder().decode(TomorrowSettings.Finding.self, from: data),
           finding.signature == signature {
            defaults.removeObject(forKey: Self.key)
        }
    }

    func isHidden(_ finding: TomorrowSettings.Finding) -> Bool {
        defaults.string(forKey: Self.hiddenKey) == finding.signature
    }
}
