import XCTest
@testable import CameraTransfer

/// One Best Photos (BestPhotosEntry.swift): every way in opens the one Best Photos screen on today, and cards
/// and overnight days open Ranked Days and Cards from it. Synthetic dates only.
final class BestPhotosEntryTests: XCTestCase {
    private var calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        calendar.locale = Locale(identifier: "en_US_POSIX")
        return calendar
    }()

    func testBestOfTodayAndTheCullRowOpenBestPhotosOnToday() {
        XCTAssertEqual(BestPhotosRouting.destination(for: .bestOfToday), .bestPhotos(.today))
        XCTAssertEqual(BestPhotosRouting.destination(for: .cullCollections), .bestPhotos(.today))
        XCTAssertEqual(BestPhotosRouting.openingPreset, .today)
    }

    func testCardsAndOvernightDaysKeepTheirOwnPath() {
        XCTAssertEqual(BestPhotosRouting.destination(for: .cardOrFolder), .daysAndCards)
        XCTAssertEqual(BestPhotosRouting.destination(for: .rankedDays), .daysAndCards)
    }

    func testEveryEntryHasADestination() {
        let photosEntries = BestPhotosEntry.allCases.filter { BestPhotosRouting.destination(for: $0) != .daysAndCards }
        XCTAssertEqual(Set(photosEntries), [.bestOfToday, .cullCollections])
    }

    func testOnlyTheBestOfTodayQuickActionIsABestPhotosEntry() {
        XCTAssertEqual(BestPhotosRouting.entry(for: .bestOfToday), .bestOfToday)
        for action in ShellQuickAction.allCases where action != .bestOfToday {
            XCTAssertNil(BestPhotosRouting.entry(for: action), action.rawValue)
        }
        // The App Shortcut and the Home Screen quick action are the same action.
        XCTAssertTrue(ShellQuickAction.homeScreen.contains(.bestOfToday))
        XCTAssertEqual(ShellQuickAction(type: "shell.bestOfToday"), .bestOfToday)
    }

    func testOpeningRangeIsTodayAndFallsBackToTodayWithoutATrip() {
        let now = Date(timeIntervalSince1970: 1_765_543_200) // midday, UTC
        let today = calendar.startOfDay(for: now)
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: today)!
        XCTAssertEqual(BestPhotosRouting.openingRange(.today, now: now, calendar: calendar), BestPhotosRange(start: today, end: tomorrow))
        XCTAssertEqual(BestPhotosRouting.openingRange(.lastTrip, now: now, calendar: calendar), BestPhotosRange(start: today, end: tomorrow))
        let yesterday = calendar.date(byAdding: .day, value: -1, to: today)!
        XCTAssertEqual(BestPhotosRouting.openingRange(.yesterday, now: now, calendar: calendar), BestPhotosRange(start: yesterday, end: today))
    }

    func testEveryPresetOpensOnARangeThatIsNotEmpty() {
        // Includes a moment just after midnight and one just before, where a day boundary could slip.
        let midday = Date(timeIntervalSince1970: 1_765_543_200)
        let startOfDay = calendar.startOfDay(for: midday)
        for now in [midday, startOfDay.addingTimeInterval(1), startOfDay.addingTimeInterval(86_399)] {
            for preset in BestPhotosRange.Preset.allCases {
                let range = BestPhotosRouting.openingRange(preset, now: now, calendar: calendar)
                XCTAssertLessThan(range.start, range.end, preset.rawValue)
                XCTAssertLessThanOrEqual(range.start, now, preset.rawValue)
                XCTAssertGreaterThan(range.end, now, preset.rawValue)
            }
        }
    }

    @MainActor
    func testTheScreenModelOpensOnToday() {
        let now = Date()
        let model = BestPhotosModel(now: now, persistent: false)
        XCTAssertEqual(model.range, BestPhotosRouting.openingRange(.today, now: now))
        XCTAssertFalse(model.started)
    }
}
