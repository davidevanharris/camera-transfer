import Foundation
import Observation
import QuartzCore

/// The opt-in line in Best Photos ("Show responsiveness while analysing", off by default). It uses the same
/// idea as `SampleHeartbeat`: a background timer asks the main queue to answer every 100 ms, and the delay of
/// the answer is the gap. Nothing runs unless the setting is on and a run is going; when off, starting costs
/// one setting read and nothing else.
@MainActor
@Observable
final class ResponsivenessMonitor {
    /// What the line shows (updated about once a second).
    private(set) var worst: TimeInterval = 0
    private(set) var stalls = 0
    private(set) var isRunning = false

    @ObservationIgnored private var timer: DispatchSourceTimer?
    @ObservationIgnored private let box = Box()

    private final class Box: @unchecked Sendable {
        private let lock = NSLock()
        private var stats = StallStats()
        private var pings = 0

        func answered(gap: TimeInterval, at: TimeInterval) -> (worst: TimeInterval, stalls: Int, publish: Bool) {
            lock.lock()
            defer { lock.unlock() }
            stats.record(gap: gap, at: at)
            pings += 1
            return (stats.worst(now: at), stats.stalls, pings % 10 == 0)
        }

        func reset() {
            lock.lock()
            stats.reset()
            pings = 0
            lock.unlock()
        }
    }

    /// Starts counting from zero (a run started). Does nothing when the setting is off.
    func start() {
        stop()
        guard ResponsivenessSetting.isOn else { return }
        box.reset()
        worst = 0
        stalls = 0
        isRunning = true
        let box = self.box
        let source = DispatchSource.makeTimerSource(queue: DispatchQueue(label: "bestphotos.responsiveness", qos: .userInteractive))
        source.schedule(deadline: .now() + 0.1, repeating: 0.1)
        source.setEventHandler { [weak self] in
            let sent = CACurrentMediaTime()
            DispatchQueue.main.async {
                let now = CACurrentMediaTime()
                let result = box.answered(gap: now - sent, at: now)
                guard result.publish else { return }
                MainActor.assumeIsolated {
                    self?.worst = result.worst
                    self?.stalls = result.stalls
                }
            }
        }
        source.resume()
        timer = source
    }

    /// Stops the timer; the last numbers stay on screen until the next start.
    func stop() {
        timer?.cancel()
        timer = nil
        isRunning = false
    }

    var line: String { ResponsivenessWording.line(worst: worst, stalls: stalls) }
}
