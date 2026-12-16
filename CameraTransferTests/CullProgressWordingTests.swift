import XCTest
@testable import CameraTransfer

final class CullProgressWordingTests: XCTestCase {
    func testItNeverSaysZeroOfZero() {
        XCTAssertEqual(CullProgressWording.line(loading: true, done: 0, total: 0), "Reading photos\u{2026}")
        XCTAssertEqual(CullProgressWording.line(loading: false, done: 0, total: 0), "Reading photos\u{2026}")
        XCTAssertNil(CullProgressWording.fraction(loading: false, done: 0, total: 0))
        XCTAssertNil(CullProgressWording.fraction(loading: true, done: 3, total: 10))
    }

    func testReadingShowsHowManyAreReadSoFar() {
        XCTAssertEqual(CullProgressWording.line(loading: true, done: 0, total: 0, readSoFar: 1240), "Reading photos\u{2026} 1,240 so far")
    }

    func testItCountsOnceThereIsSomethingToCount() {
        XCTAssertEqual(CullProgressWording.line(loading: false, done: 3, total: 10), "Analyzing 3 of 10 photos")
        XCTAssertEqual(CullProgressWording.fraction(loading: false, done: 5, total: 10), 0.5)
        XCTAssertEqual(CullProgressWording.line(loading: false, done: 12, total: 10), "Analyzing 10 of 10 photos")
    }

    func testAnEmptyResultSaysWhy() {
        XCTAssertEqual(CullProgressWording.nothingFound(photosRead: 0, noun: "wildlife"), "No photos in these dates. Choose other dates.")
        XCTAssertEqual(CullProgressWording.nothingFound(photosRead: 1, noun: "wildlife"), "No wildlife found in 1 photo.")
        XCTAssertEqual(CullProgressWording.nothingFound(photosRead: 240, noun: "wildlife"), "No wildlife found in 240 photos.")
    }
}
