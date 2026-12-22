import XCTest
@testable import CameraTransfer

/// Audit 10: Print Picks looks at the newest kept photos only (a list a phone can analyse), and Story's
/// sentence comparisons are remembered instead of asked of the embedding again.
final class LibraryFixMainThreadTests: XCTestCase {
    func testPrintPicksTakesTheNewest() {
        let items: [(String, Date?)] = [("old", Date(timeIntervalSince1970: 10)), ("none", nil),
                                        ("new", Date(timeIntervalSince1970: 30)), ("mid", Date(timeIntervalSince1970: 20))]
        XCTAssertEqual(PrintPicksModel.newest(items, limit: 2).map(\.0), ["new", "mid"])
        XCTAssertEqual(PrintPicksModel.newest(items, limit: 10).map(\.0), ["new", "mid", "old", "none"])
        XCTAssertEqual(PrintPicksModel.keptLimit, 300)
    }

    func testSimilarityIsSymmetricAndStable() {
        let analyzer = StoryNaturalLanguageAnalyzer()
        let a = "We walked down to the waterfall in the morning."
        let b = "The waterfall was loud and the water was cold."
        let first = analyzer.similarity(a, b)
        XCTAssertEqual(analyzer.similarity(b, a), first, "the same pair either way round")
        XCTAssertEqual(analyzer.similarity(a, b), first, "asked again: the same answer")
        XCTAssertTrue((0...1).contains(first))
    }
}
