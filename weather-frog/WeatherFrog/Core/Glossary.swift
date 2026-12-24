import Foundation

/// Tap-a-word glossary: weather words with a dotted underline. A tap opens a sheet with a two-sentence meaning in
/// our own words, and today's number as the example.
/// The same words and the same rules as the web app (web/js/glossary.js): change both together.
enum GlossaryTerm: String, CaseIterable, Identifiable {
    case humidity, dew, uv, air, pressure, radar, forecast, endangered, weather, climate

    var id: String { rawValue }

    /// The word as it is written on the screen.
    var title: String {
        switch self {
        case .humidity: return "Humidity"
        case .dew: return "Dew point"
        case .uv: return "UV index"
        case .air: return "Air quality"
        case .pressure: return "Pressure"
        case .radar: return "Radar"
        case .forecast: return "Forecast"
        case .endangered: return "Endangered"
        case .weather: return "Weather"
        case .climate: return "Climate"
        }
    }

    /// The meaning: always two short sentences.
    var meaning: [String] {
        switch self {
        case .humidity:
            return ["Humidity is how much water is hiding in the air.",
                    "When the number is high, the air can feel damp and sticky."]
        case .dew:
            return ["The dew point is how cool the air has to get before the water in it turns into tiny drops.",
                    "Those drops can become dew on the grass, or fog."]
        case .uv:
            return ["The UV index tells you how strong the sunshine is.",
                    "A bigger number means stronger sun."]
        case .air:
            return ["Air quality tells you how clean the air is.",
                    "A smaller number means cleaner air."]
        case .pressure:
            return ["Pressure is how hard the air above us presses down.",
                    "When the number falls, clouds and rain often come along."]
        case .radar:
            return ["Radar is a tool that looks for rain and snow in the sky.",
                    "It shows them as colored shapes on a map."]
        case .forecast:
            return ["A forecast is a careful guess about the weather that is coming.",
                    "People make it by measuring the air and using big computers."]
        case .endangered:
            return ["Endangered means very few of that kind of animal are left in the wild.",
                    "Many people are working to help them."]
        case .weather:
            return ["Weather is what the sky and the air are doing right now.",
                    "It can change from hour to hour."]
        case .climate:
            return ["Climate is the kind of weather a place usually has over many years.",
                    "One day is weather, and many years together are climate."]
        }
    }
}

enum Glossary {
    /// The four words on the "Weather words" tile.
    static let wordsTile: [GlossaryTerm] = [.weather, .climate, .forecast, .radar]
    static let wordsTitle = "Weather words"
    static let wordsHint = "Tap a word to see what it means."
    static let exampleLabel = "For example:"
    /// What VoiceOver says a dotted word does.
    static let hint = "Tells you what this word means."

    /// The tile titles that are glossary words. The Humidity tile also shows the dew point, so it explains both.
    static func terms(forTile title: String) -> [GlossaryTerm] {
        switch title {
        case "UV index": return [.uv]
        case "Air quality": return [.air]
        case "Humidity": return [.humidity, .dew]
        case "Pressure": return [.pressure]
        default: return []
        }
    }

    /// Today's numbers. Anything the forecast does not have is nil, and then that word has no example.
    struct Facts: Equatable {
        var humidity: Double? = nil
        var dew: Double? = nil
        var uv: Double? = nil
        var aqi: Double? = nil
        /// Already in words with its unit, for example "30.01 inHg".
        var pressure: String? = nil
        /// Today's chance of rain, 0 to 100.
        var pop: Double? = nil
        var hi: Double? = nil
        var lo: Double? = nil
        var temp: Double? = nil
        /// How many animals in the app are Endangered or Critically Endangered.
        var endangered: Int? = nil
    }

    /// How many animals are Endangered or Critically Endangered.
    static func endangeredCount(in animals: [Animal] = AnimalLibrary.all) -> Int {
        animals.filter { $0.status == "EN" || $0.status == "CR" }.count
    }

    /// The numbers from the forecast on screen.
    static func facts(weather: Weather?, units: Units, animals: [Animal] = AnimalLibrary.all) -> Facts {
        var facts = Facts(endangered: endangeredCount(in: animals))
        guard let weather else { return facts }
        let now = weather.current
        let hour = weather.upcomingHours.first
        facts.humidity = now.humidity
        facts.dew = hour?.dewPoint
        facts.uv = hour?.uvIndex
        facts.aqi = weather.air?.usAQI
        facts.pressure = Fmt.pressure(now.pressureHPa, units: units)
        facts.pop = weather.today?.precipProbability
        facts.hi = weather.today?.high
        facts.lo = weather.today?.low
        facts.temp = now.temperature
        return facts
    }

    /// One sentence with today's number for a word, or nil when the number is not there.
    static func example(_ term: GlossaryTerm, facts: Facts) -> String? {
        func whole(_ value: Double?) -> Int? {
            guard let value, value.isFinite else { return nil }
            return Int(value.rounded())
        }
        switch term {
        case .humidity:
            return whole(facts.humidity).map { "Today the humidity is \($0)%." }
        case .dew:
            guard let dew = facts.dew, dew.isFinite else { return nil }
            return "Today the dew point is \(Fmt.temp(dew))."
        case .uv:
            return whole(facts.uv).map { "Right now the UV index is \($0)." }
        case .air:
            return whole(facts.aqi).map { "Today the air quality number is \($0)." }
        case .pressure:
            guard let pressure = facts.pressure, !pressure.isEmpty else { return nil }
            return "Right now the pressure is \(pressure)."
        case .radar:
            return whole(facts.pop).map { "Today the chance of rain is \($0)%." }
        case .forecast:
            guard let hi = facts.hi, let lo = facts.lo, hi.isFinite, lo.isFinite else { return nil }
            return "Today's forecast: a high of \(Fmt.temp(hi)) and a low of \(Fmt.temp(lo))."
        case .weather:
            guard let temp = facts.temp, temp.isFinite else { return nil }
            return "Right now it is \(Fmt.temp(temp)) outside."
        case .climate:
            guard let hi = facts.hi, hi.isFinite else { return nil }
            return "Today's high of \(Fmt.temp(hi)) is weather. Many years of days like today make the climate."
        case .endangered:
            guard let count = facts.endangered, count >= 1 else { return nil }
            return count == 1 ? "1 of the animals in this app is endangered." : "\(count) of the animals in this app are endangered."
        }
    }

    /// Everything the sheet shows for one word.
    struct Entry: Equatable, Identifiable {
        var term: GlossaryTerm
        var title: String
        var meaning: [String]
        var example: String?
        var id: String { term.rawValue }
    }

    static func entry(_ term: GlossaryTerm, facts: Facts) -> Entry {
        Entry(term: term, title: term.title, meaning: term.meaning, example: example(term, facts: facts))
    }
}
