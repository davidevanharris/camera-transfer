import XCTest
@testable import CameraTransfer

/// The clip analyzer's deadline: a call that never answers cannot hang the analysis.
final class ClipDeadlineTests: XCTestCase {
    func testQuickWorkReturnsItsValue() async {
        let value = await ClipAnalyzer.withDeadline(seconds: 5) { () async -> Int? in 7 }
        XCTAssertEqual(value, 7)
    }

    func testWorkThatNeverAnswersGivesUpAtTheDeadline() async {
        let start = Date()
        let value = await ClipAnalyzer.withDeadline(seconds: 0.3) { () async -> Int? in
            // Ignores cancellation, like an AVFoundation call that never answers.
            await withCheckedContinuation { (_: CheckedContinuation<Void, Never>) in }
            return 1
        }
        XCTAssertNil(value)
        XCTAssertLessThan(Date().timeIntervalSince(start), 60, "gave up instead of waiting forever")
    }

    func testWorkThatHonoursCancellationIsCancelled() async {
        let value = await ClipAnalyzer.withDeadline(seconds: 0.2) { () async -> Bool? in
            try? await Task.sleep(nanoseconds: 10_000_000_000)
            return Task.isCancelled ? nil : true
        }
        XCTAssertNil(value)
    }
}
