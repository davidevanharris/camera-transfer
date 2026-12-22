import XCTest
@testable import CameraTransfer

/// Swipe to A, on to B before A's full-size job starts (A's load is cancelled), back to A: the second
/// request must not join the cancelled load and show a good photo as "could not be loaded".
@MainActor
final class CullSharedLoadCancelTests: XCTestCase {
    /// The first request waits until `open()`, then ends in a cancellation if its task was cancelled
    /// (like a queued decode that is skipped). Every later request answers at once.
    private final class GatedSource: CullSource, @unchecked Sendable {
        let kind: CullSourceKind = .folder
        let title = "Gated"
        private let lock = NSLock()
        private var calls = 0
        private var opened = false
        private var waiter: CheckedContinuation<Void, Never>?

        var callCount: Int { lock.withLock { calls } }

        func open() {
            let waiting: CheckedContinuation<Void, Never>? = lock.withLock {
                opened = true
                defer { waiter = nil }
                return waiter
            }
            waiting?.resume()
        }

        func loadItems(progress: @escaping @Sendable (Int) -> Void) async throws -> [CullItem] { [] }

        func image(for item: CullItem, maxPixelSize: Int, purpose: CullImagePurpose) async throws -> CullLoadedImage {
            let call: Int = lock.withLock {
                calls += 1
                return calls
            }
            if call == 1 {
                await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                    let ready: Bool = lock.withLock {
                        if opened { return true }
                        waiter = continuation
                        return false
                    }
                    if ready { continuation.resume() }
                }
                try Task.checkCancellation()
            }
            return CullLoadedImage(image: CullTestSupport.cgImage())
        }

        var canDelete: Bool { false }
        func delete(_ items: [CullItem]) async -> CullDeleteOutcome { CullDeleteOutcome() }
        func close() {}
    }

    private func waitUntil(_ condition: () -> Bool) async throws {
        for _ in 0..<300 where !condition() {
            try await Task.sleep(nanoseconds: 10_000_000)
        }
    }

    func testGoingBackToAPhotoWhoseLoadWasJustCancelledShowsIt() async throws {
        let cache = CullImageCache()
        let photo = CullTestSupport.item("SHARED-\(UUID().uuidString)")
        let source = GatedSource()

        let first = Task { await cache.display(for: photo, source: source) }
        try await waitUntil { source.callCount == 1 }
        first.cancel()   // swiped on to B: every caller of A is gone, so A's load is cancelled
        try await Task.sleep(nanoseconds: 50_000_000)

        let back = Task { await cache.display(for: photo, source: source) }   // back to A
        try await Task.sleep(nanoseconds: 50_000_000)
        source.open()   // A's first job is reached and skipped as cancelled

        let firstResult = await first.value
        XCTAssertNil(firstResult, "the cancelled request shows nothing")
        let shown = await back.value
        XCTAssertNotNil(shown, "the photo is shown, not \"could not be loaded\"")
        XCTAssertNil(cache.failure(photo.id))
        cache.removeAll()
    }
}
