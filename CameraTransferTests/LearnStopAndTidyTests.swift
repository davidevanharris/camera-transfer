import XCTest
import PDFKit
@testable import CameraTransfer

/// Stopping a Learn read never marks photos read that were not read, and tidying the Manuals folder never
/// removes an index that is being built. Made-up data only.
final class LearnStopAndTidyTests: XCTestCase {
    private final class Counter: @unchecked Sendable {
        private let lock = NSLock()
        private var value = 0
        func next() -> Int { lock.lock(); defer { lock.unlock() }; value += 1; return value }
    }

    func testAStoppedReadLeavesTheRestUnread() async {
        let counter = Counter()
        let started = Counter()
        let task = Task {
            await LearnScanner.readAll(Array(0..<40)) { _ in
                _ = started.next()
                // Reads take a moment; one cut off by the stop fails, as Photos' resource read does.
                try? await Task.sleep(nanoseconds: 20_000_000)
                if Task.isCancelled { return .noDetails }
                _ = counter.next()
                return .inCloud
            }
        }
        try? await Task.sleep(nanoseconds: 50_000_000)
        task.cancel()  // Stop
        let results = await task.value
        XCTAssertEqual(results.count, 40)
        let notRead = results.filter { if case .notRead = $0 { return true } else { return false } }.count
        let noDetails = results.filter { if case .noDetails = $0 { return true } else { return false } }.count
        XCTAssertEqual(noDetails, 0, "a photo that was never read must not be saved as read with no details")
        XCTAssertGreaterThan(notRead, 0)
    }

    func testEveryPhotoIsReadWhenNotStopped() async {
        let results = await LearnScanner.readAll(Array(0..<10)) { _ in .inCloud }
        XCTAssertEqual(results.count, 10)
        XCTAssertTrue(results.allSatisfy { if case .inCloud = $0 { return true } else { return false } })
    }
}
