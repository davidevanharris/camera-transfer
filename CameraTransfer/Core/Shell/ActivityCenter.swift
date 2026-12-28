import Foundation
import Observation

// One app-wide list of what is running (card import, adding to Photos, Wi-Fi downloads, cull analysis,
// backups, video analysis...). Work reports into `ActivityCenter.shared`; the activity pill above the
// tab bar shows it. Several reporters may describe the same work (the screen's model, the background
// task, the keep-awake reason); the most specific one wins, so nothing shows twice.
//
// Reporting from new code is one line each:
//   ActivityCenter.shared.update(.backup, title: "Backing up to Drive", done: 12, total: 80)
//   ActivityCenter.shared.end(.backup)

/// What kind of work is running. Decides the symbol and the screen a tap goes to.
enum ActivityKind: String, CaseIterable, Sendable {
    case cardImport
    case addingToPhotos
    case wifiDownload
    case sonyReceiver
    case cullImport
    case cullAnalysis
    case videoAnalysis
    case rawPairing
    case backup
    case libraryAnalysis

    var symbol: String {
        switch self {
        case .cardImport: return "sdcard"
        case .addingToPhotos: return "photo.badge.plus"
        case .wifiDownload: return "wifi"
        case .sonyReceiver: return "antenna.radiowaves.left.and.right"
        case .cullImport: return "square.and.arrow.down.on.square"
        case .cullAnalysis: return "sparkles"
        case .videoAnalysis: return "film"
        case .rawPairing: return "camera.aperture"
        case .backup: return "externaldrive"
        case .libraryAnalysis: return "chart.bar.xaxis"
        }
    }

    /// One word for the collapsed pill's detail ("Import · Backup").
    var shortName: String {
        switch self {
        case .cardImport: return "Import"
        case .addingToPhotos: return "Photos"
        case .wifiDownload: return "Wi-Fi"
        case .sonyReceiver: return "Sony"
        case .cullImport: return "Cull import"
        case .cullAnalysis: return "Cull"
        case .videoAnalysis: return "Video"
        case .rawPairing: return "RAW"
        case .backup: return "Backup"
        case .libraryAnalysis: return "Library"
        }
    }

    /// Generic title when the reporter gives none.
    var defaultTitle: String {
        switch self {
        case .cardImport: return "Importing"
        case .addingToPhotos: return "Adding to Photos"
        case .wifiDownload: return "Downloading over Wi-Fi"
        case .sonyReceiver: return "Sony receiver on"
        case .cullImport: return "Importing picks"
        case .cullAnalysis: return "Analyzing photos"
        case .videoAnalysis: return "Analyzing videos"
        case .rawPairing: return "Pairing RAW files"
        case .backup: return "Backing up"
        case .libraryAnalysis: return "Analyzing your library"
        }
    }

    /// Where a tap goes by default.
    var defaultPlace: ActivityPlace {
        switch self {
        case .cardImport, .addingToPhotos, .backup: return .importList
        case .wifiDownload: return .importList
        case .sonyReceiver: return .camera(.sony)
        case .cullImport, .cullAnalysis, .videoAnalysis: return .cull
        case .rawPairing, .libraryAnalysis: return .onDevice
        }
    }
}

/// The screen that owns an activity (a tap on the pill opens it).
enum ActivityPlace: Equatable, Hashable, Sendable {
    case importList
    case importSource(String)
    case camera(CameraModel)
    case cull
    case onDevice
}

/// Who reported: the most specific reporter of a kind hides the others of that kind.
enum ActivitySource: Int, Comparable, CaseIterable, Sendable {
    /// KeepAwake reasons: only "something of this kind is running".
    case keepAwake = 0
    /// BackgroundWork: title and progress, no screen.
    case backgroundWork = 1
    /// The screen's own model or a direct report: the richest.
    case model = 2

    static func < (lhs: ActivitySource, rhs: ActivitySource) -> Bool { lhs.rawValue < rhs.rawValue }
}

/// One running activity as the pill shows it.
struct ActivityItem: Identifiable, Equatable, Sendable {
    var kind: ActivityKind
    var source: ActivitySource
    /// Tells apart several of one kind (a camera for Wi-Fi downloads); "" for one.
    var instance: String
    var title: String
    /// Second line: a file name, "120 MB of 2 GB" and the like.
    var detail: String?
    /// 0...1, nil while it cannot be measured.
    var progress: Double?
    var status: StatusKind
    var place: ActivityPlace
    var startedAt: Date

    var id: String { "\(kind.rawValue)|\(source.rawValue)|\(instance)" }
}

@MainActor
@Observable
final class ActivityCenter {
    static let shared = ActivityCenter()

    /// Everything reported, by id (kind, source, instance).
    private(set) var reports: [String: ActivityItem] = [:]
    @ObservationIgnored private var lastPublished: [String: Date] = [:]
    /// Time-left estimates of activities with progress (U13).
    @ObservationIgnored private var estimates: [String: TimeEstimate] = [:]
    @ObservationIgnored var now: () -> Date = { Date() }

    init() {}

    /// What is running (and results of the last few seconds), one per piece of work, oldest first.
    var activities: [ActivityItem] { ActivityCenter.merge(Array(reports.values)) }

    /// How long a result (Done, Partly Done, Nothing New, Stopped) stays on the pill.
    static let resultDuration: TimeInterval = 6
    @ObservationIgnored private var resultTimers: [String: Task<Void, Never>] = [:]

    /// Ends an activity with a result that stays on the pill for six seconds ("Imported 800 photos").
    /// Needs You and Couldn't … stay until `end` (or a new report) clears them.
    func finish(_ kind: ActivityKind, source: ActivitySource = .model, instance: String = "",
                status: StatusKind, title: String? = nil, detail: String? = nil) {
        let id = "\(kind.rawValue)|\(source.rawValue)|\(instance)"
        guard reports[id] != nil || title != nil else { return }
        update(kind, source: source, instance: instance, title: title, detail: detail, progress: nil, status: status)
        resultTimers[id]?.cancel()
        guard status.isResult else { return }
        resultTimers[id] = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(ActivityCenter.resultDuration * 1_000_000_000))
            guard !Task.isCancelled, let self, self.reports[id]?.status == status else { return }
            self.end(kind, source: source, instance: instance)
        }
    }

    var isEmpty: Bool { reports.isEmpty }

    /// Starts or updates an activity.
    func update(_ kind: ActivityKind,
                source: ActivitySource = .model,
                instance: String = "",
                title: String? = nil,
                detail: String? = nil,
                progress: Double? = nil,
                status: StatusKind = .running,
                place: ActivityPlace? = nil) {
        let id = "\(kind.rawValue)|\(source.rawValue)|\(instance)"
        let clamped = progress.flatMap { $0.isFinite ? min(max($0, 0), 1) : nil }
        let existing = reports[id]
        if let clamped {
            estimates[id, default: TimeEstimate()].add(done: clamped, total: 1, at: now())
        }
        var item = ActivityItem(kind: kind, source: source, instance: instance,
                                title: title ?? existing?.title ?? kind.defaultTitle,
                                detail: detail,
                                progress: clamped,
                                status: status,
                                place: place ?? existing?.place ?? kind.defaultPlace,
                                startedAt: existing?.startedAt ?? now())
        if let existing {
            item.startedAt = existing.startedAt
            if existing == item { return }
            // Progress callbacks can come hundreds of times a second: publish small steps at most a few
            // times a second (status, title and place changes always go through).
            if !ActivityCenter.isWorthPublishing(old: existing, new: item, lastPublished: lastPublished[id], now: now()) {
                return
            }
        }
        reports[id] = item
        lastPublished[id] = now()
    }

    /// Progress as a count: "Importing 12 of 80".
    func update(_ kind: ActivityKind, source: ActivitySource = .model, instance: String = "",
                verb: String, done: Int, total: Int, detail: String? = nil, place: ActivityPlace? = nil) {
        update(kind, source: source, instance: instance,
               title: StatusWording.progress(verb: verb, done: done, total: total),
               detail: detail,
               progress: total > 0 ? Double(done) / Double(total) : nil,
               place: place)
    }

    func end(_ kind: ActivityKind, source: ActivitySource = .model, instance: String = "") {
        let id = "\(kind.rawValue)|\(source.rawValue)|\(instance)"
        lastPublished[id] = nil
        estimates[id] = nil
        resultTimers[id]?.cancel()
        resultTimers[id] = nil
        if reports[id] != nil { reports[id] = nil }
    }

    /// "Estimating…" or "About 4 min left" for an activity with progress; nil without progress.
    func estimate(for item: ActivityItem) -> TimeEstimate? {
        item.progress == nil ? nil : (estimates[item.id] ?? TimeEstimate())
    }

    /// Replaces everything one source reported (the model bridge recomputes its whole list).
    func sync(source: ActivitySource, items: [ActivityItem]) {
        let keep = Set(items.map(\.id))
        for (id, item) in reports where item.source == source && !keep.contains(id) {
            reports[id] = nil
            lastPublished[id] = nil
            estimates[id] = nil
        }
        for item in items {
            update(item.kind, source: source, instance: item.instance, title: item.title, detail: item.detail,
                   progress: item.progress, status: item.status, place: item.place)
        }
    }

    func removeAll() {
        reports = [:]
        lastPublished = [:]
        estimates = [:]
    }

    // MARK: Pure rules (tested)

    /// Per kind, only the most specific source counts; within it every instance shows. Oldest first.
    /// The import's step 2 is reported by the importer as `.addingToPhotos`: it stands for the import's
    /// own `.cardImport` reports from the lower sources (BackgroundWork, KeepAwake), which otherwise showed
    /// beside it as a second job ("2 running") and took Pause and End Import away.
    nonisolated static func merge(_ items: [ActivityItem]) -> [ActivityItem] {
        var best: [ActivityKind: ActivitySource] = [:]
        for item in items {
            if let current = best[item.kind], current >= item.source { continue }
            best[item.kind] = item.source
        }
        let stepTwo = items.contains { $0.kind == .addingToPhotos && $0.source == .model }
        return items
            .filter { best[$0.kind] == $0.source }
            .filter { !(stepTwo && ($0.kind == .cardImport || $0.kind == .cullImport) && $0.source < .model) }
            .sorted { ($0.startedAt, $0.id) < ($1.startedAt, $1.id) }
    }

    nonisolated static func isWorthPublishing(old: ActivityItem, new: ActivityItem, lastPublished: Date?, now: Date) -> Bool {
        if old.status != new.status || old.title != new.title || old.place != new.place { return true }
        if (old.progress == nil) != (new.progress == nil) { return true }
        if let last = lastPublished, now.timeIntervalSince(last) >= 0.5 { return true }
        if let a = old.progress, let b = new.progress, abs(a - b) >= 0.02 { return true }
        return lastPublished == nil
    }

    /// The pill's one line: the activity's own title, or what the several really are ("1 running, 1 paused").
    nonisolated static func summary(_ items: [ActivityItem]) -> String? {
        switch items.count {
        case 0: return nil
        case 1: return items[0].title
        default: return StatusWording.collapsed(items.map(\.status))
        }
    }

    /// The pill's second line: the one activity's detail, or the kinds running ("Import · Backup").
    nonisolated static func summaryDetail(_ items: [ActivityItem]) -> String? {
        if items.count == 1 { return items[0].detail }
        guard items.count > 1 else { return nil }
        var names: [String] = []
        for item in items where !names.contains(item.kind.shortName) { names.append(item.kind.shortName) }
        return names.joined(separator: " \u{00B7} ")
    }

    /// The state the pill's icon shows: needs you first, then running, paused, done.
    nonisolated static func leadingStatus(_ items: [ActivityItem]) -> StatusKind? {
        items.map(\.status).min { $0.priority < $1.priority }
    }

    /// Progress of the collapsed pill: the average of the measurable ones (nil when none is).
    nonisolated static func overallProgress(_ items: [ActivityItem]) -> Double? {
        let values = items.compactMap(\.progress)
        guard !values.isEmpty else { return nil }
        return values.reduce(0, +) / Double(values.count)
    }
}

// MARK: - Hooks for existing work

extension ActivityKind {
    /// The activity a keep-awake reason stands for.
    static func from(_ reason: KeepAwake.Reason) -> ActivityKind {
        switch reason {
        case .cardImport: return .cardImport
        case .cullImport: return .cullImport
        case .wirelessDownload: return .wifiDownload
        case .sonyReceiver: return .sonyReceiver
        case .backup: return .backup
        case .clipFinder: return .videoAnalysis
        case .storyEdit: return .videoAnalysis
        case .libraryTools: return .cullAnalysis
        case .videoExport: return .videoAnalysis
        }
    }

    /// The activity a background task stands for. Card and cull imports share one task kind; a cull
    /// import is the one running when only the cull import keeps the screen awake.
    static func from(_ work: BackgroundWorkKind, awake: Set<KeepAwake.Reason>) -> ActivityKind {
        switch work {
        case .importing:
            return awake.contains(.cullImport) && !awake.contains(.cardImport) ? .cullImport : .cardImport
        case .wirelessCatchUp: return .wifiDownload
        case .rawPairing: return .rawPairing
        case .cullingAnalysis: return .cullAnalysis
        case .verifiedBackup: return .backup
        case .videoExport: return .videoAnalysis
        case .storyEdit: return .videoAnalysis
        case .libraryAnalysis: return .libraryAnalysis
        }
    }
}
