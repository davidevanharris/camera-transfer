import Foundation

// "Show responsiveness while analysing": how long the main thread was blocked. The arithmetic is pure and
// unit-tested; `ResponsivenessMonitor` (UI/Debug) feeds it. Only numbers are kept: no photo content, nothing
// is stored on disk.

struct StallStats: Equatable, Sendable {
    /// A gap longer than this counts as a stall.
    static let stallThreshold: TimeInterval = 0.25
    /// The window of "the worst gap in the last N seconds".
    static let window: TimeInterval = 5

    private var recent: [(at: TimeInterval, gap: TimeInterval)] = []
    private(set) var stalls = 0
    private(set) var samples = 0
    /// The last gap was already over the threshold: pings queued behind one long block all report late, and
    /// the whole block counts as one stall.
    private var inStall = false

    static func == (lhs: StallStats, rhs: StallStats) -> Bool {
        lhs.stalls == rhs.stalls && lhs.samples == rhs.samples && lhs.recent.count == rhs.recent.count
    }

    /// One answered ping: `gap` is how late the main thread answered, at time `at` (seconds, any steady clock).
    mutating func record(gap: TimeInterval, at: TimeInterval) {
        guard gap.isFinite, gap >= 0 else { return }
        samples += 1
        let over = gap > StallStats.stallThreshold
        if over && !inStall { stalls += 1 }
        inStall = over
        recent.append((at, gap))
        prune(now: at)
    }

    private mutating func prune(now: TimeInterval) {
        let cutoff = now - StallStats.window
        if let first = recent.firstIndex(where: { $0.at >= cutoff }) {
            if first > 0 { recent.removeFirst(first) }
        } else {
            recent.removeAll()
        }
    }

    /// The worst gap in the last `window` seconds before `now`.
    func worst(now: TimeInterval) -> TimeInterval {
        let cutoff = now - StallStats.window
        return recent.filter { $0.at >= cutoff }.map(\.gap).max() ?? 0
    }

    mutating func reset() {
        recent = []
        stalls = 0
        samples = 0
        inStall = false
    }
}

enum ResponsivenessSetting {
    static let key = "bestPhotos.showResponsiveness"
    /// Off unless the owner turned it on in Cull Settings, with Diagnostics on in Settings › Advanced.
    static var isOn: Bool { DiagnosticsSetting.allows(key) }
}

enum ResponsivenessWording {
    static let settingTitle = "Show responsiveness while analyzing"
    static let settingFooter = "Best Photos shows a small line with the longest pause of the screen in the last 5 seconds and how many pauses over a quarter of a second there were since the run started. Only numbers are measured; nothing is stored."

    /// "Longest pause in the last 5 s: 0.12 s · 3 pauses over 0.25 s since the run started".
    static func line(worst: TimeInterval, stalls: Int) -> String {
        let seconds = String(format: "%.2f", max(0, worst))
        let count = stalls == 1 ? "1 pause" : "\(stalls) pauses"
        return "Longest pause in the last 5 s: \(seconds) s \u{00B7} \(count) over 0.25 s since the run started"
    }
}
