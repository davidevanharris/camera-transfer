import Foundation

// Runs the rules over a profile, orders the tips, and leaves out the ones you dismissed (until their
// numbers change a lot). Pure apart from `LearnFeedbackStore`'s file.

/// "Got it" or "Not useful" on a tip, with the numbers it showed then.
struct LearnFeedback: Codable, Equatable, Sendable {
    enum Verdict: String, Codable, Sendable {
        case gotIt, notUseful
    }

    var verdict: Verdict
    var metric: Double
    var sample: Int
    var date: Date

    /// Whether `tip` now differs enough from what was dismissed to show again.
    func allowsReturn(of tip: LearnTip) -> Bool {
        let change = abs(tip.metric - metric)
        switch verdict {
        case .gotIt: return change >= max(0.15, metric * 0.5)
        case .notUseful: return change >= max(0.3, metric)
        }
    }
}

/// The tips one profile gives, ordered.
struct LearnTipSet: Equatable, Sendable {
    /// Every tip that is not dismissed, most useful first.
    var tips: [LearnTip]
    /// Tips hidden by "Got it" or "Not useful".
    var dismissed: [LearnTip]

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
    static func evaluate(_ profile: LearnProfile, rules: [LearnRule] = LearnRules.all,
                         feedback: [String: LearnFeedback] = [:]) -> LearnTipSet {
        var shown: [LearnTip] = []
        var hidden: [LearnTip] = []
        for camera in profile.cameras {
            for tip in tips(for: camera, rules: rules) {
                if let given = feedback[tip.id], !given.allowsReturn(of: tip) {
                    hidden.append(tip)
                } else {
                    shown.append(tip)
                }
            }
        }
        return LearnTipSet(tips: order(shown), dismissed: order(hidden))
    }

    /// The tips one camera's profile gives (each rule whose condition holds on enough photos).
    static func tips(for camera: LearnCameraProfile, rules: [LearnRule] = LearnRules.all) -> [LearnTip] {
        rules.compactMap { rule in
            guard rule.applies(to: camera.camera.family), let measure = rule.measure(camera),
                  measure.sample >= rule.minSample else { return nil }
            return LearnTip(ruleID: rule.id, camera: camera.camera, topic: rule.topic, kind: rule.kind,
                            title: rule.title, finding: measure.finding,
                            basis: LearnText.basis(measure.sample, camera: camera.camera),
                            why: rule.why(camera), tryThis: rule.tryThis(camera),
                            manualSearch: rule.manual(camera.camera.family), evidence: measure.evidence,
                            chart: measure.chart, examples: measure.examples.map { camera.examples($0) } ?? [],
                            sampleSize: measure.sample, metric: measure.metric,
                            strength: min(1, max(0, measure.strength)))
        }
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
