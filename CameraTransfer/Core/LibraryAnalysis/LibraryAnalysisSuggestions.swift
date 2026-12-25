import Foundation

// Suggested favorites and slide backgrounds: from the best-scoring stored photos, one per burst or moment,
// spread across years and days rather than all from one trip. Pure and unit-tested.

struct LASuggestion: Identifiable, Equatable, Sendable {
    var id: String
    var score: Double
    var created: Double?
    var year: Int
    var width: Int
    var height: Int
    var slide: LASlideMeasure?
}

enum LASuggestions {
    /// Photos closer together than this (seconds) are one moment: only the best is suggested.
    static let momentWindow: TimeInterval = 90
    /// At most this many suggestions from one calendar day.
    static let perDay = 2
    static let favoriteLimit = 60
    static let slideLimit = 40
    /// Below this aesthetics score (0...1) a photo is not suggested as a favorite.
    static let minimumFavoriteScore = 0.62

    /// Suggested favorites: not favorites, not utility images or screenshots, scored well; de-duplicated
    /// and spread across years. `candidates` come best first.
    static func favorites(_ candidates: [LARecord], dismissed: Set<String> = [], limit: Int = favoriteLimit,
                          calendar: Calendar = .current) -> [LASuggestion] {
        let eligible = candidates.filter { record in
            record.status == .done && !record.stub.favorite && !record.pixels.isUtility && !record.isScreenshot
                && !dismissed.contains(record.id) && (record.pixels.aesthetics ?? 0) >= minimumFavoriteScore
        }
        return pick(eligible.map { suggestion($0, score: $0.pixels.aesthetics ?? 0, calendar: calendar) },
                    burstOf: Dictionary(eligible.map { ($0.id, $0.stub.burstID) }, uniquingKeysWith: { a, _ in a }),
                    limit: limit, perDay: perDay, calendar: calendar)
    }

    /// Slide backgrounds: candidates with a slide score, best first, one per moment, spread across years.
    static func slides(_ candidates: [LARecord], dismissed: Set<String> = [], limit: Int = slideLimit,
                       calendar: Calendar = .current) -> [LASuggestion] {
        let eligible = candidates.filter { $0.status == .done && $0.slideScore != nil && !dismissed.contains($0.id) && !$0.pixels.isUtility }
        return pick(eligible.map { suggestion($0, score: $0.slideScore ?? 0, calendar: calendar) },
                    burstOf: Dictionary(eligible.map { ($0.id, $0.stub.burstID) }, uniquingKeysWith: { a, _ in a }),
                    limit: limit, perDay: perDay + 1, calendar: calendar)
    }

    static func suggestion(_ record: LARecord, score: Double, calendar: Calendar) -> LASuggestion {
        LASuggestion(id: record.id, score: score, created: record.stub.created, year: record.stub.year(calendar: calendar),
                     width: record.stub.pixelWidth, height: record.stub.pixelHeight, slide: record.pixels.slide)
    }

    /// The picking rule: best first; skip a photo of a burst or moment already picked and days that have
    /// enough; each year gets an equal share first, then the rest is filled by score. The result is ordered
    /// newest year first, best first within a year.
    static func pick(_ items: [LASuggestion], burstOf: [String: String?], limit: Int, perDay: Int,
                     calendar: Calendar) -> [LASuggestion] {
        guard limit > 0, !items.isEmpty else { return [] }
        let sorted = items.sorted { $0.score != $1.score ? $0.score > $1.score : $0.id < $1.id }
        // First, de-duplicate: one per burst, one per moment, `perDay` per day.
        var kept: [LASuggestion] = []
        var bursts = Set<String>()
        var times: [Double] = []
        var days: [String: Int] = [:]
        for item in sorted {
            if let burst = burstOf[item.id] ?? nil {
                if bursts.contains(burst) { continue }
            }
            if let created = item.created, times.contains(where: { abs($0 - created) < momentWindow }) { continue }
            let day = item.created.map { dayKey($0, calendar: calendar) } ?? "none"
            if day != "none", days[day, default: 0] >= perDay { continue }
            if let burst = burstOf[item.id] ?? nil { bursts.insert(burst) }
            if let created = item.created { times.append(created) }
            days[day, default: 0] += 1
            kept.append(item)
        }
        // Then spread across years: an equal share per year first, the rest by score.
        let byYear = Dictionary(grouping: kept, by: \.year)
        let quota = max(1, Int((Double(limit) / Double(max(1, byYear.count))).rounded(.up)))
        var chosen = Set<String>()
        var result: [LASuggestion] = []
        for year in byYear.keys.sorted(by: >) {
            for item in (byYear[year] ?? []).prefix(quota) where result.count < limit {
                result.append(item)
                chosen.insert(item.id)
            }
        }
        if result.count < limit {
            for item in kept where !chosen.contains(item.id) && result.count < limit {
                result.append(item)
                chosen.insert(item.id)
            }
        }
        return result.sorted { $0.year != $1.year ? $0.year > $1.year : ($0.score != $1.score ? $0.score > $1.score : $0.id < $1.id) }
    }

    static func dayKey(_ seconds: Double, calendar: Calendar) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: Date(timeIntervalSince1970: seconds))
        return "\(parts.year ?? 0)-\(parts.month ?? 0)-\(parts.day ?? 0)"
    }

    /// Years present, newest first (for the year filter).
    static func years(_ items: [LASuggestion]) -> [Int] {
        Array(Set(items.map(\.year))).sorted(by: >)
    }
}

/// Words for the suggestion grids.
enum LASuggestionWording {
    static let favoritesTitle = "Suggested Favorites"
    static let slidesTitle = "Slide Backgrounds"
    static let albumTitle = "Slide Backgrounds"

    static func favoritesHeadline(_ count: Int, years: Int) -> String {
        guard count > 0 else { return "No suggestions yet. They appear as photos are analyzed." }
        let photos = count == 1 ? "1 photo" : "\(count) photos"
        let span = years > 1 ? " from \(years) years" : ""
        return "\(photos)\(span) that score well but are not favorites."
    }

    static func slidesHeadline(_ count: Int) -> String {
        guard count > 0 else { return "No slide backgrounds yet. They appear as photos are analyzed." }
        return count == 1 ? "1 photo with a calm area for a title." : "\(count) photos with a calm area for a title."
    }

    static func favoriteThese(_ count: Int) -> String {
        count == 1 ? "Favorite This Photo" : "Favorite These \(count)"
    }

    static func addToAlbum(_ count: Int) -> String {
        count == 1 ? "Add 1 to \u{201C}\(albumTitle)\u{201D}" : "Add \(count) to \u{201C}\(albumTitle)\u{201D}"
    }

    static func textArea(_ measure: LASlideMeasure) -> String {
        let tone = measure.tone == .dark ? "dark text" : "light text"
        return "Room for \(tone) on the \(measure.side.words)"
    }
}
