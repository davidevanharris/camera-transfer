import Foundation

// MARK: - Places

struct Place: Codable, Identifiable, Hashable {
    var id: String
    var name: String
    var region: String
    var latitude: Double
    var longitude: Double
    var isCurrentLocation: Bool = false

    static let currentLocationID = "current-location"
}

// MARK: - Units

enum Units: String, CaseIterable, Identifiable, Codable {
    case imperial, metric
    var id: String { rawValue }
    var title: String { self == .imperial ? "°F, mph, inches" : "°C, km/h, mm" }
    var temperatureParam: String { self == .imperial ? "fahrenheit" : "celsius" }
    var windParam: String { self == .imperial ? "mph" : "kmh" }
    var precipParam: String { self == .imperial ? "inch" : "mm" }
    var windLabel: String { self == .imperial ? "mph" : "km/h" }
    var precipLabel: String { self == .imperial ? "in" : "mm" }
}

// MARK: - Conditions

enum ConditionKind: String {
    case clear, partlyCloudy, cloudy, fog, drizzle, rain, snow, storm
}

struct Condition: Equatable {
    let code: Int
    let isDay: Bool

    /// Freezing drizzle or freezing rain: it looks like rain and turns to ice where it lands.
    var isFreezing: Bool { [56, 57, 66, 67].contains(code) }

    var kind: ConditionKind {
        switch code {
        case 0, 1: return .clear
        case 2: return .partlyCloudy
        case 3: return .cloudy
        case 45, 48: return .fog
        case 51...57: return .drizzle
        case 61...67, 80...82: return .rain
        case 71...77, 85, 86: return .snow
        case 95...99: return .storm
        default: return .cloudy
        }
    }

    var title: String {
        switch code {
        case 0: return isDay ? "Sunny" : "Clear"
        case 1: return isDay ? "Mostly sunny" : "Mostly clear"
        case 2: return "Partly cloudy"
        case 3: return "Cloudy"
        case 45, 48: return "Fog"
        case 51, 53, 55: return "Drizzle"
        case 56, 57: return "Freezing drizzle"
        case 61: return "Light rain"
        case 63: return "Rain"
        case 65: return "Heavy rain"
        case 66, 67: return "Freezing rain"
        case 71: return "Light snow"
        case 73: return "Snow"
        case 75: return "Heavy snow"
        case 77: return "Light snow"
        case 80, 81: return "Showers"
        case 82: return "Heavy showers"
        case 85, 86: return "Snow showers"
        case 95: return "Thunderstorm"
        case 96, 99: return "Thunderstorm with hail"
        default: return "Cloudy"
        }
    }

    var symbol: String {
        switch kind {
        case .clear: return isDay ? "sun.max.fill" : "moon.stars.fill"
        case .partlyCloudy: return isDay ? "cloud.sun.fill" : "cloud.moon.fill"
        case .cloudy: return "cloud.fill"
        case .fog: return "cloud.fog.fill"
        case .drizzle: return "cloud.drizzle.fill"
        case .rain: return "cloud.rain.fill"
        case .snow: return "cloud.snow.fill"
        case .storm: return "cloud.bolt.rain.fill"
        }
    }
}

// MARK: - Weather

struct CurrentWeather {
    var time: Date
    var temperature: Double
    var feelsLike: Double
    var humidity: Double
    var precipitation: Double
    var condition: Condition
    var cloudCover: Double
    var pressureHPa: Double
    var windSpeed: Double
    var windDirection: Double
    var windGusts: Double
}

struct MinutePoint: Identifiable {
    var time: Date
    var precipitation: Double
    var id: Date { time }
}

struct HourPoint: Identifiable {
    var time: Date
    var temperature: Double
    var feelsLike: Double
    var precipProbability: Double
    var precipitation: Double
    var condition: Condition
    var windSpeed: Double
    var windGusts: Double
    var uvIndex: Double
    var visibilityMeters: Double
    var dewPoint: Double
    /// Snowfall in this hour (inches, or cm with metric units).
    var snowfall: Double = 0
    /// Share of the sky covered by cloud, 0 to 100, when the feed has it.
    var cloudCover: Double? = nil
    var id: Date { time }
}

struct DayPoint: Identifiable {
    var date: Date
    var condition: Condition
    var high: Double
    var low: Double
    var sunrise: Date
    var sunset: Date
    /// False near the poles when the sun does not rise or does not set that day (the feed then gives no real times).
    var hasSunTimes: Bool { sunset.timeIntervalSince(sunrise) > 60 && sunrise.timeIntervalSince1970 > 86_400 }
    var uvMax: Double
    var precipSum: Double
    var precipProbability: Double
    var windMax: Double
    /// Snowfall for the day (inches, or cm with metric units).
    var snowSum: Double = 0
    var id: Date { date }
}

struct AirQuality {
    var usAQI: Double
    var pm25: Double?
    var pm10: Double?
    var ozone: Double?
    var grassPollen: Double?
    var birchPollen: Double?
    var ragweedPollen: Double?

    var category: String {
        switch usAQI {
        case ..<51: return "Good"
        case ..<101: return "Moderate"
        case ..<151: return "Unhealthy for sensitive groups"
        case ..<201: return "Unhealthy"
        case ..<301: return "Very unhealthy"
        default: return "Hazardous"
        }
    }

    var hasPollen: Bool { grassPollen != nil || birchPollen != nil || ragweedPollen != nil }
}

struct WeatherAlert: Identifiable {
    var id: String
    var event: String
    var headline: String
    var description: String
    var instruction: String
    var severity: String
    var sender: String
    var expires: Date?
}

struct Weather {
    var current: CurrentWeather
    var minutely: [MinutePoint]
    var hourly: [HourPoint]
    var daily: [DayPoint]
    var timeZone: TimeZone
    var air: AirQuality?
    var alerts: [WeatherAlert]
    var fetchedAt: Date
    /// Yesterday's totals, for "warmer than yesterday".
    var yesterday: DayPoint? = nil
    /// True when this came from the saved copy because the network could not be reached.
    var isCached = false
    /// True when the last try to update failed, so what is shown may be old.
    var isOffline = false

    /// Hours from now on (the feed starts at local midnight).
    var upcomingHours: [HourPoint] {
        let start = current.time.addingTimeInterval(-3600)
        return Array(hourly.filter { $0.time > start }.prefix(48))
    }

    var today: DayPoint? { daily.first }

    /// The hours of today and the following days, up to `count`, starting now.
    func hours(ahead count: Int) -> [HourPoint] {
        let start = current.time.addingTimeInterval(-3600)
        return Array(hourly.filter { $0.time > start }.prefix(count))
    }
}

// MARK: - Moon

enum Moon {
    /// Fraction of the lunar cycle, 0 = new moon, 0.5 = full moon.
    static func phase(on date: Date) -> Double {
        let knownNewMoon = Date(timeIntervalSince1970: 947_182_440) // 2000-01-06 18:14 UTC
        let days = date.timeIntervalSince(knownNewMoon) / 86_400
        let cycle = days / 29.530588853
        return cycle - floor(cycle)
    }

    static func name(for phase: Double) -> String {
        switch phase {
        case ..<0.03, 0.97...: return "New moon"
        case ..<0.22: return "Waxing crescent"
        case ..<0.28: return "First quarter"
        case ..<0.47: return "Waxing gibbous"
        case ..<0.53: return "Full moon"
        case ..<0.72: return "Waning gibbous"
        case ..<0.78: return "Last quarter"
        default: return "Waning crescent"
        }
    }

    static func symbol(for phase: Double) -> String {
        switch phase {
        case ..<0.03, 0.97...: return "moonphase.new.moon"
        case ..<0.22: return "moonphase.waxing.crescent"
        case ..<0.28: return "moonphase.first.quarter"
        case ..<0.47: return "moonphase.waxing.gibbous"
        case ..<0.53: return "moonphase.full.moon"
        case ..<0.72: return "moonphase.waning.gibbous"
        case ..<0.78: return "moonphase.last.quarter"
        default: return "moonphase.waning.crescent"
        }
    }

    static func illumination(for phase: Double) -> Double {
        (1 - cos(2 * .pi * phase)) / 2
    }
}

// MARK: - Formatting

enum Fmt {
    /// With a real minus sign, which is as wide as a digit and is read aloud as "minus".
    static func temp(_ value: Double) -> String { "\(Int(value.rounded()))°".replacingOccurrences(of: "-", with: "\u{2212}") }

    static func compass(_ degrees: Double) -> String {
        let names = ["N", "NE", "E", "SE", "S", "SW", "W", "NW"]
        let index = Int(((degrees + 22.5).truncatingRemainder(dividingBy: 360)) / 45)
        return names[max(0, min(7, index))]
    }

    /// "northeast", for sentences and VoiceOver.
    static func compassWord(_ degrees: Double) -> String {
        let names = ["north", "northeast", "east", "southeast", "south", "southwest", "west", "northwest"]
        let index = Int(((degrees + 22.5).truncatingRemainder(dividingBy: 360)) / 45)
        return names[max(0, min(7, index))]
    }

    static func pressure(_ hPa: Double, units: Units) -> String {
        units == .imperial ? String(format: "%.2f inHg", hPa * 0.02953) : "\(Int(hPa.rounded())) hPa"
    }

    /// The feed gives visibility in meters for metric units and in feet for imperial ones.
    static func visibility(_ distance: Double, units: Units) -> String {
        if units == .imperial {
            let miles = distance / 5280
            return miles >= 10 ? "10+ mi" : String(format: "%.1f mi", miles)
        }
        // Past about ten miles the number means little: it is simply a clear day.
        let km = distance / 1000
        return km >= 16 ? "16+ km" : String(format: "%.1f km", km)
    }

    static func snow(_ amount: Double, units: Units) -> String {
        units == .imperial ? String(format: "%.1f in", amount) : String(format: "%.1f cm", amount)
    }

    /// Everyday word for a wind speed (Beaufort scale names).
    static func windWord(_ speed: Double, units: Units) -> String {
        let mph = units == .imperial ? speed : speed / 1.609
        switch mph {
        case ..<1: return "Calm"
        case ..<8: return "Light breeze"
        case ..<13: return "Gentle breeze"
        case ..<19: return "Moderate breeze"
        case ..<25: return "Fresh breeze"
        case ..<32: return "Strong breeze"
        case ..<39: return "Near gale"
        case ..<47: return "Gale"
        default: return "Storm-force wind"
        }
    }

    static func precip(_ amount: Double, units: Units) -> String {
        units == .imperial ? String(format: "%.2f in", amount) : String(format: "%.1f mm", amount)
    }

    static func time(_ date: Date, in zone: TimeZone) -> String {
        let f = DateFormatter()
        f.timeZone = zone
        f.timeStyle = .short
        f.dateStyle = .none
        return f.string(from: date)
    }

    static func hour(_ date: Date, in zone: TimeZone) -> String {
        let f = DateFormatter()
        f.timeZone = zone
        f.setLocalizedDateFormatFromTemplate("j")
        return f.string(from: date)
    }

    /// "Today", "Tonight", "Tomorrow" or a weekday, for the start of a stretch of time.
    static func dayPart(_ date: Date, in zone: TimeZone) -> String {
        var calendar = Calendar.current
        calendar.timeZone = zone
        let hour = calendar.component(.hour, from: date)
        if calendar.isDateInToday(date), hour >= 18 { return "Tonight" }
        if calendar.isDateInTomorrow(date) { return "Tomorrow" }
        return weekday(date, in: zone)
    }

    /// "Thursday, December 17"
    static func longDay(_ date: Date, in zone: TimeZone) -> String {
        let f = DateFormatter()
        f.timeZone = zone
        f.setLocalizedDateFormatFromTemplate("EEEEMMMMd")
        return f.string(from: date)
    }

    static func weekday(_ date: Date, in zone: TimeZone, midSentence: Bool = false) -> String {
        var calendar = Calendar.current
        calendar.timeZone = zone
        if calendar.isDateInToday(date) { return midSentence ? "today" : "Today" }
        let f = DateFormatter()
        f.timeZone = zone
        f.dateFormat = "EEE"
        return f.string(from: date)
    }
}
