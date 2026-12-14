import XCTest
import UIKit

// Swipes in the one-handed cull review (sample bursts, generated images): left/right change the
// frame, up keeps, down rejects, a short slow drag does nothing. Findings print as "DEEPSWIPE|" lines.
final class CullSwipeUITests: XCTestCase {
    private func viewer(_ app: XCUIApplication) -> XCUIElement? {
        let candidates = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'IMG_'")).allElementsBoundByIndex
        return candidates.filter { $0.exists && $0.frame.height > 150 }.max { $0.frame.height < $1.frame.height }
    }

    private func frameName(_ element: XCUIElement) -> String {
        String(element.label.split(separator: ",").first ?? "")
    }

    /// Filmstrip cells are labelled "IMG_4001, keep" (and "reject", "undecided").
    private func count(_ app: XCUIApplication, _ decision: String) -> Int {
        app.descendants(matching: .any).matching(NSPredicate(format: "label ENDSWITH %@", ", \(decision)")).count
    }

    func testSwipesPageKeepAndReject() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-SampleScreen", "cull-review", "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryXL"]
        app.launch()
        var found: XCUIElement?
        let deadline = Date().addingTimeInterval(40)
        while found == nil && Date() < deadline {
            found = viewer(app)
            if found == nil { Thread.sleep(forTimeInterval: 1) }
        }
        let photo = try XCTUnwrap(found, "no photo in the review")
        Thread.sleep(forTimeInterval: 3)
        let first = frameName(photo)

        photo.swipeLeft()
        Thread.sleep(forTimeInterval: 1.5)
        let afterLeft = viewer(app).map(frameName) ?? ""
        print("DEEPSWIPE|left|\(first) -> \(afterLeft)")
        XCTAssertNotEqual(afterLeft, first, "swipe left shows the next frame")

        viewer(app)?.swipeRight()
        Thread.sleep(forTimeInterval: 1.5)
        let afterRight = viewer(app).map(frameName) ?? ""
        print("DEEPSWIPE|right|\(afterLeft) -> \(afterRight)")
        XCTAssertEqual(afterRight, first, "swipe right goes back")

        // A short, slow drag springs back and decides nothing.
        let keptBefore = count(app, "keep"), rejectedBefore = count(app, "reject")
        if let current = viewer(app) {
            let start = current.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            start.press(forDuration: 0.2, thenDragTo: current.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.42)),
                        withVelocity: .slow, thenHoldForDuration: 0.2)
        }
        Thread.sleep(forTimeInterval: 1.5)
        XCTAssertEqual(count(app, "keep"), keptBefore, "a short drag must not keep")
        XCTAssertEqual(count(app, "reject"), rejectedBefore, "a short drag must not reject")
        XCTAssertEqual(viewer(app).map(frameName), first, "a short drag stays on the frame")

        viewer(app)?.swipeUp()
        Thread.sleep(forTimeInterval: 1.5)
        let kept = count(app, "keep")
        print("DEEPSWIPE|up|kept \(keptBefore) -> \(kept)")
        XCTAssertEqual(kept, keptBefore + 1, "swipe up keeps the frame")

        let rejectedNow = count(app, "reject")
        viewer(app)?.swipeDown()
        Thread.sleep(forTimeInterval: 1.5)
        let rejected = count(app, "reject")
        print("DEEPSWIPE|down|rejected \(rejectedNow) -> \(rejected)")
        XCTAssertEqual(rejected, rejectedNow + 1, "swipe down rejects the frame")

        // The Keep button plays the same animation and keeps.
        let keepButton = app.buttons["Keep"].firstMatch
        if keepButton.exists && keepButton.isHittable {
            let before = count(app, "keep")
            keepButton.tap()
            Thread.sleep(forTimeInterval: 1.5)
            print("DEEPSWIPE|button|kept \(before) -> \(count(app, "keep"))")
            XCTAssertEqual(count(app, "keep"), before + 1, "the Keep button keeps")
        }
        XCTAssertEqual(app.state, .runningForeground)
    }
}
