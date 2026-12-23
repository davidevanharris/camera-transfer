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
