import XCTest
@testable import WeatherFrog

/// Speed and reliability of the forecast core: one more try for passing failures, and numbers from the feed that
/// must never stop the app.
final class SpeedCoreTests: XCTestCase {
    // MARK: One more try

    func testOnlyPassingNetworkFailuresGetASecondTry() {
        XCTAssertTrue(WeatherService.retryable(URLError.Code.networkConnectionLost))
        XCTAssertTrue(WeatherService.retryable(URLError.Code.cannotConnectToHost))
        XCTAssertTrue(WeatherService.retryable(URLError.Code.dnsLookupFailed))
        // No internet fails the same way at once; a timeout was already a long wait; cancelled means stop.
        XCTAssertFalse(WeatherService.retryable(URLError.Code.notConnectedToInternet))
        XCTAssertFalse(WeatherService.retryable(URLError.Code.timedOut))
        XCTAssertFalse(WeatherService.retryable(URLError.Code.cancelled))
        XCTAssertFalse(WeatherService.retryable(URLError.Code.badURL))
    }

    func testOnlyBusyServerAnswersGetASecondTry() {
        for status in [500, 502, 503, 504] {
            XCTAssertTrue(WeatherService.retryable(status: status), "\(status)")
        }
        for status in [200, 304, 400, 404, 429] {
            XCTAssertFalse(WeatherService.retryable(status: status), "\(status)")
        }
    }

    // MARK: Numbers that are not sensible

    func testNumbersThatAreNotSensibleAreTreatedAsMissing() {
        XCTAssertNil(OMForecast.sane(nil))
        XCTAssertNil(OMForecast.sane(Double.nan))
        XCTAssertNil(OMForecast.sane(Double.infinity))
        XCTAssertNil(OMForecast.sane(-Double.infinity))
        XCTAssertNil(OMForecast.sane(1e300))
        XCTAssertEqual(OMForecast.sane(-40), -40)
        XCTAssertEqual(OMForecast.sane(0), 0)
        XCTAssertEqual(OMForecast.sane(1_800_100_000), 1_800_100_000)   // a time stamp passes
    }

    func testAForecastWithAbsurdNumbersStillReads() throws {
        let json = """
        {"utc_offset_seconds":0,"timezone":"Europe/Lisbon",
         "current":{"time":1800100000,"temperature_2m":1e300,"weather_code":1e300,"wind_speed_10m":-1e300,
                    "relative_humidity_2m":1e300,"pressure_msl":1e300},
         "minutely_15":{"time":[1800100000],"precipitation":[1e300]},
         "hourly":{"time":[1800097200,1800100800,1800104400],"temperature_2m":[9,1e300,11],
                   "apparent_temperature":[1e300,8,10],"precipitation_probability":[1e300,20,30],
                   "precipitation":[0,0,0],"weather_code":[1e300,61,2],
                   "wind_speed_10m":[1e300,5,6],"wind_gusts_10m":[7,8,9],"uv_index":[1e300,1,2],
                   "visibility":[1e300,9000,9000],"dew_point_2m":[4,4,4],"is_day":[1,1,1],
                   "cloud_cover":[1e300,40,50]},
         "daily":{"time":[1800057600,1800144000],"weather_code":[1e300,3],"temperature_2m_max":[1e300,14],
                  "temperature_2m_min":[5,6],"sunrise":[1800080000,1800166400],"sunset":[1800115000,1800201400],
                  "uv_index_max":[1e300,3],"precipitation_sum":[1e300,0],"precipitation_probability_max":[1e300,10],
                  "wind_speed_10m_max":[1e300,12]}}
        """
        let weather = try JSONDecoder().decode(OMForecast.self, from: Data(json.utf8)).toWeather(air: nil, alerts: [])

        // Now: nothing absurd is left, and every number can be shown as a whole number.
        XCTAssertEqual(weather.current.temperature, 0)
        XCTAssertEqual(weather.current.condition.code, 3, "an absurd weather code reads as cloudy")
        XCTAssertEqual(weather.current.windSpeed, 0)
        XCTAssertEqual(weather.current.humidity, 0)
        XCTAssertEqual(weather.current.pressureHPa, 1013)
        XCTAssertEqual(weather.minutely.first?.precipitation, 0)

        // The hour with an absurd temperature is left out, like a missing one.
        XCTAssertEqual(weather.hourly.map(\.temperature), [9, 11])
        XCTAssertEqual(weather.hourly.first?.condition.code, 3)
        XCTAssertEqual(weather.hourly.first?.precipProbability, 0)
        XCTAssertNil(weather.hourly.first?.cloudCover)
        XCTAssertEqual(weather.hourly.last?.cloudCover, 50)

        // The day with an absurd high is left out too.
        XCTAssertEqual(weather.daily.map(\.high), [14])

        for hour in weather.hourly {
            _ = Int(hour.precipProbability)
            _ = Int(hour.windSpeed.rounded())
            _ = Int(hour.uvIndex.rounded())
            _ = Fmt.temp(hour.feelsLike)
        }
        for day in weather.daily {
            _ = Int(day.precipProbability)
            _ = Int(day.windMax.rounded())
            _ = Int(day.uvMax.rounded())
        }
        _ = Int(weather.current.windSpeed.rounded())
        _ = Int(weather.current.humidity.rounded())
        _ = Fmt.pressure(weather.current.pressureHPa, units: .metric)
        _ = FrogBrain.line(for: weather, units: .metric)
        _ = ActivityPlanner.wearLine(weather: weather, units: .imperial)
    }
}
