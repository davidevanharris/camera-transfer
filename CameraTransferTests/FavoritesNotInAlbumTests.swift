import XCTest
@testable import CameraTransfer

// Favorites Not in an Album: the matcher, the Since filter, grouping, wording, the default selection and
// the screen's model on a fake library. All data is synthetic.

private let base = 1_790_000_000.0   // a fixed moment in 2026

private func photo(_ id: String, _ time: Double?, _ width: Int = 4032, _ height: Int = 3024,
                   name: String? = nil, favorite: Bool = true) -> FavAlbumItem {
    FavAlbumItem(id: id, kind: .photo, created: time, width: width, height: height, filename: name, isFavorite: favorite)
}

private func video(_ id: String, _ time: Double?, duration: Double, _ width: Int = 3840, _ height: Int = 2160,
                   name: String? = nil, favorite: Bool = true) -> FavAlbumItem {
    FavAlbumItem(id: id, kind: .video, created: time, width: width, height: height, duration: duration, filename: name,
                 isFavorite: favorite)
}

private func status(_ result: [String: FavAlbumOutcome], _ id: String) -> FavAlbumStatus? { result[id]?.status }

final class FavAlbumMatcherTests: XCTestCase {
    func testExactMatchWithNameIsInTheAlbum() {
        let result = FavAlbumMatcher.match(library: [photo("a", base + 0.42, name: "IMG_0001.HEIC")],
                                           album: [photo("c", base, 2048, 1536, name: "IMG_0001.JPG")])
        XCTAssertEqual(status(result, "a"), .inAlbum)
        XCTAssertEqual(result["a"]?.matchedID, "c")
    }

    func testOnlyCandidateOnBothSidesMatchesWithoutNames() {
        let result = FavAlbumMatcher.match(library: [photo("a", base), photo("b", base + 3600)],
                                           album: [photo("c", base, 2048, 1536)])
        XCTAssertEqual(status(result, "a"), .inAlbum)
        XCTAssertEqual(status(result, "b"), .notInAlbum)
    }

    func testFilenameOnOneSideOnlyStillMatches() {
        let result = FavAlbumMatcher.match(library: [photo("a", base, name: "IMG_0001.HEIC")],
                                           album: [photo("c", base, 2048, 1536, name: nil)])
        XCTAssertEqual(status(result, "a"), .inAlbum)
    }

    func testEmptyAlbumMeansNothingIsIn() {
        let result = FavAlbumMatcher.match(library: [photo("a", base), photo("b", nil)], album: [])
        XCTAssertEqual(status(result, "a"), .notInAlbum)
        XCTAssertEqual(status(result, "b"), .notInAlbum)
    }

    func testSameItemInYourOwnAlbumIsIn() {
        let item = photo("a", base)
        XCTAssertEqual(status(FavAlbumMatcher.match(library: [item], album: [item]), "a"), .inAlbum)
    }

    func testLostTimeZoneWithTheSameNameIsIn() {
        let result = FavAlbumMatcher.match(library: [photo("a", base, name: "IMG_0001.HEIC")],
                                           album: [photo("c", base + 3 * 3600, 2048, 1536, name: "IMG_0001.JPG")])
        XCTAssertEqual(status(result, "a"), .inAlbum)
    }

    func testLostTimeZoneWithoutNamesIsProbably() {
        let result = FavAlbumMatcher.match(library: [photo("a", base)], album: [photo("c", base - 5 * 3600, 2048, 1536)])
        XCTAssertEqual(status(result, "a"), .probably)
        XCTAssertEqual(result["a"]?.doubt, .timeShifted)
    }

    func testAQuarterHourCoincidenceWithAnotherNameOrShapeIsNotADoubt() {
        // Names are reliable here (g's copy keeps its name); x is someone else's photo two hours later.
        let library = [photo("f", base, name: "IMG_0001.HEIC"), photo("g", base + 100, name: "IMG_0002.HEIC")]
        let album = [photo("c2", base + 100, 2048, 1536, name: "IMG_0002.JPG"), photo("x", base + 7200, 2048, 1536, name: "IMG_0500.JPG")]
        let result = FavAlbumMatcher.match(library: library, album: album)
        XCTAssertEqual(status(result, "g"), .inAlbum)
        XCTAssertEqual(status(result, "f"), .notInAlbum, "a missing favorite would be hidden under Probably and never added")
        // No names, but a square item two hours later is not this 4:3 photo either.
        let square = FavAlbumMatcher.match(library: [photo("a", base)], album: [photo("sq", base + 7200, 2048, 2048)])
        XCTAssertEqual(status(square, "a"), .notInAlbum)
    }

    func testHalfHourZonesCountButOddOffsetsDoNot() {
        XCTAssertEqual(FavAlbumMatcher.timeRelation(base, base + 5.5 * 3600), .zoneShifted)
        XCTAssertNil(FavAlbumMatcher.timeRelation(base, base + 3601))
        XCTAssertNil(FavAlbumMatcher.timeRelation(base, base + 15 * 3600))
        XCTAssertEqual(FavAlbumMatcher.timeRelation(base + 0.9, base + 1.2), .same)
    }

    func testDownscaledCopyHasTheSameShape() {
        let result = FavAlbumMatcher.match(library: [photo("a", base, 6000, 4000)], album: [photo("c", base, 2048, 1365)])
        XCTAssertEqual(status(result, "a"), .inAlbum)
    }

    func testRotatedCopyHasTheSameShape() {
        let result = FavAlbumMatcher.match(library: [photo("a", base, 4032, 3024)], album: [photo("c", base, 1536, 2048)])
        XCTAssertEqual(status(result, "a"), .inAlbum)
    }

    func testCroppedCopyIsProbably() {
        let result = FavAlbumMatcher.match(library: [photo("a", base, 4032, 3024)], album: [photo("c", base, 2048, 2048)])
        XCTAssertEqual(status(result, "a"), .probably)
        XCTAssertEqual(result["a"]?.doubt, .differentShape)
    }

    func testVideosMatchByDuration() {
        let same = FavAlbumMatcher.match(library: [video("v", base, duration: 30)],
                                         album: [video("c", base, duration: 30.4, 1280, 720)])
        XCTAssertEqual(status(same, "v"), .inAlbum)
        let trimmed = FavAlbumMatcher.match(library: [video("v", base, duration: 45)],
                                            album: [video("c", base, duration: 30, 1280, 720)])
        XCTAssertEqual(status(trimmed, "v"), .probably)
        let long = FavAlbumMatcher.match(library: [video("v", base, duration: 600)],
                                         album: [video("c", base, duration: 612, 1280, 720)])
        XCTAssertEqual(status(long, "v"), .inAlbum, "3% of a long video is allowed")
    }

    func testPhotoAndVideoNeverMatch() {
        let result = FavAlbumMatcher.match(library: [video("v", base, duration: 3)], album: [photo("c", base, 1920, 1080)])
        XCTAssertEqual(status(result, "v"), .notInAlbum)
    }

    func testBurstOfFiveWithOneSharedByName() {
        let library = (0..<5).map { photo("b\($0)", base + Double($0) * 0.1, name: String(format: "IMG_%04ld.HEIC", $0 + 1)) }
        let result = FavAlbumMatcher.match(library: library, album: [photo("c", base, 2048, 1536, name: "IMG_0003.JPG")])
        XCTAssertEqual(status(result, "b2"), .inAlbum)
        for id in ["b0", "b1", "b3", "b4"] { XCTAssertEqual(status(result, id), .notInAlbum, id) }
    }

    func testBurstOfFiveWithOneSharedByFractionOfASecond() {
        let library = (0..<5).map { photo("b\($0)", base + 0.05 + Double($0) * 0.15) }
        let result = FavAlbumMatcher.match(library: library, album: [photo("c", base + 0.35, 2048, 1536)])
        XCTAssertEqual(status(result, "b2"), .inAlbum)
        for id in ["b0", "b1", "b3", "b4"] { XCTAssertEqual(status(result, id), .notInAlbum, id) }
    }

    func testBurstOfFiveWithOneSharedAndNothingToTellThemApartIsProbably() {
        let library = (0..<5).map { photo("b\($0)", base + Double($0) * 0.1) }
        let result = FavAlbumMatcher.match(library: library, album: [photo("c", base, 2048, 1536)])
        for id in library.map(\.id) {
            XCTAssertEqual(status(result, id), .probably, id)
            XCTAssertEqual(result[id]?.doubt, .severalAlike, id)
        }
    }

    func testBurstFullySharedWithoutNamesIsAllIn() {
        let library = (0..<3).map { photo("b\($0)", base + Double($0) * 0.1) }
        let album = (0..<3).map { photo("c\($0)", base, 2048, 1536) }
        let result = FavAlbumMatcher.match(library: library, album: album)
        for id in library.map(\.id) { XCTAssertEqual(status(result, id), .inAlbum, id) }
    }

    func testLivePhotoAndItsSavedVideoAreSeparate() {
        let library = [photo("still", base, name: "IMG_0007.HEIC"), video("clip", base, duration: 3, 1920, 1440, name: "IMG_0007.MOV")]
        let result = FavAlbumMatcher.match(library: library, album: [photo("c", base, 2048, 1536, name: "IMG_0007.JPG")])
        XCTAssertEqual(status(result, "still"), .inAlbum)
        XCTAssertEqual(status(result, "clip"), .notInAlbum)
    }

    func testAnotherPhotoOfTheSameSecondCompetes() {
        // Without names: the album copy could be the non-favorite, so the favorite is only "Probably".
        let unnamed = FavAlbumMatcher.match(library: [photo("fav", base), photo("other", base + 0.3, favorite: false)],
                                            album: [photo("c", base, 2048, 1536)])
        XCTAssertEqual(status(unnamed, "fav"), .probably)
        XCTAssertNil(unnamed["other"], "only favorites get an answer")
        // With names: the copy is the other photo, so the favorite is not in the album.
        let named = FavAlbumMatcher.match(library: [photo("fav", base, name: "IMG_0010.HEIC"),
                                                    photo("other", base + 0.3, name: "IMG_0011.HEIC", favorite: false)],
                                          album: [photo("c", base, 2048, 1536, name: "IMG_0011.JPG")])
        XCTAssertEqual(status(named, "fav"), .notInAlbum)
    }

    func testTwoAlikeFavoritesWithOneCopyAreBothProbably() {
        let result = FavAlbumMatcher.match(library: [photo("a", base), photo("b", base + 0.5)], album: [photo("c", base, 2048, 1536)])
        XCTAssertEqual(status(result, "a"), .probably)
        XCTAssertEqual(status(result, "b"), .probably)
    }

    func testTheSamePhotoTwiceInTheLibraryIsProbablyNotMissing() {
        let result = FavAlbumMatcher.match(library: [photo("a", base, name: "IMG_0001.HEIC"), photo("a2", base, name: "IMG_0001.HEIC")],
                                           album: [photo("c", base, 2048, 1536, name: "IMG_0001.JPG")])
        let statuses = [status(result, "a"), status(result, "a2")].compactMap { $0 }.sorted { $0.rawValue < $1.rawValue }
        XCTAssertEqual(statuses, [.inAlbum, .probably])
    }

    func testAlbumsThatRenameCopiesDoNotMakeEverythingDoubtful() {
        let library = [photo("a", base, name: "IMG_0001.HEIC"), photo("b", base + 600, name: "IMG_0002.HEIC")]
        let album = [photo("c1", base, 2048, 1536, name: "FullSizeRender.jpg"), photo("c2", base + 600, 2048, 1536, name: "FullSizeRender.jpg")]
        XCTAssertFalse(FavAlbumMatcher.namesAreReliable(library: library, album: album))
        let result = FavAlbumMatcher.match(library: library, album: album)
        XCTAssertEqual(status(result, "a"), .inAlbum)
        XCTAssertEqual(status(result, "b"), .inAlbum)
    }

    func testADifferentNameAtTheSameMomentIsProbably() {
        // Names are reliable in this album (one agrees), so a different name is doubtful, not a match.
        let library = [photo("a", base, name: "IMG_0001.HEIC"), photo("b", base + 600, name: "IMG_0002.HEIC")]
        let album = [photo("c1", base, 2048, 1536, name: "IMG_0001.JPG"), photo("c2", base + 600, 2048, 1536, name: "IMG_9999.JPG")]
        let result = FavAlbumMatcher.match(library: library, album: album)
        XCTAssertEqual(status(result, "a"), .inAlbum)
        XCTAssertEqual(status(result, "b"), .probably)
        XCTAssertEqual(result["b"]?.doubt, .differentName)
    }

    func testStems() {
        XCTAssertEqual(FavAlbumMatcher.stem("img_0412.heic"), "IMG_0412")
        XCTAssertEqual(FavAlbumMatcher.stem(" DSC01234.ARW "), "DSC01234")
        XCTAssertNil(FavAlbumMatcher.stem(""))
        XCTAssertNil(FavAlbumMatcher.stem(nil))
    }

    func testContestedSeconds() {
        let favorites = [photo("a", base + 0.4), photo("b", base + 100), photo("c", nil)]
        let album = [photo("x", base + 1), photo("y", base + 5000)]
        XCTAssertEqual(FavAlbumMatcher.contestedSeconds(favorites: favorites, album: album),
                       [Int64(base), Int64(base) + 1, Int64(base) + 2])
    }

    func testABurstAcrossASecondBoundaryIsNotCountedAsAlreadyThere() {
        // Favorite A at 10.9 s, its non-favorite neighbour B at 11.1 s; only B was shared, and the copy
        // lost its fraction (11.0 s) and its name. B's second must be read so it competes for the copy.
        let a = photo("A", base + 10.9)
        let b = photo("B", base + 11.1, favorite: false)
        let copy = photo("c", base + 11, 2048, 1536)
        let seconds = FavAlbumMatcher.contestedSeconds(favorites: [a], album: [copy])
        XCTAssertTrue(seconds.contains(Int64(base) + 11), "the neighbour's second is read")
        let loaded = [b].filter { seconds.contains(Int64(($0.created ?? 0).rounded(.down))) }
        let result = FavAlbumMatcher.match(library: [a] + loaded, album: [copy])
        XCTAssertEqual(status(result, "A"), .probably)
    }

    func testThousandsOfItemsFinishQuickly() {
        let library = (0..<4000).map { photo("f\($0)", base + Double($0) * 7 + 0.3, name: "IMG_\($0).HEIC") }
        let album = (0..<4000).filter { $0 % 2 == 0 }.map { photo("c\($0)", base + Double($0) * 7, 2048, 1536, name: "IMG_\($0).JPG") }
        let started = Date()
        let result = FavAlbumMatcher.match(library: library, album: album)
        XCTAssertLessThan(Date().timeIntervalSince(started), 5)
        XCTAssertEqual(result.values.filter { $0.status == .inAlbum }.count, 2000)
        XCTAssertEqual(result.values.filter { $0.status == .notInAlbum }.count, 2000)
    }
}

final class FavAlbumFilterAndWordingTests: XCTestCase {
    private var calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }()

    private func date(_ y: Int, _ m: Int, _ d: Int) -> Date {
        calendar.date(from: DateComponents(year: y, month: m, day: d, hour: 12))!
    }

    func testSinceFilter() {
        let now = date(2026, 12, 22)
        let items = [photo("new", date(2026, 12, 20).timeIntervalSince1970),
                     photo("spring", date(2026, 4, 1).timeIntervalSince1970),
                     photo("old", date(2025, 7, 1).timeIntervalSince1970),
                     photo("undated", nil)]
        func ids(_ since: FavAlbumSince, newest: Date? = nil) -> [String] {
            since.filter(items, now: now, newestInAlbum: newest, calendar: calendar).map(\.id)
        }
        XCTAssertEqual(ids(.allTime), ["new", "spring", "old", "undated"])
        XCTAssertEqual(ids(.thisYear), ["new", "spring"])
        XCTAssertEqual(ids(.last30Days), ["new"])
        XCTAssertEqual(ids(.sinceNewestInAlbum, newest: date(2026, 4, 1)), ["new"], "strictly after the album's newest")
        XCTAssertEqual(ids(.sinceNewestInAlbum, newest: nil), ["new", "spring", "old", "undated"], "an empty album shows all")
        XCTAssertEqual(FavAlbumSince.allCases.map(\.title), ["All Time", "This Year", "Last 30 Days", "Since the Album\u{2019}s Newest"])
    }

    func testMonthsNewestFirstWithUndatedLast() {
        let items = [photo("a", date(2026, 3, 5).timeIntervalSince1970), photo("u", nil),
                     photo("b", date(2026, 11, 2).timeIntervalSince1970), photo("c", date(2026, 11, 20).timeIntervalSince1970)]
        let months = FavAlbumLayout.months(items, calendar: calendar)
        XCTAssertEqual(months.map(\.ids), [["c", "b"], ["a"], ["u"]])
        XCTAssertEqual(months.last?.title, "No Date")
    }

    func testDefaultSelectionIsOnlyWhatIsClearlyMissing() {
        let items = [photo("in", base), photo("out", base + 10), photo("maybe", base + 20), photo("sent", base + 30)]
        let outcomes: [String: FavAlbumOutcome] = [
            "in": FavAlbumOutcome(status: .inAlbum), "out": FavAlbumOutcome(status: .notInAlbum),
            "maybe": FavAlbumOutcome(status: .probably, doubt: .severalAlike), "sent": FavAlbumOutcome(status: .notInAlbum)
        ]
        XCTAssertEqual(FavAlbumSelection.defaults(shown: items, outcomes: outcomes, sent: ["sent"]), ["out"])
    }

    func testCountWording() {
        XCTAssertEqual(FavAlbumWording.headline(notIn: 1, album: "Trip", filtered: false), "1 favorite is not in \u{201C}Trip\u{201D}")
        XCTAssertEqual(FavAlbumWording.headline(notIn: 12, album: "Trip", filtered: false), "12 favorites are not in \u{201C}Trip\u{201D}")
        XCTAssertEqual(FavAlbumWording.headline(notIn: 0, album: "Trip", filtered: false), "Every favorite is already in \u{201C}Trip\u{201D}.")
        XCTAssertEqual(FavAlbumWording.headline(notIn: 0, album: "Trip", filtered: true), "Every favorite in this range is already in \u{201C}Trip\u{201D}.")
        XCTAssertEqual(FavAlbumWording.headline(notIn: 0, probably: 2, album: "Trip", filtered: false),
                       "No favorites are clearly missing from \u{201C}Trip\u{201D}.")
        XCTAssertEqual(FavAlbumWording.alreadyThere(1), "1 is already there.")
        XCTAssertEqual(FavAlbumWording.probablyHeader(3), "Probably Already There (3)")
        XCTAssertEqual(FavAlbumWording.selected(3, of: 14), "3 of 14 selected")
        XCTAssertEqual(FavAlbumWording.shareButton(selected: 12, batch: 100), "Share 12\u{2026}")
        XCTAssertEqual(FavAlbumWording.helperAlbum("Trip"), "To Add to Trip")
        XCTAssertEqual(FavAlbumWording.duration(32), "0:32")
        XCTAssertEqual(FavAlbumWording.duration(3850), "1:04:10")
    }

    func testThousandsUseSeparators() {
        let formatted = LTFormat.count(1234)
        XCTAssertEqual(FavAlbumWording.headline(notIn: 1234, album: "Trip", filtered: false), "\(formatted) favorites are not in \u{201C}Trip\u{201D}")
        XCTAssertEqual(FavAlbumWording.alreadyThere(1204), "\(LTFormat.count(1204)) are already there.")
        XCTAssertEqual(FavAlbumWording.shareButton(selected: 1234, batch: 100), "Share 100 of \(formatted)\u{2026}")
        XCTAssertTrue(FavAlbumWording.shareFooter(album: "Trip", selected: 1234, batch: 100).contains("100 at a time"))
        XCTAssertFalse(FavAlbumWording.shareFooter(album: "Trip", selected: 12, batch: 100).contains("at a time"))
    }

    func testItemLabelSaysTheState() {
        let item = video("v", base, duration: 32)
        let label = FavAlbumWording.itemLabel(item, status: .probably, selected: false, sent: false, doubt: .severalAlike)
        XCTAssertTrue(label.hasPrefix("Video, 0:32, "))
        XCTAssertTrue(label.contains("Probably already in the album"))
        XCTAssertTrue(label.hasSuffix("Not selected"))
        XCTAssertTrue(FavAlbumWording.itemLabel(photo("p", base), status: .notInAlbum, selected: true, sent: false, doubt: nil).hasSuffix("Selected"))
    }

    func testToolRowWording() {
        XCTAssertEqual(FavAlbumWording.toolTitle, "Favorites Not in an Album")
        XCTAssertEqual(FavAlbumWording.toolSubtitle, "Find favorites you haven\u{2019}t added to a shared album yet.")
    }

    func testSharedAlbumsComeFirst() {
        let albums = [FavAlbumAlbum(id: "1", title: "Zoo", shared: false), FavAlbumAlbum(id: "2", title: "Trip 10", shared: true),
                      FavAlbumAlbum(id: "3", title: "Trip 2", shared: true), FavAlbumAlbum(id: "4", title: "Art", shared: false)]
        XCTAssertEqual(FavAlbumAlbum.ordered(albums).map(\.title), ["Trip 2", "Trip 10", "Art", "Zoo"])
    }
}

// MARK: - The screen's model on a fake library

private final class FakeFavLibrary: FavAlbumLibrary, @unchecked Sendable {
    let lock = NSLock()
    var albumList: [FavAlbumAlbum]
    var favoriteItems: [FavAlbumItem]
    var albumContents: [String: [FavAlbumItem]]
    var allowed: [String: (add: Bool, remove: Bool)] = [:]
    var memberLists: [String: [String]] = [:]
    var favoritesReads = 0
    /// Non-favorites in the library, returned by second like PhotoKit would.
    var otherItems: [FavAlbumItem] = []

    init(albums: [FavAlbumAlbum], favorites: [FavAlbumItem], contents: [String: [FavAlbumItem]]) {
        albumList = albums
        favoriteItems = favorites
        albumContents = contents
    }

    func albums() async -> [FavAlbumAlbum] { lock.withLock { albumList } }
    func favorites(control: LTRunControl) async throws -> [FavAlbumItem] {
        lock.withLock {
            favoritesReads += 1
            return favoriteItems
        }
    }
    func albumItems(_ albumID: String, control: LTRunControl) async throws -> [FavAlbumItem] {
        lock.withLock { albumContents[albumID] ?? [] }
    }
    func libraryItems(inSeconds seconds: [Int64], excluding: Set<String>, control: LTRunControl) async throws -> [FavAlbumItem] {
        let wanted = Set(seconds)
        return lock.withLock {
            otherItems.filter { item in
                guard let created = item.created, !excluding.contains(item.id) else { return false }
                return wanted.contains(Int64(created.rounded(.down)))
            }
        }
    }
    func permissions(for albumID: String) async -> (add: Bool, remove: Bool) { lock.withLock { allowed[albumID] ?? (false, false) } }
    func add(_ ids: [String], to albumID: String) async throws -> [String] {
        lock.withLock {
            let fresh = ids.filter { !(memberLists[albumID] ?? []).contains($0) }
            memberLists[albumID, default: []].append(contentsOf: fresh)
            return fresh
        }
    }
    func remove(_ ids: [String], from albumID: String) async throws {
        lock.withLock { memberLists[albumID]?.removeAll { ids.contains($0) } }
    }
    func findAlbum(title: String) async -> String? { lock.withLock { memberLists["T|" + title] != nil ? "T|" + title : nil } }
    func createAlbum(title: String) async throws -> String {
        lock.withLock {
            memberLists["T|" + title] = memberLists["T|" + title] ?? []
            return "T|" + title
        }
    }
    func members(of albumID: String) async -> [String] { lock.withLock { memberLists[albumID] ?? [] } }
}

@MainActor
final class FavAlbumModelTests: XCTestCase {
    private let shared = FavAlbumAlbum(id: "S", title: "Trip", shared: true)
    private let own = FavAlbumAlbum(id: "O", title: "Prints", shared: false)
    private var defaults: UserDefaults!

    override func setUp() {
        super.setUp()
        defaults = UserDefaults(suiteName: "FavAlbumModelTests-\(UUID().uuidString)")
    }

    private func library() -> FakeFavLibrary {
        let favorites = [photo("in", base, name: "IMG_1.HEIC"), photo("out", base + 100, name: "IMG_2.HEIC"),
                         photo("maybe1", base + 200), photo("maybe2", base + 200.5)]
        let copies = [photo("c1", base, 2048, 1536, name: "IMG_1.JPG"), photo("c2", base + 200, 2048, 1536)]
        return FakeFavLibrary(albums: [shared, own], favorites: favorites, contents: ["S": copies, "O": []])
    }

    private func checked(_ fake: FakeFavLibrary, album: FavAlbumAlbum) async -> FavAlbumModel {
        let model = FavAlbumModel(library: fake, defaults: defaults)
        await model.loadAlbums()
        model.choose(album)
        await model.refresh()
        return model
    }

    func testResultAndDefaultSelection() async {
        let model = await checked(library(), album: shared)
        XCTAssertEqual(model.phase, .ready)
        XCTAssertEqual(model.notIn.map(\.id), ["out"])
        XCTAssertEqual(Set(model.probably.map(\.id)), ["maybe1", "maybe2"])
        XCTAssertEqual(model.alreadyIn, 1)
        XCTAssertEqual(model.selection, ["out"], "Probably is never selected by default")
        XCTAssertEqual(model.headline, "1 favorite is not in \u{201C}Trip\u{201D}")
        model.toggle("maybe1")
        XCTAssertEqual(model.selection, ["out", "maybe1"])
        model.toggle("out")
        XCTAssertEqual(model.selection, ["maybe1"])
    }

    func testTheLastAlbumIsRemembered() async {
        let fake = library()
        _ = await checked(fake, album: shared)
        let again = FavAlbumModel(library: fake, defaults: defaults)
        await again.loadAlbums()
        XCTAssertEqual(again.album?.id, "S")
    }

    func testSinceFilterResetsTheSelection() async {
        let model = await checked(library(), album: shared)
        model.now = { Date(timeIntervalSince1970: base + 400) }
        model.since = .sinceNewestInAlbum
        // The album's newest copy is at base + 200: only favorites taken after that second are shown.
        XCTAssertTrue(model.notIn.isEmpty)
        XCTAssertTrue(model.probably.isEmpty)
        XCTAssertTrue(model.selection.isEmpty)
        XCTAssertTrue(model.isFiltered)
        XCTAssertEqual(model.headline, "Every favorite in this range is already in \u{201C}Trip\u{201D}.")
        model.since = .allTime
        XCTAssertEqual(model.selection, ["out"])
    }

    func testSharedAlbumOffersNoDirectAddUnlessPhotosAllowsIt() async {
        let fake = library()
        let model = await checked(fake, album: shared)
        XCTAssertFalse(model.canAddDirectly)
        await model.addDirectly()
        XCTAssertTrue(fake.memberLists["S"] == nil, "nothing is added when Photos does not allow it")
        fake.allowed["S"] = (true, false)
        await model.refresh()
        XCTAssertTrue(model.canAddDirectly)
        await model.addDirectly()
        XCTAssertEqual(fake.memberLists["S"], ["out"])
        XCTAssertEqual(model.undo?.canUndo, false, "no Undo where Photos does not allow taking out")
        XCTAssertTrue(model.sent.contains("out"))
        XCTAssertTrue(model.selection.isEmpty)
    }

    func testDirectAddToYourOwnAlbumCanBeUndone() async {
        let fake = library()
        fake.allowed["O"] = (true, true)
        let model = await checked(fake, album: own)
        XCTAssertEqual(model.selection.count, 4, "an empty album: every favorite is missing")
        await model.addDirectly()
        XCTAssertEqual(Set(fake.memberLists["O"] ?? []), ["in", "out", "maybe1", "maybe2"])
        XCTAssertEqual(model.undo?.canUndo, true)
        await model.performUndo()
        XCTAssertEqual(fake.memberLists["O"], [])
    }

    func testHelperAlbumHoldsExactlyTheSelectionAndUndoRestoresIt() async {
        let fake = library()
        fake.memberLists["T|To Add to Trip"] = ["in", "out"]   // from an earlier run: "in" has been added since
        let model = await checked(fake, album: shared)
        guard let plan = await model.helperPlan() else { return XCTFail("no plan") }
        XCTAssertEqual(plan.title, "To Add to Trip")
        XCTAssertEqual(plan.adding, [])
        XCTAssertEqual(plan.removing, ["in"])
        XCTAssertEqual(plan.removingInAlbum, 1)
        XCTAssertEqual(plan.keeping, 1)
        await model.applyHelper(plan)
        XCTAssertEqual(fake.memberLists["T|To Add to Trip"], ["out"])
        XCTAssertEqual(model.undo?.message, FavAlbumWording.helperDone(count: 1, album: "Trip"))
        await model.performUndo()
        XCTAssertEqual(Set(fake.memberLists["T|To Add to Trip"] ?? []), ["in", "out"])
    }

    func testHelperMessageNeverCallsAStillMissingFavoriteNoLongerMissing() async {
        let fake = library()
        // From an earlier run: "in" is in Trip now, "maybe1" is still not clearly in it but is not selected.
        fake.memberLists["T|To Add to Trip"] = ["in", "out", "maybe1"]
        let model = await checked(fake, album: shared)
        XCTAssertEqual(model.selection, ["out"])
        guard let plan = await model.helperPlan() else { return XCTFail("no plan") }
        XCTAssertEqual(Set(plan.removing), ["in", "maybe1"])
        XCTAssertEqual(plan.removingInAlbum, 1)
        let message = FavAlbumWording.updateHelperMessage(adding: plan.adding.count, removingInAlbum: plan.removingInAlbum,
                                                          removingOther: plan.removing.count - plan.removingInAlbum, album: "Trip")
        XCTAssertEqual(message, "Takes out 1 already in \u{201C}Trip\u{201D} and 1 not selected now. Photos stay in your library. You can undo it.")
        XCTAssertFalse(message.contains("no longer missing"))
    }

    func testHelperMessageWording() {
        XCTAssertEqual(FavAlbumWording.updateHelperMessage(adding: 5, removingInAlbum: 3, removingOther: 0, album: "Trip"),
                       "Adds 5 and takes out 3 already in \u{201C}Trip\u{201D}. Photos stay in your library. You can undo it.")
        XCTAssertEqual(FavAlbumWording.updateHelperMessage(adding: 2, removingInAlbum: 0, removingOther: 50, album: "Trip"),
                       "Adds 2 and takes out 50 not selected now. Photos stay in your library. You can undo it.")
    }

    func testABurstAcrossASecondBoundaryIsProbablyOnTheScreen() async {
        // Favorite A at 10.9 s; only its non-favorite neighbour B (11.1 s) was shared, as a copy stamped
        // 11.0 s with no name. A must not be hidden as "already there".
        let fake = FakeFavLibrary(albums: [shared], favorites: [photo("A", base + 10.9)],
                                  contents: ["S": [photo("c", base + 11, 2048, 1536)]])
        fake.otherItems = [photo("B", base + 11.1, favorite: false)]
        let model = await checked(fake, album: shared)
        XCTAssertEqual(model.probably.map(\.id), ["A"])
        XCTAssertEqual(model.alreadyIn, 0)
    }

    func testHelperAlbumIsCreatedWhenMissing() async {
        let fake = library()
        let model = await checked(fake, album: shared)
        model.toggle("maybe1")
        guard let plan = await model.helperPlan() else { return XCTFail("no plan") }
        XCTAssertNil(plan.albumID)
        await model.applyHelper(plan)
        XCTAssertEqual(Set(fake.memberLists["T|To Add to Trip"] ?? []), ["out", "maybe1"])
        XCTAssertEqual(model.undo?.message, FavAlbumWording.helperDone(count: 2, album: "Trip"))
    }

    func testCheckingTheSameAlbumAgainKeepsThePersonsChoices() async {
        let model = await checked(library(), album: shared)
        model.toggle("out")       // left out on purpose
        model.toggle("maybe1")    // a "Probably" they want shared
        XCTAssertEqual(model.selection, ["maybe1"])
        // Back from Photos: the album is checked again and nothing about these photos changed.
        await model.refresh()
        XCTAssertFalse(model.isSelected("out"), "a favorite they left out must not be shared after all")
        XCTAssertTrue(model.isSelected("maybe1"))
    }

    func testSentItemsAreNotSelectedAgainAfterACheck() async {
        let model = await checked(library(), album: shared)
        model.markSent(["out"], message: "Handed 1 item to Photos for Trip")
        XCTAssertTrue(model.selection.isEmpty)
        await model.refresh()
        XCTAssertTrue(model.sent.contains("out"))
        XCTAssertTrue(model.selection.isEmpty, "the album can take a while to show what was shared")
    }

    func testShareBatchIsNewestFirstAndCapped() async {
        let favorites = (0..<150).map { photo("f\($0)", base + Double($0) * 60) }
        let fake = FakeFavLibrary(albums: [shared], favorites: favorites, contents: ["S": []])
        let model = await checked(fake, album: shared)
        XCTAssertEqual(model.selection.count, 150)
        let batch = model.shareBatchItems
        XCTAssertEqual(batch.count, FavAlbumModel.shareBatch)
        XCTAssertEqual(batch.first?.id, "f149")
    }

    func testAnAlbumThatIsGoneIsForgotten() async {
        let fake = library()
        let model = await checked(fake, album: shared)
        fake.albumList = [own]
        await model.loadAlbums()
        XCTAssertNil(model.album)
        XCTAssertTrue(model.notIn.isEmpty)
    }
}
