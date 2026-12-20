import Foundation

// A small local note of what a long job was doing, so a report of "it crashed" can be told apart:
// the app was ended by iOS while in the background, the app closed while in front (a crash or a force
// quit), or the job finished. Stored in UserDefaults on this device only; shown in the import log.

struct RunBreadcrumb: Codable, Equatable, Sendable {
    enum Phase: String, Codable, Sendable {
        case started, running, pausedByIOS, finished, stoppedByUser, failed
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
                return "Last run: \(what) was still running when the app went to the background \(ago), and the app was gone when it was opened again: iOS ended it while it was in the background\(tail). Nothing on the card was changed; the journal continues from the last finished item."
            case .foreground:
                return "Last run: \(what) was still running while the app was on screen \(ago), and the app was gone when it was opened again: a crash, or the app was closed from the app switcher\(tail)."
            }
        case .pausedByIOS:
            return "Last run: \(what) was paused by iOS in the background \(ago)\(tail); it continues when the app is open."
        case .finished, .stoppedByUser, .failed:
            return nil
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

/// Reads and writes the breadcrumb. Throttled so a running job writes at most every `minInterval`.
final class RunBreadcrumbStore: @unchecked Sendable {
    static let shared = RunBreadcrumbStore()
    static let key = "runBreadcrumb.v1"

    private let defaults: UserDefaults
    private let lock = NSLock()
    private var lastWrite: Date?
    var minInterval: TimeInterval = 15

    init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    func load() -> RunBreadcrumb? {
        guard let data = defaults.data(forKey: Self.key) else { return nil }
        return try? JSONDecoder().decode(RunBreadcrumb.self, from: data)
    }

    /// `force` writes at once (a change of phase); otherwise a running update is throttled.
    func write(kind: String, phase: RunBreadcrumb.Phase, scene: RunBreadcrumb.Scene, detail: String = "",
               now: Date = Date(), force: Bool = true) {
        lock.lock(); defer { lock.unlock() }
        if !force, let lastWrite, now.timeIntervalSince(lastWrite) < minInterval { return }
        lastWrite = now
        let record = RunBreadcrumb(kind: kind, phase: phase, scene: scene, at: now, detail: detail)
        if let data = try? JSONEncoder().encode(record) { defaults.set(data, forKey: Self.key) }
    }

    /// The scene changed: keep the open record's phase, update where the app was. Never touches a closed one.
    func sceneChanged(_ scene: RunBreadcrumb.Scene, now: Date = Date()) {
        lock.lock(); defer { lock.unlock() }
        guard var record = load(), record.phase.isOpen || record.phase == .pausedByIOS else { return }
        record.scene = scene
        record.at = now
        if let data = try? JSONEncoder().encode(record) { defaults.set(data, forKey: Self.key) }
    }

    /// At launch: says what happened to the previous run (once), then marks it as reported.
    func reportPreviousRun(now: Date = Date(), log: (String) -> Void) {
        lock.lock()
        let record = load()
        lock.unlock()
        guard let record, let text = record.verdict(now: now) else { return }
        log(text)
        var closed = record
        closed.phase = .failed
        lock.lock()
        if let data = try? JSONEncoder().encode(closed) { defaults.set(data, forKey: Self.key) }
        lock.unlock()
    }
}
