import Foundation

// Turns what the phone already knows (the activity list, the importer's counts, the camera batteries)
// into the snapshot the watch shows. Pure: nothing here talks to WatchConnectivity or changes any model,
// so every rule is unit-tested. See docs/WATCH-APP.md and WatchLink.swift.

enum WatchSnapshotBuilder {
    /// What the phone adds to the activity list.
    struct Context {
        /// Settled estimate of seconds left for an item, if the activity center has one.
        var secondsLeft: (ActivityItem) -> TimeInterval? = { _ in nil }
        /// Items that did not make it in the running import.
        var importFailures = 0
        /// Photos in Photos and photos left on the card, for the End import confirmation.
        var endCounts: (added: Int, left: Int)?
        var cardName: String?
        var batteries: [WatchBattery] = []
        var remoteReady = false
        var phoneInBackground = false
        var sequence = 0
    }

    // MARK: Tables (a table, not a switch, so a case added elsewhere still builds)

    /// Work that is not worth a wrist: the Sony receiver only waits for the camera.
    static let leftOut: Set<ActivityKind> = [.sonyReceiver]

    static let kinds: [ActivityKind: WatchJobKind] = [
        .cardImport: .importing,
        .addingToPhotos: .importing,
        .cullImport: .importing,
        .wifiDownload: .download,
        .cullAnalysis: .analysis,
        .videoAnalysis: .analysis,
        .rawPairing: .pairing,
        .backup: .backup,
        .libraryAnalysis: .analysis,
    ]

    static let states: [StatusKind: WatchRunState] = [
        .preparing: .preparing,
        .waiting: .waiting,
        .running: .running,
        .paused: .paused,
        .needsYou: .needsYou,
        .couldnt: .couldntFinish,
        .partlyDone: .partlyDone,
        .done: .finished,
        .nothingNew: .nothingNew,
        .stopped: .stopped,
    ]

    static func kind(for kind: ActivityKind) -> WatchJobKind { kinds[kind] ?? .other }

    static func state(for status: StatusKind) -> WatchRunState { states[status] ?? .unknown }

    // MARK: Commands

    /// The pill's control a watch command stands for; the watch calls the same functions the pill does.
    static func control(for command: WatchCommand) -> ActivityControl? {
        switch command {
        case .pause: return .pause
        case .resume: return .resume
        case .stop: return .endImport
        case .pressShutter: return nil
        }
    }

    static func command(for control: ActivityControl) -> WatchCommand {
        switch control {
        case .pause: return .pause
        case .resume: return .resume
        case .endImport: return .stop
        }
    }

    // MARK: Counts

    /// "Importing 412 of 732 · step 1 of 2" -> (412, 732). "step 1 of 2" is never taken for a count.
    private static let countPattern = try? NSRegularExpression(pattern: #"(?<!step )(\d[\d,]*) of (\d[\d,]*)"#,
                                                               options: [.caseInsensitive])

    static func counts(inTitle title: String) -> (done: Int, total: Int)? {
        guard let regex = countPattern else { return nil }
        let range = NSRange(title.startIndex..., in: title)
        guard let match = regex.firstMatch(in: title, options: [], range: range),
              let first = Range(match.range(at: 1), in: title),
              let second = Range(match.range(at: 2), in: title),
              let done = Int(title[first].replacingOccurrences(of: ",", with: "")),
              let total = Int(title[second].replacingOccurrences(of: ",", with: "")),
              total > 0 else { return nil }
        return (min(done, total), total)
    }

    // MARK: Jobs

    static func jobs(items: [ActivityItem], context: Context) -> [WatchJob] {
        items.filter { !leftOut.contains($0.kind) }.map { item -> WatchJob in
            let owned = ActivityControls.isImportOwnedByImporter(item)
            let counted = counts(inTitle: item.title)
            var job = WatchJob(id: item.id,
                               kind: kind(for: item.kind),
                               state: state(for: item.status),
                               source: item.detail,
                               fraction: item.progress,
                               done: counted?.done ?? 0,
                               total: counted?.total ?? 0,
                               secondsLeft: item.status == .running ? context.secondsLeft(item) : nil,
                               failures: owned ? context.importFailures : 0,
                               allowed: ActivityControls.controls(for: item).map(command(for:)))
            if owned {
                job.addedCount = context.endCounts?.added
                job.leftCount = context.endCounts?.left
                job.sourceName = context.cardName
            }
            return job
        }
    }

    /// A finished import as a result line (the activity list drops an import when it ends).
    static func resultJob(for entry: ImportHistoryEntry) -> WatchJob? {
        let runState = state(for: StatusWording.kind(for: entry))
        guard runState.isResult || runState == .needsYou else { return nil }
        return WatchJob(id: "history|\(entry.id)",
                        kind: .importing,
                        state: runState,
                        source: entry.sourceName.isEmpty ? nil : "From \(entry.sourceName)",
                        fraction: runState == .finished ? 1 : nil,
                        done: entry.imported,
                        total: entry.imported + entry.notImported + entry.remaining,
                        failures: entry.notImported)
    }

    // MARK: Batteries

    /// One line per camera that has a usable reading.
    static func batteries(_ statuses: [(name: String, status: CameraBatteryStatus)]) -> [WatchBattery] {
        statuses.compactMap { entry in
            guard let reading = entry.status.reading, reading.hasValue else { return nil }
            let connected: Bool
            if case .connected = entry.status.connection { connected = true } else { connected = false }
            return WatchBattery(name: entry.name, percent: reading.percent, step: reading.percent == nil ? reading.level?.label : nil,
                                onExternalPower: reading.externalPower, connected: connected, readAt: reading.date)
        }
    }

    // MARK: Snapshot

    static func build(items: [ActivityItem], extraJobs: [WatchJob] = [], context: Context, now: Date) -> WatchStatus {
        WatchStatus(sentAt: now,
                    sequence: context.sequence,
                    phoneInBackground: context.phoneInBackground,
                    jobs: jobs(items: items, context: context) + extraJobs,
                    batteries: context.batteries,
                    remoteReady: context.remoteReady)
    }
}

/// Keeps outcomes on the watch after the phone's activity list has dropped them (a finished import
/// leaves the list at once; a cull result after 6 seconds). Each stays for `WatchStaleness.resultLifetime`.
struct WatchResultRetention {
    private(set) var kept: [String: (job: WatchJob, since: Date)] = [:]

    /// Call with the jobs of the current snapshot; returns the retained outcomes to append to it.
    mutating func update(current: [WatchJob], now: Date, lifetime: TimeInterval = WatchStaleness.resultLifetime) -> [WatchJob] {
        let currentIDs = Set(current.map(\.id))
        for job in current where job.state.isResult && kept[job.id] == nil {
            kept[job.id] = (job, now)
        }
        for job in current where !job.state.isResult { kept[job.id] = nil }
        for (id, entry) in kept where now.timeIntervalSince(entry.since) > lifetime { kept[id] = nil }
        return kept.values
            .filter { !currentIDs.contains($0.job.id) }
            .sorted { $0.since > $1.since }
            .map { $0.job }
    }

    /// Adds an outcome the activity list never carried (an import's history entry).
    mutating func add(_ job: WatchJob, at now: Date) {
        if kept[job.id] == nil { kept[job.id] = (job, now) }
    }
}
