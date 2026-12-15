import Foundation

/// What the frog is doing and saying for a given forecast.
enum FrogMood: String {
    case sunny, clearNight, cloudy, foggy, rainy, stormy, snowy, windy, hot, cold
}

enum FrogBrain {
    static func mood(for weather: Weather, units: Units) -> FrogMood {
        let now = weather.current
        let tempF = units == .imperial ? now.temperature : now.temperature * 9 / 5 + 32
        let windMph = units == .imperial ? now.windSpeed : now.windSpeed / 1.609

        switch now.condition.kind {
        case .storm: return .stormy
        case .snow: return .snowy
        case .rain, .drizzle: return .rainy
        case .fog: return .foggy
        default: break
        }
        if windMph >= 22 { return .windy }
        if tempF >= 88 { return .hot }
        if tempF <= 36 { return .cold }
        if now.condition.kind == .cloudy { return .cloudy }
        return now.condition.isDay ? .sunny : .clearNight
    }

    /// One or two plain sentences: what matters most right now.
    static func line(for weather: Weather, units: Units) -> String {
        if let alert = weather.alerts.first {
            return "Heads up: \(alert.event) in effect. Tap the alert for details."
        }
        if let rain = rainSentence(for: weather) {
            return rain
        }

        let now = weather.current
        var parts: [String] = []
        switch mood(for: weather, units: units) {
        case .sunny: parts.append("Blue skies. A good day to be outside.")
        case .clearNight: parts.append("Clear night. Good for stargazing.")
        case .cloudy: parts.append("Grey but dry.")
        case .foggy: parts.append("Foggy out there. Take it slow.")
        case .rainy: parts.append("Wet one. The frogs are delighted.")
        case .stormy: parts.append("Thunderstorms around. Best to stay in.")
        case .snowy: parts.append("Snow is falling. Bundle up.")
        case .windy: parts.append("Hold on to your hat: gusts to \(Int(now.windGusts.rounded())) \(units.windLabel).")
        case .hot: parts.append("Hot one. Find some shade and drink water.")
        case .cold: parts.append("Cold out. Layers today.")
        }

        if let next = nextRainHour(in: weather) {
            parts.append("Rain likely around \(Fmt.hour(next.time, in: weather.timeZone)).")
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
            parts.append("UV is very high: sunscreen.")
        }
        return parts.prefix(2).joined(separator: " ")
    }

    /// Uses the 15-minute feed to say when rain starts or stops in the next two hours.
    static func rainSentence(for weather: Weather) -> String? {
        let points = weather.minutely
        guard points.count >= 2 else { return nil }
        let wet = points.map { $0.precipitation > 0.0005 }
        let snowing = weather.current.condition.kind == .snow
        let word = snowing ? "Snow" : "Rain"

        if wet[0] {
            if let stop = wet.firstIndex(of: false) {
                return "\(word) easing off in about \(minutes(until: points[stop].time, from: weather.current.time)) min."
            }
            return "\(word) for at least the next two hours."
        }
        if let start = wet.firstIndex(of: true) {
            return "\(word) starting in about \(minutes(until: points[start].time, from: weather.current.time)) min."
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
