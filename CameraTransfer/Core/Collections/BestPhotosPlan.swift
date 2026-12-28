import Foundation

// Best Photos (screen 40): one feature for any date range (was Best of the Day and Best of Trip). The
// ranking is Best of the Day's (BestOfDay.run, unchanged); this layer only picks the amount asked for with
// a minimum per day, groups the picks by day and words the summary. Pure and unit-tested.

/// A date range: [start, end) in local days.
struct BestPhotosRange: Hashable, Sendable {
    var start: Date
    var end: Date

    enum Preset: String, CaseIterable, Identifiable, Sendable {
        case today, yesterday, thisWeek, lastTrip

        var id: String { rawValue }
        var label: String {
            switch self {
            case .today: return "Today"
            case .yesterday: return "Yesterday"
            case .thisWeek: return "This Week"
            case .lastTrip: return "Last Trip"
            }
        }
    }

    static func preset(_ preset: Preset, now: Date, calendar: Calendar = .current, lastTrip: BestPhotosRange? = nil) -> BestPhotosRange? {
        let today = calendar.startOfDay(for: now)
        // The start of the day `offset` days from today. Counted from midday and then taken to that day's
        // start: where the clocks change at midnight a day can start at 1:00, and adding days to that start
        // would land an hour into the other day (or miss its first hour).
        func dayStart(_ offset: Int) -> Date {
            let midday = calendar.date(byAdding: .hour, value: 12, to: today) ?? today.addingTimeInterval(43_200)
            let shifted = calendar.date(byAdding: .day, value: offset, to: midday) ?? midday.addingTimeInterval(Double(offset) * 86_400)
            return calendar.startOfDay(for: shifted)
        }
        let tomorrow = dayStart(1)
        switch preset {
        case .today: return BestPhotosRange(start: today, end: tomorrow)
        case .yesterday: return BestPhotosRange(start: dayStart(-1), end: today)
        case .thisWeek: return BestPhotosRange(start: dayStart(-6), end: tomorrow)
        case .lastTrip: return lastTrip
        }
    }

    /// Days covered.
    func days(_ calendar: Calendar = .current) -> Int {
        max(1, calendar.dateComponents([.day], from: calendar.startOfDay(for: start), to: calendar.startOfDay(for: end)).day ?? 1)
    }

    /// "Dec 5 – 13" or "Sat, Dec 12"
    func label(_ calendar: Calendar = .current, now: Date = Date()) -> String {
        let last = end.addingTimeInterval(-1)
        if calendar.isDate(start, inSameDayAs: last) { return StorySuggester.dayName(start, now: now, calendar: calendar) }
        return StorySuggester.dayRange(start, last, calendar: calendar)
    }
}

enum BestPhotosPlan {
    static let amounts = [10, 20, 40, 80]
    /// Above this many items the app asks before analysing.
    static let askAbove = 3_000

    /// A day's picks, best first.
    struct Day: Hashable, Sendable, Identifiable {
        var date: Date
        var ids: [CullContentID]
        var id: Date { date }
    }

    /// Picks `amount` from the ranked list (best first): first up to `minPerDay` from each day, then the
    /// best of the rest. Items without a date go to the end of their own group.
    static func choose(_ ranked: [CullContentID], dates: [CullContentID: Date], amount: Int, minPerDay: Int,
                       calendar: Calendar = .current) -> [CullContentID] {
        guard amount > 0 else { return [] }
        var chosen: [CullContentID] = []
        var taken = Set<CullContentID>()
        var perDay: [Date: Int] = [:]
        let days = Set(ranked.compactMap { dates[$0].map { calendar.startOfDay(for: $0) } })
        let floor = days.count * minPerDay <= amount ? minPerDay : max(1, amount / max(1, days.count))
        for id in ranked where chosen.count < amount {
            guard let date = dates[id] else { continue }
            let day = calendar.startOfDay(for: date)
            if perDay[day, default: 0] < floor {
                chosen.append(id)
                taken.insert(id)
                perDay[day, default: 0] += 1
            }
        }
        for id in ranked where chosen.count < amount && !taken.contains(id) {
            chosen.append(id)
            taken.insert(id)
        }
        // Back to rank order.
        let order = Dictionary(ranked.enumerated().map { ($1, $0) }, uniquingKeysWith: { first, _ in first })
        return chosen.sorted { (order[$0] ?? 0) < (order[$1] ?? 0) }
    }

    /// The amount asked for counts only photos that were not favorites when the run started. Every
    /// favorite from before (`existingFavorites`) that the list surfaces is shown as well, in addition:
    /// "about 40" means about 40 new suggestions, however many favorites there already are. Rank order is kept.
    static func choosePlusFavorites(_ ranked: [CullContentID], dates: [CullContentID: Date], amount: Int, minPerDay: Int,
                                    existingFavorites: Set<CullContentID>, calendar: Calendar = .current) -> [CullContentID] {
        let others = ranked.filter { !existingFavorites.contains($0) }
        let fresh = Set(choose(others, dates: dates, amount: amount, minPerDay: minPerDay, calendar: calendar))
        return ranked.filter { existingFavorites.contains($0) || fresh.contains($0) }
    }

    /// Picks grouped by day (newest day first), rank order inside a day.
    static func days(_ picks: [CullContentID], dates: [CullContentID: Date], calendar: Calendar = .current) -> [Day] {
        var groups: [Date: [CullContentID]] = [:]
        var undated: [CullContentID] = []
        for id in picks {
            if let date = dates[id] { groups[calendar.startOfDay(for: date), default: []].append(id) } else { undated.append(id) }
        }
        var result = groups.map { Day(date: $0.key, ids: $0.value) }.sorted { $0.date > $1.date }
        if !undated.isEmpty { result.append(Day(date: .distantPast, ids: undated)) }
        return result
    }

    /// "40 suggested from 2,846 photos and 64 videos, at least 2 from each of the 9 days."
    static func summary(picked: Int, photos: Int, videos: Int, days: [Day], earlierFavorites: Int = 0) -> String {
        let number = NumberFormatter.localizedString(from: NSNumber(value: photos), number: .decimal)
        var text = "\(picked - earlierFavorites) suggested"
        if earlierFavorites > 0 {
            text += ", plus \(earlierFavorites) \(earlierFavorites == 1 ? "favorite" : "favorites") you already had,"
        }
        text += " from \(number) \(photos == 1 ? "photo" : "photos")"
        if videos > 0 { text += " and \(videos) \(videos == 1 ? "video" : "videos")" }
        let dated = days.filter { $0.date != .distantPast }
        if dated.count > 1, let least = dated.map(\.ids.count).min() {
            text += ", at least \(least) from each of the \(dated.count) days"
        }
        return text + "."
    }

    /// "Analyze 12,400 photos? About 20 minutes on this iPhone."
    static func question(photos: Int, measuredSecondsPerPhoto: Double? = AnalysisEstimate.storedRate(),
                         device: String = DeviceWords.word) -> (title: String, message: String) {
        let number = NumberFormatter.localizedString(from: NSNumber(value: photos), number: .decimal)
        let range = AnalysisEstimate.rangeText(photos: photos, measured: measuredSecondsPerPhoto)
        return (photos == 1 ? "Analyze 1 photo?" : "Analyze \(number) photos?",
                "\(range) on this \(device). Photos analyzed before are skipped. You can keep using the app.")
    }

    /// The bottom button: share the hearted ones, or add all to an album when none are hearted.
    static func mainAction(favorites: Int, picked: Int) -> String {
        favorites > 0 ? "Share \(favorites) \(favorites == 1 ? "Favorite" : "Favorites")\u{2026}" : "Add \(picked) to an Album\u{2026}"
    }
}

/// The dates a person picks by hand, as a range of whole days. Either order is accepted (the earlier
/// day starts the range), so no pick can be refused.
enum BestPhotosDates {
    static func range(from first: Date, to second: Date, calendar: Calendar) -> BestPhotosRange {
        let a = calendar.startOfDay(for: min(first, second))
        let lastDay = calendar.startOfDay(for: max(first, second))
        let end = calendar.date(byAdding: .day, value: 1, to: lastDay) ?? lastDay.addingTimeInterval(86_400)
        return BestPhotosRange(start: a, end: end)
    }

    /// The last whole day inside a range (its end is the start of the day after).
    static func lastDay(of range: BestPhotosRange, calendar: Calendar) -> Date {
        let day = calendar.startOfDay(for: range.end.addingTimeInterval(-1))
        return max(day, calendar.startOfDay(for: range.start))
    }
}
