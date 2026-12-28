import XCTest
import SwiftUI
@testable import WeatherFrog

/// Geography Animals, speed and reliability: the map's point helper no longer goes through JSON, and a country
/// file asked for from many threads at once is read once and gives everyone the same answer.
final class SpeedGeographyTests: XCTestCase {

    func testLonLatIsBuiltDirectlyAndRefusesNotANumber() {
        let point = GeoMapSupport.lonLat(-79.5, 9)
        XCTAssertEqual(point?.lon, -79.5)
        XCTAssertEqual(point?.lat, 9)
        XCTAssertNil(GeoMapSupport.lonLat(.nan, 9))
        XCTAssertNil(GeoMapSupport.lonLat(-79.5, .infinity))
    }

    func testBoundsRectangleIsNeverEmpty() {
        guard let country = GeoLibrary.country("pa") else { return }
        let box = GeoMapSupport.rect(country.map.bounds, country.map.projection)
        XCTAssertGreaterThan(box.width, 0)
        XCTAssertGreaterThan(box.height, 0)
        XCTAssertTrue(box.width.isFinite && box.height.isFinite)
    }

    func testCountryAskedFromManyThreadsGivesOneAnswer() {
        let lock = NSLock()
        var names: [String?] = []
        var missing = 0
        DispatchQueue.concurrentPerform(iterations: 16) { i in
            let country = GeoLibrary.country(i % 2 == 0 ? "pa" : "PA")
            let advanced = GeoAdvLibrary.country("pa")
            let none = GeoLibrary.country("zz")
            lock.lock()
            names.append(country?.name)
            if none == nil { missing += 1 }
            _ = advanced
            lock.unlock()
        }
        XCTAssertEqual(names.count, 16)
        XCTAssertEqual(Set(names.map { $0 ?? "" }).count, 1, "every thread sees the same country")
        XCTAssertEqual(missing, 16, "a code with no file is nil every time")
    }

    func testPrewarmCanRunTwiceAndOffTheMainThread() {
        let done = expectation(description: "prewarm")
        DispatchQueue.global(qos: .userInitiated).async {
            GeoLibrary.prewarm()
            GeoLibrary.prewarm()
            done.fulfill()
        }
        wait(for: [done], timeout: 30)
        if let country = GeoLibrary.country("pa") { XCTAssertEqual(country.iso2, "pa") }
    }
}
