import Foundation

/// "Weather near the animals' home right now": one line under "Meet today's animals".
///
///     Near the home of the Himalayan red panda in the Himalaya it is 3° and snowing. It is night there. Here it is 12° and cloudy.
///
/// One small Open-Meteo request for the landscape's point (lat and lon in landscapes.json), kept for one hour.
/// If no answer comes, the line is simply not shown. It only says what the weather is: it makes no claim about
/// what today's weather means for the animals. The same words are on the web (web/js/animal-home-weather.js).
enum AnimalHomeWeather {
    /// Where a landscape is on the map, and a few words for where that is ("in the Himalaya").
    struct Point: Decodable, Equatable {
        var id: String
        var lat: Double
        var lon: Double
        var near: String

        enum CodingKeys: String, CodingKey { case id, lat, lon, near }

        init(id: String, lat: Double, lon: Double, near: String = "") {
            self.id = id
            self.lat = lat
            self.lon = lon
            self.near = near
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            id = try c.decode(String.self, forKey: .id)
            lat = try c.decode(Double.self, forKey: .lat)
            lon = try c.decode(Double.self, forKey: .lon)
            let words: String? = try? c.decodeIfPresent(String.self, forKey: .near)
            near = words ?? ""
        }
    }

    /// The weather at one moment: what the line needs, for "there" or for "here".
    struct Reading: Codable, Equatable {
        var temperature: Double
        var code: Int
        /// Nil when the service did not say.
        var isDay: Bool?
        var precipitation: Double?
    }

    /// A reading with the time it was fetched, as it is saved on the device.
    struct Saved: Codable, Equatable {
        var at: Date
        var there: Reading
    }

    /// A saved answer is used for one hour.
    static let timeToLive: TimeInterval = 3600
    static let source = "Weather near the animals' home: Open-Meteo."

    // MARK: Words (pure)

    /// "3°", "−4°": a whole number with a real minus sign, never "−0°".
    static func degrees(_ value: Double) -> String {
        guard value.isFinite else { return "" }
        let n = Int(value.rounded())
        return n < 0 ? "\u{2212}\(-n)°" : "\(n)°"
    }

    /// One or two plain words that finish "it is 3° and ...".
    static func skyWord(code: Int, isDay: Bool?) -> String {
        switch Condition(code: code, isDay: isDay ?? true).kind {
        case .clear: return isDay == false ? "clear" : "sunny"
        case .partlyCloudy: return "partly cloudy"
        case .cloudy: return "cloudy"
        case .fog: return "foggy"
        case .drizzle: return "drizzling"
        case .rain: return "raining"
        case .snow: return "snowing"
        case .storm: return "stormy"
        }
    }

    /// Names in the data start with a capital. Inside a sentence a plain first word is lower case; a place or a
    /// person's name keeps its capital. The second name in brackets is left out: "Painted bat (painted woolly bat)".
    static let plainFirstWords: Set<String> = ["pygmy", "northern", "southern", "koala", "giant", "grey-headed", "painted",
                                               "spectacled", "king", "variable", "lemur", "blue-sided", "sihek", "ʻalalā"]

    static func nameInSentence(_ common: String) -> String {
        let text = common.replacingOccurrences(of: "\\s*\\([^)]*\\)", with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
        let first = text.prefix { $0 != " " }
        guard plainFirstWords.contains(first.lowercased()) else { return text }
        return first.lowercased() + String(text.dropFirst(first.count))
    }

    /// "Near the home of the giant panda in Sichuan, China" (one animal) or "Near the home of today's animals in ..." (more).
    static func lead(near: String, animals: [String]) -> String {
        let who = animals.count == 1 ? "the " + nameInSentence(animals[0]) : "today's animals"
        return "Near the home of \(who)" + (near.isEmpty ? "" : " " + near)
    }

    /// The whole line. `animals` are common names as the data has them. `here` may be nil.
    static func sentence(near: String, animals: [String], there: Reading, here: Reading?) -> String {
        var text = "\(lead(near: near, animals: animals)) it is \(degrees(there.temperature)) and \(skyWord(code: there.code, isDay: there.isDay))."
        if there.isDay == false { text += " It is night there." } else if there.isDay == true { text += " It is day there." }
        if let here {
            text += " Here it is \(degrees(here.temperature)) and \(skyWord(code: here.code, isDay: here.isDay))."
        }
        return text
    }

    // MARK: Data (pure)

    /// The points in landscapes.json, by landscape id. An entry without lat and lon is left out.
    static func points(from data: Data) -> [String: Point] {
        struct Loose: Decodable {
            let point: Point?
            init(from decoder: Decoder) throws { point = try? Point(from: decoder) }
        }
        guard let list = try? JSONDecoder().decode([Loose].self, from: data) else { return [:] }
        var out: [String: Point] = [:]
        for case let point? in list.map(\.point) where (-90...90).contains(point.lat) && (-180...180).contains(point.lon) {
            out[point.id] = point
        }
        return out
    }

    static let points: [String: Point] = {
        guard let url = Bundle.main.url(forResource: "landscapes", withExtension: "json"),
              let data = try? Data(contentsOf: url) else { return [:] }
        return points(from: data)
    }()

    /// What Open-Meteo sent, or nil if the two needed numbers are missing.
    static func reading(from data: Data) -> Reading? {
        struct Answer: Decodable {
            struct Current: Decodable {
                let temperature_2m: Double?
                let weather_code: Double?
                let is_day: Double?
                let precipitation: Double?
            }
            let current: Current?
        }
        guard let current = (try? JSONDecoder().decode(Answer.self, from: data))?.current,
              let temperature = current.temperature_2m, let code = current.weather_code,
              temperature.isFinite, code.isFinite else { return nil }
        return Reading(temperature: temperature, code: Int(code), isDay: current.is_day.map { $0 > 0.5 },
                       precipitation: current.precipitation)
    }

    /// The reading for "here", from the forecast already on screen.
    static func here(_ weather: Weather) -> Reading {
        Reading(temperature: weather.current.temperature, code: weather.current.condition.code,
                isDay: weather.current.condition.isDay, precipitation: weather.current.precipitation)
    }

    /// True while a saved answer may still be used: under an hour old, and not from the future (a changed clock).
    static func isFresh(_ saved: Saved?, now: Date) -> Bool {
        guard let saved else { return false }
        let age = now.timeIntervalSince(saved.at)
        return age >= 0 && age < timeToLive
    }

    // MARK: Saved copy and request

    private static func cacheURL(_ id: String, _ units: Units) -> URL {
        let folder = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        let safe = id.filter { $0.isLetter || $0.isNumber }
        return folder.appendingPathComponent("animal-home-\(safe)-\(units.rawValue).json")
    }

    static func saved(for id: String, units: Units) -> Saved? {
        guard let data = try? Data(contentsOf: cacheURL(id, units)) else { return nil }
        return try? JSONDecoder().decode(Saved.self, from: data)
    }

    /// The weather near this landscape's point: the saved copy if it is under an hour old, else one request.
    /// With `ask` false nothing is requested. Nil when there is no answer.
    static func reading(for landscapeID: String, units: Units, ask: Bool = true, now: Date = Date()) async -> Reading? {
        guard let point = points[landscapeID] else { return nil }
        if let kept = saved(for: landscapeID, units: units), isFresh(kept, now: now) { return kept.there }
        guard ask,
              let data = try? await WeatherService.currentData(latitude: point.lat, longitude: point.lon, units: units),
              let there = reading(from: data) else { return nil }
        if let packed = try? JSONEncoder().encode(Saved(at: now, there: there)) {
            try? packed.write(to: cacheURL(landscapeID, units), options: .atomic)
        }
        return there
    }
}
