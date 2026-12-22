import Foundation

/// An outdoor activity and the weather it likes.
struct Activity: Identifiable, Equatable {
    enum Light { case day, dark, any }

    let id: String
    let name: String
    let symbol: String
    /// Comfortable feels-like range in °F.
    let comfort: ClosedRange<Double>
    /// Wind (mph) above which it gets unpleasant.
    let maxWind: Double
    /// 0 = rain hardly matters, 1 = any rain spoils it.
    let rainSensitivity: Double
    let light: Light
    /// How many °F warmer it feels while doing it (running) or colder (sitting still).
    let exertion: Double
    let needsClearSky: Bool
    /// Extra things to bring or wear, whatever the weather.
    let extras: [String]

    init(_ id: String, _ name: String, _ symbol: String, comfort: ClosedRange<Double>, maxWind: Double = 20,
         rain: Double = 0.8, light: Light = .day, exertion: Double = 0, clearSky: Bool = false, extras: [String] = []) {
        self.id = id
        self.name = name
        self.symbol = symbol
        self.comfort = comfort
        self.maxWind = maxWind
        self.rainSensitivity = rain
        self.light = light
        self.exertion = exertion
        self.needsClearSky = clearSky
        self.extras = extras
    }

    static let all: [Activity] = [
        Activity("walk", "Walk", "figure.walk", comfort: 45...78, maxWind: 22, rain: 0.7, exertion: 4),
        Activity("run", "Run", "figure.run", comfort: 38...65, maxWind: 20, rain: 0.5, exertion: 15),
        Activity("hike", "Hike", "figure.hiking", comfort: 45...75, maxWind: 20, rain: 0.8, exertion: 8,
                 extras: ["Sturdy shoes", "A spare layer and water"]),
        Activity("bike", "Bike ride", "bicycle", comfort: 50...80, maxWind: 15, rain: 0.9, exertion: 6,
                 extras: ["Helmet"]),
        Activity("dog", "Dog walk", "pawprint.fill", comfort: 40...78, maxWind: 25, rain: 0.6, light: .any, exertion: 3),
        Activity("playground", "Playground", "figure.play", comfort: 50...82, maxWind: 20, rain: 0.9, exertion: 5),
        Activity("picnic", "Picnic", "basket.fill", comfort: 62...84, maxWind: 12, rain: 1.0, exertion: -3,
                 extras: ["A blanket to sit on"]),
        Activity("dining", "Eat outside", "fork.knife", comfort: 62...84, maxWind: 12, rain: 1.0, light: .any, exertion: -4),
        Activity("bbq", "Barbecue", "flame.fill", comfort: 58...88, maxWind: 15, rain: 0.9, light: .any),
        Activity("beach", "Beach day", "beach.umbrella.fill", comfort: 74...92, maxWind: 15, rain: 1.0,
                 extras: ["Swimsuit and towel", "Shade and water"]),
        Activity("swim", "Outdoor pool", "figure.pool.swim", comfort: 76...95, maxWind: 18, rain: 0.6,
                 extras: ["Swimsuit and towel"]),
        Activity("paddle", "Kayak or paddleboard", "sailboat.fill", comfort: 65...88, maxWind: 10, rain: 0.8, exertion: 4,
                 extras: ["Life jacket", "Quick-drying layers"]),
        Activity("fishing", "Fishing", "fish.fill", comfort: 50...82, maxWind: 14, rain: 0.5, exertion: -4,
                 extras: ["A hat"]),
        Activity("garden", "Gardening", "leaf.fill", comfort: 50...80, maxWind: 20, rain: 0.8, exertion: 5,
                 extras: ["Gardening gloves"]),
        Activity("yard", "Yard work", "wrench.and.screwdriver.fill", comfort: 45...78, maxWind: 20, rain: 0.9, exertion: 8,
                 extras: ["Work gloves"]),
        Activity("golf", "Golf", "figure.golf", comfort: 55...84, maxWind: 14, rain: 0.9, exertion: 2),
        Activity("tennis", "Tennis or pickleball", "tennis.racket", comfort: 50...80, maxWind: 12, rain: 1.0, exertion: 10),
        Activity("teamsport", "Soccer and field sports", "soccerball", comfort: 45...78, maxWind: 20, rain: 0.6, exertion: 12),
        Activity("ski", "Ski or snowboard", "figure.skiing.downhill", comfort: 10...36, maxWind: 22, rain: 0.2, exertion: 8,
                 extras: ["Goggles", "Waterproof ski jacket, pants and gloves"]),
        Activity("sled", "Sledding and snow play", "snowflake", comfort: 15...36, maxWind: 18, rain: 0.2, exertion: 5,
                 extras: ["Snow pants, gloves and boots"]),
        Activity("birds", "Birdwatching", "binoculars.fill", comfort: 45...80, maxWind: 14, rain: 0.8, exertion: -3,
                 extras: ["Binoculars"]),
        Activity("photo", "Photography", "camera.fill", comfort: 40...82, maxWind: 20, rain: 0.7, light: .any, exertion: -2),
        Activity("stars", "Stargazing", "sparkles", comfort: 45...80, maxWind: 15, rain: 1.0, light: .dark, exertion: -8,
                 clearSky: true, extras: ["One more warm layer than you think. You'll be sitting still."]),
        Activity("camp", "Evening at camp", "tent.fill", comfort: 50...78, maxWind: 14, rain: 0.9, light: .any, exertion: -4,
                 extras: ["A warm layer for after dark"]),
        Activity("laundry", "Dry laundry outside", "tshirt.fill", comfort: 55...100, maxWind: 25, rain: 1.0),
        Activity("carwash", "Wash the car", "car.fill", comfort: 50...85, maxWind: 20, rain: 1.0),
    ]
}

/// An activity the person described themselves. Temperatures are kept in °F whatever units they typed in.
struct CustomActivity: Codable, Identifiable, Equatable {
    var id: String
    var name: String
    /// Comfortable feels-like range in °F.
    var low: Double
    var high: Double
    /// 0.3 = rain matters a little, 0.6 = somewhat, 1.0 = a lot.
    var rain: Double
    var daylightOnly: Bool

    var activity: Activity {
        let lower = min(low, high)
        let upper = max(max(low, high), lower + 1)
        return Activity(id, name, "star.circle.fill", comfort: lower...upper, rain: rain, light: daylightOnly ? .day : .any)
    }

    /// Degrees typed in the person's units, stored as °F.
    static func fahrenheit(_ value: Double, from units: Units) -> Double {
        units == .imperial ? value : (value * 9 / 5 + 32).rounded()
    }
}

enum ActivityPlanner {
    struct HourScore: Identifiable, Equatable {
        let time: Date
        /// 0 (don't) to 100 (ideal).
        let score: Double
        /// The thing holding the score down most, if anything.
        let limit: String?
        var id: Date { time }
    }

    struct Window: Identifiable, Equatable {
        let start: Date
        let end: Date
        let score: Double
        var id: Date { start }
    }

    static func rating(_ score: Double) -> String {
        switch score {
        case 85...: return "Great"
        case 65...: return "Good"
        case 45...: return "Fair"
        default: return "Poor"
        }
    }

    private static func fahrenheit(_ value: Double, _ units: Units) -> Double {
        units == .imperial ? value : value * 9 / 5 + 32
    }

    private static func mph(_ value: Double, _ units: Units) -> Double {
        units == .imperial ? value : value / 1.609
    }

    /// Scores one hour for one activity.
    static func score(_ activity: Activity, hour: HourPoint, units: Units) -> HourScore {
        var factors: [(Double, String)] = []
        let kind = hour.condition.kind
        let isDay = hour.condition.isDay

        if kind == .storm {
            return HourScore(time: hour.time, score: 0, limit: "Thunderstorms")
        }
        switch activity.light {
        case .day where !isDay:
            return HourScore(time: hour.time, score: 0, limit: "After dark")
        case .dark where isDay:
            return HourScore(time: hour.time, score: 0, limit: "Before dark")
        default:
            break
        }

        // Temperature: best in the middle of the comfort range, a little less at its edges, none 25°F outside it.
        // (How warm the activity makes you only changes what to wear, not the score.)
        let feels = fahrenheit(hour.feelsLike, units)
        if activity.comfort.contains(feels) {
            let middle = (activity.comfort.lowerBound + activity.comfort.upperBound) / 2
            let half = max((activity.comfort.upperBound - activity.comfort.lowerBound) / 2, 1)
            factors.append((0.88 + 0.12 * (1 - abs(feels - middle) / half), "Temperature"))
        } else if feels < activity.comfort.lowerBound {
            factors.append((max(0, 1 - (activity.comfort.lowerBound - feels) / 25), "Too cold"))
        } else if feels > activity.comfort.upperBound {
            factors.append((max(0, 1 - (feels - activity.comfort.upperBound) / 25), "Too hot"))
        }

        // Rain or snow. Snow is welcome for snow sports.
        let snowSport = activity.comfort.upperBound <= 36
        var wet = min(1, hour.precipProbability / 100)
        let amount = units == .imperial ? hour.precipitation : hour.precipitation / 25.4
        if amount > 0.02 { wet = max(wet, 0.8) }
        if kind == .snow && snowSport { wet *= 0.3 }
        let wetLabel = kind == .snow ? "Snow" : (hour.precipProbability >= 60 || amount > 0.02 ? "Rain likely" : "Chance of rain")
        factors.append((1 - wet * activity.rainSensitivity, wetLabel))

        // Wind: fine up to 60% of the limit, hopeless at 160%.
        let wind = max(mph(hour.windSpeed, units), mph(hour.windGusts, units) * 0.7)
        let windFactor = 1 - min(1, max(0, (wind - activity.maxWind * 0.6) / activity.maxWind))
        factors.append((windFactor, "Too windy"))

        if activity.needsClearSky {
            let sky: Double
            switch kind {
            case .clear: sky = 1
            case .partlyCloudy: sky = 0.65
            default: sky = 0.15
            }
            factors.append((sky, "Too cloudy"))
        }
        if kind == .fog {
            factors.append((0.7, "Fog"))
        }
        if isDay, activity.light != .dark, hour.uvIndex >= 8 {
            factors.append((hour.uvIndex >= 10 ? 0.8 : 0.9, "Strong sun"))
        }

        let product = factors.reduce(1.0) { $0 * $1.0 }
        let worst = factors.min { $0.0 < $1.0 }
        let limit = (worst?.0 ?? 1) < 0.8 ? worst?.1 : nil
        return HourScore(time: hour.time, score: (product * 100).rounded(), limit: limit)
    }

    static func scores(_ activity: Activity, weather: Weather, units: Units) -> [HourScore] {
        weather.upcomingHours.map { score(activity, hour: $0, units: units) }
    }

    /// Runs of consecutive good hours, best first (at most `limit`), then put back in time order.
    /// With a calendar, a stretch never runs past midnight into the next day, so each one reads cleanly ("Tomorrow 7 AM to 11 AM").
    static func windows(from scores: [HourScore], threshold: Double = 65, limit: Int = 3, calendar: Calendar? = nil) -> [Window] {
        var found: [Window] = []
        var run: [HourScore] = []
        func close() {
            guard let first = run.first, let last = run.last else { return }
            let average = run.reduce(0) { $0 + $1.score } / Double(run.count)
            found.append(Window(start: first.time, end: last.time.addingTimeInterval(3600), score: average.rounded()))
            run = []
        }
        for item in scores {
            if item.score >= threshold {
                // A gap in the feed also ends the run.
                if let last = run.last, item.time.timeIntervalSince(last.time) > 3700 { close() }
                if let last = run.last, let calendar, !calendar.isDate(item.time, inSameDayAs: last.time) { close() }
                run.append(item)
            } else {
                close()
            }
        }
        close()
        let best = found.sorted { $0.score == $1.score ? $0.start < $1.start : $0.score > $1.score }.prefix(limit)
        return best.sorted { $0.start < $1.start }
    }

    struct DayPick: Identifiable, Equatable {
        let day: Date
        /// The best stretch that day, if any hour is good enough.
        let window: Window?
        var id: Date { day }
    }

    /// The best stretch on each of the next `days` days.
    static func week(_ activity: Activity, weather: Weather, units: Units, days: Int = 7) -> [DayPick] {
        let cal = calendar(for: weather)
        let all = weather.hours(ahead: days * 24).map { score(activity, hour: $0, units: units) }
        let grouped = Dictionary(grouping: all) { cal.startOfDay(for: $0.time) }
        return grouped.keys.sorted().prefix(days).map { day in
            DayPick(day: day, window: windows(from: grouped[day] ?? [], limit: 1).first)
        }
    }

    /// What to take along for the rest of the day: things the weather later will call for that "now" does not.
    /// `now` is the hour being dressed for, `later` the hours after it.
    static func bringLater(now: HourPoint, later: [HourPoint], units: Units, zone: TimeZone) -> [String] {
        guard !later.isEmpty else { return [] }
        func feels(_ h: HourPoint) -> Double { fahrenheit(h.feelsLike, units) }
        func band(_ f: Double) -> Int { f >= 80 ? 5 : f >= 65 ? 4 : f >= 50 ? 3 : f >= 38 ? 2 : f >= 25 ? 1 : 0 }
        func wind(_ h: HourPoint) -> Double { max(mph(h.windSpeed, units), mph(h.windGusts, units) * 0.7) }
        func wet(_ h: HourPoint) -> Bool {
            let kind = h.condition.kind
            return kind == .rain || kind == .storm || kind == .drizzle || h.precipProbability >= 50
        }
        func shown(_ h: HourPoint) -> String { "\(Int(h.feelsLike.rounded()))°" }
        func when(_ h: HourPoint) -> String { Fmt.hour(h.time, in: zone) }

        var items: [String] = []
        let nowF = feels(now)
        var cold = later[0]
        var warm = later[0]
        for h in later {
            if feels(h) < feels(cold) { cold = h }
            if feels(h) > feels(warm) { warm = h }
        }
        let coldBand = band(feels(cold))
        if feels(cold) <= nowF - 8, coldBand < band(nowF), coldBand < 4 {
            let layers = ["Your warmest coat, hat and gloves", "A warm coat, hat and gloves", "A jacket or fleece", "A light layer or long sleeves"]
            items.append("\(layers[coldBand]): it will feel like \(shown(cold)) around \(when(cold))")
        }
        if feels(warm) >= nowF + 10, band(feels(warm)) > band(nowF) {
            items.append("Layers you can take off: it warms up to about \(shown(warm)) by \(when(warm))")
        }
        let soaking = later.filter { $0.condition.kind == .rain || $0.condition.kind == .storm }
        let heavy = soaking.count >= 2 || soaking.contains(where: { $0.precipProbability >= 80 })
        let lightNow = now.condition.kind != .rain && now.condition.kind != .storm
        if let storm = later.first(where: { $0.condition.kind == .storm }), now.condition.kind != .storm {
            items.append("Thunderstorms possible around \(when(storm)): plan to be indoors then")
        } else if let icy = later.first(where: { $0.condition.isFreezing }), !now.condition.isFreezing {
            items.append("Boots with a good grip: freezing rain around \(when(icy))")
        } else if let snow = later.first(where: { $0.condition.kind == .snow }), now.condition.kind != .snow {
            items.append("Waterproof boots and gloves: snow around \(when(snow))")
        } else if let rain = later.first(where: { wet($0) }), !wet(now) {
            items.append("An umbrella or rain jacket: rain is likely around \(when(rain))")
            if heavy { items.append("Rain boots: it could get very wet") }
        } else if heavy, lightNow, let rain = soaking.first {
            // Only drizzle now, proper rain later.
            items.append("A rain jacket and rain boots: heavier rain around \(when(rain))")
        }
        if let windy = later.first(where: { wind($0) >= 18 }), wind(now) < 18 {
            items.append("A windproof layer: it gets windy around \(when(windy))")
        }
        if let sunny = later.first(where: { $0.condition.isDay && $0.uvIndex >= 6 }), now.uvIndex < 3 {
            items.append("Sunscreen and a hat: strong sun around \(when(sunny))")
        }
        return items
    }

    /// The hours to plan for after the one shown: the rest of today until 10 at night, or, late in the
    /// evening when fewer than three are left, the next eight hours (`tonight` is then true).
    static func hoursLater(in weather: Weather) -> (hours: [HourPoint], tonight: Bool) {
        let all = weather.hours(ahead: 17)
        guard let first = all.first else { return ([], false) }
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = weather.timeZone
        let rest = Array(all.dropFirst())
        let today = rest.filter { cal.isDate($0.time, inSameDayAs: first.time) && cal.component(.hour, from: $0.time) <= 22 }
        if today.count < 3 { return (Array(rest.prefix(8)), true) }
        return (today, false)
    }

    /// What to wear and bring for this activity in this hour's weather.
    /// One short line for the top of the forecast: the main thing to wear now, and the first thing to bring for later.
    static func wearLine(weather: Weather, units: Units) -> String? {
        guard let now = weather.upcomingHours.first, let walk = Activity.all.first(where: { $0.id == "walk" }),
              let wear = outfit(for: walk, hour: now, units: units).first else { return nil }
        let bring = bringLater(now: now, later: hoursLater(in: weather).hours, units: units, zone: weather.timeZone).first
        return bring.map { "Wear: \(wear). Later: \($0)" } ?? "Wear: \(wear)."
    }

    static func outfit(for activity: Activity, hour: HourPoint, units: Units) -> [String] {
        let feels = fahrenheit(hour.feelsLike, units) + activity.exertion
        let wind = max(mph(hour.windSpeed, units), mph(hour.windGusts, units) * 0.7)
        let kind = hour.condition.kind
        var items: [String] = []

        switch feels {
        case 80...: items.append("Light, cool top and shorts")
        case 65...: items.append("T-shirt with shorts or light pants")
        case 50...: items.append("Long sleeves or a light layer")
        case 38...: items.append("Jacket or fleece over a long-sleeve shirt")
        case 25...: items.append("Warm coat, hat and gloves")
        default: items.append("Very warm coat, warm layers underneath, hat, gloves and warm boots")
        }

        if feels >= 90 {
            items.append("Water to drink")
        }
        if hour.condition.isFreezing {
            items.append("Waterproof jacket and boots with a good grip")
        } else if kind == .snow {
            items.append("Waterproof boots and jacket")
        } else if hour.precipProbability >= 70 || kind == .rain {
            items.append("Rain jacket and shoes that can get wet")
        } else if hour.precipProbability >= 40 || kind == .drizzle {
            items.append("A light rain jacket, just in case")
        }
        if wind >= 18 {
            items.append("Windproof jacket")
        }
        if hour.condition.isDay {
            if hour.uvIndex >= 6 {
                items.append("Sunscreen, sunglasses and a hat")
            } else if hour.uvIndex >= 3 {
                items.append("Sunscreen")
            }
        } else if activity.light != .day {
            items.append("A light or something reflective")
        }
        if activity.id == "bike", feels < 50 {
            items.append("Warm gloves")
        }
        items.append(contentsOf: activity.extras)
        return items
    }

    struct ActivityPick: Identifiable, Equatable {
        let activity: Activity
        let window: Window
        var id: String { activity.id }
    }

    /// The activities a day suits best, each with its best stretch that day. Hours already gone are left out.
    static func best(on day: Date, weather: Weather, units: Units, activities: [Activity] = Activity.all, limit: Int = 3) -> [ActivityPick] {
        let cal = calendar(for: weather)
        let start = weather.current.time.addingTimeInterval(-3600)
        let hours = weather.hourly.filter { $0.time > start && cal.isDate($0.time, inSameDayAs: day) }
        var picks: [ActivityPick] = []
        for activity in activities {
            let scores = hours.map { score(activity, hour: $0, units: units) }
            if let window = windows(from: scores, limit: 1).first {
                picks.append(ActivityPick(activity: activity, window: window))
            }
        }
        // Best score first; a longer stretch wins a tie, then the order of the activity list.
        let ranked = picks.enumerated().sorted { a, b in
            if a.element.window.score != b.element.window.score { return a.element.window.score > b.element.window.score }
            let lengthA = a.element.window.end.timeIntervalSince(a.element.window.start)
            let lengthB = b.element.window.end.timeIntervalSince(b.element.window.start)
            if lengthA != lengthB { return lengthA > lengthB }
            return a.offset < b.offset
        }
        return ranked.prefix(limit).map { $0.element }
    }

    /// How good tonight looks for seeing stars: cloud first, then how bright the moon is.
    /// Returns nil when the feed has no cloud cover or there are too few dark hours ahead.
    static func stargazing(hours: [HourPoint], moonLit: Double) -> (rating: String, reason: String)? {
        // Tonight only: the first unbroken run of dark hours, so two nights are never mixed.
        let dark = Array(hours.drop(while: { $0.condition.isDay }).prefix(while: { !$0.condition.isDay }))
        let cover = dark.compactMap(\.cloudCover)
        guard cover.count >= 3 else { return nil }
        let cloud = cover.reduce(0, +) / Double(cover.count)
        if cloud >= 60 { return ("Poor", "Mostly cloudy after dark") }
        if cloud >= 25 { return ("Fair", "Some cloud after dark") }
        if moonLit >= 0.6 { return ("Fair", "Clear, but a bright moon hides faint stars") }
        return ("Good", "Clear and dark")
    }

    /// "Today 4 PM to 7 PM", "Tonight 8 PM to 12 AM", "Tomorrow 7 AM to 11 AM"
    static func describe(_ window: Window, in zone: TimeZone) -> String {
        "\(Fmt.dayPart(window.start, in: zone)) \(Fmt.hour(window.start, in: zone)) to \(Fmt.hour(window.end, in: zone))"
    }

    static func calendar(for weather: Weather) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = weather.timeZone
        return calendar
    }

    /// Things the forecast cannot tell us for this activity, said plainly.
    static func caveat(for activity: Activity) -> String? {
        switch activity.id {
        case "beach", "swim", "paddle", "fishing":
            return "Based on air and sky only. Water temperature, waves, tides and currents are not included."
        case "ski", "sled":
            return "Based on air and sky only. Snow on the ground, lift status and avalanche danger are not included."
        case "hike", "camp":
            return "Conditions can differ a lot on higher ground."
        default:
            return nil
        }
    }
}
