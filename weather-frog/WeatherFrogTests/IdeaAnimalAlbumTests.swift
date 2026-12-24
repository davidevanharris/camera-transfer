import XCTest
@testable import WeatherFrog

/// Animal album and secret spot map: what is kept, the dots and the words (AnimalAlbum, AppModel.noteSpots).
final class IdeaAnimalAlbumTests: XCTestCase {
    private let lands = [
        Landscape(id: "choco", title: "Cloud forest, Ecuador",
                  spots: [LandscapeSpot(name: "a mossy tree", x: 0.125), LandscapeSpot(name: "a rocky stream", x: 0.375),
                          LandscapeSpot(name: "big broad leaves", x: 0.625), LandscapeSpot(name: "a boulder", x: 0.875)],
                  animals: ["frog-a", "frog-b", "gone"]),
        Landscape(id: "gum", title: "Gum tree forest, Australia",
                  spots: [LandscapeSpot(name: "a creek", x: 0.3)], animals: ["koala", "frog-a"]),
    ]
    private let library = [Animal(id: "koala", common: "Koala", latin: "Phascolarctos cinereus", landscape: "gum"),
                           Animal(id: "frog-a", landscape: "choco"), Animal(id: "frog-b", landscape: "choco")]

    /// A fresh, empty settings store for one test, and a way to throw it away afterwards.
    private func scratchDefaults(_ name: String) -> (UserDefaults, () -> Void) {
        let suite = "IdeaAnimalAlbumTests." + name
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        return (defaults, { defaults.removePersistentDomain(forName: suite) })
    }

    func testWordsMatchTheWebApp() {
        XCTAssertEqual(AnimalAlbum.title, "Animal album")
        XCTAssertEqual(AnimalAlbum.intro, "Every animal that visits is kept here. The album stays on this device.")
        XCTAssertEqual(AnimalAlbum.animalsHeading, "Animals")
        XCTAssertEqual(AnimalAlbum.unmet, "Not met yet")
        XCTAssertEqual(AnimalAlbum.mapHeading, "Secret spot map")
        XCTAssertEqual(AnimalAlbum.mapIntro, "Each wild place has four secret spots. A dot fills in when you find one.")
        XCTAssertEqual(AnimalAlbum.noneFound, "Four secret spots are hiding here.")
        XCTAssertEqual(AnimalAlbum.livesIn(lands[0]), "Lives in: Cloud forest, Ecuador")
        XCTAssertEqual(AnimalAlbum.home(of: library[0], in: lands)?.id, "gum")
        XCTAssertNil(AnimalAlbum.home(of: Animal(id: "x", landscape: "nowhere"), in: lands))
    }

    func testSavedSpotsAreCleaned() {
        let saved = ["choco": [2, 2, 0, 9, -1], "nowhere": [0], "gum": []]
        XCTAssertEqual(AnimalAlbum.cleaned(saved, landscapes: lands), ["choco": [0, 2]])
        XCTAssertEqual(AnimalAlbum.cleaned([:], landscapes: lands), [:])
    }

    func testSpotsAreOnlyEverAdded() {
        var kept: [String: [Int]] = [:]
        kept = AnimalAlbum.adding([3], landscape: "choco", to: kept, landscapes: lands)
        kept = AnimalAlbum.adding([1, 3], landscape: "choco", to: kept, landscapes: lands)
        XCTAssertEqual(kept, ["choco": [1, 3]])
        // A new day starts with nothing found: the album keeps what it had.
        XCTAssertEqual(AnimalAlbum.adding([], landscape: "choco", to: kept, landscapes: lands), kept)
        XCTAssertEqual(AnimalAlbum.adding([0], landscape: "gum", to: kept, landscapes: lands), ["choco": [1, 3], "gum": [0]])
        // Not a real place, or not a spot number: nothing changes.
        XCTAssertEqual(AnimalAlbum.adding([0], landscape: "nowhere", to: kept, landscapes: lands), kept)
        XCTAssertEqual(AnimalAlbum.adding([4, -1], landscape: "gum", to: kept, landscapes: lands), kept)
    }

    func testDotsAndFoundLine() {
        let kept = ["choco": [1, 3]]
        XCTAssertEqual(AnimalAlbum.dots(for: lands[0], in: kept), [false, true, false, true])
        XCTAssertEqual(AnimalAlbum.dots(for: lands[1], in: kept), [false, false, false, false])
        XCTAssertEqual(AnimalAlbum.foundLine(for: lands[0], in: kept), "Found: a rocky stream, a boulder.")
        XCTAssertEqual(AnimalAlbum.foundLine(for: lands[1], in: kept), "Four secret spots are hiding here.")
        // The words name the spots; they never count them.
        XCTAssertNil(AnimalAlbum.foundLine(for: lands[0], in: ["choco": [0, 1, 2, 3]]).rangeOfCharacter(from: .decimalDigits))
    }

    func testEveryAnimalHasOnePage() {
        let pages = AnimalAlbum.pages(landscapes: lands, library: library)
        // Place by place, in the places' own order; an id with no animal is skipped; nobody appears twice.
        XCTAssertEqual(pages.map(\.id), ["frog-a", "frog-b", "koala"])
        XCTAssertEqual(pages.map(\.landscape.id), ["choco", "choco", "gum"])
    }

    func testTheAppsOwnAlbumHasEveryAnimalAndPlace() throws {
        try XCTSkipIf(AnimalLibrary.all.isEmpty || AnimalLibrary.landscapes.isEmpty, "the animal lists are not in this bundle")
        let pages = AnimalAlbum.pages()
        XCTAssertEqual(pages.count, AnimalLibrary.all.count)
        XCTAssertEqual(Set(pages.map(\.id)), Set(AnimalLibrary.all.map(\.id)))
        for page in pages {
            XCTAssertFalse(page.animal.common.isEmpty || page.animal.latin.isEmpty, page.id)
            XCTAssertFalse(page.landscape.title.isEmpty, page.id)
        }
        for land in AnimalLibrary.landscapes {
            XCTAssertEqual(land.spots.count, AnimalAlbum.spotCount, land.id)
            XCTAssertEqual(SpotMapRow.spotX(land, 0), CGFloat(land.spots[0].x), accuracy: 0.0001, land.id)
        }
    }

    func testDotsSpreadOutWhenAPlaceHasNoSpots() {
        let empty = Landscape(id: "e")
        XCTAssertEqual(SpotMapRow.spotX(empty, 0), 0.125, accuracy: 0.0001)
        XCTAssertEqual(SpotMapRow.spotX(empty, 3), 0.875, accuracy: 0.0001)
    }

    func testLoadAndSave() {
        let (defaults, cleanUp) = scratchDefaults("loadSave")
        defer { cleanUp() }
        XCTAssertEqual(AnimalAlbum.load(from: defaults, landscapes: lands), [:])
        AnimalAlbum.save(["choco": [3, 0, 0, 7], "old-place": [1]], to: defaults)
        XCTAssertEqual(AnimalAlbum.load(from: defaults, landscapes: lands), ["choco": [0, 3]])
        // Something else under the same name is read as an empty album, never a crash.
        defaults.set("not an album", forKey: AnimalAlbum.spotsKey)
        XCTAssertEqual(AnimalAlbum.load(from: defaults, landscapes: lands), [:])
    }

    @MainActor func testTheModelKeepsSpotsAcrossDaysAndLaunches() throws {
        try XCTSkipIf(AnimalLibrary.landscapes.count < 2, "the landscape list is not in this bundle")
        let first = AnimalLibrary.landscapes[0].id, second = AnimalLibrary.landscapes[1].id
        let (defaults, cleanUp) = scratchDefaults("model")
        defer { cleanUp() }
        let model = AppModel(defaults: defaults)
        XCTAssertEqual(model.albumSpots, [:])
        model.noteSpots([2], landscape: first)
        model.noteSpots([2, 0], landscape: first)
        model.noteSpots([], landscape: first)          // the next day starts empty: nothing is taken away
        model.noteSpots([1], landscape: second)
        model.noteSpots([3], landscape: "not-a-place")
        XCTAssertEqual(model.albumSpots, [first: [0, 2], second: [1]])
        // Still there the next time the app opens, beside the animals met.
        model.markSeen([Animal(id: "koala-nsw")])
        let again = AppModel(defaults: defaults)
        XCTAssertEqual(again.albumSpots, [first: [0, 2], second: [1]])
        XCTAssertEqual(again.seenAnimals, ["koala-nsw"])
    }
}
