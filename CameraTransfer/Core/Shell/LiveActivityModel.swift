import Foundation

// Pure parts of the import Live Activity: the generic progress model and the update throttle. No
// ActivityKit calls here, so every path is unit-tested. See LiveActivityController.swift.

/// Progress of one long job, as the Live Activity shows it. Any job can fill it in: an import, a Wi-Fi
/// download, culling analysis, a backup.
struct LiveActivityProgress: Equatable, Sendable {
    typealias RunState = ImportActivityAttributes.RunState

    var title: String
    var phase: String = ""
    var done: Int = 0
    var total: Int = 0
    /// 0...1 when the job measures progress another way (bytes); nil = use done/total.
    var fraction: Double?
    /// Estimated time left; nil = unknown.
    var secondsRemaining: TimeInterval?
    var state: RunState = .running

    func contentState(now: Date) -> ImportActivityAttributes.ContentState {
        var end: Date?
        if let secondsRemaining, secondsRemaining.isFinite, secondsRemaining > 0 {
            // Whole seconds, so an unchanged estimate does not look like a new update.
            end = now.addingTimeInterval(secondsRemaining.rounded(.up))
        }
        let clampedFraction: Double? = fraction.map { $0.isFinite ? min(1, max(0, $0)) : 0 }
        return ImportActivityAttributes.ContentState(title: title, phase: phase, done: max(0, done),
                                                     total: max(0, total), fraction: clampedFraction,
                                                     estimatedEnd: state == .running ? end : nil, state: state)
    }

    /// Equal for display purposes: the same text, state and progress to 0.1 %, and a time-left estimate
    /// within 5 seconds. Updates that differ only below that are not worth sending.
    func looksLike(_ other: LiveActivityProgress) -> Bool {
        guard title == other.title, phase == other.phase, done == other.done, total == other.total,
              state == other.state else { return false }
        switch (fraction, other.fraction) {
        case (nil, nil): break
        case let (a?, b?): if abs(a - b) >= 0.001 { return false }
        default: return false
        }
        switch (secondsRemaining, other.secondsRemaining) {
        case (nil, nil): return true
        case let (a?, b?): return abs(a - b) < 5
        default: return false
        }
    }
}

/// Decides when an update goes to the system. Live Activity updates cross to another process and
/// redraw the Lock Screen, so they are sent at most every `minInterval` seconds; a change of run state
/// (paused, needs you) goes at once; and a running activity is refreshed every `keepAliveInterval`
/// so its stale date moves on (it reads "Paused" if the app stops updating it, e.g. when iOS suspends
/// the app).
struct LiveActivityThrottle: Equatable, Sendable {
    enum Decision: Equatable, Sendable {
        case sendNow
        /// Keep it as pending; the next tick at or after this time sends it.
        case wait(until: Date)
        /// Nothing new to show.
        case skip
    }

    var minInterval: TimeInterval = 3
    var keepAliveInterval: TimeInterval = 30

    private(set) var lastSent: LiveActivityProgress?
    private(set) var lastSentAt: Date?

    init(minInterval: TimeInterval = 3, keepAliveInterval: TimeInterval = 30) {
        self.minInterval = minInterval
        self.keepAliveInterval = keepAliveInterval
    }

    func decide(_ progress: LiveActivityProgress, now: Date) -> Decision {
        guard let lastSent, let lastSentAt else { return .sendNow }
        if progress.state != lastSent.state { return .sendNow }
        let elapsed = now.timeIntervalSince(lastSentAt)
        if progress.looksLike(lastSent) {
            return elapsed >= keepAliveInterval && progress.state == .running ? .sendNow : .skip
        }
        if elapsed >= minInterval { return .sendNow }
        return .wait(until: lastSentAt.addingTimeInterval(minInterval))
    }

    mutating func didSend(_ progress: LiveActivityProgress, at now: Date) {
        lastSent = progress
        lastSentAt = now
    }

    mutating func reset() {
        lastSent = nil
        lastSentAt = nil
    }
}
