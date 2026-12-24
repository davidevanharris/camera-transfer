import XCTest
import SwiftUI
@testable import WeatherFrog

/// The pictures drawn in code for Language Animals (LanguagePics): the table reads cleanly, every word in every
/// bundled language file has a real picture, and nothing in a picture is text.
final class LanguagePicsTests: XCTestCase {
    func testEveryPictureReadsCleanly() {
        XCTAssertGreaterThanOrEqual(LanguagePics.pictures.count, 40)
        for (name, text) in LanguagePics.pictures {
            let pieces = text.split(separator: ";")
            let shapes = LanguagePics.parse(text)
            // Nothing is dropped as malformed, and the first shape is the coloured plate behind the picture.
            XCTAssertEqual(shapes.count, pieces.count, name)
            XCTAssertGreaterThanOrEqual(shapes.count, 3, name)
            XCTAssertEqual(shapes.first?.kind, .rect, name)
            XCTAssertEqual(shapes.first?.numbers, [0, 0, 100, 100, 0], name)
            XCTAssertNotNil(shapes.first?.fill, name)
            for (index, shape) in shapes.enumerated() {
                // Every shape shows: it is filled, or it has a line with a width.
                XCTAssertTrue(shape.fill != nil || (shape.stroke != nil && shape.lineWidth > 0), "\(name) shape \(index)")
                XCTAssertFalse(shape.path(scale: 1).isEmpty, "\(name) shape \(index)")
            }
            // The only kinds of shape are circles, ellipses, rectangles, lines and arcs: there is no way to write text.
            for piece in pieces {
                XCTAssertTrue(["c", "e", "r", "p", "a"].contains(String(piece.prefix(1))), "\(name): \(piece)")
                // Colours are names from the palette, or "-".
                for token in piece.split(separator: " ") where token.first?.isLetter == true && token.count > 1 {
                    XCTAssertNotNil(LanguagePics.palette[String(token)], "\(name): colour \(token)")
                }
            }
        }
    }

    func testWeatherSignsAreAllDrawn() {
        XCTAssertEqual(LanguagePics.weather, ["sun", "moon", "star", "cloud", "rain", "snow", "wind", "storm", "fog", "rainbow", "hot", "cold"])
        for name in LanguagePics.weather {
            XCTAssertEqual(LanguagePics.name(for: "wx:" + name), name)
            XCTAssertFalse(LanguagePics.shapes(name).isEmpty, name)
        }
        // "wx" names weather only; "pic" names any picture; anything else is no picture.
        XCTAssertNil(LanguagePics.name(for: "wx:leaf"))
        XCTAssertEqual(LanguagePics.name(for: "pic:leaf"), "leaf")
        XCTAssertNil(LanguagePics.name(for: "pic:volcano"))
        XCTAssertNil(LanguagePics.name(for: "leaf"))
        XCTAssertNil(LanguagePics.name(for: "pic:leaf:2"))
        XCTAssertTrue(LanguagePics.shapes("volcano").isEmpty)
    }

    func testAMalformedShapeIsLeftOutAndTheRestStay() {
        let shapes = LanguagePics.parse("c 50 50 20 sun - 0;c fifty 50 20 sun - 0;q 1 2 3;p 0 - ink 4 10,10;a 50 50 30 0 90 ink 4;;r 0 0 10 10 2 purple - 0")
        XCTAssertEqual(shapes.map(\.kind), [.circle, .arc, .rect])
        XCTAssertEqual(shapes[0].fill, 0xF7B500)
        XCTAssertNil(shapes[0].stroke)
        XCTAssertEqual(shapes[1].numbers, [50, 50, 30, 0, 90])
    }

    /// Every word in every language file in the app has a picture that is drawn or bundled: none falls back to a letter.
    func testEveryBundledWordHasAPicture() {
        XCTAssertFalse(LanguageLibrary.packs.isEmpty)
        for pack in LanguageLibrary.packs {
            for word in pack.words {
                XCTAssertTrue(LanguagePack.hasPicture(word), "\(pack.code) \(word.id): \(word.icon)")
                switch LanguageIcon.parse(word.icon) {
                case .pic(let name):
                    XCTAssertFalse(LanguagePics.shapes(name).isEmpty, "\(pack.code) \(word.id)")
                case .animal(let id, let cell):
                    XCTAssertNotNil(SpriteStore.image(id: id, cell: cell), "\(pack.code) \(word.id)")
                case .land(let id):
                    XCTAssertNotNil(SpriteStore.landscapeImage(id: id), "\(pack.code) \(word.id)")
                case .swatch, .dots:
                    break
                case .symbol, .letter:
                    XCTFail("\(pack.code) \(word.id): \(word.icon)")
                }
            }
            // The two words that used to share the sun and the moon now have pictures of their own.
            XCTAssertEqual(Set(pack.words.map(\.icon)).count, pack.words.count, pack.code)
        }
    }
}
