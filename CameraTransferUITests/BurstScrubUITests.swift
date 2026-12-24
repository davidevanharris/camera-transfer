import XCTest

/// Burst Review scrubs like a Live Photo: a sideways drag on the photo or on the filmstrip changes the
/// frame at once, and press and hold plays the burst, then returns. Generated sample data.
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

    func testDraggingTheFilmstripMovesThroughFrames() {
        ready()
        // The strip is one adjustable element ("Frames"); the frame under its centre is the one shown.
        let strip = app.descendants(matching: .any)["Frames"].firstMatch
        XCTAssertTrue(strip.waitForExistence(timeout: 5), "the filmstrip is shown")
        let right = strip.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.5))
        let left = strip.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.5))
        right.press(forDuration: 0.05, thenDragTo: left, withVelocity: .slow, thenHoldForDuration: 0.3)
        pause(1.5)
        attach("strip dragged left")
        XCTAssertEqual(frameName(), "IMG_4004", "dragged past every frame of the first burst: the last one")
        left.press(forDuration: 0.05, thenDragTo: right, withVelocity: .slow, thenHoldForDuration: 0.3)
        pause(1.5)
        XCTAssertEqual(frameName(), "IMG_4000", "back to the first frame")
    }

    /// A drag to the right that starts well inside the photo (not at the screen edge) moves back through the
    /// frames and never leaves Burst Review (iOS 26's back-by-dragging-anywhere must not take it).
    func testDraggingRightOnThePhotoStaysInTheReview() {
        ready()
        let area = photo()
        let middle = area.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        // Forward first, so there are frames to go back to.
        area.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5))
            .press(forDuration: 0.05, thenDragTo: middle, withVelocity: .slow, thenHoldForDuration: 0.3)
        pause(0.8)
        let forward = frameName()
        for start in [0.5, 0.35] {
            area.coordinate(withNormalizedOffset: CGVector(dx: start, dy: 0.5))
                .press(forDuration: 0.05, thenDragTo: area.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5)),
                       withVelocity: .slow, thenHoldForDuration: 0.3)
            pause(1)
            XCTAssertTrue(app.descendants(matching: .any)["Frames"].firstMatch.exists,
                          "still in Burst Review after a right drag from \(start) of the photo")
            XCTAssertTrue(photo().exists, "the photo is still shown")
        }
        attach("after right drags from mid-photo")
        XCTAssertNotEqual(frameName(), forward, "the right drags moved back through the frames")
    }

    /// The back swipe from the very edge of the screen still goes back to the bursts.
    func testDragFromTheScreenEdgeStillGoesBack() throws {
        // On an iPad Burst Review sits beside the list: there is nothing to go back to.
        try XCTSkipIf(UIDevice.current.userInterfaceIdiom == .pad, "no back swipe beside the list")
        ready()
        let window = app.windows.firstMatch
        let y = photo().frame.midY / window.frame.height
        window.coordinate(withNormalizedOffset: CGVector(dx: 0, dy: y)).withOffset(CGVector(dx: 2, dy: 0))
            .press(forDuration: 0.05, thenDragTo: window.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: y)),
                   withVelocity: .fast, thenHoldForDuration: 0)
        pause(1.5)
        XCTAssertFalse(app.descendants(matching: .any)["Frames"].firstMatch.exists, "back at the burst list")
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
