import Foundation

/// Talks to the free data sources:
/// - Open-Meteo (forecast, air quality, place search), CC BY 4.0, non-commercial use
/// - US National Weather Service (alerts, US only)
/// - RainViewer (radar frames), personal use
enum WeatherService {
    enum ServiceError: LocalizedError {
        case badResponse
        var errorDescription: String? { "The weather service did not answer. Pull down to try again." }
    }

    private static let session: URLSession = {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 20
        // The 20 seconds above start again with every piece that arrives, so a server that trickles could keep a
        // request open for days (the system's limit is a week). No answer may take longer than this in all.
        config.timeoutIntervalForResource = 45
        config.httpAdditionalHeaders = ["User-Agent": "WeatherFrog app"]
        return URLSession(configuration: config)
    }()

    /// `timeout` is for the optional extras (alerts, air quality), so a slow server cannot hold the forecast back.
    private static func getData(_ base: String, _ query: [String: String], timeout: TimeInterval? = nil) async throws -> Data {
        guard var components = URLComponents(string: base) else { throw ServiceError.badResponse }
        components.queryItems = query.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) }
        guard let url = components.url else { throw ServiceError.badResponse }
        var request = URLRequest(url: url)
        if let timeout { request.timeoutInterval = timeout }
        // One more try after a short pause when the failure is the passing kind (a dropped connection, a busy
        // server). Never for the optional extras: a second wait there would hold the forecast back.
        var canRetry = timeout == nil
        while true {
            do {
                let (data, response) = try await session.data(for: request)
                guard let http = response as? HTTPURLResponse else { throw ServiceError.badResponse }
                if (200..<300).contains(http.statusCode) { return data }
                guard canRetry, retryable(status: http.statusCode) else { throw ServiceError.badResponse }
            } catch let error as URLError where canRetry && retryable(error.code) {
                // Falls through to the pause and the second try.
            }
            canRetry = false
            try await Task.sleep(nanoseconds: 600_000_000)   // stops here if the request was cancelled meanwhile
        }
    }

    /// Network failures that often pass by themselves. Not "no internet" (a second try fails the same way at once),
    /// not a timeout (that wait was already long), and never a cancelled request.
    static func retryable(_ code: URLError.Code) -> Bool {
        switch code {
        case .networkConnectionLost, .cannotConnectToHost, .dnsLookupFailed, .secureConnectionFailed: return true
        default: return false
        }
    }

    /// Answers that mean "the server is busy or restarting", worth one more try.
    static func retryable(status: Int) -> Bool {
        [500, 502, 503, 504].contains(status)
    }

    private static func get<T: Decodable>(_ type: T.Type, _ base: String, _ query: [String: String],
                                          timeout: TimeInterval? = nil) async throws -> T {
        try JSONDecoder().decode(T.self, from: try await getData(base, query, timeout: timeout))
    }

    // MARK: Forecast

    /// `includeAir` is false on the watch, which shows no air quality.
    static func weather(for place: Place, units: Units, includeAir: Bool = true) async throws -> Weather {
        async let forecastTask = getData("https://api.open-meteo.com/v1/forecast", [
            "latitude": String(place.latitude),
            "longitude": String(place.longitude),
            "current": "temperature_2m,relative_humidity_2m,apparent_temperature,is_day,precipitation,weather_code,cloud_cover,pressure_msl,wind_speed_10m,wind_direction_10m,wind_gusts_10m",
            "minutely_15": "precipitation",
            "forecast_minutely_15": "8",
            "past_minutely_15": "0",
            "past_days": "1",
            "hourly": "temperature_2m,apparent_temperature,precipitation_probability,precipitation,weather_code,wind_speed_10m,wind_gusts_10m,uv_index,visibility,dew_point_2m,is_day,snowfall,cloud_cover",
            "daily": "weather_code,temperature_2m_max,temperature_2m_min,sunrise,sunset,uv_index_max,precipitation_sum,precipitation_probability_max,wind_speed_10m_max,snowfall_sum",
            "timezone": "auto",
            "timeformat": "unixtime",
            "forecast_days": "14",
            "temperature_unit": units.temperatureParam,
            "wind_speed_unit": units.windParam,
            "precipitation_unit": units.precipParam,
        ])
        async let airTask: AirQuality? = includeAir ? await airQuality(for: place) : nil
        async let alertsTask = alerts(for: place)

        let data = try await forecastTask
        let forecast = try JSONDecoder().decode(OMForecast.self, from: data)
        let air = await airTask
        let alerts = await alertsTask
        try? data.write(to: cacheURL(for: place, units: units), options: .atomic)
        return forecast.toWeather(air: air, alerts: alerts)
    }

    // MARK: Saved copy for offline use

    private static func cacheURL(for place: Place, units: Units) -> URL {
        let folder = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        // Named from where the place is, not from its id: "my location" keeps one id wherever the device goes,
        // and a saved forecast for the last town must never be shown under the new town's name.
        let spot = String(format: "%.2f_%.2f", place.latitude, place.longitude)
        return folder.appendingPathComponent("forecast-\(spot)-\(units.rawValue).json")
    }

    /// The last forecast fetched for this place, if one was saved in the past two days.
    static func cachedWeather(for place: Place, units: Units) -> Weather? {
        let url = cacheURL(for: place, units: units)
        // The date first: a copy that is too old is not read or decoded at all.
        guard let saved = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate,
              Date().timeIntervalSince(saved) < 48 * 3600,
              let data = try? Data(contentsOf: url),
              let forecast = try? JSONDecoder().decode(OMForecast.self, from: data) else { return nil }
        var weather = forecast.toWeather(air: nil, alerts: [], now: Date())
        weather.fetchedAt = saved
        weather.isCached = true
        return weather
    }

    /// The same saved copy, read and decoded off the main thread (this runs on a background thread, like
    /// `weather(for:units:)`), so the screen never waits for the file.
    static func savedWeather(for place: Place, units: Units) async -> Weather? {
        cachedWeather(for: place, units: units)
    }

    /// Seconds to wait for alerts or air quality. Both are optional, so they get less time than the forecast.
    private static let optionalTimeout: TimeInterval = 8

    private static func airQuality(for place: Place) async -> AirQuality? {
        let response = try? await get(OMAir.self, "https://air-quality-api.open-meteo.com/v1/air-quality", [
            "latitude": String(place.latitude),
            "longitude": String(place.longitude),
            "current": "us_aqi,pm2_5,pm10,ozone,grass_pollen,birch_pollen,ragweed_pollen",
            "timezone": "auto",
        ], timeout: optionalTimeout)
        // A number that is not a number, or an absurd one, is no reading at all (and `Int(_:)` of one stops the app).
        guard let current = response?.current, let aqi = current.us_aqi, aqi.isFinite, abs(aqi) < 100_000 else { return nil }
        return AirQuality(usAQI: aqi, pm25: current.pm2_5, pm10: current.pm10, ozone: current.ozone,
                          grassPollen: current.grass_pollen, birchPollen: current.birch_pollen,
                          ragweedPollen: current.ragweed_pollen)
    }

    /// The weather right now at one far-away point, as Open-Meteo sends it: "Weather near the animals' home"
    /// (AnimalHomeWeather.swift). Optional, so it gets the short wait.
    static func currentData(latitude: Double, longitude: Double, units: Units) async throws -> Data {
        try await getData("https://api.open-meteo.com/v1/forecast", [
            "latitude": String(format: "%.1f", latitude),
            "longitude": String(format: "%.1f", longitude),
            "current": "temperature_2m,weather_code,is_day,precipitation",
            "timezone": "auto",
            "temperature_unit": units.temperatureParam,
            "precipitation_unit": units.precipParam,
        ], timeout: optionalTimeout)
    }

    /// Past weather for one place, as Open-Meteo sends it: each day's high and low between two dates ("2025-12-08"),
    /// always in °C. For "today versus the usual" (TodayVsUsual.swift). Optional, so it gets the short wait.
    static func pastDaily(latitude: Double, longitude: Double, start: String, end: String) async throws -> Data {
        try await getData("https://archive-api.open-meteo.com/v1/archive", [
            "latitude": String(format: "%.2f", latitude),
            "longitude": String(format: "%.2f", longitude),
            "start_date": start,
            "end_date": end,
            "daily": "temperature_2m_max,temperature_2m_min",
            "timezone": "auto",
            "temperature_unit": "celsius",
        ], timeout: optionalTimeout)
    }

    /// One value per point for a map layer (temperature, wind speed or US air quality), in the order the points were given.
    static func field(_ layer: MapLayer, points: [(latitude: Double, longitude: Double)], units: Units) async throws -> [Double?] {
        guard !points.isEmpty, layer != .rain else { return [] }
        var query: [String: String] = [
            "latitude": points.map { String(format: "%.3f", $0.latitude) }.joined(separator: ","),
            "longitude": points.map { String(format: "%.3f", $0.longitude) }.joined(separator: ","),
        ]
        let base: String
        if layer == .air {
            base = "https://air-quality-api.open-meteo.com/v1/air-quality"
            query["current"] = "us_aqi"
        } else {
            base = "https://api.open-meteo.com/v1/forecast"
            query["current"] = "temperature_2m,wind_speed_10m"
            query["temperature_unit"] = units.temperatureParam
            query["wind_speed_unit"] = units.windParam
        }
        let found = try OMPoint.decodeList(try await getData(base, query))
        guard found.count == points.count else { throw ServiceError.badResponse }
        return found.map { point in
            switch layer {
            case .temperature: return point.current?.temperature_2m
            case .wind: return point.current?.wind_speed_10m
            default: return point.current?.us_aqi
            }
        }
    }

    /// A generous box test for the United States and its territories. It errs on the side of asking.
    static func couldBeInUS(latitude: Double, longitude: Double) -> Bool {
        // The 50 states, Puerto Rico and the US Virgin Islands.
        if (17...72).contains(latitude) && (-180 ... -64).contains(longitude) { return true }
        // The far Aleutians, Guam and the Northern Marianas, American Samoa.
        if (50...56).contains(latitude) && (170...180).contains(longitude) { return true }
        if (13...21).contains(latitude) && (144...147).contains(longitude) { return true }
        if (-15 ... -10).contains(latitude) && (-172 ... -168).contains(longitude) { return true }
        return false
    }

    /// Official alerts. The National Weather Service only covers the United States.
    private static func alerts(for place: Place) async -> [WeatherAlert] {
        // Only ask the US service about places it could cover, so other places are never sent to it.
        guard couldBeInUS(latitude: place.latitude, longitude: place.longitude) else { return [] }
        let point = String(format: "%.4f,%.4f", place.latitude, place.longitude)
        guard let response = try? await get(NWSAlerts.self, "https://api.weather.gov/alerts/active", ["point": point],
                                            timeout: optionalTimeout) else {
            return []
        }
        let iso = alertDates
        var seen = Set<String>()
        let list: [WeatherAlert] = response.features.compactMap { feature in
            let p = feature.properties
            guard let event = p.event else { return nil }
            // An alert without an id gets the same one at every refresh (a random one made the banner a "new" view
            // each time), and an id is kept once, because the lists on screen need each id once.
            let id = p.id ?? "\(event)|\(p.expires ?? "")|\(p.senderName ?? "")"
            guard seen.insert(id).inserted else { return nil }
            return WeatherAlert(
                id: id,
                event: event,
                headline: p.headline ?? event,
                description: p.description ?? "",
                instruction: p.instruction ?? "",
                severity: p.severity ?? "Unknown",
                sender: p.senderName ?? "National Weather Service",
                expires: p.expires.flatMap { iso.date(from: $0) }
            )
        }
        return sortedBySeverity(list)
    }

    /// Made once: date formatters are slow to make. Reading a date with it is safe from any thread.
    private static let alertDates = ISO8601DateFormatter()

    /// The most serious alert first, because the headline is about the first one. Alerts of the same
    /// severity keep the order the service gave them.
    static func sortedBySeverity(_ alerts: [WeatherAlert]) -> [WeatherAlert] {
        func rank(_ severity: String) -> Int {
            switch severity {
            case "Extreme": return 0
            case "Severe": return 1
            case "Moderate": return 2
            case "Minor": return 3
            default: return 4
            }
        }
        return alerts.enumerated().sorted { a, b in
            let first = rank(a.element.severity), second = rank(b.element.severity)
            return first != second ? first < second : a.offset < b.offset
        }.map(\.element)
    }

    // MARK: Place search

    static func searchPlaces(_ text: String) async throws -> [Place] {
        let response = try await get(OMGeocoding.self, "https://geocoding-api.open-meteo.com/v1/search", [
            "name": text, "count": "10", "language": "en", "format": "json",
        ])
        return (response.results ?? []).map { r in
            let region = [r.admin1, r.country].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ", ")
            return Place(id: "om-\(r.id)", name: r.name, region: region, latitude: r.latitude, longitude: r.longitude)
        }
    }

    // MARK: Radar

    struct RadarFrame: Equatable, Identifiable {
        var time: Date
        var urlTemplate: String
        var id: String { urlTemplate }
    }

    static func radarFrames() async throws -> [RadarFrame] {
        let maps = try await get(RainViewerMaps.self, "https://api.rainviewer.com/public/weather-maps.json", [:])
        return maps.radar.past.map { frame in
            RadarFrame(time: Date(timeIntervalSince1970: frame.time),
                       urlTemplate: "\(maps.host)\(frame.path)/256/{z}/{x}/{y}/2/1_1.png")
        }
    }
}

// MARK: - Wire formats

struct OMForecast: Decodable {
    struct Current: Decodable {
        let time: Double
        let temperature_2m: Double?
        let relative_humidity_2m: Double?
        let apparent_temperature: Double?
        let is_day: Double?
        let precipitation: Double?
        let weather_code: Double?
        let cloud_cover: Double?
        let pressure_msl: Double?
        let wind_speed_10m: Double?
        let wind_direction_10m: Double?
        let wind_gusts_10m: Double?
    }
    struct Minutely: Decodable {
        let time: [Double]
        let precipitation: [Double?]
    }
    struct Hourly: Decodable {
        let time: [Double]
        let temperature_2m: [Double?]
        let apparent_temperature: [Double?]
        let precipitation_probability: [Double?]
        let precipitation: [Double?]
        let weather_code: [Double?]
        let wind_speed_10m: [Double?]
        let wind_gusts_10m: [Double?]
        let uv_index: [Double?]
        let visibility: [Double?]
        let dew_point_2m: [Double?]
        let is_day: [Double?]
        let snowfall: [Double?]?
        let cloud_cover: [Double?]?
    }
    struct Daily: Decodable {
        let time: [Double]
        let weather_code: [Double?]
        let temperature_2m_max: [Double?]
        let temperature_2m_min: [Double?]
        let sunrise: [Double?]
        let sunset: [Double?]
        let uv_index_max: [Double?]
        let precipitation_sum: [Double?]
        let precipitation_probability_max: [Double?]
        let wind_speed_10m_max: [Double?]
        let snowfall_sum: [Double?]?
    }

    let utc_offset_seconds: Int
    let timezone: String?
    let current: Current
    let minutely_15: Minutely?
    let hourly: Hourly
    let daily: Daily

    /// A number from the feed, or nil when it is missing, not a number, or absurdly large. The screens turn these
    /// into whole numbers, and `Int(_:)` of such a value stops the app.
    static func sane(_ value: Double?) -> Double? {
        guard let value, value.isFinite, abs(value) < 1e11 else { return nil }
        return value
    }

    func toWeather(air: AirQuality?, alerts: [WeatherAlert], now clock: Date? = nil) -> Weather {
        func value(_ array: [Double?], _ index: Int) -> Double {
            index < array.count ? (Self.sane(array[index]) ?? 0) : 0
        }
        /// A missing weather code reads as cloudy (3), never as clear (0).
        func code(_ array: [Double?], _ index: Int) -> Int {
            Int(Self.sane(index < array.count ? array[index] : nil) ?? 3)
        }
        func date(_ seconds: Double) -> Date { Date(timeIntervalSince1970: seconds) }

        let zone = timezone.flatMap { TimeZone(identifier: $0) }
            ?? TimeZone(secondsFromGMT: utc_offset_seconds) ?? .current

        var now = CurrentWeather(
            time: date(current.time),
            temperature: Self.sane(current.temperature_2m) ?? 0,
            feelsLike: Self.sane(current.apparent_temperature) ?? Self.sane(current.temperature_2m) ?? 0,
            humidity: Self.sane(current.relative_humidity_2m) ?? 0,
            precipitation: Self.sane(current.precipitation) ?? 0,
            condition: Condition(code: Int(Self.sane(current.weather_code) ?? 3), isDay: (current.is_day ?? 1) > 0.5),
            cloudCover: Self.sane(current.cloud_cover) ?? 0,
            pressureHPa: Self.sane(current.pressure_msl) ?? 1013,
            windSpeed: Self.sane(current.wind_speed_10m) ?? 0,
            windDirection: Self.sane(current.wind_direction_10m) ?? 0,
            windGusts: Self.sane(current.wind_gusts_10m) ?? 0
        )

        var minutes: [MinutePoint] = []
        if let m = minutely_15 {
            for (i, t) in m.time.enumerated() {
                minutes.append(MinutePoint(time: date(t), precipitation: value(m.precipitation, i)))
            }
        }

        var hours: [HourPoint] = []
        for (i, t) in hourly.time.enumerated() {
            // A gap in the feed is left out, not shown as a made-up 0°.
            guard i < hourly.temperature_2m.count, Self.sane(hourly.temperature_2m[i]) != nil else { continue }
            hours.append(HourPoint(
                time: date(t),
                temperature: value(hourly.temperature_2m, i),
                feelsLike: value(hourly.apparent_temperature, i),
                precipProbability: value(hourly.precipitation_probability, i),
                precipitation: value(hourly.precipitation, i),
                condition: Condition(code: code(hourly.weather_code, i), isDay: value(hourly.is_day, i) > 0.5),
                windSpeed: value(hourly.wind_speed_10m, i),
                windGusts: value(hourly.wind_gusts_10m, i),
                uvIndex: value(hourly.uv_index, i),
                visibilityMeters: value(hourly.visibility, i),
                dewPoint: value(hourly.dew_point_2m, i),
                snowfall: value(hourly.snowfall ?? [], i),
                cloudCover: hourly.cloud_cover.flatMap { i < $0.count ? Self.sane($0[i]) : nil }
            ))
        }

        var days: [DayPoint] = []
        for (i, t) in daily.time.enumerated() {
            guard i < daily.temperature_2m_max.count, Self.sane(daily.temperature_2m_max[i]) != nil,
                  i < daily.temperature_2m_min.count, Self.sane(daily.temperature_2m_min[i]) != nil else { continue }
            days.append(DayPoint(
                date: date(t),
                condition: Condition(code: code(daily.weather_code, i), isDay: true),
                high: value(daily.temperature_2m_max, i),
                low: value(daily.temperature_2m_min, i),
                sunrise: date(value(daily.sunrise, i)),
                sunset: date(value(daily.sunset, i)),
                uvMax: value(daily.uv_index_max, i),
                precipSum: value(daily.precipitation_sum, i),
                precipProbability: value(daily.precipitation_probability_max, i),
                windMax: value(daily.wind_speed_10m_max, i),
                snowSum: value(daily.snowfall_sum ?? [], i)
            ))
        }

        // Reading a saved copy later: move "now" to the forecast hour that matches the clock.
        if let clock, clock.timeIntervalSince(now.time) > 1800,
           let match = hours.last(where: { $0.time <= clock }) {
            now.time = clock
            now.temperature = match.temperature
            now.feelsLike = match.feelsLike
            now.condition = match.condition
            now.windSpeed = match.windSpeed
            now.windGusts = match.windGusts
            now.precipitation = match.precipitation
        }

        // The feed can start a day early (past_days): keep the next two hours of 15-minute steps,
        // and split yesterday off from today onwards.
        let upcomingMinutes = Array(minutes.filter { $0.time >= now.time.addingTimeInterval(-900) }.prefix(8))
        var todayIndex = 0
        for (i, day) in days.enumerated() where day.date <= now.time {
            todayIndex = i
        }
        let yesterday = todayIndex > 0 ? days[todayIndex - 1] : nil
        let fromToday = Array(days[min(todayIndex, max(days.count - 1, 0))...])

        return Weather(current: now, minutely: upcomingMinutes, hourly: hours, daily: fromToday,
                       timeZone: zone, air: air, alerts: alerts, fetchedAt: Date(), yesterday: yesterday)
    }
}

struct OMAir: Decodable {
    struct Current: Decodable {
        let us_aqi: Double?
        let pm2_5: Double?
        let pm10: Double?
        let ozone: Double?
        let grass_pollen: Double?
        let birch_pollen: Double?
        let ragweed_pollen: Double?
    }
    let current: Current?
}

struct OMGeocoding: Decodable {
    struct Result: Decodable {
        let id: Int
        let name: String
        let latitude: Double
        let longitude: Double
        let country: String?
        let admin1: String?
    }
    let results: [Result]?
}

struct NWSAlerts: Decodable {
    struct Feature: Decodable {
        struct Properties: Decodable {
            let id: String?
            let event: String?
            let headline: String?
            let description: String?
            let instruction: String?
            let severity: String?
            let senderName: String?
            let expires: String?
        }
        let properties: Properties
    }
    let features: [Feature]
}

/// The current values at one point. Asking for several points returns a list of these; one point returns just one.
struct OMPoint: Decodable {
    struct Current: Decodable {
        let temperature_2m: Double?
        let wind_speed_10m: Double?
        let us_aqi: Double?
    }
    let current: Current?

    static func decodeList(_ data: Data) throws -> [OMPoint] {
        if let many = try? JSONDecoder().decode([OMPoint].self, from: data) {
            return many
        }
        return [try JSONDecoder().decode(OMPoint.self, from: data)]
    }
}

struct RainViewerMaps: Decodable {
    struct Frame: Decodable {
        let time: Double
        let path: String
    }
    struct Radar: Decodable {
        let past: [Frame]
    }
    let host: String
    let radar: Radar
}
