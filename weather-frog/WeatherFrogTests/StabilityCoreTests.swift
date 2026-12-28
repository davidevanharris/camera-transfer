import XCTest
import MapKit
@testable import WeatherFrog

/// Stability: inputs that used to crash, fail or lose data, and must now be handled quietly.
final class StabilityCoreTests: XCTestCase {
    private func scratchDefaults(_ name: String) -> (UserDefaults, () -> Void) {
        let suite = "StabilityCoreTests." + name
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        return (defaults, { defaults.removePersistentDomain(forName: suite) })
    }

    // MARK: Map layers past the date line

    func testMapPointsPastTheDateLineComeBackIntoRange() {
        XCTAssertEqual(MapField.servicePoint(latitude: 45.5, longitude: -122.7).longitude, -122.7, accuracy: 1e-9)
        XCTAssertEqual(MapField.servicePoint(latitude: 20, longitude: -200).longitude, 160, accuracy: 1e-9)
        XCTAssertEqual(MapField.servicePoint(latitude: 20, longitude: 190).longitude, -170, accuracy: 1e-9)
        XCTAssertEqual(MapField.servicePoint(latitude: 20, longitude: 540).longitude, -180, accuracy: 1e-9)
        XCTAssertEqual(MapField.servicePoint(latitude: 89.9, longitude: 0).latitude, 85)
        XCTAssertEqual(MapField.servicePoint(latitude: -89.9, longitude: 0).latitude, -85)
        let nonsense = MapField.servicePoint(latitude: .nan, longitude: .infinity)
        XCTAssertEqual(nonsense.latitude, 0)
        XCTAssertEqual(nonsense.longitude, 0)
        for longitude in stride(from: -900.0, through: 900.0, by: 37.5) {
            let wrapped = MapField.servicePoint(latitude: 39.7, longitude: longitude).longitude
            XCTAssertTrue((-180...180).contains(wrapped), "\(longitude) became \(wrapped)")
        }
    }

    @MainActor func testAMapRectThatIsNotLaidOutIsNotUsed() {
        XCTAssertFalse(RadarView.usable(MKMapRect.null))
        XCTAssertFalse(RadarView.usable(MKMapRect(x: 10, y: 10, width: 0, height: 0)))
        XCTAssertFalse(RadarView.usable(MKMapRect(x: .infinity, y: 0, width: 100, height: 100)))
        XCTAssertTrue(RadarView.usable(MKMapRect(x: -1000, y: 5000, width: 200_000, height: 150_000)))
    }

    // MARK: Numbers that are not numbers

    func testTemperaturesAndCompassNeverStopTheApp() {
        XCTAssertEqual(Fmt.temp(.nan), "\u{2013}°")
        XCTAssertEqual(Fmt.temp(.infinity), "\u{2013}°")
        XCTAssertEqual(Fmt.temp(-3.4), "\u{2212}3°")
        XCTAssertEqual(Fmt.temp(61.6), "62°")
        XCTAssertEqual(Fmt.compass(.nan), "N")
        XCTAssertEqual(Fmt.compass(-90), "W")
        XCTAssertEqual(Fmt.compassWord(-45), "northwest")
        XCTAssertEqual(Fmt.compass(720 + 90), "E")
        XCTAssertEqual(Fmt.compass(1e300), Fmt.compass(1e300))   // any of the eight, never a crash
        XCTAssertEqual(WindLook.from(.nan), "↓ Blowing from the north")
    }

    // MARK: Kept date formatters

    func testKeptFormattersFollowEachPlacesTimeZone() throws {
        let noonUTC = Date(timeIntervalSince1970: 1_800_014_400)   // 12:00 UTC
        for name in ["Europe/Lisbon", "America/Denver", "America/Los_Angeles", "Europe/Lisbon"] {
            let zone = try XCTUnwrap(TimeZone(identifier: name))
            let fresh = DateFormatter()
            fresh.timeZone = zone
            fresh.setLocalizedDateFormatFromTemplate("j")
            XCTAssertEqual(Fmt.hour(noonUTC, in: zone), fresh.string(from: noonUTC), name)
            let time = DateFormatter()
            time.timeZone = zone
            time.timeStyle = .short
            time.dateStyle = .none
            XCTAssertEqual(Fmt.time(noonUTC, in: zone), time.string(from: noonUTC), name)
            let day = DateFormatter()
            day.timeZone = zone
            day.setLocalizedDateFormatFromTemplate("EEEEMMMMd")
            XCTAssertEqual(Fmt.longDay(noonUTC, in: zone), day.string(from: noonUTC), name)
        }
        let fixed = try XCTUnwrap(TimeZone(secondsFromGMT: -25_200))
        let lisbon = try XCTUnwrap(TimeZone(identifier: "Europe/Lisbon"))
        XCTAssertNotEqual(Fmt.time(noonUTC, in: fixed), Fmt.time(noonUTC, in: lisbon))
    }

    func testFormattingFromManyThreadsAtOnce() throws {
        let zones = ["Europe/Lisbon", "America/Denver", "America/Los_Angeles"].compactMap { TimeZone(identifier: $0) }
        XCTAssertEqual(zones.count, 3)
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        DispatchQueue.concurrentPerform(iterations: 200) { i in
            let zone = zones[i % zones.count]
            let date = start.addingTimeInterval(Double(i) * 3600)
            XCTAssertFalse(Fmt.hour(date, in: zone).isEmpty)
            XCTAssertFalse(Fmt.weekday(date, in: zone).isEmpty)
        }
    }

    // MARK: Saved places

    func testAPlaceSavedWithoutItsNewerFieldsStillLoads() throws {
        let json = #"[{"id":"om-1","name":"Portland","latitude":45.52,"longitude":-122.68}]"#
        let list = try XCTUnwrap(Place.savedList(from: Data(json.utf8)))
        XCTAssertEqual(list, [Place(id: "om-1", name: "Portland", region: "", latitude: 45.52, longitude: -122.68)])
        let single = try JSONDecoder().decode(Place.self, from: Data(#"{"id":"x","name":"Denver","latitude":39.74,"longitude":-104.99}"#.utf8))
        XCTAssertFalse(single.isCurrentLocation)
    }

    func testPlacesRoundTripUnchanged() throws {
        let places = [
            Place(id: Place.currentLocationID, name: "Lisbon", region: "Lisbon, Portugal", latitude: 38.72, longitude: -9.14,
                  isCurrentLocation: true),
            Place(id: "om-2", name: "Denver", region: "Colorado, United States", latitude: 39.74, longitude: -104.99),
        ]
        let data = try JSONEncoder().encode(places)
        XCTAssertEqual(Place.savedList(from: data), places)
        XCTAssertEqual(try JSONDecoder().decode([Place].self, from: data), places)
    }

    func testOneBrokenSavedPlaceDoesNotLoseTheOthers() throws {
        let json = """
        [{"id":"om-1","name":"Portland","region":"Oregon","latitude":45.52,"longitude":-122.68},
         {"id":"om-2","name":"Nowhere","latitude":"not a number","longitude":5},
         {"id":"om-3","name":"Off the map","region":"","latitude":145,"longitude":5},
         {"name":"No id","latitude":1,"longitude":2},
         {"id":"om-1","name":"Portland again","region":"","latitude":45.52,"longitude":-122.68},
         {"id":"om-4","name":"Lisbon","region":"Portugal","latitude":38.72,"longitude":-9.14,"isCurrentLocation":false}]
        """
        let list = try XCTUnwrap(Place.savedList(from: Data(json.utf8)))
        XCTAssertEqual(list.map(\.id), ["om-1", "om-4"])
        XCTAssertEqual(list.first?.name, "Portland")
        XCTAssertNil(Place.savedList(from: Data("not json".utf8)))
        XCTAssertEqual(Place.savedList(from: Data("[]".utf8)), [])
    }

    @MainActor func testTheModelOpensWithWhateverPlacesCanBeRead() {
        let (defaults, cleanUp) = scratchDefaults("places")
        defer { cleanUp() }
        defaults.set(Data(#"[{"id":"om-1","name":"Denver","latitude":39.74,"longitude":-104.99},{"id":7}]"#.utf8), forKey: "places")
        let model = AppModel(defaults: defaults)
        XCTAssertEqual(model.places.map(\.name), ["Denver"])
        XCTAssertEqual(model.selectedPlace?.id, "om-1")

        defaults.set("something else", forKey: "places")
        XCTAssertTrue(AppModel(defaults: defaults).places.isEmpty)
    }

    @MainActor func testADamagedSpeedSettingIsTheGentleDefault() {
        XCTAssertEqual(AppModel.speed(.nan), 1)
        XCTAssertEqual(AppModel.speed(.infinity), 1)
        XCTAssertEqual(AppModel.speed(10), 3)
        XCTAssertEqual(AppModel.speed(0), 0.25)
        XCTAssertEqual(AppModel.speed(1.5), 1.5)
        let (defaults, cleanUp) = scratchDefaults("speed")
        defer { cleanUp() }
        defaults.set(Double.nan, forKey: "animationSpeed")
        XCTAssertEqual(AppModel(defaults: defaults).animationSpeed, 1)
    }

    func testOneRequestKeyPerPlacePositionAndUnits() {
        let portland = Place(id: "om-1", name: "Portland", region: "", latitude: 45.52, longitude: -122.68)
        var moved = portland
        moved.latitude = 45.60
        XCTAssertEqual(AppModel.loadKey(portland, units: .metric), AppModel.loadKey(portland, units: .metric))
        XCTAssertNotEqual(AppModel.loadKey(portland, units: .metric), AppModel.loadKey(portland, units: .imperial))
        XCTAssertNotEqual(AppModel.loadKey(portland, units: .metric), AppModel.loadKey(moved, units: .metric))
    }

    // MARK: Forecasts with gaps

    func testAForecastWithShortAndEmptyListsStillReads() throws {
        let json = """
        {"utc_offset_seconds":0,"timezone":"Not/AZone",
         "current":{"time":1800100000,"temperature_2m":null,"weather_code":null},
         "minutely_15":{"time":[1800100000,1800100900],"precipitation":[null]},
         "hourly":{"time":[1800097200,1800100800,1800104400],"temperature_2m":[9,null],"apparent_temperature":[],
                   "precipitation_probability":[],"precipitation":[],"weather_code":[],
                   "wind_speed_10m":[],"wind_gusts_10m":[],"uv_index":[],"visibility":[],
                   "dew_point_2m":[],"is_day":[]},
         "daily":{"time":[],"weather_code":[],"temperature_2m_max":[],"temperature_2m_min":[],"sunrise":[],"sunset":[],
                  "uv_index_max":[],"precipitation_sum":[],"precipitation_probability_max":[],"wind_speed_10m_max":[]}}
        """
        let weather = try JSONDecoder().decode(OMForecast.self, from: Data(json.utf8)).toWeather(air: nil, alerts: [])
        XCTAssertEqual(weather.hourly.count, 1, "a missing hour is left out, never shown as 0°")
        XCTAssertEqual(weather.hourly.first?.condition.code, 3, "a missing weather code reads as cloudy")
        XCTAssertTrue(weather.daily.isEmpty)
        XCTAssertNil(weather.yesterday)
        XCTAssertNil(weather.today)
        XCTAssertEqual(weather.timeZone.secondsFromGMT(), 0)
        XCTAssertEqual(weather.minutely.count, 2)
        // The screens' sums cope with it too.
        XCTAssertNil(DayLength.story(for: weather, latitude: 39.74))
        XCTAssertTrue(DaySlide.hours(in: weather).count <= 1)
        _ = FrogBrain.line(for: weather, units: .metric)
        _ = ActivityPlanner.wearLine(weather: weather, units: .metric)
        _ = ActivityPlanner.hoursLater(in: weather)
    }

    func testTheDaySliderSumsCopeWithAZeroWidthStrip() {
        let point = DaySlide.point(index: 3, count: 24, width: 0)
        XCTAssertTrue(point.x.isFinite && point.y.isFinite)
        XCTAssertEqual(DaySlide.index(x: 500, count: 24, width: 0), 23)
        XCTAssertEqual(DaySlide.index(x: -40, count: 24, width: 300), 0)
    }
}
