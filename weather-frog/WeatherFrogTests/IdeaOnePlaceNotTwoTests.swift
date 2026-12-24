import XCTest
@testable import WeatherFrog

/// One place, not two: the animals' home is a plain sentence (no map pin), and the picture has one small caption.
final class IdeaOnePlaceNotTwoTests: XCTestCase {
    func testHomeSentenceIsAPlainSentence() {
        XCTAssertEqual(AnimalHomeWording.homeSentence(place: "Chocó-Andean cloud forest of northwestern Ecuador"),
                       "They live in the Chocó-Andean cloud forest of northwestern Ecuador.")
        XCTAssertEqual(AnimalHomeWording.homeSentence(place: "eucalypt forest of eastern Australia"),
                       "They live in the eucalypt forest of eastern Australia.")
        XCTAssertEqual(AnimalHomeWording.homeSentence(place: "Atlantic Forest of Brazil"),
                       "They live in the Atlantic Forest of Brazil.")
        XCTAssertEqual(AnimalHomeWording.homeSentence(place: "coastal ponds and marshes of the San Francisco Peninsula"),
                       "They live in the coastal ponds and marshes of the San Francisco Peninsula.")
    }

    func testHomeSentenceForIslandsAndNames() {
        // A forest that is on an island is still "in the forest".
        XCTAssertEqual(AnimalHomeWording.homeSentence(place: "red mangrove forest on a small Caribbean island of Panama"),
                       "They live in the red mangrove forest on a small Caribbean island of Panama.")
        XCTAssertEqual(AnimalHomeWording.homeSentence(place: "a small grassy island off southern Brazil"),
                       "They live on a small grassy island off southern Brazil.")
        XCTAssertEqual(AnimalHomeWording.homeSentence(place: "a tiny rocky islet off Antigua in the Caribbean"),
                       "They live on a tiny rocky islet off Antigua in the Caribbean.")
        XCTAssertEqual(AnimalHomeWording.homeSentence(place: "Round Island, Mauritius"),
                       "They live on Round Island, Mauritius.")
    }

    func testHomeSentenceEdges() {
        // A place with a story of its own is "their home": the animals may not live there today.
        XCTAssertEqual(AnimalHomeWording.homeSentence(place: "ʻōhiʻa and koa forest of Hawaiʻi, where ʻalalā once lived"),
                       "Their home is the ʻōhiʻa and koa forest of Hawaiʻi, where ʻalalā once lived.")
        XCTAssertEqual(AnimalHomeWording.homeSentence(place: ""), "")
        XCTAssertEqual(AnimalHomeWording.homeSentence(place: "   "), "")
        XCTAssertEqual(AnimalHomeWording.homeSentence(place: " the tropical forest of Thailand. "),
                       "They live in the tropical forest of Thailand.")
    }

    func testEveryBundledLandscapeMakesOneSentence() {
        for land in AnimalLibrary.landscapes where !land.place.isEmpty {
            let line = AnimalHomeWording.homeSentence(place: land.place)
            XCTAssertTrue(line.hasPrefix("They live in ") || line.hasPrefix("They live on ") || line.hasPrefix("Their home is "), line)
            XCTAssertTrue(line.hasSuffix("."), line)
            XCTAssertFalse(line.hasSuffix(".."), line)
            XCTAssertFalse(line.contains(" the the ") || line.contains(" the a "), line)
        }
    }

    func testSceneCaptionIsOneLine() {
        XCTAssertEqual(AnimalHomeWording.sceneCaption(title: "Cloud forest, Ecuador", found: 0, spots: 4),
                       "Animals from Cloud forest, Ecuador · Secret spots 0 of 4")
        XCTAssertEqual(AnimalHomeWording.sceneCaption(title: "Cloud forest, Ecuador", found: 3, spots: 4),
                       "Animals from Cloud forest, Ecuador · Secret spots 3 of 4")
        // No spots in the picture: nothing about spots.
        XCTAssertEqual(AnimalHomeWording.sceneCaption(title: "Gum tree forest, Australia", found: 0, spots: 0),
                       "Animals from Gum tree forest, Australia")
        // Never more found than there are.
        XCTAssertEqual(AnimalHomeWording.sceneCaption(title: "X", found: 9, spots: 4), "Animals from X · Secret spots 4 of 4")
        XCTAssertEqual(AnimalHomeWording.sceneCaption(title: "X", found: -1, spots: 4), "Animals from X · Secret spots 0 of 4")
    }

    func testVoiceOverKeepsTheFullWords() {
        XCTAssertEqual(AnimalHomeWording.sceneCaptionSpoken(title: "Cloud forest, Ecuador", found: 1, spots: 4),
                       "Today's animals come from Cloud forest, Ecuador. Secret spots found: 1 of 4.")
        XCTAssertEqual(AnimalHomeWording.sceneCaptionSpoken(title: "Cloud forest, Ecuador", found: 0, spots: 0),
                       "Today's animals come from Cloud forest, Ecuador.")
        // The scene's own summary is unchanged.
        XCTAssertEqual(LandscapeView.summary(landscape: Landscape(id: "l", title: "Cloud forest, Ecuador"), animals: []),
                       "Today's animals come from Cloud forest, Ecuador. No animals right now.")
    }
}
