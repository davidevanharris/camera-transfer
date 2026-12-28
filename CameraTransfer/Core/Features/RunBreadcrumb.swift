import Foundation

// A small local note of what a long job was doing, so a report of "it crashed" can be told apart:
// the app was ended by iOS while in the background, the app closed while in front (a crash or a force
// quit), or the job finished. Stored in UserDefaults on this device only; shown in the import log.

struct RunBreadcrumb: Codable, Equatable, Sendable {
    enum Phase: String, Codable, Sendable {
        case started, running, pausedByIOS, pausedByYou, finished, stoppedByUser, failed
        var isOpen: Bool { self == .started || self == .running }
    }
    enum Scene: String, Codable, Sendable { case foreground, background }

    var kind: String
    var phase: Phase
    var scene: Scene
    var at: Date
    /// "4212 of 11070", or empty.
    var detail: String = ""

    /// What the next launch should say about the previous run, or nil when there is nothing to say.
    func verdict(now: Date) -> String? {
        let ago = RunBreadcrumb.agoText(from: at, to: now)
        let what = RunBreadcrumb.displayName(kind)
        let tail = detail.isEmpty ? "" : " (\(detail))"
        switch phase {
        case .started, .running:
            switch scene {
            case .background:
                return "Last run: \(what) was still running when the app went to the background \(ago), and the app was gone when it was opened again: iOS ended it while it was in the background\(tail). \(RunBreadcrumb.afterEndedSentence(kind))"
            case .foreground:
                return "Last run: \(what) was still running while the app was on screen \(ago), and the app was gone when it was opened again: a crash, or the app was closed from the app switcher\(tail)."
            }
        case .pausedByIOS:
            return "Last run: \(what) was paused by iOS in the background \(ago)\(tail); it continues when the app is open."
        case .finished, .stoppedByUser, .pausedByYou, .failed:
            return nil
        }
    }

    /// What is left after iOS ended the job, by kind: the card and journal only mean something for the
    /// jobs that read a card or a camera.
    static func afterEndedSentence(_ kind: String) -> String {
        switch kind {
        case "importing", "wirelessCatchUp", "rawPairing":
            return "Nothing on the card was changed; the journal continues from the last finished item."
        case "cullingAnalysis", "libraryAnalysis":
            return "The results so far are kept; it goes on from there."
        case "videoExport":
            // EditorExportFiles.removeLeftoverPartials at launch.
            return "The unfinished file was removed when the app opened."
        default:
            return "What was finished so far is kept."
        }
    }

    static func displayName(_ kind: String) -> String {
        switch kind {
        case "importing": return "the import"
        case "cullingAnalysis": return "the photo analysis"
        case "wirelessCatchUp": return "the Wi-Fi catch-up"
        case "rawPairing": return "RAW pairing"
        case "verifiedBackup": return "the backup"
        case "storyEdit": return "the story edit"
        case "videoExport": return "the video export"
        case "libraryAnalysis": return "Library Analysis"
        default: return "a long job"
        }
    }

    /// "4212 of 11070, 640 MB of memory free". Unchanged when iOS does not say how much is free.
    static func withMemory(_ detail: String, availableMB: Double?) -> String {
        guard let availableMB else { return detail }
        return "\(detail), \(Int(availableMB.rounded())) MB of memory free"
    }

    static func agoText(from: Date, to: Date) -> String {
        let seconds = max(0, Int(to.timeIntervalSince(from)))
        if seconds < 90 { return "moments earlier" }
        if seconds < 3600 { return "\(seconds / 60) minutes before" }
        if seconds < 86_400 { return "\(seconds / 3600) hours before" }
        return "\(seconds / 86_400) days before"
    }
}

/// Reads and writes the breadcrumbs, one per running job (kind and instance), so two jobs of one kind
/// never overwrite each other's record. Throttled so a running job writes at most every `minInterval`.
final class RunBreadcrumbStore: @unchecked Sendable {
    static let shared = RunBreadcrumbStore()
    /// The single record earlier versions kept; read once at launch, then removed.
    static let key = "runBreadcrumb.v1"
    static let recordsKey = "runBreadcrumb.v2"

    private let defaults: UserDefaults
    private let lock = NSLock()
    private var lastWrite: [String: Date] = [:]
    var minInterval: TimeInterval = 15

    init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    /// The most recently written record.
    func load() -> RunBreadcrumb? {
        lock.lock(); defer { lock.unlock() }
        return Self.latest(records())
    }

    /// Every record, by job (kind and instance).
    func loadAll() -> [String: RunBreadcrumb] {
        lock.lock(); defer { lock.unlock() }
        return records()
    }

    /// `force` writes at once (a change of phase); otherwise a running update is throttled. `instance`
    /// tells apart jobs of one kind (empty: one job of the kind at a time).
    func write(kind: String, instance: String = "", phase: RunBreadcrumb.Phase, scene: RunBreadcrumb.Scene,
               detail: String = "", now: Date = Date(), force: Bool = true) {
        lock.lock(); defer { lock.unlock() }
        let id = Self.id(kind: kind, instance: instance)
        if !force, let last = lastWrite[id], now.timeIntervalSince(last) < minInterval { return }
        lastWrite[id] = now
        var all = records()
        // Closed records of other jobs have nothing more to say: keep the list to the open jobs.
        all = all.filter { $0.key == id || $0.value.phase.isOpen || $0.value.phase == .pausedByIOS }
        all[id] = RunBreadcrumb(kind: kind, phase: phase, scene: scene, at: now, detail: detail)
        save(all)
    }

    /// The scene changed: keep each open record's phase, update where the app was. Never touches a closed one.
    func sceneChanged(_ scene: RunBreadcrumb.Scene, now: Date = Date()) {
        lock.lock(); defer { lock.unlock() }
        var all = records()
        var changed = false
        for (id, record) in all where record.phase.isOpen || record.phase == .pausedByIOS {
            var updated = record
            updated.scene = scene
            updated.at = now
            all[id] = updated
            changed = true
        }
        if changed { save(all) }
    }

    /// At launch: says what happened to each previous run (once, oldest first), then marks them as reported.
    func reportPreviousRun(now: Date = Date(), log: (String) -> Void) {
        lock.lock()
        var all = records()
        if let data = defaults.data(forKey: Self.key), let old = try? JSONDecoder().decode(RunBreadcrumb.self, from: data) {
            all[Self.id(kind: old.kind, instance: "v1")] = old
            defaults.removeObject(forKey: Self.key)
        }
        lock.unlock()
        var told = false
        for (id, record) in all.sorted(by: { ($0.value.at, $0.key) < ($1.value.at, $1.key) }) {
            guard let text = record.verdict(now: now) else { continue }
            log(text)
            var closed = record
            closed.phase = .failed
            all[id] = closed
            told = true
        }
        lock.lock()
        if told || defaults.data(forKey: Self.recordsKey) == nil { save(all) }
        lock.unlock()
    }

    // MARK: Internals (call with the lock held)

    private static func id(kind: String, instance: String) -> String { "\(kind)|\(instance)" }

    private static func latest(_ records: [String: RunBreadcrumb]) -> RunBreadcrumb? {
        records.max { ($0.value.at, $0.key) < ($1.value.at, $1.key) }?.value
    }

    private func records() -> [String: RunBreadcrumb] {
        guard let data = defaults.data(forKey: Self.recordsKey),
              let all = try? JSONDecoder().decode([String: RunBreadcrumb].self, from: data) else { return [:] }
        return all
    }

    private func save(_ records: [String: RunBreadcrumb]) {
        if let data = try? JSONEncoder().encode(records) { defaults.set(data, forKey: Self.recordsKey) }
    }
}
