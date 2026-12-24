import XCTest

/// The filmstrip works like the scrubber in Photos, on a 150-frame sample burst: a fling glides through the
/// frames and the big photo follows, the strip comes to rest on a frame, a tap on a thumbnail shows it, and
/// a swipe on the big photo moves the strip with it. Generated sample data (`-SampleLongBurst`).
final class PhotoStripUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUpWithError() throws {
        try super.setUpWithError()
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = ["-SampleScreen", "cull-review", "-SampleLongBurst", "150"]
        app.launch()
    }

    private func photo() -> XCUIElement {
        app.otherElements.matching(NSPredicate(format: "label BEGINSWITH 'IMG_'")).firstMatch
    }

    private func strip() -> XCUIElement {
        app.descendants(matching: .any)["Frames"].firstMatch
    }

    /// "IMG_4012" for the photo shown.
    private func frameName() -> String {
        let element = photo()
        _ = element.waitForExistence(timeout: 5)
        return String(element.label.prefix(8))
    }

    /// The frame number at the strip's centre, from its spoken value ("Frame 13 of 150, …").
    private func stripFrame() -> Int? {
        guard let value = strip().value as? String, value.hasPrefix("Frame ") else { return nil }
        return Int(value.dropFirst(6).prefix { $0.isNumber })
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
        XCTAssertTrue(photo().waitForExistence(timeout: 60), "the big photo is shown")
        XCTAssertTrue(strip().waitForExistence(timeout: 10), "the filmstrip is shown")
        pause(3)
    }

    /// The photo shown and the strip's centre always name the same frame (IMG_4000 is frame 1).
    private func assertAgree(_ message: String) {
        guard let number = Int(frameName().dropFirst(4)), let frame = stripFrame() else {
            return XCTFail("could not read the frame: \(message)")
        }
        XCTAssertEqual(number - 4000 + 1, frame, message)
    }

    func testAFlingGlidesThroughTheBurstAndComesToRestOnAFrame() {
        ready()
        // The burst opens on its best pick (the first frame until analysis finds one).
        attach("long burst, opened")
        let start = stripFrame() ?? 0
        assertAgree("on opening")
        strip().swipeLeft(velocity: .fast)
        // Still gliding: the big photo follows the frames crossing the centre.
        attach("mid-scroll")
        pause(3)
        attach("settled")
        let settled = stripFrame() ?? 0
        XCTAssertGreaterThan(settled, start + 3, "a fling moves on several frames")
        assertAgree("after a fling")
        // A slow drag back moves back, and the photo agrees again.
        let strip = strip()
        strip.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.5))
            .press(forDuration: 0.05, thenDragTo: strip.coordinate(withNormalizedOffset: CGVector(dx: 0.6, dy: 0.5)),
                   withVelocity: .slow, thenHoldForDuration: 0.2)
        pause(1.5)
        XCTAssertLessThan(stripFrame() ?? .max, settled, "dragging right goes back")
        assertAgree("after dragging back")
    }

    func testATapOnAThumbnailShowsIt() {
        ready()
        let start = stripFrame() ?? 0
        // A slice to the right of the centre.
        strip().coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.5)).tap()
        pause(1.5)
        attach("after a tap on a thumbnail")
        XCTAssertGreaterThan(stripFrame() ?? 0, start, "the tapped frame is shown and centred")
        assertAgree("after a tap")
    }

    func testASwipeOnThePhotoMovesTheStrip() {
        ready()
        let start = stripFrame() ?? 0
        photo().swipeLeft()
        pause(1.5)
        attach("after a swipe on the photo")
        // A sideways drag on the photo scrubs through frames (as far as the drag goes).
        XCTAssertGreaterThan(stripFrame() ?? 0, start, "a later frame")
        assertAgree("after a swipe on the photo")
    }
}
