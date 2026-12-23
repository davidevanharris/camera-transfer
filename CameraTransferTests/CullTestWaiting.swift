import Foundation
import Observation
@testable import CameraTransfer

/// Waiting in Cull tests without the clock: for the session's own work to end, or for a state it publishes.
@MainActor
enum CullTestWaiting {
    /// Returns once `condition` holds, or once the session's reading and analysis have ended (whichever
    /// comes first; the test's assertions then say what is wrong). The condition is checked again only when
    /// an observed value it reads changes, never on a timer.
    static func until(_ model: CullSessionModel, _ condition: @escaping @MainActor () -> Bool) async {
        guard !condition() else { return }
        let first = OneShot()
        var watchers: [Task<Void, Never>] = []
        await withCheckedContinuation { continuation in
            first.set(continuation)
            watchers.append(Task { await observed(condition); first.fire() })
            // Not stoppable from here: it ends with the work (the test's tearDown closes the session).
            watchers.append(Task { await model.untilWorkEnds(); first.fire() })
        }
        for watcher in watchers { watcher.cancel() }
    }

    /// Returns once `condition` holds, re-checking it when a value it read changes; returns early when cancelled.
    static func observed(_ condition: @escaping @MainActor () -> Bool) async {
        while !condition(), !Task.isCancelled {
            let signal = OneShot()
            await withTaskCancellationHandler {
                await withCheckedContinuation { continuation in
                    signal.set(continuation)
                    withObservationTracking { _ = condition() } onChange: { signal.fire() }
                }
            } onCancel: {
                signal.fire()
            }
        }
    }

    /// A continuation resumed exactly once, by whichever comes first: a change or a cancellation.
    private final class OneShot: @unchecked Sendable {
        private let lock = NSLock()
        private var continuation: CheckedContinuation<Void, Never>?
        private var fired = false

        func set(_ continuation: CheckedContinuation<Void, Never>) {
            lock.lock()
            if fired {
                lock.unlock()
                continuation.resume()
            } else {
                self.continuation = continuation
                lock.unlock()
            }
        }

        func fire() {
            lock.lock()
            fired = true
            let pending = continuation
            continuation = nil
            lock.unlock()
            pending?.resume()
        }
    }
}
