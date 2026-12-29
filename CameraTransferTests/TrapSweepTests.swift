import XCTest
@testable import CameraTransfer

/// Swift runtime traps found in the December sweep: each test feeds a value that stopped the app before its fix.
/// Synthetic values only.
final class TrapSweepTests: XCTestCase {

    /// Capture seconds decoded from a saved library index can be anything; `lhs - rhs` past Int64 stopped the app.
    func testTimesAgreeWithExtremeSecondsDoesNotTrap() {
        XCTAssertFalse(ContentIdentity.timesAgree(Int64.min, 1))
        XCTAssertFalse(ContentIdentity.timesAgree(Int64.max, -1))
        XCTAssertFalse(ContentIdentity.timesAgree(Int64.min, 0))
        // Ordinary times are unchanged.
        XCTAssertTrue(ContentIdentity.timesAgree(1_700_000_000, 1_700_000_001))
        XCTAssertTrue(ContentIdentity.timesAgree(1_700_000_000, 1_700_000_000 + 3 * 3600))
        XCTAssertFalse(ContentIdentity.timesAgree(1_700_000_000, 1_700_000_100))
    }

    /// A damaged Best Photos setting near Int.max made `Int(_:)` of its share stop the app.
    func testHugeSavedListLengthIsHeldInRange() throws {
        let json = Data("{\"listLength\": 9223372036854775807, \"peopleBalance\": \"balanced\"}".utf8)
        let settings = try JSONDecoder().decode(BestOfDaySettings.self, from: json)
        XCTAssertEqual(settings.listLength, 10_000)
        XCTAssertGreaterThanOrEqual(settings.maxVideos, 0)
        let negative = try JSONDecoder().decode(BestOfDaySettings.self, from: Data("{\"listLength\": -5}".utf8))
        XCTAssertEqual(negative.listLength, 0)
        let ordinary = try JSONDecoder().decode(BestOfDaySettings.self, from: Data("{\"listLength\": 50}".utf8))
        XCTAssertEqual(ordinary.listLength, 50)
    }

    /// A damaged video project's render size reached `Int(_:)` at export.
    func testDamagedProjectRenderSizeIsHeldInRange() throws {
        let json = Data("{\"renderWidth\": 9223372036854775807, \"renderHeight\": -3}".utf8)
        let settings = try JSONDecoder().decode(EditorProjectSettings.self, from: json)
        XCTAssertEqual(settings.renderWidth, 16_384)
        XCTAssertEqual(settings.renderHeight, 16)
        let ordinary = try JSONDecoder().decode(EditorProjectSettings.self, from: Data("{\"renderWidth\": 3840, \"renderHeight\": 2160}".utf8))
        XCTAssertEqual(ordinary.renderSize, CGSize(width: 3840, height: 2160))
    }

    /// A focus bracket shot number of Int.max (a damaged saved record) made `lastShot + 1` overflow.
    func testFocusBracketShotAtIntMaxDoesNotTrap() {
        let items: [(id: String, record: OMCaptureRecord?)] = [
            ("a", OMCaptureRecord(driveMode: [5, Int.max, 0x40, 0, 4, 0])),
            ("b", OMCaptureRecord(driveMode: [5, Int.max, 0x40, 0, 4, 0])),
            ("c", OMCaptureRecord(driveMode: [5, 1, 0x40, 0, 4, 0])),
            ("d", OMCaptureRecord(driveMode: [5, 2, 0x40, 0, 4, 0]))
        ]
        XCTAssertEqual(OMCameraStack.runs(items).map(\.sources), [["c", "d"]])
    }

    /// A damaged month key in a saved Library Tools manifest made `year + 1` overflow.
    func testDamagedMonthKeyIsRefused() {
        XCTAssertNil(LTShardKey.parse("9223372036854775807-12"))
        XCTAssertNil(LTShardKey.startOfNextMonth(after: "9223372036854775807-12"))
        XCTAssertNotNil(LTShardKey.startOfNextMonth(after: "2024-12"))
    }
}
