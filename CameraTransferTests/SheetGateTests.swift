import XCTest
@testable import CameraTransfer

@MainActor
final class SheetGateTests: XCTestCase {
    private var presenting = false
    private var pending: [@MainActor () -> Void] = []

    private func makeGate() -> SheetGate {
        let gate = SheetGate()
        gate.isPresentingNow = { [unowned self] in self.presenting }
        gate.later = { [unowned self] in self.pending.append($0) }
        return gate
    }

    private func runLater() {
        let work = pending
        pending = []
        work.forEach { $0() }
    }

    func testOpensAndCloses() {
        let gate = makeGate()
        gate.open()
        XCTAssertTrue(gate.isPresented)
        presenting = true
        runLater()
        XCTAssertTrue(gate.isPresented)
        gate.close()
        XCTAssertFalse(gate.isPresented)
    }

    func testEveryRequestIsANewToken() {
        let gate = makeGate()
        gate.open()
        let first = gate.token
        gate.open()
        XCTAssertNotNil(gate.token)
        XCTAssertNotEqual(gate.token, first, "a tap on a stuck flag must still be a change")
    }

    func testADroppedRequestIsAskedAgain() {
        let gate = makeGate()
        gate.open()
        let first = gate.token
        presenting = false   // nothing came on screen
        runLater()
        XCTAssertNotNil(gate.token)
        XCTAssertNotEqual(gate.token, first, "asked again with a new token")
    }

    func testAShownSheetIsNotAskedAgain() {
        let gate = makeGate()
        gate.open()
        let first = gate.token
        presenting = true
        runLater()
        XCTAssertEqual(gate.token, first, "a sheet that is showing keeps its token (a new one would close and reopen it)")
    }

    func testGivesUpAfterTwoMoreTries() {
        let gate = makeGate()
        gate.open()
        presenting = false
        runLater()
        runLater()
        let last = gate.token
        runLater()
        runLater()
        XCTAssertEqual(gate.token, last, "no endless asking")
    }

    func testClosingStopsTheCheck() {
        let gate = makeGate()
        gate.open()
        gate.close()
        presenting = false
        runLater()
        XCTAssertFalse(gate.isPresented, "a closed sheet is not opened by the late check")
    }

    func testProbeWithoutAControllerSaysPresenting() {
        XCTAssertTrue(PresentationProbe.Box().isPresenting)
    }
}
