import Foundation

/// One "Why?" answer: a short question and a calm answer built from the numbers on the screen.
struct WhyAnswer: Equatable {
    /// Which story this is: fog, snow, colder, sticky, windy or night.
    let id: String
    let question: String
    let answer: String
    /// The question and its answer as one line.
    var line: String { "\(question) \(answer)" }
}

/// "Why?" explainers. The same rules and the same words as the web app (web/js/why.js).
/// When the numbers do not fit a story there is no answer, and the "Why?" button stays away.
extension FrogBrain {
    /// The answer for the weather right now, or nil.
    /// Tried in this order: fog, snow, feels colder, hot and sticky, windy, clear night.
    static func why(for weather: Weather, units: Units) -> WhyAnswer? {
        let now = weather.current
        // With an official alert, or freezing rain, the line beside the button is about that and not about these stories.
        if !weather.alerts.isEmpty || now.condition.isFreezing { return nil }

        let metric = units == .metric
        // The sentences show whole numbers, so the rules use the same whole numbers.
        let temp = Int(now.temperature.rounded())
        let feels = Int(now.feelsLike.rounded())
        let tempF = metric ? now.temperature * 9 / 5 + 32 : now.temperature
        let windMph = metric ? now.windSpeed / 1.609 : now.windSpeed
        let gustMph = metric ? now.windGusts / 1.609 : now.windGusts
        let freezing = metric ? 0 : 32
        let hours = Array(weather.upcomingHours.prefix(16))
        let kind = now.condition.kind
        func deg(_ value: Int) -> String { Fmt.temp(Double(value)) }

        // Fog: the air has cooled to (or nearly to) its dew point.
        if kind == .fog, let hour = hours.first {
            let dew = min(temp, Int(hour.dewPoint.rounded()))
            let gap = temp - dew
            if gap == 0 {
                return WhyAnswer(id: "fog", question: "Why is it foggy?",
                                 answer: "The air has cooled to \(deg(temp)). That is cool enough for the water hiding in it to turn into tiny drops, and those drops often float low as fog.")
            }
            if gap <= (metric ? 2 : 4) {
                return WhyAnswer(id: "fog", question: "Why is it foggy?",
                                 answer: "The air is \(deg(temp)). At about \(deg(dew)) the water hiding in it turns into tiny drops. When those two numbers are this close, the drops often float low as fog.")
            }
        }

        // Snow instead of rain: at or below freezing, or only just above it.
        if kind == .snow {
            if temp <= freezing {
                return WhyAnswer(id: "snow", question: "Why is it snowing and not raining?",
                                 answer: "It is \(deg(temp)), and water freezes at \(deg(freezing)). In air this cold, the water in the clouds usually falls as snowflakes instead of raindrops.")
            }
            if temp <= freezing + (metric ? 2 : 4) {
                return WhyAnswer(id: "snow", question: "Why is it snowing and not raining?",
                                 answer: "It is \(deg(temp)) down here, just above freezing at \(deg(freezing)). High up in the clouds it is usually colder, so snowflakes often reach the ground before they melt.")
            }
        }

        // Feels colder: cool air, a real gap between the two temperatures, and some wind to explain it.
        if tempF <= 50, temp - feels >= (metric ? 2 : 4), windMph >= 6 {
            return WhyAnswer(id: "colder", question: "Why does it feel colder than \(deg(temp))?",
                             answer: "The air is \(deg(temp)), but it feels like \(deg(feels)). The wind is blowing at \(Int(now.windSpeed.rounded())) \(units.windLabel), and moving air usually carries warmth away from your skin.")
        }

        // Hot and sticky: warm, damp air that feels warmer than it is.
        if tempF >= 80, now.humidity >= 60, feels - temp >= (metric ? 1 : 2) {
            return WhyAnswer(id: "sticky", question: "Why does it feel hot and sticky?",
                             answer: "The air is holding a lot of water today: the humidity is \(Int(now.humidity.rounded()))%. Sweat usually dries slowly in damp air, so \(deg(temp)) feels more like \(deg(feels)).")
        }

        // Windy.
        if windMph >= 22 || gustMph >= 30 {
            let wind = Int(now.windSpeed.rounded()), gusts = Int(now.windGusts.rounded())
            let gustWords = gusts > wind ? ", with gusts up to \(gusts) \(units.windLabel)" : ""
            return WhyAnswer(id: "windy", question: "Why is it windy?",
                             answer: "Wind is air on the move. It usually flows from where air is squeezed together to where it is spread out. Right now it is moving at \(wind) \(units.windLabel)\(gustWords).")
        }

        // Clear night: no cloud blanket, and the forecast really does cool before morning.
        if !now.condition.isDay, kind == .clear, now.cloudCover <= 30 {
            let night = hours.dropFirst().prefix(while: { !$0.condition.isDay }).map(\.temperature)
            if let lowest = night.min() {
                let low = Int(lowest.rounded())
                if temp - low >= (metric ? 2 : 3) {
                    return WhyAnswer(id: "night", question: "Why does it get cooler on a clear night?",
                                     answer: "There are no clouds tonight to act like a blanket. Warmth from the ground usually drifts up into the sky, so it may cool from \(deg(temp)) to about \(deg(low)) by morning.")
                }
            }
        }
        return nil
    }
}
