import Foundation

/// What the frog is doing and saying for a given forecast.
enum FrogMood: String, CaseIterable {
    case sunny, clearNight, cloudy, foggy, rainy, stormy, snowy, windy, hot, cold
}

enum FrogBrain {
    /// Shown above every official weather warning, whose own wording is kept as it is.
    static let kidAlertLine = "There is an official weather alert. Ask a grown-up to read it with you."

    static func mood(for weather: Weather, units: Units) -> FrogMood {
        let now = weather.current
        return mood(condition: now.condition, temperature: now.feelsLike, wind: now.windSpeed, units: units)
    }

    /// The mood for a forecast hour, used when looking ahead.
    static func mood(for hour: HourPoint, units: Units) -> FrogMood {
        mood(condition: hour.condition, temperature: hour.feelsLike, wind: hour.windSpeed, units: units)
    }

    static func mood(condition: Condition, temperature: Double, wind: Double, units: Units) -> FrogMood {
        let tempF = units == .imperial ? temperature : temperature * 9 / 5 + 32
        let windMph = units == .imperial ? wind : wind / 1.609

        switch condition.kind {
        case .storm: return .stormy
        case .snow: return .snowy
        case .rain, .drizzle: return .rainy
        case .fog: return .foggy
        default: break
        }
        // How it feels comes first: on a freezing, windy day the cold is what matters, and wind is why it feels so.
        if tempF >= 88 { return .hot }
        if tempF <= 36 { return .cold }
        if windMph >= 22 { return .windy }
        if condition.kind == .cloudy { return .cloudy }
        return condition.isDay ? .sunny : .clearNight
    }

    /// One short sentence about a forecast hour.
    static func line(for hour: HourPoint, in zone: TimeZone) -> String {
        var text = "\(Fmt.dayPart(hour.time, in: zone)) at \(Fmt.hour(hour.time, in: zone)): \(hour.condition.title.lowercased())"
        if hour.precipProbability >= 20 {
            text += ", \(Int(hour.precipProbability))% chance of \(hour.condition.kind == .snow ? "snow" : "rain")"
        }
        return text + "."
    }

    /// What an official alert is about, in a child's words. Only its subject, never how serious it is: the alert
    /// itself says that, and a grown-up reads it.
    static func kidAlertTopic(_ event: String) -> String? {
        let text = event.lowercased()
        let words = Set(text.split { !$0.isLetter }.map(String.init))
        let topics: [(String, [String])] = [
            ("a tornado", ["tornado"]),
            ("a hurricane or tropical storm", ["hurricane", "tropical", "typhoon"]),
            ("thunderstorms", ["thunderstorm"]),
            ("flooding", ["flood", "hydrologic"]),
            ("wildfire danger", ["fire", "red flag"]),
            ("snow or ice", ["snow", "blizzard", "winter", "sleet", "freezing rain", "avalanche"]),
            ("very hot weather", ["heat"]),
            ("very cold weather", ["cold", "chill", "freeze", "frost"]),
            ("strong wind", ["wind", "gale"]),
            ("thick fog", ["fog"]),
            ("smoke or dusty air", ["air quality", "smoke", "dust", "ashfall"]),
            ("big waves or high water at the coast", ["surf", "rip current", "coastal", "tsunami"]),
        ]
        if let found = topics.first(where: { $0.1.contains { text.contains($0) } }) { return found.0 }
        return words.contains("ice") || words.contains("icy") ? "snow or ice" : nil
    }

    /// The headline when an official alert is in effect: its subject in plain words, then who to ask.
    static func kidAlertSentence(for event: String, onWatch: Bool = false) -> String {
        // The watch has nowhere to show the alert itself.
        let ask = onWatch ? "Read it in Weather Frog on the iPhone." : "Ask a grown-up to read it with you."
        guard let topic = kidAlertTopic(event) else { return "There is an official weather alert. \(ask)" }
        return "There is a weather alert about \(topic). \(ask)"
    }

    /// One or two plain sentences: what matters most right now.
    static func line(for weather: Weather, units: Units, onWatch: Bool = false) -> String {
        if let alert = weather.alerts.first {
            return kidAlertSentence(for: alert.event, onWatch: onWatch)
        }
        let now = weather.current
        if now.condition.isFreezing {
            return "Freezing rain. Paths and steps may be icy, so walk carefully."
        }
        // In a thunderstorm the thunder matters more than how long the rain lasts.
        if now.condition.kind != .storm, let rain = rainSentence(for: weather) {
            return rain
        }

        var parts: [String] = []
        switch mood(for: weather, units: units) {
        case .sunny:
            parts.append(now.condition.kind == .partlyCloudy ? "Sun and some cloud. A good day to be outside." : "Blue skies. A good day to be outside.")
        case .clearNight:
            parts.append(now.condition.kind == .partlyCloudy ? "Partly cloudy tonight." : "Clear night. A good night to look at the stars.")
        case .cloudy: parts.append("Gray clouds. No rain right now.")
        case .foggy: parts.append("Foggy. It is hard to see far.")
        case .rainy: parts.append("Rainy. Frogs love this weather!")
        case .stormy: parts.append("Thunderstorms nearby. A good time to be indoors.")
        case .snowy: parts.append("Snow is falling.")
        case .windy: parts.append("Windy. Gusts up to \(Int(now.windGusts.rounded())) \(units.windLabel).")
        case .hot: parts.append("Hot. It feels like \(Fmt.temp(now.feelsLike)). Water is a good idea.")
        case .cold: parts.append("Cold. It feels like \(Fmt.temp(now.feelsLike)). Wear something warm.")
        }

        if let next = nextRainHour(in: weather) {
            let word = next.condition.kind == .snow ? "Snow" : "Rain"
            parts.append("\(word) is likely around \(Fmt.hour(next.time, in: weather.timeZone)).")
        } else if let today = weather.today, let yesterday = weather.yesterday,
                  abs(today.high - yesterday.high) >= (units == .imperial ? 6 : 3.5) {
            let change = today.high - yesterday.high
            parts.append("About \(Int(abs(change).rounded()))° \(change > 0 ? "warmer" : "cooler") than yesterday.")
        } else if weather.daily.count > 1, let today = weather.today {
            let change = weather.daily[1].high - today.high
            let threshold: Double = units == .imperial ? 6 : 3.5
            if change >= threshold {
                parts.append("Tomorrow is about \(Int(change.rounded()))° warmer.")
            } else if change <= -threshold {
                parts.append("Tomorrow is about \(Int((-change).rounded()))° cooler.")
            }
        }
        if let today = weather.today, today.uvMax >= 8, now.condition.isDay {
            parts.append("The sun is very strong around midday. Sunscreen and a hat help.")
        }
        return parts.prefix(2).joined(separator: " ")
    }

    /// Uses the 15-minute feed to say when rain starts or stops in the next two hours.
    static func rainSentence(for weather: Weather) -> String? {
        let points = weather.minutely
        guard points.count >= 2 else { return nil }
        let wet = points.map { $0.precipitation > 0.0005 }
        // Snow if it is snowing now, or if it is dry now and the next wet hour is a snowy one.
        let wetKinds: [ConditionKind] = [.rain, .drizzle, .storm, .snow]
        let kind = weather.current.condition.kind
        let nextWet = weather.upcomingHours.prefix(3).first { wetKinds.contains($0.condition.kind) }?.condition.kind
        let snowing = kind == .snow || (!wetKinds.contains(kind) && nextWet == .snow)
        let word = snowing ? "Snow" : "Rain"

        if wet[0] {
            if let stop = wet.firstIndex(of: false) {
                // The 15-minute feed can lag: when it is already dry outside, there is nothing left to stop.
                guard weather.current.precipitation > 0 || [.rain, .drizzle, .storm, .snow].contains(weather.current.condition.kind) else { return nil }
                return "\(word) stopping in about \(minutes(until: points[stop].time, from: weather.current.time)) minutes."
            }
            return "\(word) for at least the next two hours."
        }
        if let start = wet.firstIndex(of: true) {
            return "\(word) starting in about \(minutes(until: points[start].time, from: weather.current.time)) minutes."
        }
        return nil
    }

    private static func minutes(until date: Date, from now: Date) -> Int {
        let raw = Int(date.timeIntervalSince(now) / 60)
        return max(5, (raw / 5) * 5)
    }

    private static func nextRainHour(in weather: Weather) -> HourPoint? {
        weather.upcomingHours.prefix(12).first { $0.precipProbability >= 60 }
    }
}
