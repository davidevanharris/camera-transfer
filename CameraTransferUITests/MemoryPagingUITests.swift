import XCTest

/// Pages quickly through a 400-frame sample burst (generated images), then leaves the app and comes back.
/// Used to measure the app's memory from outside (the run prints MEMORYPAGING marks with times; a sampler
/// reads the app's footprint meanwhile). Asserts only that the review still works afterwards.
final class MemoryPagingUITests: XCTestCase {
    private func mark(_ text: String) {
        print("MEMORYPAGING \(Date().timeIntervalSince1970) \(text)")
    }

    private func pause(_ seconds: TimeInterval) {
        let idle = expectation(description: "idle")
        idle.isInverted = true
        wait(for: [idle], timeout: seconds)
    }

    func testPagingQuicklyThroughALongBurstThenLeavingTheApp() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-SampleScreen", "cull-review", "-SampleLongBurst", "400"]
        app.launch()
        let photo = app.otherElements.matching(NSPredicate(format: "label BEGINSWITH 'IMG_'")).firstMatch
        XCTAssertTrue(photo.waitForExistence(timeout: 90), "the big photo is shown")
        let strip = app.descendants(matching: .any)["Frames"].firstMatch
        XCTAssertTrue(strip.waitForExistence(timeout: 10))
        pause(3)
        mark("start")
        for _ in 0..<12 { strip.swipeLeft(velocity: .fast) }
        mark("flings done")
        for _ in 0..<30 { photo.swipeLeft() }
        mark("swipes done")
        for _ in 0..<12 { strip.swipeRight(velocity: .fast) }
        mark("flings back done")
        pause(5)
        mark("settled")
        XCUIDevice.shared.press(.home)
        mark("home")
        pause(10)
        mark("background")
        app.activate()
        XCTAssertTrue(photo.waitForExistence(timeout: 20), "the review is still there")
        pause(3)
        mark("back")
    }
}
