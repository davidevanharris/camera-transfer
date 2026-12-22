import XCTest
@testable import CameraTransfer

/// Burst Review's filmstrip must show every frame of the burst with the current one in view, also after a
/// longer burst was scrolled far along (the strip used to keep that scroll position and look empty).
final class CullFilmstripRuleTests: XCTestCase {
    private func ids(_ count: Int, prefix: String) -> [CullContentID] {
        (0..<count).map { CullContentID(rawValue: "\(prefix)\($0)") }
    }

    func testADifferentBurstGetsANewStrip() {
        let long = ids(38, prefix: "a")
        let short = ids(6, prefix: "b")
        XCTAssertNotEqual(CullFilmstripRule.identity(frameIDs: long), CullFilmstripRule.identity(frameIDs: short))
    }

    func testFramesDroppedByARegroupGetANewStrip() {
        let before = ids(38, prefix: "a")
        let after = Array(before.prefix(6))
        XCTAssertNotEqual(CullFilmstripRule.identity(frameIDs: before), CullFilmstripRule.identity(frameIDs: after))
    }

    func testTheSameFramesKeepTheirStrip() {
        // Keep, Reject and analysis updates don't change the frames: the strip is not rebuilt for them.
        XCTAssertEqual(CullFilmstripRule.identity(frameIDs: ids(6, prefix: "b")), CullFilmstripRule.identity(frameIDs: ids(6, prefix: "b")))
    }

    func testTheStripOpensOnTheCurrentFrame() {
        let frames = ids(6, prefix: "b")
        XCTAssertEqual(CullFilmstripRule.scrollTarget(current: frames[4], frameIDs: frames), frames[4])
    }

    func testAFrameFromAnotherBurstFallsBackToTheFirst() {
        let frames = ids(6, prefix: "b")
        XCTAssertEqual(CullFilmstripRule.scrollTarget(current: CullContentID(rawValue: "a30"), frameIDs: frames), frames[0])
        XCTAssertEqual(CullFilmstripRule.scrollTarget(current: nil, frameIDs: frames), frames[0])
        XCTAssertNil(CullFilmstripRule.scrollTarget(current: nil, frameIDs: []))
    }
}
