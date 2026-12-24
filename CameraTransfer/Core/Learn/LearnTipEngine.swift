import Foundation

// Runs the rules over a profile, orders the tips, and leaves out the ones you dismissed (for a while, and
// until their numbers change), the ones whose pattern is gone from your recent photos (retired), and any
// beyond a small number at a time. Pure apart from `LearnFeedbackStore`'s file.

/// "Got it" or "Not useful" on a tip, with the numbers it showed then.
struct LearnFeedback: Codable, Equatable, Sendable {
    enum Verdict: String, Codable, Sendable {
        case gotIt, notUseful
    }

    var verdict: Verdict
    var metric: Double
    var sample: Int
    var date: Date

    /// Days a "Got it" keeps a tip away at least, and after which it may return while the pattern is
    /// still there.
    static let gotItQuietDays = 21.0
    static let gotItReturnDays = 120.0
    /// The same for "Not useful".
    static let notUsefulQuietDays = 90.0
    static let notUsefulReturnDays = 365.0

    /// Whether `tip` may show again: never in the quiet days after the answer; then when its number got
    /// clearly worse (for a problem; changed a lot, for other tips), or once a long time has passed and
    /// the pattern is still there.
    func allowsReturn(of tip: LearnTip, now: Date = Date()) -> Bool {
        let days = now.timeIntervalSince(date) / 86_400
        let change = tip.kind == .problem ? tip.metric - metric : abs(tip.metric - metric)
        switch verdict {
        case .gotIt:
            guard days >= Self.gotItQuietDays else { return false }
            return days >= Self.gotItReturnDays || change >= max(0.15, metric * 0.5)
        case .notUseful:
            guard days >= Self.notUsefulQuietDays else { return false }
            return days >= Self.notUsefulReturnDays || change >= max(0.3, metric)
        }
    }
}

/// The tips one profile gives, ordered.
struct LearnTipSet: Equatable, Sendable {
    /// The tips to show, most useful first (at most `LearnTipEngine.maxToWorkOn` to work on and
    /// `maxGoingWell` going well).
    var tips: [LearnTip]
    /// Tips hidden by "Got it" or "Not useful".
    var dismissed: [LearnTip]
    /// Tips whose pattern was in older photos but is gone from the recent ones: improved.
    var retired: [LearnTip] = []
    /// Tips that hold but are not shown now: past the cap, or a weaker variant of a shown tip.
    var held: [LearnTip] = []

    /// "3 things to try next": problems first, then features; never what is going well.
    var next: [LearnTip] { Array(tips.filter { $0.kind != .goingWell }.prefix(3)) }

    var goingWell: [LearnTip] { tips.filter { $0.kind == .goingWell } }

    func tips(in topic: LearnTopic) -> [LearnTip] { tips.filter { $0.topic == topic } }
}

/// One topic of the Skills overview.
struct LearnSkill: Identifiable, Equatable, Sendable {
    var topic: LearnTopic
    var toWorkOn: [LearnTip]
    var goingWell: [LearnTip]

    var id: LearnTopic { topic }

    /// One line under the topic's name.
    var summary: String {
        switch (toWorkOn.count, goingWell.count) {
        case (0, 0): return "Not enough photos to say yet"
        case (0, let good): return good == 1 ? "1 thing going well" : "\(good) things going well"
        case (let work, 0): return work == 1 ? "1 thing to try" : "\(work) things to try"
        case (let work, let good):
            return "\(work == 1 ? "1 thing" : "\(work) things") to try, \(good) going well"
        }
    }
}

enum LearnTipEngine {
    /// Tips to work on shown at once (all cameras), and per camera.
    static let maxToWorkOn = 8
    static let maxPerCamera = 5
    static let maxGoingWell = 4

    static func evaluate(_ profile: LearnProfile, rules: [LearnRule] = LearnRules.all,
                         feedback: [String: LearnFeedback] = [:], now: Date = Date()) -> LearnTipSet {
        var shown: [LearnTip] = []
        var hidden: [LearnTip] = []
        var retired: [LearnTip] = []
        for camera in profile.cameras {
            let judged = judge(camera, rules: rules)
            retired += judged.retired
            for tip in judged.tips {
                if let given = feedback[tip.id], !given.allowsReturn(of: tip, now: now) {
                    hidden.append(tip)
                } else {
                    shown.append(tip)
                }
            }
        }
        let groups = Dictionary(rules.compactMap { rule in rule.group.map { (rule.id, $0) } }, uniquingKeysWith: { a, _ in a })
        let (kept, held) = cap(order(shown), groups: groups)
        return LearnTipSet(tips: kept, dismissed: order(hidden), retired: order(retired), held: held)
    }

    /// The best tip of each group (per camera), then at most `maxPerCamera` per camera to work on,
    /// `maxToWorkOn` in all and `maxGoingWell` going well. `ordered` is already ordered.
    static func cap(_ ordered: [LearnTip], groups: [String: String]) -> (kept: [LearnTip], held: [LearnTip]) {
        var kept: [LearnTip] = []
        var held: [LearnTip] = []
        var seenGroups = Set<String>()
        var perCamera: [String: Int] = [:]
        var work = 0
        var good = 0
        for tip in ordered {
            if let group = groups[tip.ruleID], !seenGroups.insert("\(tip.camera.key)|\(group)").inserted {
                held.append(tip)
                continue
            }
            if tip.kind == .goingWell {
                guard good < maxGoingWell else { held.append(tip); continue }
                good += 1
            } else {
                guard work < maxToWorkOn, perCamera[tip.camera.key, default: 0] < maxPerCamera else { held.append(tip); continue }
                work += 1
                perCamera[tip.camera.key, default: 0] += 1
            }
            kept.append(tip)
        }
        return (kept, held)
    }

    /// The tips one camera's profile gives (each rule whose condition holds on enough photos).
    static func tips(for camera: LearnCameraProfile, rules: [LearnRule] = LearnRules.all) -> [LearnTip] {
        judge(camera, rules: rules).tips
    }

    /// Each rule on one camera. A rule that can be judged on recent photos alone (it has a `sample`) and
    /// has enough of them speaks about those; if its pattern is in older photos but not in the recent
    /// ones, its tip is retired. Otherwise it speaks about every photo read.
    static func judge(_ camera: LearnCameraProfile, rules: [LearnRule] = LearnRules.all) -> (tips: [LearnTip], retired: [LearnTip]) {
        let guideID = LearnRule.guideID(for: camera.camera)
        let recent = camera.recent()
        var tips: [LearnTip] = []
        var retired: [LearnTip] = []
        for rule in rules where rule.applies(to: camera.camera.family) && rule.applies(toGuide: guideID) {
            let full = rule.measure(camera).flatMap { $0.sample >= rule.minSample ? $0 : nil }
            if let sample = rule.sample, let recent, recent.profile.photos < camera.photos,
               sample(recent.profile) >= rule.minSample {
                if let measure = rule.measure(recent.profile), measure.sample >= rule.minSample {
                    var tip = makeTip(rule, measure, profile: recent.profile, since: recent.since)
                    tip.examples = measure.examples.map { camera.examples($0) } ?? []
                    tip.chart = nil
                    tips.append(tip)
                } else if let full {
                    retired.append(makeTip(rule, full, profile: camera, since: nil))
                }
                continue
            }
            if let full { tips.append(makeTip(rule, full, profile: camera, since: nil)) }
        }
        return (tips, retired)
    }

    static func makeTip(_ rule: LearnRule, _ measure: LearnMeasure, profile: LearnCameraProfile, since: Date?) -> LearnTip {
        LearnTip(ruleID: rule.id, camera: profile.camera, topic: rule.topic, kind: rule.kind,
                 title: rule.title, finding: measure.finding,
                 basis: LearnText.basis(measure.sample, camera: profile.camera, since: since),
                 why: rule.why(profile), tryThis: rule.tryThis(profile),
                 manualSearch: rule.manual(profile.camera.family), evidence: measure.evidence,
                 chart: measure.chart, examples: measure.examples.map { profile.examples($0) } ?? [],
                 sampleSize: measure.sample, metric: measure.metric,
                 strength: min(1, max(0, measure.strength)),
                 check: rule.kind == .goingWell ? "" : LearnText.check(rule.check), since: since, setups: rule.setups)
    }

    /// Problems, then features, then what is going well; inside each, the strongest finding on the most
    /// photos first.
    static func order(_ tips: [LearnTip]) -> [LearnTip] {
        func weight(_ kind: LearnTipKind) -> Double {
            switch kind {
            case .problem: return 3
            case .feature: return 2
            case .goingWell: return 0
            }
        }
        func score(_ tip: LearnTip) -> Double {
            weight(tip.kind) + tip.strength + 0.25 * log10(Double(max(tip.sampleSize, 1)))
        }
        return tips.sorted { lhs, rhs in
            let (l, r) = (score(lhs), score(rhs))
            return l != r ? l > r : lhs.id < rhs.id
        }
    }

    static func skills(_ set: LearnTipSet) -> [LearnSkill] {
        LearnTopic.allCases.map { topic in
            let tips = set.tips(in: topic)
            return LearnSkill(topic: topic, toWorkOn: tips.filter { $0.kind != .goingWell },
                              goingWell: tips.filter { $0.kind == .goingWell })
        }
    }
}

/// Remembers "Got it" and "Not useful" (Application Support/Learn/feedback.json).
final class LearnFeedbackStore: @unchecked Sendable {
    static let shared = LearnFeedbackStore()

    let fileURL: URL
    private let lock = NSLock()
    private var cache: [String: LearnFeedback]?

    init(directory: URL? = nil) {
        fileURL = (directory ?? LearnStorage.directory).appendingPathComponent("feedback.json")
    }

    func all() -> [String: LearnFeedback] {
        lock.lock()
        defer { lock.unlock() }
        return loadLocked()
    }

    func record(_ verdict: LearnFeedback.Verdict, for tip: LearnTip, now: Date = Date()) {
        lock.lock()
        defer { lock.unlock() }
        var entries = loadLocked()
        entries[tip.id] = LearnFeedback(verdict: verdict, metric: tip.metric, sample: tip.sampleSize, date: now)
        save(entries)
    }

    func forget(_ tipID: String) {
        lock.lock()
        defer { lock.unlock() }
        var entries = loadLocked()
        entries[tipID] = nil
        save(entries)
    }

    func clear() {
        lock.lock()
        defer { lock.unlock() }
        save([:])
    }

    private func loadLocked() -> [String: LearnFeedback] {
        if let cache { return cache }
        let loaded = (try? Data(contentsOf: fileURL)).flatMap { try? JSONDecoder().decode([String: LearnFeedback].self, from: $0) } ?? [:]
        cache = loaded
        return loaded
    }

    private func save(_ entries: [String: LearnFeedback]) {
        cache = entries
        try? FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONEncoder().encode(entries).write(to: fileURL, options: .atomic)
    }
}

/// Where Learn keeps its files.
enum LearnStorage {
    static var directory: URL {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return support.appendingPathComponent("Learn", isDirectory: true)
    }
}
