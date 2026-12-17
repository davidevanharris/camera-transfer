import XCTest
@testable import CameraTransfer

@MainActor
final class SheetGateTests: XCTestCase {
    private var clock = Date(timeIntervalSince1970: 1_000)

    private func gate() -> (SheetGate, () -> Void) {
        let gate = SheetGate(now: { [unowned self] in self.clock })
        var pending: [@MainActor () -> Void] = []
        gate.later = { pending.append($0) }
        return (gate, { let work = pending; pending = []; work.forEach { $0() } })
    }

    func testOpensAndCloses() {
        let (gate, _) = gate()
        gate.open()
        XCTAssertTrue(gate.isPresented)
        gate.contentAppeared()
        gate.close()
        XCTAssertFalse(gate.isPresented)
        gate.contentDisappeared()
        XCTAssertFalse(gate.isPresented)
    }

    func testATapWhileTheOldSheetIsLeavingOpensOnceItHasGone() {
        let (gate, _) = gate()
        gate.open()
        gate.contentAppeared()
        gate.close()
        // Still on screen (leaving): the tap must not be lost.
        gate.open()
        XCTAssertFalse(gate.isPresented)
        gate.contentDisappeared()
        XCTAssertTrue(gate.isPresented, "the sheet opens again as soon as the old one has gone")
    }

    func testADroppedRequestStartsOver() {
        let (gate, runLater) = gate()
        gate.open()
        // SwiftUI dropped it: the flag is true, nothing came on screen.
        clock += 2
        gate.open()
        XCTAssertFalse(gate.isPresented, "the stale flag is cleared first")
        runLater()
        XCTAssertTrue(gate.isPresented, "then the sheet is asked for again")
    }

    func testASecondTapWhileTheSheetIsOnItsWayDoesNothing() {
        let (gate, runLater) = gate()
        gate.open()
        clock += 0.2
        gate.open()
        XCTAssertTrue(gate.isPresented)
        runLater()
        XCTAssertTrue(gate.isPresented)
    }

    func testSwipedAwaySheetCanOpenAgain() {
        let (gate, _) = gate()
        gate.open()
        gate.contentAppeared()
        gate.isPresented = false   // swiped down: SwiftUI sets the binding
        gate.contentDisappeared()
        gate.open()
        XCTAssertTrue(gate.isPresented)
    }

    func testClosingCancelsAWaitingReopen() {
        let (gate, _) = gate()
        gate.open()
        gate.contentAppeared()
        gate.close()
        gate.open()
        gate.close()
        gate.contentDisappeared()
        XCTAssertFalse(gate.isPresented)
    }
}
