import XCTest
@testable import WeatherFrog

/// Look Outside diary: five pictures, one answer a day kept on the device for seven days next to what the
/// forecast said. A difference says "Forecasts are careful guesses", never "wrong". Same rules as web/js/diary.js.
final class IdeaLookOutsideDiaryTests: XCTestCase {
    private var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        return c
    }
    /// 15 December 2026, 2:20 PM in Portland (the web tests' fixed clock).
    private let now = Date(timeIntervalSince1970: 1_797_373_200)

    private func said(_ code: Int, isDay: Bool = true, wind: Double = 3) -> (said: SkyPicture?, ok: [SkyPicture]) {
        LookOutsideDiary.forecastSaid(kind: Condition(code: code, isDay: isDay).kind, isDay: isDay, windMph: wind)
    }

    /// A fresh, empty settings store for one test, and a way to throw it away afterwards.
    private func scratchDefaults(_ name: String) -> (UserDefaults, () -> Void) {
        let suite = "IdeaLookOutsideDiaryTests." + name
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        return (defaults, { defaults.removePersistentDomain(forName: suite) })
    }

    func testFivePicturesInButtonOrder() {
        XCTAssertEqual(SkyPicture.allCases.map(\.rawValue), ["sunny", "cloudy", "rainy", "snowy", "windy"])
        XCTAssertEqual(SkyPicture.allCases.map(\.label), ["Sunny", "Cloudy", "Rainy", "Snowy", "Windy"])
        XCTAssertEqual(SkyPicture.allCases.map(\.word), ["sun", "clouds", "rain", "snow", "wind"])
    }

    func testWhatTheForecastSaysInPictures() {
        XCTAssertEqual(said(0).said, .sunny)
        XCTAssertEqual(said(0).ok, [.sunny])
        // A bit of both: either picture agrees.
        XCTAssertEqual(said(2).said, .sunny)
        XCTAssertEqual(said(2).ok, [.sunny, .cloudy])
        XCTAssertEqual(said(3).ok, [.cloudy])
        XCTAssertEqual(said(45).said, .cloudy)
        XCTAssertEqual(said(53).said, .rainy)
        XCTAssertEqual(said(95, isDay: false).ok, [.rainy])
        XCTAssertEqual(said(73).ok, [.snowy])
        // Rain with a breeze: "windy" agrees too.
        XCTAssertEqual(said(63, wind: 14).said, .rainy)
        XCTAssertEqual(said(63, wind: 14).ok, [.rainy, .windy])
        XCTAssertEqual(said(0, wind: 12).ok, [.sunny, .windy])
        XCTAssertEqual(said(3, wind: 25).said, .windy)
        XCTAssertEqual(said(3, wind: 25).ok, [.windy, .cloudy])
        // A clear, calm night has no picture among the five: nothing to compare, so never a difference.
        XCTAssertNil(said(0, isDay: false).said)
        XCTAssertEqual(said(0, isDay: false).ok, [])
        XCTAssertEqual(said(3, isDay: false).said, .cloudy)
        XCTAssertEqual(said(61, isDay: false).said, .rainy)
        // No forecast yet.
        XCTAssertNil(LookOutsideDiary.forecastSaid(nil, units: .imperial).said)
    }

    func testEntriesAndSentences() {
        XCTAssertEqual(LookOutsideDiary.entry(saw: .cloudy, forecast: said(2)), DiaryEntry(saw: .cloudy, said: .cloudy))
        XCTAssertEqual(LookOutsideDiary.entry(saw: .rainy, forecast: said(0)), DiaryEntry(saw: .rainy, said: .sunny))
        XCTAssertEqual(LookOutsideDiary.entry(saw: .rainy, forecast: (nil, [])), DiaryEntry(saw: .rainy, said: nil))
        XCTAssertEqual(LookOutsideDiary.sentence(DiaryEntry(saw: .snowy, said: .snowy)), "You saw snow. The forecast said snow too.")
        XCTAssertEqual(LookOutsideDiary.sentence(DiaryEntry(saw: .sunny, said: .rainy)),
                       "You saw sun. The forecast said rain. Forecasts are careful guesses.")
        XCTAssertEqual(LookOutsideDiary.sentence(DiaryEntry(saw: .windy, said: nil)), "You saw wind.")
        XCTAssertEqual(LookOutsideDiary.sentence(nil), "")
        // No pair of pictures is ever called wrong.
        for saw in SkyPicture.allCases {
            for other in SkyPicture.allCases {
                XCTAssertFalse(LookOutsideDiary.sentence(DiaryEntry(saw: saw, said: other)).lowercased().contains("wrong"))
            }
        }
    }

    func testSevenDaysEndingToday() {
        let keys = LookOutsideDiary.lastDays(now, calendar: calendar).map { LookOutsideDiary.dayKey($0, calendar: calendar) }
        XCTAssertEqual(keys, ["2026-12-09", "2026-12-10", "2026-12-11", "2026-12-12", "2026-12-13", "2026-12-14", "2026-12-15"])
        let diary = ["2026-11-30": DiaryEntry(saw: .snowy, said: .snowy), "2026-12-11": DiaryEntry(saw: .sunny, said: .cloudy)]
        XCTAssertEqual(LookOutsideDiary.pruned(diary, now: now, calendar: calendar), ["2026-12-11": DiaryEntry(saw: .sunny, said: .cloudy)])
        // One answer a day: a new one replaces the earlier one, and old days fall away.
        var next = LookOutsideDiary.recording(.rainy, in: diary, forecast: said(0), now: now, calendar: calendar)
        XCTAssertEqual(next["2026-12-15"], DiaryEntry(saw: .rainy, said: .sunny))
        next = LookOutsideDiary.recording(.sunny, in: next, forecast: said(0), now: now, calendar: calendar)
        XCTAssertEqual(next, ["2026-12-11": DiaryEntry(saw: .sunny, said: .cloudy), "2026-12-15": DiaryEntry(saw: .sunny, said: .sunny)])
    }

    func testSettingsNote() {
        XCTAssertEqual(LookOutsideDiary.countNote(0, justCleared: false), "The diary is empty.")
        XCTAssertEqual(LookOutsideDiary.countNote(0, justCleared: true), "The diary is empty now.")
        XCTAssertEqual(LookOutsideDiary.countNote(1, justCleared: false), "The diary has 1 day in it.")
        XCTAssertEqual(LookOutsideDiary.countNote(4, justCleared: true), "The diary has 4 days in it.")
    }

    @MainActor func testTheModelKeepsAndClearsTheDiary() {
        let (defaults, cleanUp) = scratchDefaults("diary")
        defer { cleanUp() }
        let model = AppModel(defaults: defaults)
        XCTAssertTrue(model.diary.isEmpty)
        // No place and no forecast yet: the answer is kept on its own.
        model.recordLookOutside(.windy)
        let today = LookOutsideDiary.dayKey(Date())
        XCTAssertEqual(model.diary, [today: DiaryEntry(saw: .windy, said: nil)])
        // It is still there when the app opens again.
        XCTAssertEqual(AppModel(defaults: defaults).diary, [today: DiaryEntry(saw: .windy, said: nil)])
        // Something saved that is not one of the five pictures is dropped, not shown.
        defaults.set(Data(#"{"2026-12-15":{"saw":"a typed word"}}"#.utf8), forKey: LookOutsideDiary.storageKey)
        XCTAssertTrue(AppModel(defaults: defaults).diary.isEmpty)
        // A grown-up clears it in Settings: nothing is left on the device.
        model.clearDiary()
        XCTAssertTrue(model.diary.isEmpty)
        XCTAssertNil(defaults.data(forKey: LookOutsideDiary.storageKey))
        XCTAssertTrue(AppModel(defaults: defaults).diary.isEmpty)
    }
}
