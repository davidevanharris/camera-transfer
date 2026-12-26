import XCTest
@testable import CameraTransfer

@MainActor
final class KeepAwakeTests: XCTestCase {
    func testScreenStaysOnWhileAnyReasonIsActive() {
        var calls: [Bool] = []
        let original = KeepAwake.apply
        KeepAwake.apply = { calls.append($0) }
        defer {
            for reason in KeepAwake.Reason.allCases { KeepAwake.end(reason) }
            KeepAwake.apply = original
        }
        for reason in KeepAwake.Reason.allCases { KeepAwake.end(reason) }
        calls = []

        KeepAwake.begin(.cardImport)
        KeepAwake.begin(.wirelessDownload)
        KeepAwake.begin(.cardImport)
        XCTAssertEqual(calls, [true], "switched on once")
        XCTAssertTrue(KeepAwake.isKeepingAwake)

        KeepAwake.end(.cardImport)
        XCTAssertEqual(calls, [true], "still on: a download is running")
        KeepAwake.end(.wirelessDownload)
        XCTAssertEqual(calls, [true, false], "off when nothing is running")
        KeepAwake.end(.wirelessDownload)
        XCTAssertEqual(calls, [true, false], "ending twice changes nothing")
        XCTAssertFalse(KeepAwake.isKeepingAwake)
    }
}

@MainActor
final class KeepAwakeHoldTests: XCTestCase {
    /// Cull's analysis or the format check ending must never let the screen lock while an import runs.
    func testAScreenThatStopsHoldingNeverLetsTheScreenLockDuringAnImport() {
        var calls: [Bool] = []
        let original = KeepAwake.apply
        KeepAwake.apply = { calls.append($0) }
        defer {
            for reason in KeepAwake.Reason.allCases { KeepAwake.end(reason) }
            KeepAwake.release("cull")
            KeepAwake.release("check")
            KeepAwake.apply = original
        }
        for reason in KeepAwake.Reason.allCases { KeepAwake.end(reason) }
        calls = []

        KeepAwake.begin(.cardImport)
        KeepAwake.hold("cull")
        KeepAwake.release("cull")
        XCTAssertEqual(calls, [true], "the import still keeps the screen on")
        XCTAssertTrue(KeepAwake.isKeepingAwake)

        KeepAwake.hold("check")
        KeepAwake.end(.cardImport)
        XCTAssertEqual(calls, [true], "the check still keeps the screen on")
        KeepAwake.release("check")
        XCTAssertEqual(calls, [true, false])
        KeepAwake.release("check")
        XCTAssertEqual(calls, [true, false], "releasing twice changes nothing")
    }
}
