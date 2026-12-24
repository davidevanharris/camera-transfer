import XCTest
@testable import WeatherFrog

/// First-launch welcome: shown once with no place chosen, then the plain "No place yet".
final class IdeaFirstLaunchWelcomeTests: XCTestCase {
    func testAPlaceMeansNoWelcomeAtAll() {
        for welcomed in [false, true] {
            for finding in [false, true] {
                for denied in [false, true] {
                    XCTAssertNil(FirstLaunch.state(hasPlace: true, welcomed: welcomed, isFinding: finding, locationDenied: denied))
                }
            }
        }
    }

    func testFirstRunShowsTheWelcomeWhateverElseIsGoingOn() {
        for finding in [false, true] {
            for denied in [false, true] {
                XCTAssertEqual(FirstLaunch.state(hasPlace: false, welcomed: false, isFinding: finding, locationDenied: denied), .welcome)
            }
        }
    }

    func testAfterTheWelcome() {
        XCTAssertEqual(FirstLaunch.state(hasPlace: false, welcomed: true, isFinding: true, locationDenied: false), .finding)
        XCTAssertEqual(FirstLaunch.state(hasPlace: false, welcomed: true, isFinding: false, locationDenied: false), .noPlace)
        XCTAssertEqual(FirstLaunch.state(hasPlace: false, welcomed: true, isFinding: false, locationDenied: true), .denied)
        // Location is off: nothing is being found, whatever the flag says.
        XCTAssertEqual(FirstLaunch.state(hasPlace: false, welcomed: true, isFinding: true, locationDenied: true), .denied)
    }

    func testWelcomedFlag() {
        XCTAssertFalse(FirstLaunch.welcomed(saved: false, hasPlaces: false))
        XCTAssertTrue(FirstLaunch.welcomed(saved: true, hasPlaces: false))
        // Someone who already has a place never sees the welcome.
        XCTAssertTrue(FirstLaunch.welcomed(saved: false, hasPlaces: true))
    }

    func testExtraLineOnlyWhenLocationWasRefused() {
        XCTAssertEqual(FirstLaunch.extraLine(for: .denied), "A grown-up can turn location on in Settings, or you can search for a town.")
        XCTAssertNil(FirstLaunch.extraLine(for: .noPlace))
        XCTAssertNil(FirstLaunch.extraLine(for: .welcome))
        XCTAssertNil(FirstLaunch.extraLine(for: .finding))
    }

    func testUseMyLocationIsOfferedOnlyWhereItCanWork() {
        XCTAssertTrue(FirstLaunch.offersLocation(for: .welcome))
        XCTAssertTrue(FirstLaunch.offersLocation(for: .noPlace))
        XCTAssertFalse(FirstLaunch.offersLocation(for: .denied))
        XCTAssertFalse(FirstLaunch.offersLocation(for: .finding))
    }

    /// The same words as the web app's welcome card (web/js/app.js, renderWelcome).
    func testWordingMatchesTheWebApp() {
        XCTAssertEqual(FirstLaunch.welcomeTitle, "Welcome to Weather Frog")
        XCTAssertEqual(FirstLaunch.welcomeLines.map(\.text), [
            "The weather, in a real wild place with its animals. A new place every day.",
            "The best times for things to do outside.",
            "Meet animals that need our help, and find out why.",
            "Free weather data. No accounts, ads or tracking.",
        ])
        XCTAssertEqual(FirstLaunch.useLocation, "Use my location")
        XCTAssertEqual(FirstLaunch.search, "Search for a place")
        XCTAssertEqual(FirstLaunch.welcomePrivacy, "If you use your location, it goes only to the weather services, to get your forecast. It stays on this device.")
        XCTAssertEqual(FirstLaunch.noPlaceTitle, "No place yet")
        XCTAssertEqual(FirstLaunch.noPlaceText, "Use your location, or add a place to see its weather. Your location goes only to the weather services, to get the forecast. It stays on this device.")
    }

    private func scratchDefaults(_ name: String) -> (UserDefaults, () -> Void) {
        let suite = "WeatherFrogTests.FirstLaunch." + name
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        return (defaults, { defaults.removePersistentDomain(forName: suite) })
    }

    @MainActor func testWelcomedFlagIsSavedOnce() {
        let (defaults, cleanUp) = scratchDefaults("flag")
        defer { cleanUp() }
        let model = AppModel(defaults: defaults)
        XCTAssertFalse(model.welcomed)
        model.setWelcomed()
        XCTAssertTrue(model.welcomed)
        XCTAssertTrue(AppModel(defaults: defaults).welcomed)
    }

    @MainActor func testASavedPlaceCountsAsWelcomed() throws {
        let (defaults, cleanUp) = scratchDefaults("place")
        defer { cleanUp() }
        let place = Place(id: "p1", name: "Quito", region: "Ecuador", latitude: -0.18, longitude: -78.47, isCurrentLocation: false)
        defaults.set(try JSONEncoder().encode([place]), forKey: "places")
        let model = AppModel(defaults: defaults)
        XCTAssertTrue(model.welcomed)
        XCTAssertNil(FirstLaunch.state(hasPlace: model.selectedPlace != nil, welcomed: model.welcomed, isFinding: false, locationDenied: false))
    }
}
