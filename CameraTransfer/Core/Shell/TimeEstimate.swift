import Foundation

/// A time-left estimate people can trust: "Estimating…" until the rate has settled, then one rounded
/// figure that does not jump around. Feed it progress as it comes (`add`), read `text`.
///
/// Adopting it (Import, Cull): keep one per job, call `add(done:total:at:)` with each progress report
/// (bytes or items), show `TimeEstimateText(estimate:)` or `estimate.text`.
struct TimeEstimate: Equatable, Sendable {
    /// Before this much time has passed, no figure is shown.
    var minimumElapsed: TimeInterval = 5
    /// Samples needed before a figure is shown.
    var minimumSamples = 4
    /// The projected finish may move at most this much (fraction of the time left) between the last
    /// samples for the rate to count as settled.
    var settleTolerance = 0.25
    /// Smoothing of the rate (0...1, higher follows changes faster).
    var smoothing = 0.3
    /// After this much time a figure is shown even if the rate has not settled (bursty progress, such
    /// as Photos taking items in batches, may never hold still enough): never "Estimating…" for ever.
    var maximumEstimating: TimeInterval = 30
    /// The rate is the progress over this many recent seconds, not between two reports: work that
    /// arrives in bursts (Photos taking a block every few seconds) otherwise reads as almost no
    /// speed between the bursts, and the figure runs to thousands of hours.
    var rateWindow: TimeInterval = 30
    /// No report at all for this long means the work was paused (the app was away, the phone locked,
    /// iOS suspended it), not slow: the estimate starts again from the next report. Counting the pause
    /// as slow work made the figure jump to many hours right after the app was opened again.
    var pauseGap: TimeInterval = 60

    private(set) var startedAt: Date?
    private(set) var lastSample: (date: Date, done: Double)?
    private(set) var rate: Double?
    private(set) var samples = 0
    private(set) var remaining: Double = 0
    private var recentFinishes: [Date] = []
    private var window: [(date: Date, done: Double)] = []
    /// When the work last moved forward.
    private(set) var lastProgressAt: Date?

    /// The work moved forward within `seconds` of the latest report (false: it has stood still).
    func isMoving(within seconds: TimeInterval) -> Bool {
        guard let lastProgressAt, let lastSample else { return false }
        return lastSample.date.timeIntervalSince(lastProgressAt) <= seconds
    }
    /// The figure last shown, in seconds (kept while new figures round to the same text).
    private(set) var shownSeconds: TimeInterval?

    init() {}

    static func == (lhs: TimeEstimate, rhs: TimeEstimate) -> Bool {
        lhs.samples == rhs.samples && lhs.shownSeconds == rhs.shownSeconds && lhs.rate == rhs.rate
    }

    mutating func add(done: Double, total: Double, at now: Date) {
        guard total > 0, done.isFinite, total.isFinite else { return }
        remaining = max(0, total - done)
        if startedAt == nil { startedAt = now }
        guard let last = lastSample else {
            lastSample = (now, done)
            return
        }
        let dt = now.timeIntervalSince(last.date)
        // A gap with no report is a pause; a report from before the last one means the clock was set back
        // (every later report would be dropped and the figure would stand still until the clock caught up).
        if dt > pauseGap || dt < 0 {
            startedAt = now
            lastSample = (now, done)
            rate = nil
            samples = 0
            recentFinishes = []
            window = []
            lastProgressAt = nil
            shownSeconds = nil
            return
        }
        // Reports closer together than this are folded into the next one (their progress counts
        // then; dropping it made bursts of finished items look like no progress).
        guard dt > 0.05 else { return }
        if done < last.done { window = [] }
        if done > last.done { lastProgressAt = now }
        if window.isEmpty { window = [last] }
        lastSample = (now, done)
        window.append((now, done))
        // One report older than the window is kept, so the span covers the whole window.
        while window.count > 2, now.timeIntervalSince(window[1].date) > rateWindow { window.removeFirst() }
        let span = now.timeIntervalSince(window[0].date)
        let recent = span > 0 ? max(0, done - window[0].done) / span : 0
        // Nothing arrived over the whole window: the figure stays as it is (no false countdown, and
        // no figure made from a speed of almost nothing).
        guard recent > 0 else {
            samples += 1
            return
        }
        rate = rate.map { $0 + smoothing * (recent - $0) } ?? recent
        samples += 1
        if let rate, rate > 0 {
            recentFinishes.append(now.addingTimeInterval(remaining / rate))
            if recentFinishes.count > 3 { recentFinishes.removeFirst() }
        }
        if let seconds = settledSeconds(now: now) {
            if let shown = shownSeconds {
                // Count the shown figure down; replace it only when the fresh one is clearly different,
                // so the figure does not flicker.
                let counted = max(0, shown - dt)
                shownSeconds = abs(counted - seconds) > max(20, seconds * 0.15) ? seconds : counted
            } else {
                shownSeconds = seconds
            }
        } else if let shown = shownSeconds {
            shownSeconds = max(0, shown - dt)
        }
    }

    /// Whether the rate has settled enough to show a figure.
    var isSettled: Bool { shownSeconds != nil }

    /// "Estimating…" or "About 4 min left".
    var text: String {
        guard let shownSeconds else { return "Estimating\u{2026}" }
        return TimeEstimate.text(seconds: shownSeconds)
    }

    private func settledSeconds(now: Date) -> TimeInterval? {
        guard let startedAt else { return nil }
        let elapsed = now.timeIntervalSince(startedAt)
        // Past maximumEstimating two samples are enough: sparse reports (one every 15 s) showed
        // "Estimating…" for a minute (outside review #29).
        guard elapsed >= minimumElapsed, samples >= minimumSamples || (elapsed >= maximumEstimating && samples >= 2),
              let rate, rate > 0 else { return nil }
        let left = remaining / rate
        if now.timeIntervalSince(startedAt) >= maximumEstimating { return left }
        guard recentFinishes.count == 3 else { return nil }
        let spread = (recentFinishes.max() ?? now).timeIntervalSince(recentFinishes.min() ?? now)
        guard spread <= max(5, left * settleTolerance) else { return nil }
        return left
    }

    /// One rounded figure.
    static func text(seconds: TimeInterval) -> String {
        guard seconds.isFinite else { return "Estimating\u{2026}" }
        if seconds < 60 { return "Less than a minute left" }
        // Past a day there is no honest figure to give.
        if seconds >= 86_400 { return "More than a day left" }
        return "About \(duration(seconds: seconds)) left"
    }

    /// The rounded length alone ("12 min", "1 h 20 min"; "less than a minute" under 60 s), for
    /// estimates made before work starts ("about 25 min").
    static func duration(seconds: TimeInterval) -> String {
        guard seconds.isFinite, seconds >= 60 else { return "less than a minute" }
        let minutes = Int(saturating: (seconds / 60).rounded())
        if minutes < 60 { return "\(minutes) min" }
        let hours = minutes / 60
        let rest = (minutes % 60) / 5 * 5
        return rest == 0 ? "\(hours) h" : "\(hours) h \(rest) min"
    }
}
