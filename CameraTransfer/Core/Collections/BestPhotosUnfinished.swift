import Foundation

/// The Best Photos request that was running when the app last stopped, so the screen can offer it again
/// instead of starting from "Today". The analysis itself is kept by the cull analysis cache; this only
/// remembers which dates and how many were asked for.
struct BestPhotosUnfinished: Codable, Equatable {
    var start: Date
    var end: Date
    var amount: Int

    static let key = "bestPhotos.unfinished"

    static func load(from defaults: UserDefaults = .standard) -> BestPhotosUnfinished? {
        guard let data = defaults.data(forKey: key),
              let saved = try? JSONDecoder().decode(BestPhotosUnfinished.self, from: data),
              saved.end > saved.start, saved.amount > 0 else { return nil }
        return saved
    }

    func save(to defaults: UserDefaults = .standard) {
        if let data = try? JSONEncoder().encode(self) { defaults.set(data, forKey: Self.key) }
    }

    static func clear(in defaults: UserDefaults = .standard) {
        defaults.removeObject(forKey: key)
    }

    /// "Dec 11 – 17" style words for the saved dates (the end is the start of the day after the last day).
    func datesText(calendar: Calendar = .current, locale: Locale = .current) -> String {
        let lastDay = calendar.startOfDay(for: end.addingTimeInterval(-1))
        let first = calendar.startOfDay(for: start)
        let style = Date.FormatStyle(date: .abbreviated, time: .omitted).locale(locale)
        if lastDay <= first { return first.formatted(style) }
        return first.formatted(style) + " \u{2013} " + lastDay.formatted(style)
    }

    static func note(_ saved: BestPhotosUnfinished, calendar: Calendar = .current, locale: Locale = .current) -> String {
        "Not finished last time: \(saved.datesText(calendar: calendar, locale: locale)). Find Best Photos continues from the photos already analyzed."
    }
}
