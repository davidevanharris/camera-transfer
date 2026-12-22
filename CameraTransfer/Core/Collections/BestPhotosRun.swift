import Foundation

// Best Photos: saved runs. Each run is one small JSON file in Application Support (BestPhotosRuns/), so a
// run can be reopened later. A record holds dates, counts and the identifiers the feature already uses
// (pick ids, the favorite baseline and the new-favorites log); no photo data and nothing about who is in a
// picture. Removing a run deletes only this record: nothing in Photos is touched. Pure and unit-tested; no
// part of it needs the photo library.

struct BestPhotosRun: Codable, Equatable, Identifiable, Sendable {
    enum State: String, Codable, Sendable {
        case analysing
        case finished
    }

    /// The most runs kept; the oldest records beyond this are dropped.
    static let cap = 20
    static let maxTitleLength = 60

    var id: UUID
    var created: Date
    /// The dates asked for; `end` is the start of the day after the last day.
    var start: Date
    var end: Date
    var amount: Int
    var state: State
    /// Photos analysed and in the run (while analysing; 0 when not known yet).
    var done: Int
    var total: Int
    /// The suggestions in order, kept once the run is finished.
    var picks: [CullContentID]
    /// What the new-favorites session knew: favorites from before the run, and what was seen of each pick.
    var baseline: FavoriteBaseline
    var log: FavoriteSessionLog
    /// The album named for this session ("a new album for each session"), and the picks already handed to it.
    var albumName: String?
    var albumHandled: [CullContentID]
    /// New favorites at the last save (for the list row; the screen counts them again once reopened).
    var newFavoriteCount: Int
    /// A name the owner chose.
    var title: String?

    init(id: UUID = UUID(), created: Date = Date(), start: Date, end: Date, amount: Int, state: State = .analysing,
         done: Int = 0, total: Int = 0, picks: [CullContentID] = [], baseline: FavoriteBaseline = FavoriteBaseline(),
         log: FavoriteSessionLog = FavoriteSessionLog(), albumName: String? = nil, albumHandled: [CullContentID] = [],
         newFavoriteCount: Int = 0, title: String? = nil) {
        self.id = id
        self.created = created
        self.start = start
        self.end = end
        self.amount = amount
        self.state = state
        self.done = done
        self.total = total
        self.picks = picks
        self.baseline = baseline
        self.log = log
        self.albumName = albumName
        self.albumHandled = albumHandled
        self.newFavoriteCount = newFavoriteCount
        self.title = title
    }

    /// A record that makes sense: dates in order, an amount, no negative counts.
    var isUsable: Bool { end > start && amount > 0 && done >= 0 && total >= 0 }

    var isFinished: Bool { state == .finished }

    /// A name of at most `maxTitleLength` characters, or nil when blank.
    static func cleanTitle(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : String(trimmed.prefix(maxTitleLength))
    }
}

extension BestPhotosRun {
    /// Fields added in later versions may be missing from saved runs: each has a default, so a new field
    /// never makes the saved runs unreadable. Only the run's identity, dates and amount are required.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(id: try c.decode(UUID.self, forKey: .id),
                  created: try c.decodeIfPresent(Date.self, forKey: .created) ?? Date(timeIntervalSince1970: 0),
                  start: try c.decode(Date.self, forKey: .start),
                  end: try c.decode(Date.self, forKey: .end),
                  amount: try c.decode(Int.self, forKey: .amount),
                  state: try c.decodeIfPresent(State.self, forKey: .state) ?? .analysing,
                  done: try c.decodeIfPresent(Int.self, forKey: .done) ?? 0,
                  total: try c.decodeIfPresent(Int.self, forKey: .total) ?? 0,
                  picks: try c.decodeIfPresent([CullContentID].self, forKey: .picks) ?? [],
                  baseline: try c.decodeIfPresent(FavoriteBaseline.self, forKey: .baseline) ?? FavoriteBaseline(),
                  log: try c.decodeIfPresent(FavoriteSessionLog.self, forKey: .log) ?? FavoriteSessionLog(),
                  albumName: try c.decodeIfPresent(String.self, forKey: .albumName),
                  albumHandled: try c.decodeIfPresent([CullContentID].self, forKey: .albumHandled) ?? [],
                  newFavoriteCount: try c.decodeIfPresent(Int.self, forKey: .newFavoriteCount) ?? 0,
                  title: try c.decodeIfPresent(String.self, forKey: .title))
    }
}

// MARK: - Words

enum BestPhotosRunWording {
    static let sectionTitle = "Recent Runs"
    static let removeTitle = "Remove this run from the list?"
    static let removeMessage = "Only this entry in Recent Runs is removed. Nothing in Photos is deleted: no photos, favorites or albums."
    static let removeButton = "Remove from List"
    static let renameTitle = "Name This Run"
    static let renamePlaceholder = "Name"
    static let renameFooter = "A name only helps you find the run again. It is kept on this device."

    /// "Dec 5 – 18" (same month), "Nov 28 – Dec 3", "Dec 28, 2026 – Jan 3, 2027" (two years), "Dec 5" (one day).
    /// `end` is the start of the day after the last day.
    static func dates(start: Date, end: Date, calendar: Calendar = .current, locale: Locale = .current,
                      timeZone: TimeZone? = nil) -> String {
        var calendar = calendar
        if let timeZone { calendar.timeZone = timeZone }
        let first = calendar.startOfDay(for: start)
        let lastDay = max(first, calendar.startOfDay(for: end.addingTimeInterval(-1)))
        func style(_ year: Bool, _ month: Bool) -> Date.FormatStyle {
            var format = Date.FormatStyle(date: .omitted, time: .omitted, locale: locale, calendar: calendar, timeZone: calendar.timeZone)
            if month { format = format.month(.abbreviated) }
            format = format.day()
            if year { format = format.year() }
            return format
        }
        if lastDay == first { return first.formatted(style(false, true)) }
        let a = calendar.dateComponents([.year, .month], from: first)
        let b = calendar.dateComponents([.year, .month], from: lastDay)
        if a.year != b.year {
            return first.formatted(style(true, true)) + " \u{2013} " + lastDay.formatted(style(true, true))
        }
        if a.month != b.month {
            return first.formatted(style(false, true)) + " \u{2013} " + lastDay.formatted(style(false, true))
        }
        return first.formatted(style(false, true)) + " \u{2013} " + lastDay.formatted(style(false, false))
    }

    private static func number(_ value: Int, _ locale: Locale) -> String {
        value.formatted(.number.locale(locale))
    }

    /// "Dec 5 – 18 · About 80 new · 62 picks · 14 new favorites" or
    /// "Dec 5 – 18 · not finished · 4,212 of 11,070 analysed".
    static func line(_ run: BestPhotosRun, calendar: Calendar = .current, locale: Locale = .current,
                     timeZone: TimeZone? = nil) -> String {
        var parts = [dates(start: run.start, end: run.end, calendar: calendar, locale: locale, timeZone: timeZone)]
        switch run.state {
        case .finished:
            parts.append("About \(number(run.amount, locale)) new")
            parts.append(run.picks.count == 1 ? "1 pick" : "\(number(run.picks.count, locale)) picks")
            if run.newFavoriteCount > 0 {
                parts.append(run.newFavoriteCount == 1 ? "1 new favorite" : "\(number(run.newFavoriteCount, locale)) new favorites")
            }
        case .analysing:
            parts.append("not finished")
            if run.total > 0 {
                parts.append("\(number(min(run.done, run.total), locale)) of \(number(run.total, locale)) analyzed")
            }
        }
        return parts.joined(separator: " \u{00B7} ")
    }

    /// "3 photos are no longer in the library" (shown when a reopened run lists photos that are gone).
    static func missing(_ count: Int) -> String? {
        switch count {
        case ...0: return nil
        case 1: return "1 photo is no longer in the library"
        default: return "\(count.formatted()) photos are no longer in the library"
        }
    }

    /// Spoken for a row: the name when there is one, then the line.
    static func accessibility(_ run: BestPhotosRun, calendar: Calendar = .current, locale: Locale = .current,
                              timeZone: TimeZone? = nil) -> String {
        let text = line(run, calendar: calendar, locale: locale, timeZone: timeZone)
        if let title = run.title { return title + ". " + text }
        return text
    }
}

// MARK: - The files

/// One JSON file per run. Safe to call from any thread; every call takes a lock.
final class BestPhotosRunStore: @unchecked Sendable {
    static let shared = BestPhotosRunStore()

    let directory: URL
    private let lock = NSLock()

    init(directory: URL? = nil) {
        if let directory {
            self.directory = directory
        } else {
            let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? FileManager.default.temporaryDirectory
            self.directory = support.appendingPathComponent("BestPhotosRuns", isDirectory: true)
        }
    }

    private func fileURL(_ id: UUID) -> URL {
        directory.appendingPathComponent(id.uuidString + ".json")
    }

    /// Saves (replaces) a run, then drops the oldest records beyond the cap. False when it could not be written.
    @discardableResult
    func save(_ run: BestPhotosRun) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard run.isUsable else { return false }
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let data = try JSONEncoder().encode(run)
            try data.write(to: fileURL(run.id), options: .atomic)
        } catch {
            return false
        }
        trimLocked()
        return true
    }

    /// Every readable run, newest first. Files that cannot be read, or that make no sense, are ignored.
    func loadAll() -> [BestPhotosRun] {
        lock.lock()
        defer { lock.unlock() }
        return loadAllLocked()
    }

    func load(id: UUID) -> BestPhotosRun? {
        lock.lock()
        defer { lock.unlock() }
        return read(fileURL(id))
    }

    /// Removes the record of one run (only the app's own file).
    func remove(id: UUID) {
        lock.lock()
        defer { lock.unlock() }
        try? FileManager.default.removeItem(at: fileURL(id))
    }

    /// An older install kept one unfinished request (`BestPhotosUnfinished`). It becomes an unfinished run and
    /// the old record is cleared, so it is never used again.
    @discardableResult
    func migrateUnfinished(from defaults: UserDefaults = .standard, now: Date = Date()) -> BestPhotosRun? {
        guard let old = BestPhotosUnfinished.load(from: defaults) else { return nil }
        let run = BestPhotosRun(created: now, start: old.start, end: old.end, amount: old.amount)
        guard save(run) else { return nil }
        BestPhotosUnfinished.clear(in: defaults)
        return run
    }

    private func read(_ url: URL) -> BestPhotosRun? {
        guard let data = try? Data(contentsOf: url),
              let run = try? JSONDecoder().decode(BestPhotosRun.self, from: data),
              run.isUsable, fileURL(run.id).lastPathComponent == url.lastPathComponent else { return nil }
        return run
    }

    private func jsonFiles() -> [URL] {
        let urls = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        return urls.filter { $0.pathExtension == "json" }
    }

    private func loadAllLocked() -> [BestPhotosRun] {
        let runs = jsonFiles().compactMap { read($0) }
        return runs.sorted { lhs, rhs in
            lhs.created != rhs.created ? lhs.created > rhs.created : lhs.id.uuidString < rhs.id.uuidString
        }
    }

    private func trimLocked() {
        // Counting files is cheap; reading them all is only done when there may be too many.
        guard jsonFiles().count > BestPhotosRun.cap else { return }
        for run in loadAllLocked().dropFirst(BestPhotosRun.cap) {
            try? FileManager.default.removeItem(at: fileURL(run.id))
        }
    }
}
