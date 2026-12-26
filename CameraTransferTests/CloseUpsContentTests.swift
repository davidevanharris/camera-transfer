import XCTest
@testable import CameraTransfer

/// What the open Close-ups row in Burst Review shows: never an empty or squeezed-away strip.
final class CloseUpsContentTests: XCTestCase {
    func testCloseUpsAlwaysShowSomething() {
        XCTAssertEqual(CloseUpsContent.decide(subjects: [false, true, false]), .crops)
        XCTAssertNil(CloseUpsContent.crops.line)
        XCTAssertEqual(CloseUpsContent.decide(subjects: [false, false, false]), .noSubject)
        XCTAssertEqual(CloseUpsContent.noSubject.line, "No subject found in this burst, so there are no close-ups.")
        XCTAssertEqual(CloseUpsContent.decide(subjects: [false, nil, false]), .waiting)
        XCTAssertNotNil(CloseUpsContent.waiting.line)
        XCTAssertEqual(CloseUpsContent.decide(subjects: []), .noSubject)
    }
}
