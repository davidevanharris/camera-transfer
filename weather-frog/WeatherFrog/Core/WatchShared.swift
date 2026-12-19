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
        let animals: [Animal] = land.map { animals(day: day, landscape: $0, from: library) } ?? []
        return (land, animals)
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
