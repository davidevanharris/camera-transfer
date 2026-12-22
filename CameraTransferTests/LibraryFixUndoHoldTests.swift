import XCTest
@testable import CameraTransfer

/// Audit 2: a hold left by a banner that went away (the finger lifted after Undo removed it) must not
/// stop every later banner from timing out.
@MainActor
final class UndoHoldResetTests: XCTestCase {
    private func makeCenter(duration: TimeInterval) -> UndoCenter {
        let center = UndoCenter()
        center.announce = { _ in }
        center.duration = { duration }
        return center
    }

    func testStaleHoldAfterUndoDoesNotKeepTheNextBanner() async throws {
        let center = makeCenter(duration: 0.05)
        center.post("First") {}
        center.hold(true)          // finger down on the banner
        center.undoCurrent()       // Undo removes it; the finger-up never arrives
        XCTAssertFalse(center.isHeld)
        var committed = false
        center.post("Second", commit: { committed = true }) {}
        try await Task.sleep(nanoseconds: 400_000_000)
        XCTAssertTrue(committed, "the next banner times out")
        XCTAssertNil(center.current)
    }

    func testStaleHoldAfterDismissOrReplaceIsCleared() {
        let center = makeCenter(duration: 0)
        center.post("First") {}
        center.hold(true)
        center.dismiss()
        XCTAssertFalse(center.isHeld)
        center.post("Second") {}
        center.hold(true)
        center.post("Third") {}
        XCTAssertFalse(center.isHeld, "a new post starts with no hold")
        center.hold(true)
        center.withdraw(id: center.current!.id)
        XCTAssertFalse(center.isHeld)
    }

    func testLateReleaseNeverGoesNegative() async throws {
        let center = makeCenter(duration: 0.05)
        center.post("First") {}
        center.hold(true)
        center.undoCurrent()
        center.post("Second") {}
        center.hold(false)         // the old banner's late finger-up
        center.hold(true)          // a real hold on the new banner still holds
        XCTAssertTrue(center.isHeld)
        try await Task.sleep(nanoseconds: 300_000_000)
        XCTAssertNotNil(center.current)
        center.hold(false)
        try await Task.sleep(nanoseconds: 400_000_000)
        XCTAssertNil(center.current)
    }
}
