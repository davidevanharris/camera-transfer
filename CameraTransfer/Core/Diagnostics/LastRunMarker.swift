import Foundation

// The "last run" marker: a small file, rewritten at launch, at each change of scene (on screen, behind a
// system screen, in the background), on a memory warning and every half minute, that says what the app
// was doing. The next launch reads it and decides how the previous run ended. Stays on this device.
//
// Why not a "clean exit" flag: iOS almost never tells an app it is ending. An app in the background is
// suspended and later ended without notice, which is normal. So the marker records where the app was
// (scene) and the next launch reads that: last seen in the background means iOS ended it there (normal
// unless a job was running), last seen on screen means it ended unexpectedly.

/// Where the app was when the marker was last written.
enum AppScene: String, Codable, Sendable {
    /// Launched, not yet on screen or in the background.
    case launching
    /// On screen and in use.
    case active
    /// On screen behind a system screen (the app switcher, Control Center, a call).
    case inactive
    case background
}

struct LastRunMarker: Codable, Equatable, Sendable {
    var launchedAt: Date
    var updatedAt: Date
    /// "1.4 (212)".
    var appVersion: String
    /// "18.2".
    var osVersion: String
    /// When the device last started (tells a restart apart). nil when unknown.
    var bootTime: Date?
    var scene: AppScene
    /// The screen in front ("Photo Editor"), when known.
    var screen: String?
    /// Long jobs running (RunBreadcrumb kinds: "importing", "cullingAnalysis", "libraryAnalysis").
    var running: [String] = []
    var availableMemoryMB: Int?
    /// "nominal", "fair", "serious", "critical".
    var thermal: String = "nominal"
    var lowPower: Bool = false
    var lastMemoryWarning: Date?
    /// Set while the screen is not responding (the freeze watchdog), cleared when it responds again.
    var frozenSince: Date?
    /// iOS said the app is ending (willTerminate): rare, but certain when it happens.
    var endedNormally: Bool = false
    /// The launch was in the background (a background task started the app, or it was not in front when first
    /// seen); nil when not known yet.
    var launchedInBackground: Bool?
    /// The background task that launched the app ("overnight analysis"), when one did.
    var launchTask: String?
    /// Address space mapped (MB) at the last check of the analysis gate, when known.
    var mappedMB: Int?
}

/// What is known about this launch, to compare with the marker.
struct LaunchFacts: Equatable, Sendable {
    var appVersion: String
    var osVersion: String
    var bootTime: Date?
    var now: Date
}

/// How the previous run ended, as decided at the next launch.
struct PreviousExit: Equatable, Sendable, Codable {
    enum Kind: String, Codable, Sendable {
        case normal
        case updated
        case restarted
        /// The screen had stopped responding when the app ended.
        case frozen
        /// Ended by iOS while in the background with nothing running: normal.
        case backgroundIdle
        /// Ended by iOS while in the background with a job running.
        case backgroundWhileRunning
        /// Ended while behind the app switcher or a system screen.
        case behindSystemScreen
        /// Ended while on screen without a crash record: memory limit, a hang, or a force quit.
        case foreground
    }

    var kind: Kind
    var endedAround: Date
    var line: String

    /// Unexpected endings are worth a look; normal ones are listed but not counted.
    var isUnexpected: Bool {
        switch kind {
        case .frozen, .backgroundWhileRunning, .behindSystemScreen, .foreground: return true
        case .normal, .updated, .restarted, .backgroundIdle: return false
        }
    }
}

enum PreviousExitDecision {
    /// A restart moves the boot time by more than this; the clock alone can drift by a second or two.
    static let bootTolerance: TimeInterval = 120
    /// A memory warning this close to the end makes "ran out of memory" the likely cause.
    static let memoryWarningWindow: TimeInterval = 90
    static let lowMemoryMB = 150

    /// `openJobs`: long jobs whose breadcrumbs were still open at launch.
    static func decide(previous: LastRunMarker?, openJobs: [String], facts: LaunchFacts) -> PreviousExit? {
        guard let previous else { return nil }
        let at = previous.updatedAt
        let jobs = jobPhrase(Array(Set(previous.running + openJobs)).sorted())
        let context = contextLine(previous)

        if previous.endedNormally {
            return PreviousExit(kind: .normal, endedAround: at, line: "The app was closed normally.")
        }
        if previous.appVersion != facts.appVersion {
            return PreviousExit(kind: .updated, endedAround: at,
                                line: "The app was updated (\(previous.appVersion) to \(facts.appVersion)); iOS closes it to update.")
        }
        if previous.osVersion != facts.osVersion {
            return PreviousExit(kind: .restarted, endedAround: at,
                                line: "iOS was updated (\(previous.osVersion) to \(facts.osVersion)) since the app last ran.")
        }
        if let before = previous.bootTime, let now = facts.bootTime, abs(now.timeIntervalSince(before)) > bootTolerance {
            return PreviousExit(kind: .restarted, endedAround: at, line: "The device restarted since the app last ran.")
        }
        if let since = previous.frozenSince {
            let seconds = max(0, Int(at.timeIntervalSince(since)))
            let what = jobs.map { " while \($0) was running" } ?? ""
            return PreviousExit(kind: .frozen, endedAround: at,
                                line: "The app stopped responding\(what) and was closed\(seconds > 0 ? " after at least \(seconds) s" : ""). iOS closes apps that freeze for too long.\(screenPart(previous))\(context)")
        }
        switch previous.scene {
        case .background:
            if let jobs {
                return PreviousExit(kind: .backgroundWhileRunning, endedAround: at,
                                    line: "The app was closed by iOS while \(jobs) was running in the background.\(context)")
            }
            return PreviousExit(kind: .backgroundIdle, endedAround: at,
                                line: "The app was closed by iOS in the background. This is normal: iOS frees memory for other apps.")
        case .inactive:
            let what = jobs.map { " while \($0) was running" } ?? ""
            return PreviousExit(kind: .behindSystemScreen, endedAround: at,
                                line: "The app was closed\(what) behind the app switcher or a system screen: closed by you, or by iOS.\(context)")
        case .launching where previous.launchedInBackground == true:
            // A launch in the background that never finished starting (iOS gives it ten seconds; a busy device can
            // use them up before any of the app's own work).
            let task = previous.launchTask.map { " for the \($0)" } ?? ""
            return PreviousExit(kind: .backgroundIdle, endedAround: at,
                                line: "The app was closed by iOS while it was starting in the background\(task). This can happen when the device is busy; nothing was lost.\(context)")
        case .active, .launching:
            let what = jobs.map { " while \($0) was running in the foreground" } ?? " in the foreground"
            let cause = likelyOutOfMemory(previous)
                ? "iOS most likely closed it for using too much memory."
                : "A crash, iOS closing it (memory or a freeze), or a close from the app switcher."
            let starting = previous.scene == .launching ? " while it was starting" : ""
            return PreviousExit(kind: .foreground, endedAround: at,
                                line: "The app was closed by iOS\(starting)\(what). \(cause)\(screenPart(previous))\(context)")
        }
    }

    static func likelyOutOfMemory(_ marker: LastRunMarker) -> Bool {
        if let warning = marker.lastMemoryWarning, marker.updatedAt.timeIntervalSince(warning) < memoryWarningWindow { return true }
        if let free = marker.availableMemoryMB, free < lowMemoryMB { return true }
        return false
    }

    /// "40 s", "14 min", "3 h 5 min".
    static func sinceLaunch(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds))
        if total < 90 { return "\(total) s" }
        if total < 3600 { return "\(total / 60) min" }
        return "\(total / 3600) h \(total % 3600 / 60) min"
    }

    /// "the import", "the import and the photo analysis", or nil.
    static func jobPhrase(_ kinds: [String]) -> String? {
        let names = kinds.map { kind -> String in
            kind == "editor" ? "the editor" : RunBreadcrumb.displayName(kind)
        }
        switch names.count {
        case 0: return nil
        case 1: return names[0]
        default: return names.dropLast().joined(separator: ", ") + " and " + names[names.count - 1]
        }
    }

    private static func screenPart(_ marker: LastRunMarker) -> String {
        guard let screen = marker.screen, !screen.isEmpty else { return "" }
        return " Screen: \(screen)."
    }

    /// " Free memory 412 MB, thermal state fair, Low Power Mode on, 14 min after launch."
    static func contextLine(_ marker: LastRunMarker) -> String {
        var parts: [String] = []
        if let free = marker.availableMemoryMB { parts.append("free memory \(free) MB") }
        parts.append("thermal state \(marker.thermal)")
        if marker.lowPower { parts.append("Low Power Mode on") }
        if let warning = marker.lastMemoryWarning, marker.updatedAt.timeIntervalSince(warning) < memoryWarningWindow {
            parts.append("memory warning \(max(0, Int(marker.updatedAt.timeIntervalSince(warning)))) s before")
        }
        parts.append(sinceLaunch(marker.updatedAt.timeIntervalSince(marker.launchedAt)) + " after launch")
        guard let first = parts.first else { return "" }
        return " " + ([first.prefix(1).uppercased() + first.dropFirst()] + parts.dropFirst()).joined(separator: ", ") + "."
    }
}

/// Reads and writes the marker file and the list of recent endings. Safe from any thread.
final class LastRunMarkerStore: @unchecked Sendable {
    static let shared = LastRunMarkerStore(directory: DiagnosticsPaths.root)
    static let maxEndings = 50

    let directory: URL
    private let lock = NSLock()
    private var current: LastRunMarker?

    init(directory: URL) { self.directory = directory }

    var markerURL: URL { directory.appendingPathComponent("last-run.json") }
    var endingsURL: URL { directory.appendingPathComponent("endings.json") }

    /// The marker the previous run left (read before this run writes its own).
    func loadPrevious() -> LastRunMarker? {
        lock.lock(); defer { lock.unlock() }
        guard let data = try? Data(contentsOf: markerURL) else { return nil }
        return try? Self.decoder.decode(LastRunMarker.self, from: data)
    }

    /// Starts this run's marker.
    func begin(_ marker: LastRunMarker) {
        lock.lock(); defer { lock.unlock() }
        current = marker
        saveLocked()
    }

    /// Changes this run's marker and writes it at once (a small atomic file write).
    func update(_ change: (inout LastRunMarker) -> Void) {
        lock.lock(); defer { lock.unlock() }
        guard var marker = current else { return }
        change(&marker)
        current = marker
        saveLocked()
    }

    var currentMarker: LastRunMarker? {
        lock.lock(); defer { lock.unlock() }
        return current
    }

    /// Recent endings, newest first.
    func endings() -> [PreviousExit] {
        lock.lock(); defer { lock.unlock() }
        return endingsLocked()
    }

    func record(_ exit: PreviousExit) {
        lock.lock(); defer { lock.unlock() }
        let list = Self.capped([exit] + endingsLocked(), max: Self.maxEndings)
        if let data = try? Self.encoder.encode(list) { write(data, to: endingsURL) }
    }

    func clearEndings() {
        lock.lock(); defer { lock.unlock() }
        try? FileManager.default.removeItem(at: endingsURL)
    }

    static func capped(_ list: [PreviousExit], max: Int) -> [PreviousExit] {
        Array(list.prefix(Swift.max(0, max)))
    }

    private func endingsLocked() -> [PreviousExit] {
        guard let data = try? Data(contentsOf: endingsURL) else { return [] }
        return (try? Self.decoder.decode([PreviousExit].self, from: data)) ?? []
    }

    private func saveLocked() {
        guard let current, let data = try? Self.encoder.encode(current) else { return }
        write(data, to: markerURL)
    }

    private func write(_ data: Data, to url: URL) {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try? data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }()

    static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }()
}

/// Application Support/Diagnostics: the marker and recent endings. Never leaves the device
/// unless the user shares the diagnostics file.
enum DiagnosticsPaths {
    static var root: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return base.appendingPathComponent("Diagnostics", isDirectory: true)
    }
}
