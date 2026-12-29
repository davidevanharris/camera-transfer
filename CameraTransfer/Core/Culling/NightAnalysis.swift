import Foundation

// Overnight analysis: while the iPhone or iPad is charging and idle, iOS lets the app analyse new photos so
// Cull and Best Photos open ready. iOS decides when it runs (usually at night while charging); the app asks
// for "after the next midnight, on power, no network needed" and cannot force the time. This file is the pure
// part: what to analyse and in what order, when to ask, when to stop, what the reminder and the setting say.
// All of it is unit-tested (NightAnalysisTests).

/// The switch in Settings > Cull Settings, and the reminder's switch.
enum NightAnalysisSettings {
    static let enabledKey = "nightAnalysisEnabled"
    static let reminderKey = "nightAnalysisReminder"

    /// On unless turned off: it runs only on power, needs no network and iOS picks an idle time. The owner
    /// asked for it; What's New and the setting say plainly that it runs.
    static func isEnabled(defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: enabledKey) as? Bool ?? true
    }

    static func setEnabled(_ value: Bool, defaults: UserDefaults = .standard) {
        defaults.set(value, forKey: enabledKey)
    }

    /// The person wants the "ready to review" notification (asked for in the app, never by itself).
    static func wantsReminder(defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: reminderKey) as? Bool ?? true
    }

    static func setWantsReminder(_ value: Bool, defaults: UserDefaults = .standard) {
        defaults.set(value, forKey: reminderKey)
    }
}

/// One piece of overnight work. Each is done in small batches, saved after every batch, and can be started
/// again from the beginning at no cost (what is saved is not analysed again).
enum NightUnit: Equatable, Sendable {
    /// An unfinished cull from Continue Reviewing (its id), for photos added since.
    case session(String)
    /// Every photo of one calendar day in Photos (start of the day): ready for Cull and for Best Photos.
    case day(Date)
    /// Learn reads the settings of photos not read yet (a bounded batch): always last, after Best Photos.
    case learn
}

/// What the planner knows.
struct NightPlanInput: Sendable {
    /// Unfinished culls, any order.
    var sessions: [CullSessionRecord]
    /// Days already analysed by an earlier night ("2026-12-20" -> photos then) with the current analysis.
    var doneDays: [String: Int] = [:]
    /// Photos per recent day now ("2026-12-20" -> count); a day not counted is planned.
    var dayCounts: [String: Int] = [:]
    var now: Date
    var calendar: Calendar = .current
    /// How many recent days to look at, today included.
    var recentDays = NightPlanner.recentDays
    /// Add Learn's photo reading as the last unit.
    var includeLearn = false
}

enum NightPlanner {
    static let recentDays = 7
    /// The most photos analysed in one night: a big backlog is spread over several nights.
    static let photoBudget = 3000
    /// Photos analysed between two saves and two checks of power, heat and time.
    static let batchSize = 16

    /// Unfinished Apple Photos culls (and the photos kept in this app) first, the oldest analysis version first,
    /// then the most recently opened: they are what the person is working on. Then the recent days, newest first, that have photos and are not
    /// already done with the same number of photos. Cards and folders are skipped (they are usually not
    /// connected at night). Never more than `recentDays` days.
    static func plan(_ input: NightPlanInput) -> [NightUnit] {
        var units: [NightUnit] = []
        // Culls with the oldest analysis first (after an app update changed it), then the most recently opened.
        let ordered = CullSessionIndex.sorted(input.sessions).enumerated().sorted { lhs, rhs in
            lhs.element.analysisVersion != rhs.element.analysisVersion
                ? lhs.element.analysisVersion < rhs.element.analysisVersion : lhs.offset < rhs.offset
        }.map(\.element)
        for record in ordered where record.kind != .folder {
            units.append(.session(record.id))
        }
        let today = input.calendar.startOfDay(for: input.now)
        for offset in 0..<max(0, input.recentDays) {
            guard let day = input.calendar.date(byAdding: .day, value: -offset, to: today) else { continue }
            let key = CullSessionIdentity.dayText(day, calendar: input.calendar)
            let count = input.dayCounts[key]
            if count == 0 { continue }
            if let done = input.doneDays[key], let count, done == count { continue }
            units.append(.day(day))
        }
        // Lowest priority: Learn reads photo settings only after everything else.
        if input.includeLearn { units.append(.learn) }
        return units
    }

    /// Best Photos days to run tonight through the Best Photos queue (BestDaysRunner, BestDayStore): recent days
    /// with photos that are not done, were stopped or failed, are waiting, or are done but out of date (photos
    /// added, or an older analysis). Oldest first, as the queue runs them. A day running now is left to run.
    static func bestDays(now: Date, calendar: Calendar = .current, recentDays: Int = NightPlanner.recentDays,
                         counts: [BestDayKey: Int], records: [BestDayKey: BestDayRecord], queue: BestDayQueue,
                         currentVersion: Int = FrameAnalysis.currentVersion) -> [BestDayKey] {
        let today = calendar.startOfDay(for: now)
        var result: [BestDayKey] = []
        for offset in 0..<max(0, recentDays) {
            guard let date = calendar.date(byAdding: .day, value: -offset, to: today) else { continue }
            let day = BestDayKey(date, calendar: calendar)
            guard let count = counts[day], count > 0 else { continue }
            let state = BestDayRowState.of(status: queue.status(of: day), record: records[day], currentCount: count,
                                           currentVersion: currentVersion)
            switch state {
            case .running, .done(.upToDate): continue
            case .notRun, .waiting, .stopped, .failed, .done(.newPhotos), .done(.analysisChanged): result.append(day)
            }
        }
        return result.sorted()
    }

    /// The start of the next day after `date` (local time): the earliest time the next run is asked for.
    static func nextMidnight(after date: Date, calendar: Calendar = .current) -> Date {
        let start = calendar.startOfDay(for: date)
        return calendar.date(byAdding: .day, value: 1, to: start) ?? start.addingTimeInterval(86_400)
    }
}

/// Why the overnight work stops before the end.
enum NightStopReason: String, Codable, Equatable, Sendable {
    /// iOS needed the time back (the task expired).
    case expired
    case lowPower
    case hot
    /// The night's budget of photos was used up.
    case budget
    case turnedOff
    case noPhotosAccess
    /// Memory ran short while the app was in the background: paused before it could end the app.
    case lowMemory
    /// The app ended in the middle of a photo (found at the next launch; `NightRunSummary.note` says where).
    case endedUnexpectedly
}

/// Checked between batches. Pure.
enum NightConditions {
    enum Thermal: Int, Sendable { case nominal, fair, serious, critical }

    static func stopReason(expired: Bool, lowPower: Bool, thermal: Thermal, analysedTonight: Int,
                           budget: Int = NightPlanner.photoBudget, enabled: Bool, memoryShort: Bool = false) -> NightStopReason? {
        if expired { return .expired }
        if !enabled { return .turnedOff }
        if memoryShort { return .lowMemory }
        if lowPower { return .lowPower }
        if thermal.rawValue >= Thermal.serious.rawValue { return .hot }
        if analysedTonight >= budget { return .budget }
        return nil
    }

    static func thermal(_ state: ProcessInfo.ThermalState) -> Thermal {
        switch state {
        case .nominal: return .nominal
        case .fair: return .fair
        case .serious: return .serious
        case .critical: return .critical
        @unknown default: return .serious
        }
    }
}

/// What one night did (saved, for the setting's line and the reminder).
struct NightRunSummary: Codable, Equatable, Sendable {
    var finishedAt: Date
    /// Photos analysed tonight (photos already analysed are not counted).
    var analysed = 0
    /// Unfinished culls that got new photos analysed.
    var sessions = 0
    /// Days in Photos that got photos analysed (each is ready for Cull and for Best Photos).
    var days = 0
    /// Photos in those culls and days that are ready to review.
    var photosToReview = 0
    /// Best Photos days finished tonight (their picks are saved; they open at once with a checkmark).
    var bestDays = 0
    /// Photos whose settings Learn read tonight (nil when Learn did not run).
    var learnPhotosRead: Int?
    var stopReason: NightStopReason?
    /// With `.endedUnexpectedly`: where the analysis was ("ended unexpectedly while measuring sharpness (…)").
    var note: String?

    var hasNewCull: Bool { analysed > 0 && (sessions > 0 || days > 0) }
    var hasSomethingNew: Bool { hasNewCull || bestDays > 0 }
}

/// Saved between nights: the last run and the days already done. Culling/night.json.
struct NightAnalysisState: Codable, Equatable, Sendable {
    var lastRun: NightRunSummary?
    /// "2026-12-20" -> photos that day when it was done, with `analysisVersion`.
    var doneDays: [String: Int] = [:]
    var analysisVersion = FrameAnalysis.currentVersion

    /// Days done with an older analysis are not done any more.
    mutating func forgetIfAnalysisChanged(currentVersion: Int = FrameAnalysis.currentVersion) {
        guard analysisVersion != currentVersion else { return }
        doneDays = [:]
        analysisVersion = currentVersion
    }

    /// Only the last few weeks are remembered.
    mutating func markDone(_ key: String, count: Int, keep: Int = 60) {
        doneDays[key] = count
        if doneDays.count > keep {
            for old in doneDays.keys.sorted().prefix(doneDays.count - keep) { doneDays[old] = nil }
        }
    }
}

final class NightAnalysisStateStore: @unchecked Sendable {
    static let shared = NightAnalysisStateStore()
    let fileURL: URL
    private let lock = NSLock()

    init(directory: URL? = nil) {
        fileURL = (directory ?? CullStorage.directory).appendingPathComponent("night.json")
    }

    func load() -> NightAnalysisState {
        lock.lock()
        defer { lock.unlock() }
        guard let data = try? Data(contentsOf: fileURL),
              var state = try? JSONDecoder().decode(NightAnalysisState.self, from: data) else { return NightAnalysisState() }
        state.forgetIfAnalysisChanged()
        return state
    }

    func update(_ change: (inout NightAnalysisState) -> Void) {
        lock.lock()
        defer { lock.unlock() }
        let read = ChangeLog.readSnapshot(fileURL)
        // There but not readable now: writing would forget the days already done. Left for a later night.
        if read == .unreadable { return }
        var state: NightAnalysisState = {
            guard case .data(let data) = read else { return NightAnalysisState() }
            return (try? JSONDecoder().decode(NightAnalysisState.self, from: data)) ?? NightAnalysisState()
        }()
        state.forgetIfAnalysisChanged()
        change(&state)
        try? FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONEncoder().encode(state).write(to: fileURL, options: .atomic)
    }

    func clear() {
        lock.lock()
        defer { lock.unlock() }
        try? FileManager.default.removeItem(at: fileURL)
    }
}

// MARK: - Reminder

enum NightReminder {
    /// Notification permission, as the app sees it.
    enum Permission: Equatable, Sendable {
        case notDetermined
        case denied
        case allowed
    }

    enum Action: Equatable, Sendable {
        case post(title: String, body: String)
        case none
    }

    static let identifier = "night-analysis-ready"

    /// One notification, only when something new is ready, only when permission was given earlier, and only
    /// when the person did not turn the reminder off. The app never asks for permission here.
    static func action(for summary: NightRunSummary, permission: Permission, wanted: Bool,
                       locale: Locale = .current) -> Action {
        guard summary.hasSomethingNew, permission == .allowed, wanted,
              let body = body(summary, locale: locale) else { return .none }
        return .post(title: title, body: body)
    }

    static let title = "Ready to review"

    /// "Cull is ready: 3 days, 412 photos to review. Best Photos is ready for 3 days."
    static func body(_ summary: NightRunSummary, locale: Locale = .current) -> String? {
        guard summary.hasSomethingNew else { return nil }
        var sentences: [String] = []
        if summary.hasNewCull {
            var parts: [String] = []
            if summary.sessions > 0 { parts.append(CullContinueWording.count(summary.sessions, "unfinished cull", locale)) }
            if summary.days > 0 { parts.append(CullContinueWording.count(summary.days, "day", locale)) }
            let photos = CullContinueWording.count(summary.photosToReview, "photo", locale)
            sentences.append("Cull is ready: " + parts.joined(separator: " and ") + ", " + photos + " to review.")
        }
        if summary.bestDays > 0 {
            sentences.append("Best Photos is ready for " + CullContinueWording.count(summary.bestDays, "day", locale) + ".")
        }
        return sentences.joined(separator: " ")
    }

    /// The in-app switch "Tell me when photos are ready to review": shown when the person has not been asked
    /// (turning it on asks), on when allowed and wanted, and with a note when notifications are off in iOS.
    static let switchTitle = "Tell me when photos are ready to review"

    static func switchIsOn(permission: Permission, wanted: Bool) -> Bool {
        permission == .allowed && wanted
    }

    /// Turning the switch on asks iOS only when it was never asked.
    static func shouldAskOnTurningOn(_ permission: Permission) -> Bool {
        permission == .notDetermined
    }

    static func switchNote(_ permission: Permission) -> String? {
        permission == .denied ? "Notifications are off for this app. Turn them on in iOS Settings to get this reminder." : nil
    }
}

// MARK: - Setting words

enum NightAnalysisWording {
    static let switchTitle = "Analyze new photos overnight"

    /// "Runs while this iPhone is charging, usually at night. iOS picks the time. It never uses the network."
    static func explanation(device: String) -> String {
        "Runs while this \(device) is charging and not in use, usually at night. iOS picks the time. It never uses the network."
    }

    /// What the last run did.
    static func lastRun(_ summary: NightRunSummary?, now: Date, calendar: Calendar = .current, locale: Locale = .current) -> String {
        guard let summary else { return "Has not run yet." }
        let when: String
        let age = now.timeIntervalSince(summary.finishedAt)
        if age >= 0 && age < 20 * 3600 {
            when = "Last night"
        } else {
            let style = Date.FormatStyle(date: .abbreviated, time: .omitted, locale: locale, calendar: calendar, timeZone: calendar.timeZone)
            when = "On " + summary.finishedAt.formatted(style)
        }
        var text: String
        if summary.analysed == 0 {
            text = when + ": nothing new to analyze."
        } else {
            text = when + ": analyzed " + CullContinueWording.count(summary.analysed, "photo", locale) + "."
        }
        if summary.bestDays > 0 {
            text += " Best Photos: " + CullContinueWording.count(summary.bestDays, "day", locale) + " ready."
        }
        switch summary.stopReason {
        case .expired?: text += " iOS ended it early; it continues next time."
        case .lowPower?: text += " Stopped for Low Power Mode."
        case .hot?: text += " Stopped because the device was warm."
        case .budget?: text += " The rest is analyzed on the next nights."
        case .lowMemory?: text += " Paused when memory ran short; it continues next time."
        case .noPhotosAccess?: text = when + ": could not see your photos."
        case .endedUnexpectedly?: text = when + ": " + (summary.note ?? "ended unexpectedly") + ". It continues next time."
        case .turnedOff?, nil: break
        }
        return text
    }

    /// Photos access: overnight analysis needs to see photos.
    static func access(_ level: CullPhotosAccessLevel) -> String? {
        switch level {
        case .full: return nil
        case .limited: return "With limited access, only the photos you picked are analyzed."
        case .notDetermined, .denied: return "This app can only add photos to Photos, so it cannot analyze them overnight. Allow access to all photos in iOS Settings to use this."
        case .restricted: return "Photos access is restricted on this device, so nothing is analyzed overnight."
        }
    }
}

// MARK: - Running a task

/// The system's background task, as the controller needs it (a fake in tests).
protocol NightTaskHandle: AnyObject {
    var expirationHandler: (() -> Void)? { get set }
    func setTaskCompleted(success: Bool)
}

/// Asks iOS for the next run (a fake in tests).
protocol NightTaskScheduling: AnyObject {
    func submit(identifier: String, earliestBegin: Date) throws
    func cancel(identifier: String)
}

/// The overnight work itself. Must return soon after `shouldStop()` says so; everything done so far is saved.
protocol NightWorking: Sendable {
    func run(shouldStop: @escaping @Sendable () -> NightStopReason?) async -> NightRunSummary
}

/// A flag set by the expiration handler, read between batches.
final class NightExpiry: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false
    private var when: Date?
    var expired: Bool {
        lock.lock()
        defer { lock.unlock() }
        return value
    }
    /// When iOS ended the task (nil before).
    var expiredAt: Date? {
        lock.lock()
        defer { lock.unlock() }
        return when
    }
    func expire() {
        lock.lock()
        if !value { when = Date() }
        value = true
        lock.unlock()
    }
}

/// Schedules the next run and runs a task: the expiration handler is set before anything else, the task is
/// completed exactly once (success only when the work ended by itself), and the next run is always asked for.
final class NightRunController: @unchecked Sendable {
    static let identifierSuffix = ".nightly-analysis"

    let identifier: String
    private let scheduler: NightTaskScheduling
    private let work: NightWorking
    private let isEnabled: @Sendable () -> Bool
    private let now: @Sendable () -> Date
    private let calendar: Calendar
    private let finished: @Sendable (NightRunSummary) -> Void
    var log: @Sendable (String) -> Void = { _ in }
    /// Runs in the expiration handler right after the task is completed, on the same thread: what is buffered is
    /// written while the app still runs (no timer would fire before iOS suspends it). Not before completing: the
    /// write takes the analysis cache's lock and the disk, either of which may be busy, and iOS ends an app whose
    /// expired task is not completed in time (Library Analysis completes first too).
    var afterCompletingOnExpiry: @Sendable () -> Void = {}

    init(identifier: String, scheduler: NightTaskScheduling, work: NightWorking,
         isEnabled: @escaping @Sendable () -> Bool = { NightAnalysisSettings.isEnabled() },
         now: @escaping @Sendable () -> Date = { Date() }, calendar: Calendar = .current,
         finished: @escaping @Sendable (NightRunSummary) -> Void = { _ in }) {
        self.identifier = identifier
        self.scheduler = scheduler
        self.work = work
        self.isEnabled = isEnabled
        self.now = now
        self.calendar = calendar
        self.finished = finished
    }

    /// Asks for a run after the next midnight when the switch is on; withdraws the request when it is off.
    func scheduleNext() {
        guard isEnabled() else {
            scheduler.cancel(identifier: identifier)
            return
        }
        let earliest = NightPlanner.nextMidnight(after: now(), calendar: calendar)
        do {
            try scheduler.submit(identifier: identifier, earliestBegin: earliest)
        } catch {
            // The simulator and some states refuse; the next launch or trip to the background asks again.
            log("Overnight analysis not scheduled: \(error.localizedDescription)")
        }
    }

    /// Runs one task. Returns the work's task so tests can wait for it.
    @discardableResult
    func handle(_ task: NightTaskHandle) -> Task<Void, Never> {
        let expiry = NightExpiry()
        let completion = NightCompletion(task)
        let box = NightJobBox()
        let enabled = isEnabled
        let now = self.now
        // First, before any work starts: an early expiration is never missed. On expiry the work is told to stop
        // and cancelled, and the task is completed at once on this thread (iOS ends the app when an expired task
        // is not completed in time); the next night is asked for after that.
        let flush = afterCompletingOnExpiry
        task.expirationHandler = { [weak self] in
            expiry.expire()
            box.cancel()
            completion.complete(success: false)
            flush()
            self?.log("Overnight analysis: iOS ended the task; the work stops at the next photo.")
            self?.scheduleNext()
        }
        let job = Task { [work, weak self] in
            var summary = await work.run(shouldStop: {
                if expiry.expired { return .expired }
                return enabled() ? nil : .turnedOff
            })
            // Only what is true: a night iOS ended is never reported as one that ended by itself.
            if expiry.expired {
                summary.stopReason = .expired
                // When iOS ended it, not when the suspended app later got to this line.
                if let ended = expiry.expiredAt { summary.finishedAt = min(summary.finishedAt, ended) }
                if let ended = expiry.expiredAt {
                    self?.log("Overnight analysis stopped \(Int(max(0, now().timeIntervalSince(ended)).rounded())) s after iOS ended it.")
                }
            }
            self?.finished(summary)
            self?.scheduleNext()
            completion.complete(success: !expiry.expired)
        }
        box.set(job)
        return job
    }
}

/// The work's task, cancellable from the expiration handler even before it was stored.
final class NightJobBox: @unchecked Sendable {
    private let lock = NSLock()
    private var job: Task<Void, Never>?
    private var cancelled = false

    func set(_ task: Task<Void, Never>) {
        lock.lock()
        job = task
        let cancel = cancelled
        lock.unlock()
        if cancel { task.cancel() }
    }

    func cancel() {
        lock.lock()
        cancelled = true
        let task = job
        lock.unlock()
        task?.cancel()
    }
}

/// `setTaskCompleted` exactly once.
final class NightCompletion: @unchecked Sendable {
    private let lock = NSLock()
    private var done = false
    private let task: NightTaskHandle

    init(_ task: NightTaskHandle) {
        self.task = task
    }

    func complete(success: Bool) {
        lock.lock()
        let first = !done
        done = true
        lock.unlock()
        if first { task.setTaskCompleted(success: success) }
    }
}
