import XCTest
@testable import CameraTransfer

final class BestPhotosUnfinishedTests: XCTestCase {
    private func defaults() -> UserDefaults {
        let name = "BestPhotosUnfinishedTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return defaults
    }

    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }

    private func day(_ day: Int) -> Date {
        calendar.date(from: DateComponents(year: 2030, month: 3, day: day))!
    }

    func testSavedRequestComesBack() {
        let store = defaults()
        XCTAssertNil(BestPhotosUnfinished.load(from: store))
        let request = BestPhotosUnfinished(start: day(4), end: day(11), amount: 40)
        request.save(to: store)
        XCTAssertEqual(BestPhotosUnfinished.load(from: store), request)
    }

    func testClearedRequestIsGone() {
        let store = defaults()
        BestPhotosUnfinished(start: day(4), end: day(11), amount: 40).save(to: store)
        BestPhotosUnfinished.clear(in: store)
        XCTAssertNil(BestPhotosUnfinished.load(from: store))
    }

    func testNonsenseIsIgnored() {
        let store = defaults()
        BestPhotosUnfinished(start: day(11), end: day(4), amount: 40).save(to: store)
        XCTAssertNil(BestPhotosUnfinished.load(from: store), "an end before the start is not offered")
        BestPhotosUnfinished(start: day(4), end: day(11), amount: 0).save(to: store)
        XCTAssertNil(BestPhotosUnfinished.load(from: store))
        store.set(Data([1, 2, 3]), forKey: BestPhotosUnfinished.key)
        XCTAssertNil(BestPhotosUnfinished.load(from: store))
    }

    func testDatesTextNamesFirstAndLastDay() {
        var utc = calendar
        utc.timeZone = TimeZone(identifier: "UTC")!
        let locale = Locale(identifier: "en_US")
        let several = BestPhotosUnfinished(start: day(4), end: day(11), amount: 40).datesText(calendar: utc, locale: locale)
        XCTAssertTrue(several.contains("\u{2013}"), several)
        let one = BestPhotosUnfinished(start: day(4), end: day(5), amount: 40).datesText(calendar: utc, locale: locale)
        XCTAssertFalse(one.contains("\u{2013}"), one)
        let note = BestPhotosUnfinished.note(BestPhotosUnfinished(start: day(4), end: day(11), amount: 40), calendar: utc, locale: locale)
        XCTAssertTrue(note.hasPrefix("Not finished last time: "))
        XCTAssertTrue(note.contains("continues from the photos already analysed"))
    }
}
