import Foundation

// Best Photos for several days: the days ticked in the day list are analysed one at a time, oldest first,
// each by the unchanged single-day pipeline (BestOfDayModel). This file is the pure part: the day key, the
// queue's states, what is remembered about a finished day, when a finished day is out of date, and the
// words. Nothing here needs the photo library; all of it is unit-tested (BestDaysTests).

/// One calendar day, kept as "2026-12-20" so a change of time zone never moves a remembered day.
/// Sorting the text sorts the days.
struct BestDayKey: Hashable, Codable, Comparable, Sendable, CustomStringConvertible {
    let text: String

    init?(text: String) {
        let parts = text.split(separator: "-")
        guard parts.count == 3, parts[0].count == 4, parts[1].count == 2, parts[2].count == 2,
              parts.allSatisfy({ $0.allSatisfy(\.isNumber) }) else { return nil }
        self.text = text
    }

    init(_ date: Date, calendar: Calendar = .current) {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        text = String(format: "%04d-%02d-%02d", c.year ?? 1970, c.month ?? 1, c.day ?? 1)
    }

    /// The start of this day in `calendar`.
    func date(calendar: Calendar = .current) -> Date {
        let parts = text.split(separator: "-").compactMap { Int($0) }
        let components = DateComponents(year: parts.first, month: parts.count > 1 ? parts[1] : 1, day: parts.count > 2 ? parts[2] : 1)
        return calendar.startOfDay(for: calendar.date(from: components) ?? Date(timeIntervalSince1970: 0))
    }

    static func < (lhs: BestDayKey, rhs: BestDayKey) -> Bool { lhs.text < rhs.text }

    var description: String { text }

    init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        guard let key = BestDayKey(text: raw) else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "Not a day: \(raw)"))
        }
        self = key
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(text)
    }
}

/// A day's place in the queue. A finished day leaves the queue; it is remembered as a `BestDayRecord`.
enum BestDayStatus: Codable, Equatable, Sendable {
    case waiting
    case running
    /// Stopped before it finished (by you, by closing Best Photos, or the app closed), with the reason.
    case stopped(String)
    /// Could not be done, with the reason.
    case failed(String)
}

/// The days still to do, oldest first, at most one of them running. Pure; the runner (BestDaysRunner)
/// drives it and saves it after every change.
struct BestDayQueue: Codable, Equatable, Sendable {
    struct Entry: Codable, Equatable, Identifiable, Sendable {
        var day: BestDayKey
        var status: BestDayStatus
        var id: BestDayKey { day }
    }

    private(set) var entries: [Entry] = []

    init(entries: [Entry] = []) {
        self.entries = entries.sorted { $0.day < $1.day }
    }

    func status(of day: BestDayKey) -> BestDayStatus? {
        entries.first { $0.day == day }?.status
    }

    /// The day being analysed now.
    var running: BestDayKey? { entries.first { $0.status == .running }?.day }

    /// The oldest day waiting its turn.
    var nextWaiting: BestDayKey? { entries.first { $0.status == .waiting }?.day }

    /// Days waiting, stopped or failed: what Resume would run.
    var leftToDo: [BestDayKey] {
        entries.filter { $0.status != .running }.map(\.day)
    }

    var isEmpty: Bool { entries.isEmpty }

    /// Adds days in any order; each is waiting afterwards (a stopped or failed day too). The running day is
    /// left as it is, and a day is never listed twice.
    mutating func add(_ days: [BestDayKey]) {
        for day in Set(days) {
            if let index = entries.firstIndex(where: { $0.day == day }) {
                if entries[index].status != .running { entries[index].status = .waiting }
            } else {
                entries.append(Entry(day: day, status: .waiting))
            }
        }
        entries.sort { $0.day < $1.day }
    }

    /// Starts a waiting day. False when another day is running or this one is not waiting.
    @discardableResult
    mutating func begin(_ day: BestDayKey) -> Bool {
        guard running == nil, let index = entries.firstIndex(where: { $0.day == day }),
              entries[index].status == .waiting else { return false }
        entries[index].status = .running
        return true
    }

    /// The running day finished: it leaves the queue (its picks are remembered elsewhere).
    @discardableResult
    mutating func finish(_ day: BestDayKey) -> Bool {
        guard let index = entries.firstIndex(where: { $0.day == day }), entries[index].status == .running else { return false }
        entries.remove(at: index)
        return true
    }

    /// The running day could not be done.
    mutating func fail(_ day: BestDayKey, reason: String) {
        guard let index = entries.firstIndex(where: { $0.day == day }), entries[index].status == .running else { return }
        entries[index].status = .failed(reason)
    }

    /// Stops the running day (if any). Days waiting stay waiting, for Resume.
    mutating func stop(reason: String) {
        guard let index = entries.firstIndex(where: { $0.status == .running }) else { return }
        entries[index].status = .stopped(reason)
    }

    /// Takes a day off the queue. The running day cannot be removed (stop it first).
    @discardableResult
    mutating func remove(_ day: BestDayKey) -> Bool {
        guard let index = entries.firstIndex(where: { $0.day == day }), entries[index].status != .running else { return false }
        entries.remove(at: index)
        return true
    }

    /// A stopped or failed day waits again.
    mutating func retry(_ day: BestDayKey) {
        guard let index = entries.firstIndex(where: { $0.day == day }) else { return }
        switch entries[index].status {
        case .stopped, .failed: entries[index].status = .waiting
        case .waiting, .running: break
        }
    }

    /// Every stopped or failed day waits again.
    mutating func resumeAll() {
        for day in entries.map(\.day) { retry(day) }
    }

    /// Read back after the app was closed: nothing can still be running, so the day that was is stopped.
    /// Finished days are not in the queue, so they are never started again.
    mutating func restoreAfterRelaunch() {
        stop(reason: BestDaysWording.interrupted)
    }
}

/// What is remembered about a finished day so its picks open at once, without analysing again. Only local
/// Photos identifiers and dates: no picture, no place, nothing about who is in a photo.
struct BestDayRecord: Codable, Equatable, Identifiable, Sendable {
    var day: BestDayKey
    /// When the day was run.
    var ranAt: Date
    /// `FrameAnalysis.currentVersion` when it was run.
    var analysisVersion: Int
    /// Photos in Apple Photos for that day when it was run (images only, as the day list counts them).
    var photoCount: Int
    /// The picks, best first: "P|" or "V|" followed by the Photos local identifier.
    var picks: [CullContentID]

    var id: BestDayKey { day }

    struct Asset: Hashable, Identifiable, Sendable {
        var identifier: String
        var isVideo: Bool
        var id: String { identifier }
    }

    /// The local identifiers of the picks, and which of them are videos.
    var assets: [Asset] {
        picks.compactMap { pick in
            let raw = pick.rawValue
            if raw.hasPrefix("P|") { return Asset(identifier: String(raw.dropFirst(2)), isVideo: false) }
            if raw.hasPrefix("V|") { return Asset(identifier: String(raw.dropFirst(2)), isVideo: true) }
            return nil
        }
    }

    /// Only picks that are Photos assets are kept (a card has no lasting identifier).
    static func photosPicks(_ ids: [CullContentID]) -> [CullContentID] {
        var seen = Set<CullContentID>()
        return ids.filter { ($0.rawValue.hasPrefix("P|") || $0.rawValue.hasPrefix("V|")) && seen.insert($0).inserted }
    }
}

/// Whether a finished day's saved picks still match the library and the app.
enum BestDayFreshness: Equatable, Sendable {
    case upToDate
    /// More photos on that day than when it was run.
    case newPhotos(Int)
    /// The analysis changed since (a newer version of the app measures photos differently).
    case analysisChanged

    /// `currentCount` nil means not counted yet: the checkmark shows until the count says otherwise.
    static func of(_ record: BestDayRecord, currentCount: Int?, currentVersion: Int) -> BestDayFreshness {
        if let currentCount, currentCount > record.photoCount { return .newPhotos(currentCount - record.photoCount) }
        if record.analysisVersion != currentVersion { return .analysisChanged }
        return .upToDate
    }
}

/// What a row of the day list shows.
enum BestDayRowState: Equatable, Sendable {
    case notRun
    case waiting
    case running
    case done(BestDayFreshness)
    case stopped(String)
    case failed(String)

    /// The queue says what is happening now; otherwise a remembered result, otherwise nothing yet.
    static func of(status: BestDayStatus?, record: BestDayRecord?, currentCount: Int?, currentVersion: Int) -> BestDayRowState {
        switch status {
        case .running?: return .running
        case .waiting?: return .waiting
        case .stopped(let reason)?: return .stopped(reason)
        case .failed(let reason)?: return .failed(reason)
        case nil:
            guard let record else { return .notRun }
            return .done(BestDayFreshness.of(record, currentCount: currentCount, currentVersion: currentVersion))
        }
    }

    /// A day that can be ticked for a run: not run yet, stopped or failed. A finished day opens its picks
    /// instead (Run Again is there), and a day waiting or running is already on its way.
    var canSelect: Bool {
        switch self {
        case .waiting, .running, .done: return false
        case .notRun, .stopped, .failed: return true
        }
    }

    var isDone: Bool {
        if case .done = self { return true }
        return false
    }
}

/// How one day's run ended, read from the single-day pipeline's state. Pure, so the rule is tested.
enum BestDayRunCheck {
    struct Signals: Equatable {
        /// BestOfDayModel.settled: analysis, faces, videos and the last ranking are all finished.
        var settled = false
        /// Stop was tapped (in the day list or in the day's results).
        var stoppedByUser = false
        /// The analysis (or reading the photos) is still going.
        var sessionRunning = false
        /// The system paused the analysis in the background; it continues when the app is in front.
        var pausedInBackground = false
        var analysingVideos = false
        /// The day's photos could not be read (the session ended without a source).
        var lostSource = false
    }

    enum Outcome: Equatable {
        case keepWaiting
        case done
        case stopped
        case failed
    }

    static func outcome(_ s: Signals) -> Outcome {
        if s.lostSource { return .failed }
        if s.stoppedByUser { return s.sessionRunning || s.analysingVideos ? .keepWaiting : .stopped }
        // A pause in the background leaves the list "settled" early; the analysis goes on when the app is back.
        if s.pausedInBackground { return .keepWaiting }
        if s.settled && !s.sessionRunning && !s.analysingVideos { return .done }
        return .keepWaiting
    }
}

// MARK: - Words

enum BestDaysWording {
    static let sectionTitle = "Days"
    static let selectAll = "Select All"
    static let clear = "Clear"
    static let showEarlier = "Show Earlier Days"
    static let noDays = "No photos in these days."
    static let waiting = "Waiting"
    static let starting = "Starting\u{2026}"
    static let view = "View"
    static let retry = "Retry"
    static let remove = "Remove"
    static let stop = "Stop"
    static let runAgain = "Run Again"
    static let stoppedByYou = "Stopped"
    static let stoppedOnClose = "Stopped when Best Photos was closed"
    static let interrupted = "Not finished when the app closed"
    static let cannotRead = "Couldn't read this day's photos. Nothing was changed."
    static let analysisChanged = "Best Photos has changed since this was run"
    static let footer = "Days run one at a time, oldest first. A checkmark means the day is done; its picks are kept on this device until you forget them."
    static let busyFooter = "Best Photos is working through the days below, also after you close this screen. Stop it to choose something else."
    static let notFinishedOvernight = "Not finished overnight; it continues next time"
    static let forget = "Forget Finished Days\u{2026}"
    static let forgetButton = "Forget"
    static let forgetMessage = "Only the app's list of picks is removed. Nothing in Photos is deleted: no photos, favorites or albums."

    /// "Dec 20, 2026", the way the app names a day elsewhere (the day's results use the same title).
    static func dayName(_ day: BestDayKey, calendar: Calendar = .current, locale: Locale = .current) -> String {
        let style = Date.FormatStyle(date: .abbreviated, time: .omitted, locale: locale, calendar: calendar, timeZone: calendar.timeZone)
        return day.date(calendar: calendar).formatted(style)
    }

    /// "Find Best Photos for 4 Days", or for one day "Find Best Photos for Dec 20, 2026".
    static func findButton(_ days: [BestDayKey], calendar: Calendar = .current, locale: Locale = .current) -> String {
        switch days.count {
        case 0: return "Find Best Photos"
        case 1: return "Find Best Photos for " + dayName(days[0], calendar: calendar, locale: locale)
        default: return "Find Best Photos for \(days.count.formatted(.number.locale(locale))) Days"
        }
    }

    /// "Resume 3 Days" / "Resume 1 Day".
    static func resumeButton(_ count: Int) -> String {
        count == 1 ? "Resume 1 Day" : "Resume \(count.formatted()) Days"
    }

    /// "Forget 5 finished days?"
    static func forgetTitle(_ count: Int) -> String {
        count == 1 ? "Forget 1 finished day?" : "Forget \(count.formatted()) finished days?"
    }

    /// "12 new photos since this was run".
    static func newPhotos(_ count: Int) -> String {
        count == 1 ? "1 new photo since this was run" : "\(count.formatted()) new photos since this was run"
    }

    /// "240 photos" for a day not run yet.
    static func photoCount(_ count: Int?) -> String? {
        count.map { $0 == 1 ? "1 photo" : "\($0.formatted()) photos" }
    }

    /// "120 of 400 analyzed", or "Starting…" before the count is known.
    static func progress(done: Int, total: Int) -> String {
        total > 0 ? "\(min(done, total).formatted()) of \(total.formatted()) analyzed" : starting
    }

    /// "12 picks" (or "No picks" for a day without any).
    static func picks(_ count: Int) -> String {
        switch count {
        case 0: return "No picks"
        case 1: return "1 pick"
        default: return "\(count.formatted()) picks"
        }
    }

    /// The second line of a row.
    static func detail(_ state: BestDayRowState, record: BestDayRecord?, count: Int?) -> String? {
        switch state {
        case .notRun: return photoCount(count)
        case .waiting: return waiting
        case .running: return starting
        case .done(.upToDate): return record.map { picks($0.picks.count) }
        case .done(.newPhotos(let added)): return newPhotos(added)
        case .done(.analysisChanged): return analysisChanged
        case .stopped(let reason), .failed(let reason): return reason
        }
    }

    /// "12 picks · run Dec 22, 2026 at 3:10 PM" above a finished day's saved picks.
    static func savedHeader(_ record: BestDayRecord, calendar: Calendar = .current, locale: Locale = .current) -> String {
        let style = Date.FormatStyle(date: .abbreviated, time: .shortened, locale: locale, calendar: calendar, timeZone: calendar.timeZone)
        return picks(record.picks.count) + " \u{00B7} run " + record.ranAt.formatted(style)
    }

    /// Spoken for a row: the day, then what the row says, then whether it is ticked.
    static func accessibility(day: String, detail: String?, selected: Bool) -> String {
        [day, detail, selected ? "Selected" : nil].compactMap { $0 }.joined(separator: ", ")
    }
}
