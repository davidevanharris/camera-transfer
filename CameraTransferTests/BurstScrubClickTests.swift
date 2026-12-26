import XCTest
@testable import CameraTransfer

final class BurstScrubClickTests: XCTestCase {
    func testOnlyPadsClick() {
        XCTAssertFalse(BurstScrubClick.shouldPlay(isPad: false, secondsSinceLastClick: nil))
        XCTAssertFalse(BurstScrubClick.shouldPlay(isPad: false, secondsSinceLastClick: 10))
        XCTAssertTrue(BurstScrubClick.shouldPlay(isPad: true, secondsSinceLastClick: nil))
    }

    func testAFastScrubDoesNotBuzz() {
        XCTAssertFalse(BurstScrubClick.shouldPlay(isPad: true, secondsSinceLastClick: 0.01))
        XCTAssertTrue(BurstScrubClick.shouldPlay(isPad: true, secondsSinceLastClick: BurstScrubClick.minimumGap))
        XCTAssertTrue(BurstScrubClick.shouldPlay(isPad: true, secondsSinceLastClick: 0.2))
    }
}
