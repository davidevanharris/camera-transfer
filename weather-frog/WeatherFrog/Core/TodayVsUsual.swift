import Foundation

/// Today versus the usual, under the days card:
///
///     Today's high is 14°. The usual for this week is about 9°. Warmer than usual.
///
/// with two small bars and the small print "Usual means the average of the last 10 years."
/// The usual comes from Open-Meteo's past weather: ten small requests, one for each of the last ten years, each
/// for the 15 days around today's date. They are averaged here on the device and kept for 7 days for each place.
/// If any request fails, nothing is shown. It compares one day with the usual and says no more than that: one warm
/// or cool day is weather, and the words never say anything about the climate.
/// The same words are on the web (web/js/today-vs-usual.js).
enum TodayVsUsual {
    /// How many past years make "the usual".
    static let years = 10
    /// Days each side of today's date: a 15-day window.
    static let halfWindow = 7
    /// A year counts only with at least this many days of numbers.
    static let minDays = 8
    /// A worked-out usual is kept for 7 days.
    static let timeToLive: TimeInterval = 7 * 86_400
    /// After a failed try, wait this long before asking again.
    static let retryAfter: TimeInterval = 600
    static let note = "Usual means the average of the last 10 years."
    static let source = "Past weather: Open-Meteo."

    enum Kind: String { case warmer, cooler, same }

    /// One request: the same calendar date in an earlier year, 7 days each side ("2025-12-08" to "2025-12-22").
    struct Window: Equatable {
        var year: Int
        var start: String
        var end: String
    }

    /// The usual high and low for this week, always in °C so one saved answer works for both unit settings.
    struct Usual: Codable, Equatable {
        var high: Double
        var low: Double?
    }

    /// A usual with the time it was worked out, as it is saved on the device.
    struct Saved: Codable, Equatable {
        var at: Date
        var usual: Usual
    }

    struct Story: Equatable {
        var kind: Kind
        /// Whole degrees in the units on screen, as they are shown.
        var today: Int
        var usual: Int
        var lines: [String]
        var text: String { lines.joined(separator: " ") }
        /// For VoiceOver, in place of the two bars.
        var barLabel: String { "Today \(Fmt.temp(Double(today))). Usual about \(Fmt.temp(Double(usual)))." }
    }

    /// How long the two bars are, as shares from 0 to 1.
    struct Bar: Equatable {
        var today: Double
        var usual: Double
    }

    // MARK: Words (pure)

    /// How many degrees apart before saying warmer or cooler: about 3 °C, or 5 °F.
    static func threshold(_ units: Units) -> Int { units == .metric ? 3 : 5 }

    /// Halves round up, as on the web (2.5 is 3, −2.5 is −2), so both apps show the same whole number.
    static func whole(_ value: Double) -> Int { Int((value + 0.5).rounded(.down)) }

    static func fromCelsius(_ celsius: Double, units: Units) -> Double { units == .metric ? celsius : celsius * 9 / 5 + 32 }

    /// The words. `todayHigh` is in the units on screen; `usualHighC` is in °C. Both are compared as the whole
    /// numbers shown, so the words always agree with the numbers. Nil when either number is missing.
    static func story(todayHigh: Double?, usualHighC: Double?, units: Units) -> Story? {
        guard let todayHigh, let usualHighC, todayHigh.isFinite, usualHighC.isFinite else { return nil }
        let today = whole(todayHigh), usual = whole(fromCelsius(usualHighC, units: units)), difference = today - usual
        let kind: Kind = abs(difference) < threshold(units) ? .same : difference > 0 ? .warmer : .cooler
        let last: String
        switch kind {
        case .same: last = "About the same as usual."
        case .warmer: last = "Warmer than usual."
        case .cooler: last = "Cooler than usual."
        }
        return Story(kind: kind, today: today, usual: usual,
                     lines: ["Today's high is \(Fmt.temp(Double(today))).", "The usual for this week is about \(Fmt.temp(Double(usual))).", last])
    }

    /// Equal numbers give two half bars; 5 °C (or 9 °F) apart gives five eighths and three eighths.
    /// Never shorter than a stub, never longer than the track.
    static func bar(today: Int, usual: Int, units: Units) -> Bar {
        let span: Double = units == .metric ? 20 : 36, middle = Double(today + usual) / 2
        func share(_ value: Int) -> Double { min(1, max(0.08, 0.5 + (Double(value) - middle) / span)) }
        return Bar(today: share(today), usual: share(usual))
    }

    // MARK: Dates and numbers (pure)

    private static let utc: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return calendar
    }()

    private static func iso(_ date: Date) -> String {
        let c = utc.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    /// The ten 15-day windows: today's date (in the place's own time zone) in each of the last ten years,
    /// 7 days each side. Newest year first. In a year without 29 February, 1 March is used.
    static func windows(for day: Date, in zone: TimeZone) -> [Window] {
        var local = Calendar(identifier: .gregorian)
        local.timeZone = zone
        let c = local.dateComponents([.year, .month, .day], from: day)
        guard let year = c.year, let month = c.month, let dayOfMonth = c.day else { return [] }
        return (1...years).compactMap { back in
            guard let middle = utc.date(from: DateComponents(year: year - back, month: month, day: dayOfMonth)) else { return nil }
            let side = Double(halfWindow) * 86_400
            return Window(year: year - back, start: iso(middle.addingTimeInterval(-side)), end: iso(middle.addingTimeInterval(side)))
        }
    }

    private struct Answer: Decodable {
        struct Daily: Decodable {
            let temperature_2m_max: [Double?]?
            let temperature_2m_min: [Double?]?
        }
        let daily: Daily?
    }

    private static func mean(_ values: [Double]) -> Double { values.reduce(0, +) / Double(values.count) }

    private static func yearMean(_ values: [Double?]?) -> Double? {
        let numbers = (values ?? []).compactMap { $0 }.filter(\.isFinite)
        return numbers.count >= minDays ? mean(numbers) : nil
    }

    /// The usual high and low in °C from the ten answers as Open-Meteo sent them, each year counting the same.
    /// Nil unless every one of the ten years has enough days of highs (so "the last 10 years" is true).
    static func usual(from answers: [Data]) -> Usual? {
        guard answers.count == years else { return nil }
        let days = answers.map { (try? JSONDecoder().decode(Answer.self, from: $0))?.daily }
        let highs = days.compactMap { yearMean($0?.temperature_2m_max) }
        guard highs.count == years else { return nil }
        let lows = days.compactMap { yearMean($0?.temperature_2m_min) }
        func tenth(_ value: Double) -> Double { (value * 10).rounded() / 10 }
        return Usual(high: tenth(mean(highs)), low: lows.count == years ? tenth(mean(lows)) : nil)
    }

    /// True while a saved usual may still be used: under 7 days old, and not from the future (a changed clock).
    static func isFresh(_ saved: Saved?, now: Date) -> Bool {
        guard let saved, saved.usual.high.isFinite else { return false }
        let age = now.timeIntervalSince(saved.at)
        return age >= 0 && age < timeToLive
    }

    // MARK: Saved copy and requests

    /// Named from where the place is, not from its id: "my location" keeps one id wherever the device goes.
    static func spot(_ place: Place) -> String { String(format: "%.2f_%.2f", place.latitude, place.longitude) }

    private static func cacheURL(_ place: Place) -> URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("usual-\(spot(place)).json")
    }

    static func saved(for place: Place) -> Saved? {
        guard let data = try? Data(contentsOf: cacheURL(place)) else { return nil }
        return try? JSONDecoder().decode(Saved.self, from: data)
    }

    /// Remembers failed tries, so a screen that is drawn again does not ask ten more times straight away.
    private actor Failures {
        private var at: [String: Date] = [:]
        func recently(_ spot: String, now: Date) -> Bool {
            guard let last = at[spot] else { return false }
            return abs(now.timeIntervalSince(last)) < TodayVsUsual.retryAfter
        }
        func note(_ spot: String, now: Date) { at[spot] = now }
        func clear(_ spot: String) { at[spot] = nil }
    }
    private static let failures = Failures()

    /// The usual for this place: the saved copy if it is under 7 days old, else ten requests.
    /// With `ask` false nothing is requested. Nil on any failure.
    static func usual(for place: Place, day: Date, zone: TimeZone, ask: Bool = true, now: Date = Date()) async -> Usual? {
        if let kept = saved(for: place), isFresh(kept, now: now) { return kept.usual }
        let where_ = spot(place)
        guard ask, !(await failures.recently(where_, now: now)) else { return nil }
        let wanted = windows(for: day, in: zone)
        let answers: [Data]? = try? await withThrowingTaskGroup(of: (Int, Data).self) { group in
            for (index, window) in wanted.enumerated() {
                group.addTask {
                    let data = try await WeatherService.pastDaily(latitude: place.latitude, longitude: place.longitude,
                                                                  start: window.start, end: window.end)
                    return (index, data)
                }
            }
            var found = [Data?](repeating: nil, count: wanted.count)
            for try await (index, data) in group { found[index] = data }
            return found.compactMap { $0 }
        }
        guard !Task.isCancelled else { return nil }
        guard let answers, let result = usual(from: answers) else {
            await failures.note(where_, now: now)
            return nil
        }
        await failures.clear(where_)
        if let packed = try? JSONEncoder().encode(Saved(at: now, usual: result)) {
            try? packed.write(to: cacheURL(place), options: .atomic)
        }
        return result
    }
}
