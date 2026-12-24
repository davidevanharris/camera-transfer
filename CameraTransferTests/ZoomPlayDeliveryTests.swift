import XCTest
import UIKit
@testable import CameraTransfer

/// Keep or Reject pressed again while the previous fly-off still runs: `play` is called from SwiftUI's view
/// update, and the decision of the fly-off it ends must reach the review after that update, not during it.
@MainActor
final class ZoomPlayDeliveryTests: XCTestCase {
    func testASecondPressDuringAFlyOffPassesTheFirstDecisionOnAfterTheUpdateInOrder() async throws {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 300, height: 400))
        let container = ZoomableImageView.ZoomContainerView(frame: window.bounds)
        window.addSubview(container)
        window.isHidden = false
        defer { window.isHidden = true }
        var delivered: [ZoomSwipe] = []
        let coordinator = ZoomableImageView.Coordinator()
        coordinator.container = container
        coordinator.parent = ZoomableImageView(image: nil, scale: nil, centre: .zero, revision: 0,
                                               onSwipe: { delivered.append($0) })
        try XCTSkipIf(UIAccessibility.isReduceMotionEnabled, "the fly-off is a cross-fade with Reduce Motion")

        coordinator.play(CullSwipeRequest(kind: .keep))     // fly-off running
        XCTAssertEqual(delivered, [], "a fly-off reports when it ends")
        coordinator.play(CullSwipeRequest(kind: .reject))   // ends the first one at once
        XCTAssertEqual(delivered, [], "the first decision is passed on during the view update")

        // Waits for the main loop, not a set time: nothing here depends on how fast the Mac is.
        for _ in 0..<1_500 where delivered.isEmpty { try await Task.sleep(nanoseconds: 10_000_000) }
        XCTAssertEqual(delivered.first, .up, "the first decision arrives on a later turn of the main loop")
        for _ in 0..<1_500 where delivered.count < 2 { try await Task.sleep(nanoseconds: 10_000_000) }
        XCTAssertEqual(delivered, [.up, .down], "then the second, in order")
    }
}
