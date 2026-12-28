import Foundation

// Learn: your sharp shutter speeds. For each focal-length band (and each lens) a camera was used with, how
// often frames came out sharp (no motion blur in Cull's saved analysis) at each shutter-speed band, and
// your own safe handheld speed: the slowest speed that was still sharp about 80% of the time.
//
// The joint counts (speed band × focal band × subject × stabilisation × sharp/blurred) are kept in the
// camera profile's own `counts`, stored by name with the prefix "ss.", next to the counts the profile
// keeps itself. Nothing is analysed here: the counter reads each shot's EXIF and the Cull signals the
// scanner already looked up. Pure: tests feed it synthetic shots.

/// What a frame showed, as far as Cull's saved analysis says.
enum LearnSharpSpeedSubject: String, CaseIterable, Sendable {
    /// An animal (birds included) was the subject.
    case animal = "an"
    /// Everything else (people, landscapes, still subjects).
    case still = "st"
}

/// Whether stabilisation was on, when the camera wrote it (maker notes).
enum LearnSharpSpeedStabilisation: String, CaseIterable, Sendable {
    case on, off
    case unknown = "na"

    init(_ value: Bool?) {
        switch value {
        case .some(true): self = .on
        case .some(false): self = .off
        case .none: self = .unknown
        }
    }
}

/// The stored keys. Focal: "ss.f.<focal band>.<speed band>.<subject>.<stabilisation>.<a|b>". Lens:
/// "ss.l.<speed band>.<subject>.<a|b>.<lens name>" (the name last, so it may hold dots). "a" counts the
/// analysed frames, "b" the blurred ones among them.
enum LearnSharpSpeedKey {
    static let prefix = "ss."
    static let maxLensNameLength = 60

    static func focal(band: Int, speed: Int, subject: LearnSharpSpeedSubject,
                      stabilisation: LearnSharpSpeedStabilisation, blurred: Bool) -> String {
        "ss.f.\(band).\(speed).\(subject.rawValue).\(stabilisation.rawValue).\(blurred ? "b" : "a")"
    }

    static func lens(_ name: String, speed: Int, subject: LearnSharpSpeedSubject, blurred: Bool) -> String {
        "ss.l.\(speed).\(subject.rawValue).\(blurred ? "b" : "a").\(name)"
    }

    /// A lens name fit for a key: control and format characters dropped, runs of white space made one
    /// space, trimmed and shortened to `maxLensNameLength` characters; nil when nothing is left. EXIF lens
    /// names are free text written by the camera (or by any app that edited the file).
    static func lensName(_ raw: String?) -> String? {
        guard let raw else { return nil }
        var cleaned = String.UnicodeScalarView()
        var lastWasSpace = true
        for scalar in raw.unicodeScalars.prefix(maxLensNameLength * 8) {
            if CharacterSet.whitespacesAndNewlines.contains(scalar) {
                if !lastWasSpace { cleaned.append(" ") }
                lastWasSpace = true
            } else if CharacterSet.controlCharacters.contains(scalar) || CharacterSet.illegalCharacters.contains(scalar)
                        || scalar.properties.generalCategory == .format {
                continue
            } else {
                cleaned.append(scalar)
                lastWasSpace = false
            }
        }
        let trimmed = String(cleaned).trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return nil }
        let short = String(trimmed.prefix(maxLensNameLength)).trimmingCharacters(in: .whitespaces)
        return short.isEmpty ? nil : short
    }

    enum Parsed: Equatable {
        case focal(band: Int, speed: Int, subject: LearnSharpSpeedSubject, stabilisation: LearnSharpSpeedStabilisation, blurred: Bool)
        case lens(name: String, speed: Int, subject: LearnSharpSpeedSubject, blurred: Bool)
    }

    static func parse(_ key: String) -> Parsed? {
        guard key.hasPrefix(prefix) else { return nil }
        if key.hasPrefix("ss.f.") {
            let parts = key.dropFirst(5).split(separator: ".", omittingEmptySubsequences: false)
            guard parts.count == 5, let band = Int(parts[0]), let speed = Int(parts[1]),
                  let subject = LearnSharpSpeedSubject(rawValue: String(parts[2])),
                  let stabilisation = LearnSharpSpeedStabilisation(rawValue: String(parts[3])),
                  parts[4] == "a" || parts[4] == "b" else { return nil }
            return .focal(band: band, speed: speed, subject: subject, stabilisation: stabilisation, blurred: parts[4] == "b")
        }
        if key.hasPrefix("ss.l.") {
            let parts = key.dropFirst(5).split(separator: ".", maxSplits: 3, omittingEmptySubsequences: false)
            guard parts.count == 4, let speed = Int(parts[0]), let subject = LearnSharpSpeedSubject(rawValue: String(parts[1])),
                  parts[2] == "a" || parts[2] == "b", !parts[3].isEmpty,
                  lensName(String(parts[3])) == String(parts[3]) else { return nil }
            return .lens(name: String(parts[3]), speed: speed, subject: subject, blurred: parts[2] == "b")
        }
        return nil
    }
}

/// Counts shots next to `LearnProfileBuilder` and merges the counts into its profile.
struct LearnSharpSpeedCounter {
    /// Distinct lenses kept per camera (the profile's own cap).
    static let maxLenses = LearnCameraProfile.maxLenses

    private var counts: [String: [String: Int]] = [:]

    init() {}

    /// `stabilisation`: whether stabilisation was on for this shot, when known.
    mutating func add(_ shot: LearnShot, stabilisation: Bool? = nil) {
        let delta = Self.delta(for: shot, stabilisation: stabilisation)
        guard !delta.isEmpty else { return }
        counts[shot.camera.key, default: [:]].merge(delta, uniquingKeysWith: +)
    }

    /// The counts one shot adds. Empty unless Cull analysed it and its shutter speed is written. Pure.
    static func delta(for shot: LearnShot, stabilisation: Bool? = nil) -> [String: Int] {
        guard let cull = shot.cull, let exposure = shot.exposureTime, exposure > 0, exposure.isFinite else { return [:] }
        let speed = LearnBins.index(exposure, edges: LearnBins.shutter)
        let subject: LearnSharpSpeedSubject = cull.animal ? .animal : .still
        var delta: [String: Int] = [:]
        func count(_ key: (Bool) -> String) {
            delta[key(false), default: 0] += 1
            if cull.blurred { delta[key(true), default: 0] += 1 }
        }
        if let focal = shot.equivalentFocal, focal > 0, focal.isFinite {
            let band = LearnBins.index(focal, edges: LearnBins.focal)
            let state = LearnSharpSpeedStabilisation(stabilisation)
            count { LearnSharpSpeedKey.focal(band: band, speed: speed, subject: subject, stabilisation: state, blurred: $0) }
        }
        if let lens = LearnSharpSpeedKey.lensName(shot.lens) {
            count { LearnSharpSpeedKey.lens(lens, speed: speed, subject: subject, blurred: $0) }
        }
        return delta
    }

    /// The counts, per camera key.
    func finish() -> [String: [String: Int]] { counts }

    /// Adds the counts into the matching cameras of `profile` (a camera it lacks is skipped). A lens new to
    /// a camera that already has `maxLenses` lenses is left out.
    func merge(into profile: inout LearnProfile) {
        for index in profile.cameras.indices {
            guard let delta = counts[profile.cameras[index].camera.key] else { continue }
            Self.merge(delta, into: &profile.cameras[index])
        }
    }

    /// Adds one batch's counts into a camera. Lenses the camera already counts keep counting; a new lens
    /// is added only while the camera has fewer than `maxLenses` (lenses the profile itself lists first,
    /// then those with the most photos). Keys that do not parse are dropped.
    static func merge(_ delta: [String: Int], into camera: inout LearnCameraProfile) {
        var lenses = lensNames(in: camera.counts)
        let listed = Set(camera.lenses.keys.compactMap(LearnSharpSpeedKey.lensName))
        var newLenses: [String: Int] = [:]
        for (key, value) in delta {
            if case .lens(let name, _, _, let blurred)? = LearnSharpSpeedKey.parse(key), !lenses.contains(name) {
                newLenses[name, default: 0] += blurred ? 0 : value
            }
        }
        let ranked = newLenses.sorted { a, b in
            let aListed = listed.contains(a.key), bListed = listed.contains(b.key)
            if aListed != bListed { return aListed }
            if a.value != b.value { return a.value > b.value }
            return a.key < b.key
        }
        for (name, _) in ranked where lenses.count < maxLenses { lenses.insert(name) }
        for (key, value) in delta where value > 0 {
            switch LearnSharpSpeedKey.parse(key) {
            case .focal(let band, let speed, _, _, _)?:
                guard isValid(band: band, speed: speed) else { continue }
            case .lens(let name, let speed, _, _)?:
                guard lenses.contains(name), isValid(band: 0, speed: speed) else { continue }
            case nil:
                continue
            }
            camera.counts[key, default: 0] += value
        }
    }

    /// Keeps a profile's "ss." counts bounded after profiles are merged (`LearnProfile.merge` adds counts
    /// without the lens cap): at most `maxLenses` lenses per camera (lenses the profile lists first, then
    /// those with the most photos), and keys that do not parse dropped. At most 8 focal bands × 11 speed
    /// bands × 2 subjects × 3 stabilisation states × 2 = 1,056 focal keys and `maxLenses` × 44 lens keys
    /// per camera remain.
    static func bound(_ profile: inout LearnProfile) {
        for index in profile.cameras.indices { bound(&profile.cameras[index]) }
    }

    static func bound(_ camera: inout LearnCameraProfile) {
        var lensTotals: [String: Int] = [:]
        var drop: [String] = []
        for (key, value) in camera.counts where key.hasPrefix(LearnSharpSpeedKey.prefix) {
            switch LearnSharpSpeedKey.parse(key) {
            case .focal(let band, let speed, _, _, _)?:
                if !isValid(band: band, speed: speed) { drop.append(key) }
            case .lens(let name, let speed, _, let blurred)?:
                if isValid(band: 0, speed: speed) {
                    lensTotals[name, default: 0] += blurred ? 0 : max(0, value)
                } else {
                    drop.append(key)
                }
            case nil:
                drop.append(key)
            }
        }
        if lensTotals.count > maxLenses {
            let listed = Set(camera.lenses.keys.compactMap(LearnSharpSpeedKey.lensName))
            let keep = Set(lensTotals.sorted { a, b in
                let aListed = listed.contains(a.key), bListed = listed.contains(b.key)
                if aListed != bListed { return aListed }
                if a.value != b.value { return a.value > b.value }
                return a.key < b.key
            }.prefix(maxLenses).map(\.key))
            for key in camera.counts.keys {
                if case .lens(let name, _, _, _)? = LearnSharpSpeedKey.parse(key), !keep.contains(name) { drop.append(key) }
            }
        }
        for key in drop { camera.counts[key] = nil }
    }

    private static func lensNames(in counts: [String: Int]) -> Set<String> {
        Set(counts.keys.compactMap { key -> String? in
            if case .lens(let name, _, _, _)? = LearnSharpSpeedKey.parse(key) { return name }
            return nil
        })
    }

    private static func isValid(band: Int, speed: Int) -> Bool {
        band >= 0 && band < LearnBins.focal.count && speed >= 0 && speed < LearnBins.shutter.count
    }
}

// MARK: Report

/// One shutter-speed band of a row.
struct LearnSharpSpeedBand: Equatable, Identifiable, Sendable {
    /// Index into `LearnBins.shutter` (0 is the fastest).
    var index: Int
    var analyzed: Int
    var blurred: Int

    var id: Int { index }
    var sharp: Int { max(0, analyzed - blurred) }
    /// The sharp share, nil without photos.
    var sharpShare: Double? { analyzed > 0 ? Double(sharp) / Double(analyzed) : nil }
    var hasEnough: Bool { analyzed >= LearnSharpSpeeds.minPerBand }
    var passes: Bool { hasEnough && (sharpShare ?? 0) >= LearnSharpSpeeds.sharpShare }
    var label: String { LearnSharpSpeeds.bandLabel(index) }
}

/// The safe handheld speed of a row.
enum LearnSafeSpeed: Equatable, Sendable {
    /// Too few analysed photos to say.
    case notEnoughPhotos(have: Int, need: Int)
    /// Enough photos, but no band was sharp often enough.
    case noneSafe
    /// The slowest band that was still sharp often enough (index into `LearnBins.shutter`).
    case safe(band: Int)
}

/// How the rows are grouped and which frames they count.
struct LearnSharpSpeedFilter: Equatable, Sendable {
    enum Grouping: String, CaseIterable, Sendable { case focal, lens }
    enum Subject: String, CaseIterable, Sendable { case all, animals, still }
    enum Stabilisation: String, CaseIterable, Sendable { case any, on, off }

    var grouping: Grouping = .focal
    var subject: Subject = .all
    /// Focal rows only (lens rows do not keep it).
    var stabilisation: Stabilisation = .any

    func includes(_ subject: LearnSharpSpeedSubject) -> Bool {
        switch self.subject {
        case .all: return true
        case .animals: return subject == .animal
        case .still: return subject == .still
        }
    }

    func includes(_ state: LearnSharpSpeedStabilisation) -> Bool {
        switch stabilisation {
        case .any: return true
        case .on: return state == .on
        case .off: return state == .off
        }
    }
}

/// One focal-length band or lens of one camera.
struct LearnSharpSpeedRow: Equatable, Identifiable, Sendable {
    var id: String
    var title: String
    var subtitle: String?
    /// From the first band with photos to the last, fastest first (bands between them may be empty).
    var bands: [LearnSharpSpeedBand]
    var verdict: LearnSafeSpeed

    var analyzed: Int { bands.reduce(0) { $0 + $1.analyzed } }
    var blurred: Int { bands.reduce(0) { $0 + $1.blurred } }
}

/// One camera's rows, and what its counts can be split by.
struct LearnSharpSpeedCameraReport: Equatable, Identifiable, Sendable {
    var cameraKey: String
    var cameraName: String
    var rows: [LearnSharpSpeedRow]
    /// Analysed frames with a shutter speed (all subjects).
    var analyzed: Int
    var hasAnimals: Bool
    var hasStill: Bool
    var hasLenses: Bool
    /// Stabilisation was written on and off for some frames: worth a split.
    var hasStabilisationSplit: Bool

    var id: String { cameraKey }
}

enum LearnSharpSpeeds {
    /// "Sharp often enough": at least this share without motion blur.
    static let sharpShare = 0.8
    /// Photos a band needs before it can count.
    static let minPerBand = 10
    /// Photos a row needs before it says anything.
    static let minPerRow = 30

    // MARK: Rows

    static func report(_ profile: LearnProfile, filter: LearnSharpSpeedFilter = LearnSharpSpeedFilter()) -> [LearnSharpSpeedCameraReport] {
        profile.sortedCameras.compactMap { report(camera: $0, filter: filter) }
    }

    /// nil when the camera has no counts of this kind.
    static func report(camera: LearnCameraProfile, filter: LearnSharpSpeedFilter) -> LearnSharpSpeedCameraReport? {
        var subjects = Set<LearnSharpSpeedSubject>()
        var states = Set<LearnSharpSpeedStabilisation>()
        var hasLenses = false
        var analyzed = 0
        var lensAnalyzed = 0
        for (key, value) in camera.counts where value > 0 {
            switch LearnSharpSpeedKey.parse(key) {
            case .focal(_, _, let subject, let state, let blurred)?:
                subjects.insert(subject)
                states.insert(state)
                if !blurred { analyzed += value }
            case .lens(_, _, let subject, let blurred)?:
                hasLenses = true
                subjects.insert(subject)
                if !blurred { lensAnalyzed += value }
            case nil:
                continue
            }
        }
        // Frames without a focal length are only in the lens counts.
        analyzed = max(analyzed, lensAnalyzed)
        guard analyzed > 0 else { return nil }
        return LearnSharpSpeedCameraReport(cameraKey: camera.camera.key, cameraName: camera.camera.name,
                                           rows: rows(camera: camera, filter: filter), analyzed: analyzed,
                                           hasAnimals: subjects.contains(.animal), hasStill: subjects.contains(.still),
                                           hasLenses: hasLenses, hasStabilisationSplit: states.contains(.on) && states.contains(.off))
    }

    /// The rows of one camera: focal bands shortest first, or lenses with the most photos first.
    static func rows(camera: LearnCameraProfile, filter: LearnSharpSpeedFilter) -> [LearnSharpSpeedRow] {
        let bandCount = LearnBins.shutter.count
        var groups: [String: (analyzed: [Int], blurred: [Int])] = [:]
        func add(_ group: String, speed: Int, blurred: Bool, value: Int) {
            guard speed >= 0, speed < bandCount else { return }
            var entry = groups[group] ?? (analyzed: Array(repeating: 0, count: bandCount), blurred: Array(repeating: 0, count: bandCount))
            if blurred { entry.blurred[speed] += value } else { entry.analyzed[speed] += value }
            groups[group] = entry
        }
        for (key, value) in camera.counts where value > 0 {
            switch (LearnSharpSpeedKey.parse(key), filter.grouping) {
            case (.focal(let band, let speed, let subject, let state, let blurred)?, .focal):
                guard filter.includes(subject), filter.includes(state), band >= 0, band < LearnBins.focal.count else { continue }
                add(String(band), speed: speed, blurred: blurred, value: value)
            case (.lens(let name, let speed, let subject, let blurred)?, .lens):
                guard filter.includes(subject) else { continue }
                add(name, speed: speed, blurred: blurred, value: value)
            default:
                continue
            }
        }
        var rows: [(order: Int, row: LearnSharpSpeedRow)] = []
        for (group, counts) in groups {
            let all = (0..<bandCount).map { LearnSharpSpeedBand(index: $0, analyzed: counts.analyzed[$0], blurred: min(counts.blurred[$0], counts.analyzed[$0])) }
            guard let first = all.firstIndex(where: { $0.analyzed > 0 }), let last = all.lastIndex(where: { $0.analyzed > 0 }) else { continue }
            let bands = Array(all[first...last])
            let title: String
            let subtitle: String?
            let order: Int
            switch filter.grouping {
            case .focal:
                order = Int(group) ?? 0
                title = LearnBins.focalLabels[order]
                subtitle = "35 mm equivalent"
            case .lens:
                order = -bands.reduce(0) { $0 + $1.analyzed }
                title = group
                subtitle = nil
            }
            rows.append((order: order, row: LearnSharpSpeedRow(id: "\(camera.camera.key)|\(filter.grouping.rawValue)|\(group)", title: title,
                                                   subtitle: subtitle, bands: bands, verdict: safeSpeed(bands))))
        }
        return rows.sorted { ($0.order, $0.row.title) < ($1.order, $1.row.title) }.map(\.row)
    }

    /// The safe handheld speed: starting from the fastest band that is sharp often enough (with enough
    /// photos), the slowest band before one with enough photos falls short. Bands with too few photos
    /// neither extend nor end the run.
    static func safeSpeed(_ bands: [LearnSharpSpeedBand]) -> LearnSafeSpeed {
        let total = bands.reduce(0) { $0 + $1.analyzed }
        let counted = bands.filter(\.hasEnough).sorted { $0.index < $1.index }
        guard total >= minPerRow, !counted.isEmpty else {
            return .notEnoughPhotos(have: total, need: minPerRow)
        }
        var safe: Int?
        for band in counted {
            if band.passes {
                safe = band.index
            } else if safe != nil {
                break
            }
        }
        return safe.map { .safe(band: $0) } ?? .noneSafe
    }

    // MARK: Wording

    /// "1/250" for an exposure time in seconds; "1/2"; "2" for two seconds.
    static func speedText(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds > 0 else { return "?" }
        if seconds >= 1 { return String(format: seconds.rounded() == seconds ? "%.0f" : "%.1f", seconds) }
        return "1/\(Int(saturating: (1 / seconds).rounded()))"
    }

    /// The bar's label: the slow end of the band ("1/250"), or the ends of the range.
    static func bandLabel(_ index: Int) -> String {
        let edges = LearnBins.shutter
        guard index >= 0, index < edges.count else { return "" }
        if index == 0 { return "1/4000 or faster" }
        if index == edges.count - 1 { return "Slower than \(speedText(edges[index - 1])) s" }
        return speedText(edges[index]) + " s"
    }

    /// The row's verdict in one sentence.
    static func verdictText(_ verdict: LearnSafeSpeed) -> String {
        switch verdict {
        case .notEnoughPhotos(let have, let need) where have >= need:
            return "Not enough photos at any one shutter speed yet: each needs \(minPerBand) checked by Cull."
        case .notEnoughPhotos(let have, let need):
            return "Not enough photos yet: \(have) of \(need) checked by Cull."
        case .noneSafe:
            return "No shutter speed here was sharp \(percent(sharpShare)) of the time yet."
        case .safe(let band):
            let edges = LearnBins.shutter
            if band == edges.count - 1 {
                return "Your safe handheld speed: sharp even slower than \(speedText(edges[band - 1])) s."
            }
            return "Your safe handheld speed: \(speedText(edges[band])) s or faster."
        }
    }

    /// "84%" for 0.84.
    static func percent(_ share: Double) -> String { "\(Int((share * 100).rounded()))%" }

    /// The bar's numbers: "42 of 50 sharp (84%)".
    static func bandValue(_ band: LearnSharpSpeedBand) -> String {
        guard let share = band.sharpShare else { return "No photos" }
        return "\(band.sharp) of \(band.analyzed) sharp (\(percent(share)))"
    }

    /// The chart as text, for VoiceOver.
    static func accessibilityText(_ row: LearnSharpSpeedRow) -> String {
        var parts = [row.title + ".", verdictText(row.verdict)]
        for band in row.bands where band.analyzed > 0 {
            let speed = band.label.replacingOccurrences(of: " s", with: " second")
            var text = "\(speed): \(band.sharp) of \(band.analyzed) sharp"
            if let share = band.sharpShare { text += ", \(Int((share * 100).rounded())) percent" }
            if !band.hasEnough { text += ", too few photos to count" }
            parts.append(text + ".")
        }
        return parts.joined(separator: " ")
    }

    /// The Learn home row's subtitle: the safe speed of the focal band with the most photos, when known.
    static func headline(_ profile: LearnProfile) -> String {
        var best: (row: LearnSharpSpeedRow, band: Int)?
        for camera in report(profile) {
            for row in camera.rows {
                guard case .safe(let band) = row.verdict else { continue }
                if row.analyzed > (best?.row.analyzed ?? 0) { best = (row, band) }
            }
        }
        guard let best else { return "How often each shutter speed came out sharp, per lens" }
        let edges = LearnBins.shutter
        let speed = best.band == edges.count - 1 ? "slower than \(speedText(edges[best.band - 1])) s" : "\(speedText(edges[best.band])) s"
        return "Sharp handheld down to \(speed) at \(best.row.title)"
    }
}
