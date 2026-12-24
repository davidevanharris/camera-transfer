import Foundation

// Compiled into both the iPhone app and the Apple Watch app (see project.yml).

/// What the phone tells the watch: the place it last showed and its units. Nothing else is sent.
/// Coordinates are rounded to two decimals (about a kilometre), which is plenty for a forecast.
struct WatchPlaceContext: Equatable {
    var name: String
    var latitude: Double
    var longitude: Double
    var units: Units

    init(name: String, latitude: Double, longitude: Double, units: Units) {
        self.name = name
        self.latitude = WatchPlaceContext.rounded(latitude)
        self.longitude = WatchPlaceContext.rounded(longitude)
        self.units = units
    }

    static func rounded(_ value: Double) -> Double {
        (value * 100).rounded() / 100
    }

    /// The form sent with WatchConnectivity (property-list values only).
    var dictionary: [String: Any] {
        ["v": 1, "name": name, "lat": latitude, "lon": longitude, "units": units.rawValue]
    }

    init?(dictionary: [String: Any]) {
        guard let name = dictionary["name"] as? String,
              let latitude = dictionary["lat"] as? Double,
              let longitude = dictionary["lon"] as? Double,
              (-90...90).contains(latitude), (-180...180).contains(longitude) else { return nil }
        let units = (dictionary["units"] as? String).flatMap { Units(rawValue: $0) } ?? .metric
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        self.init(name: trimmed.isEmpty ? "Your place" : String(trimmed.prefix(60)),
                  latitude: latitude, longitude: longitude, units: units)
    }

    /// A place for the forecast. The id only names the saved copy of the forecast.
    var place: Place {
        Place(id: "watch-\(latitude),\(longitude)", name: name, region: "", latitude: latitude, longitude: longitude)
    }
}

extension DailyScene {
    /// The landscape and animals of the day, worked out exactly as the Forecast screen on the phone does.
    static func scene(on date: Date, calendar: Calendar = .current,
                      landscapes: [Landscape] = AnimalLibrary.landscapes,
                      library: [Animal] = AnimalLibrary.all) -> (landscape: Landscape?, animals: [Animal]) {
        let day = dayNumber(for: date, calendar: calendar)
        let land = landscape(day: day, from: landscapes)
        let cast: [Animal] = land.map { Self.animals(day: day, landscape: $0, from: library) } ?? []
        return (land, cast)
    }
}

extension Animal {
    /// The common name without any note in brackets: "Koala (Queensland)" becomes "Koala".
    var shortCommon: String {
        var cleaned = ""
        var depth = 0
        for character in common {
            if character == "(" {
                depth += 1
            } else if character == ")" {
                depth = max(0, depth - 1)
            } else if depth == 0 {
                cleaned.append(character)
            }
        }
        let result = cleaned.split(separator: " ", omittingEmptySubsequences: true).joined(separator: " ")
        return result.isEmpty ? common : result
    }
}

// MARK: - Watch tidy-up (pure helpers, unit-tested in IdeaWatchTidyUpTests.swift)

extension DailyScene {
    /// One of today's animals for an hour of the day, so the Frog face shows a different one each hour.
    /// They take turns in order: with three animals, hour 0 is the first, hour 1 the second, hour 2 the third,
    /// hour 3 the first again. With one animal it is always that one; with none there is nothing to show.
    static func animal(forHour hour: Int, from animals: [Animal]) -> Animal? {
        guard !animals.isEmpty else { return nil }
        return animals[positiveModulo(hour, animals.count)]
    }

    /// The hour of the day (0 to 23) on the clock the wearer sees.
    static func hourOfDay(for date: Date, calendar: Calendar = .current) -> Int {
        calendar.component(.hour, from: date)
    }
}

extension Animal {
    /// The sentence on the watch's animal card: the short one in a young reader's words when there is one,
    /// otherwise our full home sentence. Empty when the animal has neither.
    var watchCardSentence: String {
        let kid = kidSentence.trimmingCharacters(in: .whitespacesAndNewlines)
        if !kid.isEmpty { return kid }
        return homeSentence.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// The watch's crown pages and the words that do not depend on the weather.
enum WatchPages {
    /// Face, Now, What to wear, Next hours.
    static let count = 4

    /// A page number that is always one of the pages (used by the debug `-startPage` launch argument).
    static func clamped(_ page: Int) -> Int {
        min(max(page, 0), count - 1)
    }

    /// Shown when neither the iPhone nor the watch's own location has given a place.
    static let noPlaceMessage = "Open Weather Frog on your iPhone to choose a place. This watch can also use its own location, if a grown-up allows it."

    /// Where the place and the units come from (under the Next hours list).
    static func unitsNote(fromPhone: Bool) -> String {
        fromPhone ? "Place and units come from Weather Frog on your iPhone."
                  : "Units follow this watch's region. Open Weather Frog on your iPhone to share its place and units."
    }

    /// The heading over the animals on the Now page.
    static func animalsHeading(count: Int) -> String {
        count == 1 ? "Today's animal" : "Today's animals"
    }
}
