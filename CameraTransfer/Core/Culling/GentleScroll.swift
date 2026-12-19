import Foundation

// Gentle while scrolling: while the results list is being scrolled or touched, analysis works one photo at a
// time and the results are not re-ranked, until about a second after the finger lifts and the list stops.
// The state machine is pure (time is passed in) and unit-tested; `GentleScroll.shared` is the one flag the
// list sets and the analysis reads (`AnalysisLoad.currentConcurrency`, `BestOfDayModel.watch`).

struct GentleScrollState: Equatable, Sendable {
    /// How long after the last scroll or touch the load stays low (the list may still be coasting).
    static let hold: TimeInterval = 1.0
    /// A scroll that never reported its end (a missed event) stops counting after this long.
    static let longestScroll: TimeInterval = 20

    private(set) var scrolling = false
    private(set) var lastActivity: Date?

    /// The list started (`active`) or stopped scrolling.
    mutating func scrollChanged(active: Bool, now: Date) {
        scrolling = active
        lastActivity = now
    }

    /// The list is still being dragged or touched.
    mutating func touched(now: Date) {
        lastActivity = now
    }

    func isGentle(now: Date) -> Bool {
        guard let lastActivity else { return false }
        let since = now.timeIntervalSince(lastActivity)
        if scrolling { return since < GentleScrollState.longestScroll }
        return since < GentleScrollState.hold
    }
}

/// The shared flag. Safe to use from any thread.
final class GentleScroll: @unchecked Sendable {
    static let shared = GentleScroll()

    private let lock = NSLock()
    private var state = GentleScrollState()
    private var touchThrottle = Throttle(interval: 0.25)

    func scrollChanged(active: Bool, now: Date = Date()) {
        lock.lock()
        state.scrollChanged(active: active, now: now)
        lock.unlock()
    }

    /// Called many times a second while a finger drags: only every quarter second counts.
    func touched(now: Date = Date()) {
        lock.lock()
        if touchThrottle.allow(now) { state.touched(now: now) }
        lock.unlock()
    }

    /// A finger is dragging the list (older systems with no scroll phase): starts at once, then every quarter second.
    func dragMoved(now: Date = Date()) {
        lock.lock()
        if !state.scrolling {
            state.scrollChanged(active: true, now: now)
        } else if touchThrottle.allow(now) {
            state.touched(now: now)
        }
        lock.unlock()
    }

    func isGentle(now: Date = Date()) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return state.isGentle(now: now)
    }

    func reset() {
        lock.lock()
        state = GentleScrollState()
        touchThrottle = Throttle(interval: 0.25)
        lock.unlock()
    }
}

/// Waits `interval` seconds between two re-rankings, counted in short slices. While the list is scrolled
/// the ranking is not due; the first slice after that finds it due.
struct RerankClock: Equatable, Sendable {
    /// Seconds per slice.
    static let slice: TimeInterval = 0.5

    private(set) var waited: TimeInterval = 0

    mutating func reset() { waited = 0 }

    /// Counts one slice; true when the wait is over and the list is not being scrolled.
    mutating func advance(by slice: TimeInterval = RerankClock.slice, interval: TimeInterval, gentle: Bool) -> Bool {
        waited += slice
        return waited >= interval && !gentle
    }
}
