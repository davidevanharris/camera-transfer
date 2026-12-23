import XCTest

/// Burst Review scrubs like a Live Photo: a sideways drag on the photo or along the filmstrip changes the
/// frame under the finger at once, and press and hold plays the burst, then returns. Generated sample data.
final class BurstScrubUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUpWithError() throws {
        try super.setUpWithError()
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = ["-SampleScreen", "cull-inspect"]
        app.launch()
    }

    /// The big photo: labelled with its frame's name ("IMG_4002, Suggested: ...").
    private func photo() -> XCUIElement {
        app.otherElements.matching(NSPredicate(format: "label BEGINSWITH 'IMG_'")).firstMatch
    }

    private func frameName() -> String {
        let element = photo()
        _ = element.waitForExistence(timeout: 5)
        return String(element.label.prefix(8))
    }

    private func attach(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func pause(_ seconds: TimeInterval) {
        let idle = expectation(description: "idle")
        idle.isInverted = true
        wait(for: [idle], timeout: seconds)
    }

    private func ready() {
        XCTAssertTrue(photo().waitForExistence(timeout: 30), "the big photo is shown")
        pause(3)
    }

    func testDragOnThePhotoScrubsThroughFrames() {
        ready()
        let before = frameName()
        attach("photo before drag")
        let area = photo()
        // From the right part of the photo to the left: later frames.
        let start = area.coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: 0.5))
        let end = area.coordinate(withNormalizedOffset: CGVector(dx: 0.15, dy: 0.5))
        start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.3)
        pause(0.5)
        attach("photo after drag")
        let after = frameName()
        XCTAssertNotEqual(before, after, "a drag on the photo moves to another frame")
        // And back the other way.
        end.press(forDuration: 0.05, thenDragTo: start, withVelocity: .slow, thenHoldForDuration: 0.3)
        pause(0.5)
        XCTAssertNotEqual(frameName(), after, "dragging back moves back")
    }

    func testDragAlongTheFilmstripPicksTheFrameUnderTheFinger() {
        ready()
        let cells = app.buttons.matching(NSPredicate(format: "label CONTAINS 'IMG_'"))
        XCTAssertGreaterThanOrEqual(cells.count, 5, "the filmstrip shows the burst's frames")
        let first = cells.element(boundBy: 0)
        let last = cells.element(boundBy: cells.count - 1)
        first.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            .press(forDuration: 0.05, thenDragTo: last.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)),
                   withVelocity: .slow, thenHoldForDuration: 0.3)
        pause(0.5)
        attach("strip dragged to the last frame")
        XCTAssertEqual(frameName(), "IMG_4004", "the last frame of the first burst")
        last.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            .press(forDuration: 0.05, thenDragTo: first.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)),
                   withVelocity: .slow, thenHoldForDuration: 0.3)
        pause(0.5)
        XCTAssertEqual(frameName(), "IMG_4000", "back to the first frame")
    }

    func testPressAndHoldPlaysAndReturns() {
        ready()
        let before = frameName()
        let centre = photo().coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        centre.press(forDuration: 2.5)
        pause(1)
        attach("after hold")
        XCTAssertEqual(frameName(), before, "letting go returns to the frame that was shown")
    }
}
