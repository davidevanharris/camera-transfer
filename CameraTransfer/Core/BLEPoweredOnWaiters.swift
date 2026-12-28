import Foundation

/// Callers waiting for Bluetooth to power on (Ricoh and DJI). Each waiter owns its own timeout: one caller's
/// timer ending fails only that caller, never another that started later and still has time left. Every
/// continuation is resumed exactly once: by power-on, by a Bluetooth failure, or by its own timeout.
@MainActor
final class BLEPoweredOnWaiters {
    private var waiters: [Int: CheckedContinuation<Void, Error>] = [:]
    private var nextToken = 0

    var count: Int { waiters.count }

    func makeToken() -> Int {
        nextToken += 1
        return nextToken
    }

    func add(_ continuation: CheckedContinuation<Void, Error>, token: Int) {
        if let displaced = waiters.updateValue(continuation, forKey: token) {
            displaced.resume(throwing: CancellationError())
        }
    }

    /// Fails only the waiter with this token, if it is still waiting. Returns true if it was.
    @discardableResult
    func timeOut(_ token: Int, with error: Error) -> Bool {
        guard let waiter = waiters.removeValue(forKey: token) else { return false }
        waiter.resume(throwing: error)
        return true
    }

    func resumeAll() {
        let all = waiters
        waiters = [:]
        all.values.forEach { $0.resume() }
    }

    func failAll(_ error: Error) {
        let all = waiters
        waiters = [:]
        all.values.forEach { $0.resume(throwing: error) }
    }
}
