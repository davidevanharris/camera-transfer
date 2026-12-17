import XCTest
@testable import CameraTransfer

final class BestPhotosDatesTests: XCTestCase {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }

    private func day(_ d: Int, hour: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: d, hour: hour))!
    }

    func testARangeCoversWholeDaysFromTheFirstToTheLast() {
        let range = BestPhotosDates.range(from: day(9, hour: 15), to: day(15, hour: 3), calendar: calendar)
        XCTAssertEqual(range.start, day(9))
        XCTAssertEqual(range.end, day(16))
    }

    func testTheSameDayIsOneWholeDay() {
        let range = BestPhotosDates.range(from: day(12, hour: 8), to: day(12, hour: 20), calendar: calendar)
        XCTAssertEqual(range.start, day(12))
        XCTAssertEqual(range.end, day(13))
    }

    func testDatesPickedInTheWrongOrderAreAccepted() {
        let range = BestPhotosDates.range(from: day(15), to: day(9), calendar: calendar)
        XCTAssertEqual(range.start, day(9))
        XCTAssertEqual(range.end, day(16))
    }

    func testTheSheetOpensOnTheRangeInUse() {
        let range = BestPhotosDates.range(from: day(9), to: day(15), calendar: calendar)
        XCTAssertEqual(BestPhotosDates.lastDay(of: range, calendar: calendar), day(15))
        let one = BestPhotosDates.range(from: day(12), to: day(12), calendar: calendar)
        XCTAssertEqual(BestPhotosDates.lastDay(of: one, calendar: calendar), day(12))
    }
}
