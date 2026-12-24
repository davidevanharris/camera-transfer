import XCTest
@testable import CameraTransfer

/// The main thread never waits for slow work while the app leaves the screen (iOS ends an app whose main thread
/// is stuck then), and stuck Photos reads never pile up threads.
final class MainThreadHangTests: XCTestCase {
    /// A gate a background step waits at until the test opens it.
    private final class Gate: @unchecked Sendable {
        private let semaphore = DispatchSemaphore(value: 0)
        private let entered = DispatchSemaphore(value: 0)
        func wait() { entered.signal(); semaphore.wait() }
        /// Waits until the background step is at the gate.
        func waitUntilEntered(seconds: Double = 10) -> Bool { entered.wait(timeout: .now() + seconds) == .success }
        func open(_ count: Int = 1) { for _ in 0..<count { semaphore.signal() } }
        /// Opens by itself after `seconds`, so a test of code that would wait at it fails instead of hanging.
        func openLater(_ seconds: Double = 1.5) {
            DispatchQueue.global().asyncAfter(deadline: .now() + seconds) { [self] in open() }
        }
    }

    /// Runs `body` on the main thread and returns how long it took.
    @MainActor
    private func timed(_ body: () -> Void) -> TimeInterval {
        let start = Date()
        body()
        return Date().timeIntervalSince(start)
    }

    // MARK: Finding 1: species model load

    @MainActor
    func testSpeciesPassCallsDoNotWaitForAModelLoad() async throws {
        let gate = Gate()
        let identifier = SpeciesIdentifier(loadOverride: { _ in
            gate.wait()  // a model load that takes as long as the test wants
            return "test load"
        })
        let preparing = Task.detached { await identifier.prepareInBackground() }
        XCTAssertTrue(gate.waitUntilEntered(), "the load started")
        gate.openLater()
        // The load holds the model lock now. Everything the main thread calls returns at once.
        let seconds = timed {
            identifier.beginPass()
            _ = identifier.claim("frame-1")
            identifier.release("frame-1")
            _ = identifier.failure
            _ = identifier.computeUnits
            _ = identifier.loadSeconds
            _ = identifier.isLoaded
            identifier.handleEnteredBackground()
            identifier.endPass()
        }
        gate.open()
        let line = await preparing.value
        XCTAssertLessThan(seconds, 0.2, "the main thread waited \(seconds) s for the model load")
        XCTAssertEqual(line, "test load")
    }

}

private extension DispatchSemaphore {
    func signal(count: Int) { for _ in 0..<count { signal() } }
}
