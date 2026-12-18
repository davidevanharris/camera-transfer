import XCTest
@testable import CameraTransfer

final class NewFavoritesTests: XCTestCase {
    private func id(_ n: Int) -> CullContentID { CullContentID(rawValue: "p:\(n)") }

    private func defaults() -> UserDefaults {
        let name = "NewFavoritesTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return defaults
    }

    // MARK: the rule

    func testSplitSeparatesNewFromEarlier() {
        let picks = (1...5).map(id)
        let split = NewFavorites.split(picks: picks, wasFavorite: [id(1), id(2)], rehearted: [],
                                       current: [id(1), id(3), id(4)])
        XCTAssertEqual(split.newFavorites, [id(3), id(4)])
        XCTAssertEqual(split.earlierFavorites, [id(1)])
    }

    func testEarlierFavoriteUnheartedIsInNeitherList() {
        var log = FavoriteSessionLog()
        log.observe(id(1), isFavorite: true)
        log.observe(id(1), isFavorite: false)
        let split = log.split(picks: [id(1)], current: [])
        XCTAssertTrue(split.newFavorites.isEmpty)
        XCTAssertTrue(split.earlierFavorites.isEmpty)
    }

    func testHeartedThenUnheartedIsInNeitherList() {
        var log = FavoriteSessionLog()
        log.observe(id(1), isFavorite: false)
        log.observe(id(1), isFavorite: true)
        log.observe(id(1), isFavorite: false)
        let split = log.split(picks: [id(1)], current: [])
        XCTAssertTrue(split.newFavorites.isEmpty)
        XCTAssertTrue(split.earlierFavorites.isEmpty)
    }

    func testEarlierFavoriteUnheartedThenHeartedAgainCountsAsNew() {
        // He chose it here, so it is new even though it was a favorite before.
        var log = FavoriteSessionLog()
        log.observe(id(1), isFavorite: true)
        log.observe(id(1), isFavorite: false)
        log.observe(id(1), isFavorite: true)
        let split = log.split(picks: [id(1)], current: [id(1)])
        XCTAssertEqual(split.newFavorites, [id(1)])
        XCTAssertTrue(split.earlierFavorites.isEmpty)
    }

    func testBeforeStateIsFixedAtFirstSight() {
        var log = FavoriteSessionLog()
        log.observe(id(1), isFavorite: true)
        log.observe(id(1), isFavorite: true)
        log.observe(id(2), isFavorite: false)
        log.observe(id(2), isFavorite: true)
        XCTAssertEqual(log.wasFavorite, [id(1)])
        let split = log.split(picks: [id(1), id(2)], current: [id(1), id(2)])
        XCTAssertEqual(split.earlierFavorites, [id(1)])
        XCTAssertEqual(split.newFavorites, [id(2)])
    }

    func testChangesOutsideTheAppAndUnknownPhotosAreHarmless() {
        var log = FavoriteSessionLog()
        // A photo never observed that is a favorite now: counts as new (nothing says it was before).
        let split = log.split(picks: [id(9)], current: [id(9)])
        XCTAssertEqual(split.newFavorites, [id(9)])
        // Seen as not a favorite, then favorited elsewhere: treated like a tap.
        log.observe(id(1), isFavorite: false)
        log.observe(id(1), isFavorite: true)
        XCTAssertEqual(log.split(picks: [id(1)], current: [id(1)]).newFavorites, [id(1)])
        // A favorite that is no longer among the picks is simply left out.
        XCTAssertTrue(log.split(picks: [], current: [id(1)]).newFavorites.isEmpty)
    }

    func testFreshLogHasNoHistory() {
        XCTAssertEqual(FavoriteSessionLog(), FavoriteSessionLog())
        var log = FavoriteSessionLog()
        log.observe(id(1), isFavorite: true)
        XCTAssertNotEqual(log, FavoriteSessionLog())
    }

    // MARK: wording

    func testButtonWording() {
        XCTAssertEqual(NewFavorites.addButton(count: 0), "Add New Favorites to an Album\u{2026}")
        XCTAssertEqual(NewFavorites.addButton(count: 1), "Add 1 New Favorite to an Album\u{2026}")
        XCTAssertEqual(NewFavorites.addButton(count: 7), "Add 7 New Favorites to an Album\u{2026}")
    }

    func testNoteWording() {
        XCTAssertEqual(NewFavorites.note(new: 0, earlier: 0), "No new favorites yet. Tap \u{2665} on a photo you like.")
        XCTAssertEqual(NewFavorites.note(new: 0, earlier: 1), "No new favorites yet. 1 favorite you had before is not counted as new.")
        XCTAssertEqual(NewFavorites.note(new: 1, earlier: 0), "1 new favorite.")
        XCTAssertEqual(NewFavorites.note(new: 3, earlier: 2), "3 new favorites. 2 favorites you had before are not counted as new.")
        XCTAssertEqual(NewFavorites.note(new: 1, earlier: 1), "1 new favorite. 1 favorite you had before is not counted as new.")
    }

    func testMainActionNoteSaysWhenEarlierOnesAreIncluded() {
        XCTAssertNil(NewFavorites.mainActionNote(new: 3, earlier: 0))
        XCTAssertEqual(NewFavorites.mainActionNote(new: 2, earlier: 1), "Share 3 Favorites includes the 1 you had before.")
        XCTAssertEqual(NewFavorites.mainActionNote(new: 0, earlier: 2), "Share 2 Favorites includes the 2 you had before.")
    }

    // MARK: the option

    func testOptionIsOffByDefault() {
        let settings = NewFavoritesAlbumSettings.load(from: defaults())
        XCTAssertEqual(settings.mode, .off)
        XCTAssertEqual(settings.name, "Best Photos Favorites")
        XCTAssertNil(settings.albumTitle(sessionName: nil, now: Date()))
    }

    func testOptionRoundTrips() {
        let store = defaults()
        NewFavoritesAlbumSettings(mode: .one, name: "  Keepers  ").save(to: store)
        let loaded = NewFavoritesAlbumSettings.load(from: store)
        XCTAssertEqual(loaded.mode, .one)
        XCTAssertEqual(loaded.name, "Keepers")
        XCTAssertEqual(loaded.albumTitle(sessionName: nil, now: Date()), "Keepers")
    }

    func testEmptyNameFallsBackToTheDefault() {
        XCTAssertEqual(NewFavoritesAlbumSettings.cleanName(""), "Best Photos Favorites")
        XCTAssertEqual(NewFavoritesAlbumSettings.cleanName("  \n "), "Best Photos Favorites")
        XCTAssertEqual(NewFavoritesAlbumSettings.cleanName(String(repeating: "a", count: 300)).count, 100)
        let store = defaults()
        NewFavoritesAlbumSettings(mode: .one, name: "   ").save(to: store)
        XCTAssertEqual(NewFavoritesAlbumSettings.load(from: store).name, "Best Photos Favorites")
    }

    func testUnknownSavedModeIsOff() {
        let store = defaults()
        store.set("something else", forKey: NewFavoritesAlbumSettings.modeKey)
        XCTAssertEqual(NewFavoritesAlbumSettings.load(from: store).mode, .off)
    }

    func testModeLabels() {
        XCTAssertEqual(NewFavoritesAlbumMode.allCases.map(\.label), ["Off", "One album", "A new album for each session"])
    }

    func testFootersSayRemovingTheHeartKeepsThePhoto() {
        for mode in NewFavoritesAlbumMode.allCases {
            let footer = NewFavoritesAlbumSettings(mode: mode, name: "X").footer
            XCTAssertTrue(footer.contains("Removing the heart does not take the photo out of the album."), "\(mode)")
        }
    }

    // MARK: a new album for each session

    private func fixed() -> (Calendar, Locale, TimeZone, Date) {
        var calendar = Calendar(identifier: .gregorian)
        let zone = TimeZone(identifier: "UTC")!
        calendar.timeZone = zone
        let locale = Locale(identifier: "en_US")
        let date = calendar.date(from: DateComponents(year: 2030, month: 3, day: 4, hour: 21, minute: 20))!
        return (calendar, locale, zone, date)
    }

    func testSessionAlbumNameHasTheDateAndTime() {
        let (calendar, locale, zone, date) = fixed()
        let name = NewFavoritesAlbumSettings.sessionAlbumName(base: "Best Photos Favorites", firstFavorite: date,
                                                              locale: locale, calendar: calendar, timeZone: zone)
        XCTAssertTrue(name.hasPrefix("Best Photos Favorites, "), name)
        XCTAssertTrue(name.contains("Mar 4, 2030"), name)
        XCTAssertTrue(name.contains("9:20"), name)
    }

    func testSessionAlbumNameStaysTheSameForTheWholeSession() {
        let (calendar, locale, zone, date) = fixed()
        var settings = NewFavoritesAlbumSettings()
        settings.mode = .perSession
        let first = settings.albumTitle(sessionName: nil, now: date, locale: locale, calendar: calendar, timeZone: zone)
        XCTAssertNotNil(first)
        let later = settings.albumTitle(sessionName: first, now: date.addingTimeInterval(7_200), locale: locale, calendar: calendar, timeZone: zone)
        XCTAssertEqual(first, later)
    }

    func testSessionAlbumNameDiffersByMinute() {
        let (calendar, locale, zone, date) = fixed()
        let a = NewFavoritesAlbumSettings.sessionAlbumName(base: "B", firstFavorite: date, locale: locale, calendar: calendar, timeZone: zone)
        let b = NewFavoritesAlbumSettings.sessionAlbumName(base: "B", firstFavorite: date.addingTimeInterval(60), locale: locale, calendar: calendar, timeZone: zone)
        XCTAssertNotEqual(a, b)
    }

    func testAddedNote() {
        XCTAssertEqual(NewFavoritesAlbumSettings.addedNote(count: 1, title: "A"), "1 new favorite added to \u{201C}A\u{201D}.")
        XCTAssertEqual(NewFavoritesAlbumSettings.addedNote(count: 4, title: "A"), "4 new favorites added to \u{201C}A\u{201D}.")
    }
}
