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
        // Every time of day (just after midnight, midday, just before midnight) in zones far east and west of
        // UTC, a half-hour zone, and zones whose clocks change (on a day whose midnight may not exist). Today,
        // This Week and Last Trip (falling back to today) contain now; Yesterday is the whole day before today,
        // so it ends where today starts, never after now.
        let zones = ["UTC", "Pacific/Kiritimati", "Pacific/Pago_Pago", "Asia/Kolkata", "America/Santiago",
                     "America/Havana", "Europe/London", "Australia/Lord_Howe"]
        let instants = [1_765_543_200.0, 1_741_489_200, 1_743_296_400, 1_757_224_800]
        for zone in zones {
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = TimeZone(identifier: zone)!
            calendar.locale = Locale(identifier: "en_US_POSIX")
            for instant in instants {
                let reference = Date(timeIntervalSince1970: instant)
                let day = calendar.dateInterval(of: .day, for: reference)!
                for now in [day.start.addingTimeInterval(1), reference, day.end.addingTimeInterval(-1)] {
                    let today = calendar.startOfDay(for: now)
                    for preset in BestPhotosRange.Preset.allCases {
                        let label = "\(preset.rawValue) in \(zone) at \(now)"
                        let range = BestPhotosRouting.openingRange(preset, now: now, calendar: calendar)
                        XCTAssertLessThan(range.start, range.end, label)
                        // Whole days, however long (23 or 25 hours when the clocks change, starting at 1:00 where
                        // they change at midnight).
                        let todayInterval = calendar.dateInterval(of: .day, for: now)!
                        if preset == .yesterday {
                            XCTAssertEqual(range.end, today, label)
                            XCTAssertLessThanOrEqual(range.end, now, label)
                            XCTAssertEqual(range.start, calendar.dateInterval(of: .day, for: today.addingTimeInterval(-1))!.start, label)
                        } else {
                            XCTAssertEqual(range.end, todayInterval.end, label)
                            XCTAssertLessThanOrEqual(range.start, now, label)
                            XCTAssertGreaterThan(range.end, now, label)
                        }
                    }
                }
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
