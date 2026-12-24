import Foundation

/// The five pictures of the Look Outside diary, in the order of the buttons.
enum SkyPicture: String, CaseIterable, Codable, Identifiable {
    case sunny, cloudy, rainy, snowy, windy

    var id: String { rawValue }

    /// The word on the button.
    var label: String {
        switch self {
        case .sunny: return "Sunny"
        case .cloudy: return "Cloudy"
        case .rainy: return "Rainy"
        case .snowy: return "Snowy"
        case .windy: return "Windy"
        }
    }

    /// How the picture reads inside a sentence: "You saw rain."
    var word: String {
        switch self {
        case .sunny: return "sun"
        case .cloudy: return "clouds"
        case .rainy: return "rain"
        case .snowy: return "snow"
        case .windy: return "wind"
        }
    }

    var symbol: String {
        switch self {
        case .sunny: return "sun.max.fill"
        case .cloudy: return "cloud.fill"
        case .rainy: return "cloud.rain.fill"
        case .snowy: return "snowflake"
        case .windy: return "wind"
        }
    }
}

/// One day in the diary: what the child saw, and the forecast's picture next to it (nil when there was no
/// forecast to compare with).
struct DiaryEntry: Codable, Equatable {
    var saw: SkyPicture
    var said: SkyPicture?
}

/// Look Outside diary: "Look out of the window. What do you see?" One answer a day, kept on the device for
/// seven days next to what the forecast said. The same rules and words as the web app (web/js/diary.js).
enum LookOutsideDiary {
    static let storageKey = "lookOutsideDiary"
    static let days = 7
    static let guess = "Forecasts are careful guesses."
    /// Wind you can see in the trees (a breeze), and wind that is the main thing about the weather.
    static let breezyMph = 12.0
    static let windyMph = 20.0

    /// What the forecast says right now, in the five pictures. `said` is the main one (nil when the pictures cannot
    /// show it: a clear, calm night); `ok` is every picture that agrees. A partly cloudy sky agrees with both
    /// "sunny" and "cloudy", and a breeze agrees with "windy".
    static func forecastSaid(kind: ConditionKind, isDay: Bool, windMph: Double) -> (said: SkyPicture?, ok: [SkyPicture]) {
        let breezy = windMph >= breezyMph, windy = windMph >= windyMph
        let wet: SkyPicture?
        switch kind {
        case .snow: wet = .snowy
        case .rain, .drizzle, .storm: wet = .rainy
        default: wet = nil
        }
        if let wet { return (wet, breezy ? [wet, .windy] : [wet]) }
        let sky: [SkyPicture] = kind == .clear ? [.sunny] : kind == .partlyCloudy ? [.sunny, .cloudy] : [.cloudy]
        if windy { return (.windy, [.windy] + sky) }
        if !isDay && (kind == .clear || kind == .partlyCloudy) { return (nil, []) }
        return (sky[0], breezy ? sky + [.windy] : sky)
    }

    /// The forecast for the place on screen, or nothing while there is no forecast yet.
    static func forecastSaid(_ weather: Weather?, units: Units) -> (said: SkyPicture?, ok: [SkyPicture]) {
        guard let current = weather?.current else { return (nil, []) }
        let mph = units == .metric ? current.windSpeed / 1.609 : current.windSpeed
        return forecastSaid(kind: current.condition.kind, isDay: current.condition.isDay, windMph: mph)
    }

    /// When the forecast agrees, its picture is the child's own; when it does not, it is the forecast's main picture.
    static func entry(saw: SkyPicture, forecast: (said: SkyPicture?, ok: [SkyPicture])) -> DiaryEntry {
        guard let said = forecast.said else { return DiaryEntry(saw: saw, said: nil) }
        return DiaryEntry(saw: saw, said: forecast.ok.contains(saw) ? saw : said)
    }

    /// The words under the buttons. A difference is never called "wrong".
    static func sentence(_ entry: DiaryEntry?) -> String {
        guard let entry else { return "" }
        let saw = "You saw \(entry.saw.word)."
        guard let said = entry.said else { return saw }
        if said == entry.saw { return "\(saw) The forecast said \(said.word) too." }
        return "\(saw) The forecast said \(said.word). \(guess)"
    }

    /// Days are the device's own calendar days: the window is where the child is. "2026-12-16".
    static func dayKey(_ date: Date, calendar: Calendar = .current) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    /// The last seven days, oldest first, ending today.
    static func lastDays(_ now: Date, calendar: Calendar = .current) -> [Date] {
        let today = calendar.startOfDay(for: now)
        return (0..<days).reversed().compactMap { calendar.date(byAdding: .day, value: -$0, to: today) }
    }

    /// Only the last seven days are kept.
    static func pruned(_ diary: [String: DiaryEntry], now: Date, calendar: Calendar = .current) -> [String: DiaryEntry] {
        let keep = Set(lastDays(now, calendar: calendar).map { dayKey($0, calendar: calendar) })
        return diary.filter { keep.contains($0.key) }
    }

    /// The saved diary. Anything that is not one of the five pictures, or is older than seven days, is dropped.
    static func load(from defaults: UserDefaults, now: Date = Date(), calendar: Calendar = .current) -> [String: DiaryEntry] {
        guard let data = defaults.data(forKey: storageKey),
              let saved = try? JSONDecoder().decode([String: DiaryEntry].self, from: data) else { return [:] }
        return pruned(saved, now: now, calendar: calendar)
    }

    static func save(_ diary: [String: DiaryEntry], to defaults: UserDefaults) {
        if diary.isEmpty {
            defaults.removeObject(forKey: storageKey)
        } else if let data = try? JSONEncoder().encode(diary) {
            defaults.set(data, forKey: storageKey)
        }
    }

    /// The diary with today's answer put in (one a day: a new answer replaces the earlier one).
    static func recording(_ saw: SkyPicture, in diary: [String: DiaryEntry], forecast: (said: SkyPicture?, ok: [SkyPicture]),
                          now: Date = Date(), calendar: Calendar = .current) -> [String: DiaryEntry] {
        var next = pruned(diary, now: now, calendar: calendar)
        next[dayKey(now, calendar: calendar)] = entry(saw: saw, forecast: forecast)
        return next
    }

    /// The line in Settings.
    static func countNote(_ count: Int, justCleared: Bool) -> String {
        if count == 0 { return justCleared ? "The diary is empty now." : "The diary is empty." }
        return "The diary has \(count == 1 ? "1 day" : "\(count) days") in it."
    }
}
