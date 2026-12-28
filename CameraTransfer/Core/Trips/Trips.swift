import Foundation

// Trips: the photos the app knows about, grouped into trips by the days they were taken, each trip split
// into days that say in words what is done ("Imported 212 · 14 bursts to review · Best not picked").
// This file is the pure part (the facts per day, the grouping, the owner's edits and the words), unit-tested
// in TripsTests. The loader (TripsLoader) reads the app's own records, and Photos only with Full access.
//
// Days are capture days as the app already reads them: an import's capture times are the camera's clock
// (stored as UTC, `CaptureTime`), so they are read in UTC like trip albums and Learn; a Photos day is a day
// of the phone's calendar, as Best Photos and Cull's "day" scope read it. Nothing is guessed about time
// zones or wrong camera clocks: a photo stays on the day its capture time says.

/// What is known about one capture day.
struct TripDayFacts: Equatable, Sendable {
    var day: BestDayKey
    /// Photos and videos in Apple Photos taken that day (0 without Full access, or none).
    var photos = 0
    /// Items this app's imports added to Photos that were taken that day.
    var imported = 0
    /// Bursts still to review in culls of only this day.
    var burstsToReview = 0
    /// A cull of several days, this one among them, still has bursts to review.
    var inLongerCullToReview = false
    /// A cull covering this day is fully reviewed.
    var culled = false
    /// Analysed overnight, not opened since.
    var analyzedNotOpened = false
    /// Best Photos picks remembered for the day (0: not picked).
    var bestPicks = 0
    /// Photos local identifiers to show (Best Photos picks first), at most `TripDayFacts.maxThumbnails`.
    var thumbnails: [String] = []

    static let maxThumbnails = 6

    /// Photos taken that day, as far as the app knows.
    var photoCount: Int { max(photos, imported) }

    /// Bursts are waiting in a cull that holds this day.
    var needsReview: Bool { burstsToReview > 0 || inLongerCullToReview }

    /// Anything at all is known about the day.
    var hasContent: Bool {
        photos > 0 || imported > 0 || burstsToReview > 0 || inLongerCullToReview || culled || analyzedNotOpened || bestPicks > 0
    }
}

/// One trip: consecutive capture days (a rest day in the middle does not split it), oldest day first.
struct Trip: Identifiable, Equatable, Sendable {
    var days: [TripDayFacts]
    /// The owner's name for the trip (nil: named by its dates).
    var name: String?

    /// The first day: the trip's identity, also for its stored name.
    var id: String { days.first?.day.text ?? "" }
    var start: BestDayKey? { days.first?.day }
    var end: BestDayKey? { days.last?.day }

    var photoCount: Int { days.reduce(0) { $0 + $1.photoCount } }
    var daysToReview: Int { days.filter(\.needsReview).count }

    /// "12–19 Dec", or the owner's name. The year is left out when the whole trip is in `currentYear`.
    func title(currentYear: Int, locale: Locale = .current) -> String {
        if let name, !name.isEmpty { return name }
        guard let start, let end else { return "" }
        return TripAlbumNaming.name(start: TripCalendar.date(start), end: TripCalendar.date(end),
                                    omittingYear: currentYear, locale: locale)
    }
}

/// Day arithmetic on day keys (a key is a calendar day, read as midnight UTC like trip album names).
enum TripCalendar {
    static func date(_ key: BestDayKey) -> Date { key.date(calendar: TripAlbumNaming.calendar) }

    /// Whole days since 1 Jan 1970 for a key.
    static func index(_ key: BestDayKey) -> Int {
        Int((date(key).timeIntervalSince1970 / 86_400).rounded(.down))
    }
}

/// The owner's changes to the automatic grouping, kept in the app's own storage (`TripEditsStore`).
/// Days are stored as "2026-12-20".
struct TripEdits: Codable, Equatable, Sendable {
    static let currentVersion = 1
    var version = TripEdits.currentVersion
    /// Trip names, by the trip's first day.
    var names: [String: String] = [:]
    /// A new trip starts on these days although the rule would continue the trip before.
    var splitBefore: Set<String> = []
    /// These days continue the trip before although the rule would start a new one.
    var joinBefore: Set<String> = []

    var isEmpty: Bool { names.isEmpty && splitBefore.isEmpty && joinBefore.isEmpty }

    /// Names `trip` (an empty name goes back to the dates). The name is kept under its first day; a name an
    /// earlier first day left on a later day is moved there.
    mutating func rename(_ trip: Trip, to text: String) {
        let cleaned = TripEdits.clean(text)
        clearNames(trip)
        names[trip.id] = cleaned.isEmpty ? nil : cleaned
    }

    /// The trip's name: the one kept on its earliest named day (a day added before the first keeps the name).
    func name(of days: [TripDayFacts]) -> String? {
        days.lazy.compactMap { names[$0.day.text] }.first
    }

    private mutating func clearNames(_ trip: Trip) {
        for facts in trip.days { names[facts.day.text] = nil }
    }

    /// Joins `trip` to the trip before it (`previous`). The earlier trip keeps its name; when it has none,
    /// the later trip's name carries over.
    mutating func merge(_ trip: Trip, intoPrevious previous: Trip) {
        guard let first = trip.start, let last = previous.end else { return }
        splitBefore.remove(first.text)
        if TripCalendar.index(first) - TripCalendar.index(last) > TripGrouping.maxDayStep {
            joinBefore.insert(first.text)
        }
        let kept = name(of: previous.days) ?? name(of: trip.days)
        clearNames(previous)
        clearNames(trip)
        names[previous.id] = kept
    }

    /// Starts a new trip on `day`, which must be a day of `trip` after its first. The earlier part keeps
    /// the trip's name; the new trip is named by its dates.
    mutating func split(_ trip: Trip, before day: BestDayKey) {
        guard let index = trip.days.firstIndex(where: { $0.day == day }), index > 0 else { return }
        let before = trip.days[index - 1].day
        joinBefore.remove(day.text)
        if TripCalendar.index(day) - TripCalendar.index(before) <= TripGrouping.maxDayStep {
            splitBefore.insert(day.text)
        }
        let kept = name(of: trip.days)
        clearNames(trip)
        names[trip.id] = kept
    }

    static let maxNameLength = 60

    static func clean(_ text: String) -> String {
        let oneLine = text.components(separatedBy: .newlines).joined(separator: " ")
        return String(oneLine.trimmingCharacters(in: .whitespaces).prefix(maxNameLength))
    }
}

enum TripGrouping {
    /// The trip rule of trip albums (`TripAlbumPlanner.tripGap`, shots less than two days apart are one
    /// trip) on whole days: days at most this many days apart are one trip, so one day without photos in
    /// the middle does not split a trip and two do.
    static let maxDayStep = Int((TripAlbumPlanner.tripGap / 86_400).rounded(.down))

    /// Trips from `days` (any order; days with nothing known are left out), newest trip first.
    static func group(_ days: [TripDayFacts], edits: TripEdits = TripEdits()) -> [Trip] {
        let sorted = days.filter(\.hasContent).sorted { $0.day < $1.day }
        var groups: [[TripDayFacts]] = []
        for facts in sorted {
            if let last = groups.last?.last {
                var continues = TripCalendar.index(facts.day) - TripCalendar.index(last.day) <= maxDayStep
                if edits.splitBefore.contains(facts.day.text) { continues = false }
                if edits.joinBefore.contains(facts.day.text) { continues = true }
                if continues {
                    groups[groups.count - 1].append(facts)
                    continue
                }
            }
            groups.append([facts])
        }
        return groups.reversed().map { days in
            Trip(days: days, name: edits.name(of: days))
        }
    }

    /// The trip before `trip` in time (in the newest-first list `trips`).
    static func previous(of trip: Trip, in trips: [Trip]) -> Trip? {
        guard let index = trips.firstIndex(where: { $0.id == trip.id }), index + 1 < trips.count else { return nil }
        return trips[index + 1]
    }
}

// MARK: - From the app's records

/// A day of the Photos library (Full access only): how many photos and a few identifiers to show.
struct TripLibraryDay: Equatable, Sendable {
    var count = 0
    var sample: [String] = []
}

enum TripFactsBuilder {
    /// A cull longer than this is not a trip's (a "recent" or "all" scope); it is left out.
    static let longestCullDays = 31

    /// The facts per day, oldest first. `calendar` is the phone's (Photos days); import capture days are
    /// read in UTC (the camera's clock).
    static func build(history: [ImportHistoryEntry], culls: [CullSessionRecord], bestDays: [BestDayRecord],
                      library: [BestDayKey: TripLibraryDay], calendar: Calendar = .current) -> [TripDayFacts] {
        var byDay: [BestDayKey: TripDayFacts] = [:]
        func edit(_ key: BestDayKey, _ change: (inout TripDayFacts) -> Void) {
            var facts = byDay[key] ?? TripDayFacts(day: key)
            change(&facts)
            byDay[key] = facts
        }
        for entry in history {
            for (text, count) in entry.captureDays ?? [:] where count > 0 {
                guard let key = BestDayKey(text: text) else { continue }
                edit(key) { $0.imported += count }
            }
        }
        for record in culls {
            let days = cullDays(record, calendar: calendar)
            guard !days.isEmpty else { continue }
            let toReview = record.burstsToReview
            for key in days {
                edit(key) { facts in
                    if record.addedOvernight || toReview == nil {
                        facts.analyzedNotOpened = true
                    } else if let toReview, toReview > 0 {
                        if days.count == 1 { facts.burstsToReview += toReview } else { facts.inLongerCullToReview = true }
                    } else if record.analysisComplete {
                        facts.culled = true
                    }
                    if let asset = record.thumbnailAssetID, !facts.thumbnails.contains(asset),
                       facts.thumbnails.count < TripDayFacts.maxThumbnails {
                        facts.thumbnails.append(asset)
                    }
                }
            }
        }
        for record in bestDays where !record.picks.isEmpty {
            edit(record.day) { facts in
                facts.bestPicks = record.picks.count
                let picks = record.assets.filter { !$0.isVideo }.map(\.identifier)
                facts.thumbnails = Array((picks + facts.thumbnails.filter { !picks.contains($0) }).prefix(TripDayFacts.maxThumbnails))
            }
        }
        for (key, day) in library where day.count > 0 {
            edit(key) { facts in
                facts.photos = day.count
                for identifier in day.sample where facts.thumbnails.count < TripDayFacts.maxThumbnails
                    && !facts.thumbnails.contains(identifier) {
                    facts.thumbnails.append(identifier)
                }
            }
        }
        return byDay.values.filter(\.hasContent).sorted { $0.day < $1.day }
    }

    /// The capture days a cull covers: its Photos day, or the days from its first to its last photo (a
    /// card's capture times are the camera's clock, read in UTC). None when not known or too long.
    static func cullDays(_ record: CullSessionRecord, calendar: Calendar = .current) -> [BestDayKey] {
        if case .day(let date)? = record.photosScope { return [BestDayKey(date, calendar: calendar)] }
        guard let first = record.firstDate, let last = record.lastDate else { return [] }
        let reading = record.kind == .photos ? calendar : TripAlbumNaming.calendar
        let a = BestDayKey(min(first, last), calendar: reading)
        let b = BestDayKey(max(first, last), calendar: reading)
        let span = TripCalendar.index(b) - TripCalendar.index(a)
        guard span >= 0, span < longestCullDays else { return [] }
        return (0...span).compactMap { offset in
            TripAlbumNaming.calendar.date(byAdding: .day, value: offset, to: TripCalendar.date(a))
                .map { TripAlbumNaming.dayKey($0) }
        }
    }
}

// MARK: - Words

enum TripWording {
    static let title = "Trips"
    static let entrySubtitle = "Your photos by trip and day"
    static let appRecordsOnly = "Full Photos access is off, so trips come only from this app's imports and culls."
    static let empty = "No trips yet. Import or cull some photos and they appear here, grouped by the days they were taken."
    static let rename = "Rename Trip\u{2026}"
    static let mergeEarlier = "Join With Earlier Trip"
    static let splitHere = "Start New Trip Here"
    static let saveAlbum = "Save Trip Album\u{2026}"
    static let reviewBursts = "Review Bursts"
    static let bestPhotos = "Best Photos for This Day"
    static let noPhotosAccess = "Review Bursts, Best Photos and Save Trip Album need access to your photos."
    static let groupingNote = "Days less than two days apart are one trip. A photo counts on the day its capture time says; a camera with a wrong clock puts it on another day."

    /// "Imported 212 · 14 bursts to review · Best not picked". Parts with nothing to say are left out.
    static func dayLine(_ facts: TripDayFacts, locale: Locale = .current) -> String {
        var parts: [String] = []
        if facts.imported > 0 {
            parts.append("Imported " + number(facts.imported, locale))
        } else if facts.photos > 0 {
            parts.append(count(facts.photos, "photo", locale))
        }
        if facts.burstsToReview > 0 {
            parts.append(count(facts.burstsToReview, "burst", locale) + " to review")
        } else if facts.inLongerCullToReview {
            parts.append("Bursts to review")
        } else if facts.culled {
            parts.append("Culled")
        } else if facts.analyzedNotOpened {
            parts.append("Analyzed, not reviewed")
        } else if facts.photoCount > 0 {
            parts.append("Not culled")
        }
        if facts.bestPicks > 0 {
            parts.append("Best picked")
        } else if facts.photoCount > 0 {
            parts.append("Best not picked")
        }
        return parts.joined(separator: " \u{00B7} ")
    }

    /// "4 days · 1,212 photos · 2 days to review".
    static func tripLine(_ trip: Trip, locale: Locale = .current) -> String {
        var parts = [count(trip.days.count, "day", locale)]
        if trip.photoCount > 0 { parts.append(count(trip.photoCount, "photo", locale)) }
        if trip.daysToReview > 0 {
            parts.append(trip.daysToReview == 1 ? "1 day to review" : number(trip.daysToReview, locale) + " days to review")
        }
        return parts.joined(separator: " \u{00B7} ")
    }

    /// "Sat 12 Dec" (with the year when it is not `currentYear`): day before month, as trip names are.
    static func dayTitle(_ key: BestDayKey, currentYear: Int, locale: Locale = .current) -> String {
        let calendar = TripAlbumNaming.calendar
        let date = TripCalendar.date(key)
        let parts = calendar.dateComponents([.year, .month, .day, .weekday], from: date)
        let months = TripAlbumNaming.monthSymbols(for: locale)
        let formatter = DateFormatter()
        formatter.locale = locale
        let weekdays = formatter.shortStandaloneWeekdaySymbols ?? []
        let weekday = weekdays.count == 7 ? weekdays[((parts.weekday ?? 1) - 1) % 7] : ""
        let month = months[min(max(parts.month ?? 1, 1), months.count) - 1]
        var text = "\(parts.day ?? 1) \(month)"
        if parts.year != currentYear { text += " \(parts.year ?? 0)" }
        return weekday.isEmpty ? text : weekday + " " + text
    }

    /// Spoken for a day row: "Saturday 12 December: Imported 212, 14 bursts to review".
    static func dayAccessibility(_ facts: TripDayFacts, currentYear: Int, locale: Locale = .current) -> String {
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.calendar = TripAlbumNaming.calendar
        formatter.timeZone = TripAlbumNaming.calendar.timeZone
        formatter.setLocalizedDateFormatFromTemplate("EEEEdMMMM")
        let line = dayLine(facts, locale: locale).replacingOccurrences(of: " \u{00B7} ", with: ", ")
        return formatter.string(from: TripCalendar.date(facts.day)) + (line.isEmpty ? "" : ": " + line)
    }

    static func number(_ value: Int, _ locale: Locale) -> String { value.formatted(.number.locale(locale)) }

    static func count(_ value: Int, _ noun: String, _ locale: Locale) -> String {
        value == 1 ? "1 \(noun)" : "\(number(value, locale)) \(noun)s"
    }
}
