import UIKit

// Sample mode only (inert unless launched with `-SampleScreen <name>` AND `-SampleHeartbeat YES`): measures
// how long the main thread is blocked, to tell "the main thread really is stuck" from "the screen only
// animates all the time and XCUITest never sees it idle".
//
// A background timer pings the main queue every 100 ms. The delay of an answered ping is the "gap". While a
// ping is unanswered for more than a second the background thread says so itself, so a main thread that is
// stuck for minutes is still reported. Lines go to /tmp/sample-heartbeat.log (the simulator shares the Mac's
// file system; the test script prints them) and the largest gaps are the accessibility value of an invisible
// 2-point element (`sample.heartbeat`) for the test to read. Nothing here touches a network.

extension SampleMode {
    static var heartbeat: Bool { isActive && UserDefaults.standard.bool(forKey: "SampleHeartbeat") }
}

private final class HeartbeatState: @unchecked Sendable {
    private let lock = NSLock()
    private var lastAnswer = Date()
    private var windowMax = 0.0
    private var maxEver = 0.0
    private var pings = 0
    private var late = 0
    private var windowStart = Date()
    private var lastBlockedLine = Date.distantPast

    func answered(gap: Double) {
        lock.lock(); defer { lock.unlock() }
        lastAnswer = Date()
        windowMax = max(windowMax, gap)
        maxEver = max(maxEver, gap)
        pings += 1
        if gap > 0.5 { late += 1 }
    }

    /// Called by the background timer. Returns lines to log.
    func tick(scene: String) -> [String] {
        lock.lock(); defer { lock.unlock() }
        var lines: [String] = []
        let now = Date()
        let pending = now.timeIntervalSince(lastAnswer)
        if pending > 1.0, now.timeIntervalSince(lastBlockedLine) >= 1.0 {
            lastBlockedLine = now
            lines.append(String(format: "HEARTBEAT|%@|main thread has not answered for %.1f s", scene, pending))
        }
        if now.timeIntervalSince(windowStart) >= 5 {
            lines.append(String(format: "HEARTBEAT|%@|max main-thread gap in the last 5 s: %.2f s (ever %.2f s; %d pings, %d over 0.5 s)",
                                scene, max(windowMax, pending > 0.2 ? pending : 0), maxEver, pings, late))
            windowStart = now
            windowMax = 0
        }
        return lines
    }

    var summary: String {
        lock.lock(); defer { lock.unlock() }
        return String(format: "max5s=%.2f maxEver=%.2f pings=%d over0.5s=%d", windowMax, maxEver, pings, late)
    }
}

@MainActor
final class SampleHeartbeat {
    static let shared = SampleHeartbeat()
    private var started = false
    private var marker: UIView?
    private let state = HeartbeatState()
    private var timer: DispatchSourceTimer?

    static func startIfRequested() {
        guard SampleMode.heartbeat else { return }
        shared.start()
    }

    private func start() {
        guard !started else { return }
        started = true
        let scene = SampleMode.screen?.rawValue ?? "?"
        let state = self.state
        let source = DispatchSource.makeTimerSource(queue: DispatchQueue(label: "sample.heartbeat", qos: .userInteractive))
        source.schedule(deadline: .now() + 0.1, repeating: 0.1)
        source.setEventHandler {
            let sent = Date()
            DispatchQueue.main.async {
                state.answered(gap: Date().timeIntervalSince(sent))
                MainActor.assumeIsolated { SampleHeartbeat.shared.publish() }
            }
            for line in state.tick(scene: scene) { SampleHeartbeat.append(line) }
        }
        source.resume()
        timer = source
        SampleHeartbeat.append("HEARTBEAT|\(scene)|started")
    }

    private func publish() {
        if marker == nil, let window = UIApplication.shared.connectedScenes.compactMap({ ($0 as? UIWindowScene)?.keyWindow }).first {
            let view = UIView(frame: CGRect(x: 0, y: 0, width: 2, height: 2))
            view.isAccessibilityElement = true
            view.accessibilityIdentifier = "sample.heartbeat"
            view.alpha = 0.02
            view.isUserInteractionEnabled = false
            window.addSubview(view)
            marker = view
        }
        marker?.accessibilityValue = state.summary
    }

    nonisolated private static func append(_ line: String) {
        let path = "/tmp/sample-heartbeat.log"
        guard let data = (line + "\n").data(using: .utf8) else { return }
        if let handle = FileHandle(forWritingAtPath: path) {
            handle.seekToEndOfFile()
            handle.write(data)
            try? handle.close()
        } else {
            FileManager.default.createFile(atPath: path, contents: data)
        }
    }
}
