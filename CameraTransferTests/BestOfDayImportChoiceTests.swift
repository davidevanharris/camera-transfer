import XCTest
@testable import CameraTransfer

/// "An Import" (BestOfDayImportChoice.swift): the scope and row words for one of the app's import sessions.
/// Synthetic identifiers and dates only.
final class BestOfDayImportChoiceTests: XCTestCase {
    private let first = CullPhotosLibrary.ImportSession(day: Date(timeIntervalSince1970: 1_765_500_000), identifiers: ["a", "b", "c"])
    private let second = CullPhotosLibrary.ImportSession(day: Date(timeIntervalSince1970: 1_765_000_000), identifiers: ["d"])

    private func identifiers(_ scope: CullPhotosScope?) -> [String]? {
        if case .assets(let ids, _)? = scope { return ids }
        return nil
    }

    func testNoSessionsGivesNoScope() {
        XCTAssertNil(BestOfDayImportChoice.scope([], index: 0))
        XCTAssertNil(BestOfDayImportChoice.scope([], index: 3))
    }

    func testTheChosenSessionsPhotosAreTheScope() {
        XCTAssertEqual(identifiers(BestOfDayImportChoice.scope([first, second], index: 0)), ["a", "b", "c"])
        XCTAssertEqual(identifiers(BestOfDayImportChoice.scope([first, second], index: 1)), ["d"])
    }

    func testAnIndexPastEitherEndIsClamped() {
        XCTAssertEqual(identifiers(BestOfDayImportChoice.scope([first, second], index: 5)), ["d"])
        XCTAssertEqual(identifiers(BestOfDayImportChoice.scope([first, second], index: -1)), ["a", "b", "c"])
    }

    func testTheTitleAndRowNameTheDayAndCount() {
        let day = first.day.formatted(date: .abbreviated, time: .omitted)
        XCTAssertEqual(BestOfDayImportChoice.scope([first], index: 0)?.title, "Imported \(day)")
        XCTAssertEqual(BestOfDayImportChoice.label(first), "\(day) · 3 photos")
    }
}
