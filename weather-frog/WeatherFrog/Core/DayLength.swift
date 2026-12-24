import Foundation

/// Day length and seasons: "Today has 8 hours 42 minutes of daylight. That is 1 minute more than yesterday.
/// The days are getting longer." and one sentence on why (the Earth is tilted).
/// Uses the sunrise and sunset already in the forecast. Same words as the web app (web/js/day-length.js).
enum DayLength {
    enum Kind: String { case longer, shorter, same, equator, polarDay, polarNight }

    struct Story: Equatable {
        var kind: Kind
        /// Minutes of daylight today (1440 when the sun does not set, 0 when it does not rise).
        var minutes: Int
        /// Minutes more (or fewer, when negative) than yesterday. Nil when yesterday is not known.
        var diff: Int?
        var lines: [String]
        var why: String
        /// The sentences as one paragraph.
        var text: String { lines.joined(separator: " ") }
    }

    /// Closer to the equator than this (degrees), the days stay about the same all year.
    static let equatorBand = 10.0
    /// Only this far from the equator can the sun stay up, or stay down, all day.
    static let polarBand = 60.0

    private static func plural(_ n: Int, _ word: String) -> String { "\(n) \(word)\(n == 1 ? "" : "s")" }
    private static func minutes(_ day: DayPoint) -> Int { Int((day.sunset.timeIntervalSince(day.sunrise) / 60).rounded()) }

    /// "8 hours 42 minutes", "1 hour 1 minute", "12 hours", "40 minutes".
    static func lengthText(minutes: Int) -> String {
        let m = max(0, minutes), h = m / 60, r = m % 60
        if h == 0 { return plural(r, "minute") }
        return r == 0 ? plural(h, "hour") : "\(plural(h, "hour")) \(plural(r, "minute"))"
    }

    /// True when the sun is over the north half of the Earth on that day (late March to late September).
    static func sunIsNorth(on date: Date) -> Bool {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0) ?? .gmt
        let n = Double(calendar.ordinality(of: .day, in: .year, for: date) ?? 1)
        return -cos(2 * Double.pi * (n + 10) / 365.24) > 0
    }

    /// The words for the card, or nil when there is nothing true to say (no sun times away from the poles).
    static func story(today: DayPoint?, yesterday: DayPoint?, tomorrow: DayPoint?, latitude: Double) -> Story? {
        guard let today else { return nil }
        let half = latitude >= 0 ? "north" : "south"
        guard today.hasSunTimes else {
            if abs(latitude) < polarBand { return nil }
            let up = sunIsNorth(on: today.date) == (latitude >= 0)
            return up
                ? Story(kind: .polarDay, minutes: 1440, diff: nil,
                        lines: ["The sun does not set today.", "It stays light all day and all night."],
                        why: "Why? The Earth is tilted. Right now the \(half) half leans toward the sun, so the far \(half) stays in sunlight.")
                : Story(kind: .polarNight, minutes: 0, diff: nil,
                        lines: ["The sun does not rise today.", "It stays dark, like one long night."],
                        why: "Why? The Earth is tilted. Right now the \(half) half leans away from the sun, so the far \(half) stays in the dark.")
        }
        let now = minutes(today)
        let diff: Int? = yesterday.flatMap { $0.hasSunTimes ? now - minutes($0) : nil }
        let trend: Int? = diff ?? tomorrow.flatMap { $0.hasSunTimes ? minutes($0) - now : nil }
        var lines = ["Today has \(lengthText(minutes: now)) of daylight."]
        if abs(latitude) < equatorBand {
            if diff != nil { lines.append("That is about the same as yesterday.") }
            lines.append("Near the equator, the days stay about the same all year.")
            return Story(kind: .equator, minutes: now, diff: diff, lines: lines,
                         why: "Why? The Earth is tilted, but the middle of the Earth gets nearly the same sunlight all year.")
        }
        if let diff {
            lines.append(diff == 0 ? "That is about the same as yesterday."
                         : "That is \(plural(abs(diff), "minute")) \(diff > 0 ? "more" : "less") than yesterday.")
        }
        // A new name: `guard let trend` would clash with the `trend` declared just above in the same scope.
        guard let way = trend, way != 0 else {
            if trend == 0 { lines.append("The days are about the same length right now.") }
            return Story(kind: .same, minutes: now, diff: diff, lines: lines,
                         why: "Why? The Earth is tilted. As it travels around the sun, the days slowly grow and shrink.")
        }
        if way > 0 {
            lines.append("The days are getting longer.")
            return Story(kind: .longer, minutes: now, diff: diff, lines: lines,
                         why: "Why? The Earth is tilted. Each day, the \(half) half leans a little more toward the sun.")
        }
        lines.append("The days are getting shorter.")
        return Story(kind: .shorter, minutes: now, diff: diff, lines: lines,
                     why: "Why? The Earth is tilted. Each day, the \(half) half leans a little more away from the sun.")
    }

    /// The story for a forecast: today, the day before (when the feed has it) and tomorrow.
    static func story(for weather: Weather, latitude: Double) -> Story? {
        story(today: weather.today, yesterday: weather.yesterday,
              tomorrow: weather.daily.count > 1 ? weather.daily[1] : nil, latitude: latitude)
    }

    /// Where the light part sits on a bar that is one whole day wide, midnight to midnight in the place's own time.
    /// Both numbers are shares from 0 to 1.
    static func bar(today: DayPoint, zone: TimeZone, kind: Kind) -> (left: Double, width: Double) {
        if kind == .polarDay { return (0, 1) }
        if kind == .polarNight || !today.hasSunTimes { return (0, 0) }
        let day = 86_400.0
        let local = today.sunrise.timeIntervalSince1970 + Double(zone.secondsFromGMT(for: today.sunrise))
        let left = (local.truncatingRemainder(dividingBy: day) + day).truncatingRemainder(dividingBy: day) / day
        return (left, min(today.sunset.timeIntervalSince(today.sunrise) / day, 1 - left))
    }

    /// What the bar says to VoiceOver.
    static func barLabel(today: DayPoint, zone: TimeZone, kind: Kind) -> String {
        switch kind {
        case .polarDay: return "Light all day."
        case .polarNight: return "Dark all day."
        default: return "Light from \(Fmt.time(today.sunrise, in: zone)) to \(Fmt.time(today.sunset, in: zone)). Dark the rest of the day."
        }
    }
}
