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
