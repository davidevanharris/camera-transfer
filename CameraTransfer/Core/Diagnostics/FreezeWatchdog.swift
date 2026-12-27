import Foundation

// MARK: - Freeze watchdog

/// Notices when the screen stops responding: a background thread asks the main thread to answer once a
/// second. Four unanswered seconds in a row while the app is on screen mark the marker as frozen (so a
/// freeze that iOS ends is told apart at the next launch); the answer clears it and logs how long it took.
/// Every 30 s it also refreshes the marker's memory figures.
final class FreezeWatchdog: @unchecked Sendable {
    static let shared = FreezeWatchdog()
    static let frozenAfterTicks = 4
    static let refreshEveryTicks = 30

    private let lock = NSLock()
    private var started = false
    private var waiting = false
    private var missed = 0
    private var frozenAt: Date?
    private var ticks = 0
    private var onScreen = true
    /// Called on the main thread when the app responds again after a freeze, with its length in seconds.
    var onRecovered: (@Sendable (Int) -> Void)?
    /// Called on the watchdog thread every `refreshEveryTicks` seconds.
    var onRefresh: (@Sendable () -> Void)?

    func setOnScreen(_ value: Bool) {
        lock.lock(); onScreen = value; missed = 0; lock.unlock()
    }

    func start() {
        lock.lock()
        guard !started else { lock.unlock(); return }
        started = true
        lock.unlock()
        let thread = Thread { [weak self] in
            while true {
                Thread.sleep(forTimeInterval: 1)
                guard let self else { return }
                self.tick()
            }
        }
        thread.name = "Freeze watchdog"
        thread.qualityOfService = .utility
        thread.start()
    }

    /// Pure decision: freeze when `missed` reaches the threshold while on screen.
    static func isFrozen(missedTicks: Int, onScreen: Bool) -> Bool {
        onScreen && missedTicks >= frozenAfterTicks
    }

    private func tick() {
        lock.lock()
        ticks += 1
        let refresh = ticks % Self.refreshEveryTicks == 0
        var markFrozen = false
        if waiting {
            missed += 1
            if Self.isFrozen(missedTicks: missed, onScreen: onScreen), frozenAt == nil {
                frozenAt = Date().addingTimeInterval(-Double(missed))
                markFrozen = true
            }
        } else {
            waiting = true
            missed = 0
            DispatchQueue.main.async { [weak self] in self?.answered() }
        }
        let frozenStart = frozenAt
        lock.unlock()
        if markFrozen, let frozenStart {
            LastRunMarkerStore.shared.update { $0.frozenSince = frozenStart; $0.updatedAt = Date() }
        }
        if refresh { onRefresh?() }
    }

    private func answered() {
        lock.lock()
        waiting = false
        missed = 0
        let start = frozenAt
        frozenAt = nil
        lock.unlock()
        if let start {
            LastRunMarkerStore.shared.update { $0.frozenSince = nil; $0.updatedAt = Date() }
            onRecovered?(max(1, Int(Date().timeIntervalSince(start).rounded())))
        }
    }
}
