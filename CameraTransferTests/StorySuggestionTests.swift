import XCTest
@testable import CameraTransfer

/// Grouping with synthetic metadata only (made-up coordinates and dates).
final class StorySuggestionTests: XCTestCase {
    private var calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        calendar.locale = Locale(identifier: "en_US_POSIX")
        return calendar
    }()

    private func date(_ text: String) -> Date {
        let formatter = ISO8601DateFormatter()
        return formatter.date(from: text + "Z")!
    }

    private let home = (lat: 10.0, lon: 20.0)
    private let away = (lat: 12.0, lon: 25.0)

    private func meta(_ id: String, _ when: String, _ duration: Double, at place: (lat: Double, lon: Double)?,
                      camera: String? = nil, keywords: Set<String> = [], subjects: Set<String> = []) -> StoryVideoMeta {
        StoryVideoMeta(id: id, date: date(when), duration: duration, latitude: place?.lat, longitude: place?.lon,
                       camera: camera, subjects: subjects, keywords: keywords)
    }

    private func library() -> [StoryVideoMeta] {
        let nearHome = (lat: home.lat + 0.0005, lon: home.lon)          // ~55 m away
        let elsewhere = (lat: home.lat + 0.045, lon: home.lon)          // ~5 km away, same area
        return [
            // Single clips at home on other days (never suggested alone).
            meta("h1", "2026-03-01T10:00:00", 25, at: home, keywords: ["summit", "trail", "snow"]),
            meta("h2", "2026-03-03T10:00:00", 25, at: home, keywords: ["summit", "trail"]),
            meta("h3", "2026-03-05T10:00:00", 25, at: home),
            // Saturday: a morning outing at one place (two cameras), then an afternoon outing elsewhere.
            meta("s1", "2026-03-07T09:00:00", 20, at: home, camera: "DJI"),
            meta("s2", "2026-03-07T09:20:00", 30, at: nearHome, camera: "DJI"),
            meta("s3", "2026-03-07T09:40:00", 15, at: home, camera: "iPhone"),
            meta("s4", "2026-03-07T15:00:00", 25, at: elsewhere),
            meta("s5", "2026-03-07T15:30:00", 25, at: elsewhere),
            // Too little footage to suggest.
            meta("x1", "2026-03-08T12:00:00", 5, at: home),
            meta("x2", "2026-03-08T12:10:00", 5, at: home),
            // A trip far away, three days in a row.
            meta("t1", "2026-02-10T10:00:00", 30, at: away), meta("t2", "2026-02-10T11:00:00", 30, at: away),
            meta("t3", "2026-02-11T10:00:00", 30, at: away), meta("t4", "2026-02-11T11:00:00", 30, at: away),
            meta("t5", "2026-02-12T10:00:00", 30, at: away), meta("t6", "2026-02-12T11:00:00", 30, at: away)
        ]
    }

    private func suggest() -> [StorySuggestion] {
        StorySuggester.suggest(library(), now: date("2026-03-10T12:00:00"), calendar: calendar)
    }

    func testOutingsAreSplitAtLongGapsWithTitlesAndReasons() {
        let suggestions = suggest()
        let morning = suggestions.first { $0.videoIDs == ["s1", "s2", "s3"] }
        XCTAssertEqual(morning?.kind, .outing)
        XCTAssertEqual(morning?.title, "Sat, Mar 7, morning")
        XCTAssertEqual(morning?.meta, "3 videos \u{00B7} 1 min")
        XCTAssertNil(morning?.heardLine, "not listened to yet")
        XCTAssertEqual(morning?.reason, "Shot within an hour at the same place")
        let afternoon = suggestions.first { $0.videoIDs == ["s4", "s5"] }
        XCTAssertEqual(afternoon?.title, "Sat, Mar 7, afternoon")
        XCTAssertEqual(afternoon?.meta, "2 videos \u{00B7} 50 s")
        let day = suggestions.first { $0.videoIDs == ["s1", "s2", "s3", "s4", "s5"] }
        XCTAssertEqual(day?.kind, .day)
        XCTAssertEqual(day?.title, "Sat, Mar 7, whole day")
        XCTAssertEqual(day?.reason, "Everything you filmed that day (2 outings)")
    }

    func testSameCameraInsideAMixedOuting() {
        let camera = suggest().first { $0.videoIDs == ["s1", "s2"] }
        XCTAssertEqual(camera?.kind, .camera)
        XCTAssertEqual(camera?.reason, "Same camera (DJI), same outing")
    }

    func testTripAwayFromTheUsualArea() {
        let trip = suggest().first { $0.kind == .trip }
        XCTAssertEqual(trip?.videoIDs, ["t1", "t2", "t3", "t4", "t5", "t6"])
        XCTAssertEqual(trip?.title, "Feb 10 \u{2013} 12, whole trip")
        XCTAssertEqual(trip?.reason, "Filmed over 3 days away from where you usually film")
    }

    func testSamePlaceOnDifferentDaysAndTopics() {
        let suggestions = suggest()
        let place = suggestions.first { $0.kind == .place }
        XCTAssertNotNil(place)
        XCTAssertTrue(place?.videoIDs.contains("h1") == true && place?.videoIDs.contains("s1") == true)
        let topic = suggestions.first { $0.kind == .topic }
        XCTAssertEqual(topic?.videoIDs, ["h1", "h2"])
        XCTAssertEqual(topic?.reason, "You talk about \u{201C}summit\u{201D} and \u{201C}trail\u{201D} in these clips")
    }

    func testTooShortSingleClipsAndDuplicatesAreLeftOut() {
        let suggestions = suggest()
        XCTAssertFalse(suggestions.contains { $0.videoIDs == ["x1", "x2"] }, "under 20 s in total")
        XCTAssertTrue(suggestions.allSatisfy { $0.videoIDs.count >= 2 && $0.totalDuration >= 20 })
        XCTAssertEqual(Set(suggestions.map { $0.videoIDs }).count, suggestions.count, "one suggestion per set")
        let ranks = suggestions.map(\.rank)
        XCTAssertEqual(ranks, ranks.sorted(by: >))
    }

    func testSubjectsGroupOnlyWhenKnown() {
        var videos = library()
        XCTAssertFalse(StorySuggester.suggest(videos, now: date("2026-03-10T12:00:00"), calendar: calendar).contains { $0.kind == .subjects })
        for index in videos.indices where ["t1", "t3", "t5"].contains(videos[index].id) { videos[index].subjects = ["animals"] }
        let animals = StorySuggester.suggest(videos, now: date("2026-03-10T12:00:00"), calendar: calendar).first { $0.kind == .subjects }
        XCTAssertEqual(animals?.videoIDs, ["t1", "t3", "t5"])
        XCTAssertEqual(animals?.reason, "Animals appear in each of these clips")
    }

    func testHighlightCountsRaiseTheRank() {
        let a = [meta("a1", "2026-03-07T09:00:00", 30, at: nil), meta("a2", "2026-03-07T09:10:00", 30, at: nil)]
        var b = a
        b[0].highlightCount = 6
        b[1].highlightCount = 6
        XCTAssertGreaterThan(StorySuggester.rank(b, kind: .outing), StorySuggester.rank(a, kind: .outing))
    }

    func testDistanceAndWording() {
        XCTAssertEqual(StorySuggester.distance(0, 0, 0, 1), 111_195, accuracy: 100)
        XCTAssertEqual(StorySuggester.hours(1800), "an hour")
        XCTAssertEqual(StorySuggester.hours(3 * 3600 + 1), "4 hours")
        XCTAssertEqual(StorySuggester.partOfDay(date("2026-03-07T19:00:00"), calendar: calendar), "evening")
        let now = date("2026-03-10T12:00:00")
        XCTAssertEqual(StorySuggester.dayName(date("2026-03-10T08:00:00"), now: now, calendar: calendar), "Today")
        XCTAssertEqual(StorySuggester.dayName(date("2026-03-09T08:00:00"), now: now, calendar: calendar), "Yesterday")
        XCTAssertEqual(StorySuggester.dayName(date("2026-02-10T08:00:00"), now: now, calendar: calendar), "Tue, Feb 10")
        XCTAssertEqual(StorySuggester.dayRange(date("2026-02-27T08:00:00"), date("2026-03-02T08:00:00"), calendar: calendar), "Feb 27 \u{2013} Mar 2")
        XCTAssertEqual(StorySuggester.roughLength(420), "7 min")
    }

    func testCameraGuessFromFileNames() {
        XCTAssertEqual(StorySuggestionSource.camera(fromName: "DJI_20260307_0001"), "DJI")
        XCTAssertEqual(StorySuggestionSource.camera(fromName: "IMG_1234"), "iPhone")
        XCTAssertEqual(StorySuggestionSource.camera(fromName: "C0001"), "Sony")
        XCTAssertEqual(StorySuggestionSource.camera(fromName: "R0001234"), "Ricoh")
        XCTAssertEqual(StorySuggestionSource.camera(fromName: "P3120001"), "OM System")
        XCTAssertNil(StorySuggestionSource.camera(fromName: "holiday"))
    }

    func testFaceLookAlikeGroups() {
        let groups = StorySubjectTagger.faceGroups(["a": [[1, 0, 0]], "b": [[0.98, 0.1, 0]], "c": [[0, 0, 1]], "d": []])
        XCTAssertEqual(groups["a"], "person-group-1")
        XCTAssertEqual(groups["b"], "person-group-1")
        XCTAssertNil(groups["c"])
        XCTAssertNil(groups["d"])
    }

    func testMetaAndHeardLineAfterListening() {
        var set = [meta("a", "2026-03-07T09:00:00", 200, at: nil), meta("b", "2026-03-07T09:10:00", 220, at: nil)]
        XCTAssertNil(StorySuggester.describe(set, total: 420).heard)
        set[0].spokenWords = 40
        set[0].heard = "okay, hold on, it's coming back up"
        set[1].spokenWords = 30
        let talking = StorySuggester.describe(set, total: 420)
        XCTAssertEqual(talking.meta, "2 videos \u{00B7} 7 min \u{00B7} mostly speech")
        XCTAssertEqual(talking.heard, "Heard: \u{201C}okay, hold on, it's coming back up\u{201D}")
        set[0].spokenWords = 0
        set[0].heard = nil
        set[1].spokenWords = 2
        let quiet = StorySuggester.describe(set, total: 420)
        XCTAssertEqual(quiet.meta, "2 videos \u{00B7} 7 min \u{00B7} mostly action")
        XCTAssertEqual(quiet.heard, "Would be built from picture and sound.")
    }

    func testHeardLinePicksAClearMidLengthSentence() {
        let words = StoryFixtures.words(["Hi.", "Okay hold on it is coming back up.", "Look look look look look look look look look look look look look look look."],
                                        pause: 1.0)
        XCTAssertEqual(StorySuggestionSource.heardLine(words), "Okay hold on it is coming back up.")
        XCTAssertNil(StorySuggestionSource.heardLine(StoryFixtures.words(["Hi."])))
    }
}
