import Foundation
import UserNotifications

/// A local notification each morning with the day's forecast. Nothing leaves the device.
enum Briefing {
    static let hour = 7
    private static let prefix = "morning-forecast-"

    /// "High 61°, low 48°. Rain likely (70%)."
    static func text(for day: DayPoint, units: Units) -> String {
        var text = "\(day.condition.title). High \(Fmt.temp(day.high)), low \(Fmt.temp(day.low))."
        let snowy = day.condition.kind == .snow
        if day.snowSum >= 0.05 {
            text += " Snow: \(Fmt.snow(day.snowSum, units: units))."
        } else if day.precipProbability >= 50 {
            text += " \(snowy ? "Snow" : "Rain") likely (\(Int(day.precipProbability))%)."
        } else if day.precipProbability >= 20 {
            text += " \(Int(day.precipProbability))% chance of \(snowy ? "snow" : "rain")."
        }
        if day.uvMax >= 8 {
            text += " UV very high around midday."
        }
        return text
    }

    // MARK: Read it to me (the same words as the web app, web/js/read-it-to-me.js)

    /// "minus 3 degrees", "1 degree", "54 degrees": a temperature the way a voice says it.
    static func spokenTemp(_ value: Double) -> String? {
        guard value.isFinite else { return nil }
        let rounded = Int(value.rounded()), size = abs(rounded)
        return "\(rounded < 0 ? "minus " : "")\(size) \(size == 1 ? "degree" : "degrees")"
    }

    /// Signs a voice may trip over, as words: "61°" is "61 degrees", "−3°" is "minus 3 degrees", "70%" is "70 percent".
    static func speakable(_ text: String) -> String {
        var out = text
        if let degrees = try? NSRegularExpression(pattern: "([-\u{2212}\u{2013}])?(\\d+(?:\\.\\d+)?)\\s?°[FC]?") {
            let whole = out as NSString
            var result = "", last = 0
            for match in degrees.matches(in: out, range: NSRange(location: 0, length: whole.length)) {
                result += whole.substring(with: NSRange(location: last, length: match.range.location - last))
                let minus = match.range(at: 1).location != NSNotFound
                let number = Double(whole.substring(with: match.range(at: 2))) ?? 0
                // "5-7°" is a range, not a minus.
                let range = minus && match.range.location > 0
                    && (whole.substring(with: NSRange(location: match.range.location - 1, length: 1)).first?.isNumber ?? false)
                result += range ? " to \(spokenTemp(number) ?? "")" : (spokenTemp(minus ? -number : number) ?? "")
                last = match.range.location + match.range.length
            }
            out = result + whole.substring(from: last)
        }
        out = out.replacingOccurrences(of: "(\\d)\\s?%", with: "$1 percent", options: .regularExpression)
        out = out.replacingOccurrences(of: "[\u{26A0}\u{FE0E}\u{2713}]", with: "", options: .regularExpression)
        out = out.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
        return out.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// One part as a sentence: speakable words that end with a full stop.
    static func spokenSentence(_ text: String) -> String {
        let words = speakable(text)
        guard let end = words.last else { return "" }
        return ".!?…".contains(end) ? words : words + "."
    }

    /// The forecast for "Read it to me", one sentence per part, in this order: place, temperature, the frog's
    /// sentence, what to wear, the alert sentence. Parts that are missing are left out.
    static func spoken(place: String, temperature: Double?, line: String, wearTitle: String = "What to wear now",
                       wear: [String] = [], alert: Bool = false) -> [String] {
        var parts = [spokenSentence(place)]
        if let temperature, let degrees = spokenTemp(temperature) { parts.append(spokenSentence("It is \(degrees)")) }
        parts.append(spokenSentence(line))
        let items = wear.map(spokenSentence).filter { !$0.isEmpty }
        if !items.isEmpty { parts.append(spokenSentence(wearTitle)); parts += items }
        if alert { parts.append(spokenSentence(FrogBrain.kidAlertLine)) }
        return parts.filter { !$0.isEmpty }
    }

    /// An animal for "Read it to me": its common name, then its home sentence. Never the Latin name.
    static func spokenAnimal(common: String, homeSentence: String) -> [String] {
        [spokenSentence(common), spokenSentence(homeSentence)].filter { !$0.isEmpty }
    }

    static func requestPermission() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    static func cancelAll() {
        let ids = (0..<4).map { "\(prefix)\($0)" }
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: ids)
    }

    /// Replaces the queued mornings with fresh ones from the latest forecast (the next three mornings).
    static func schedule(for weather: Weather, place: Place, units: Units, enabled: Bool) {
        cancelAll()
        guard enabled else { return }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = weather.timeZone
        let center = UNUserNotificationCenter.current()
        for (index, day) in weather.daily.prefix(4).enumerated() {
            var parts = calendar.dateComponents([.year, .month, .day], from: day.date)
            parts.hour = hour
            parts.timeZone = weather.timeZone
            guard let fire = calendar.date(from: parts), fire > Date() else { continue }
            let content = UNMutableNotificationContent()
            content.title = "\(place.name) today"
            content.body = text(for: day, units: units)
            let trigger = UNCalendarNotificationTrigger(dateMatching: parts, repeats: false)
            center.add(UNNotificationRequest(identifier: "\(prefix)\(index)", content: content, trigger: trigger))
        }
    }
}
