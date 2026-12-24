import Foundation
import Network

/// When to ask for a new forecast after the internet comes back: at most once every 30 seconds,
/// however often the connection comes and goes. Same rule as the web app (web/js/auto-retry.js).
enum AutoRetry {
    static let gap: TimeInterval = 30

    /// True when a try is allowed now. `last` is when the last try was made (nil for never).
    static func mayRetry(now: Date, last: Date?, gap: TimeInterval = AutoRetry.gap) -> Bool {
        guard let last else { return true }
        let since = now.timeIntervalSince(last)
        return since >= gap || since < 0
    }

    /// True only when the connection was known to be down and is now up. The first report after the app
    /// opens (`was` is nil) is not "coming back".
    static func cameBack(was: Bool?, now: Bool) -> Bool { was == false && now }

    /// The whole rule in one step, so it can be tested without a network: takes the last known state and the
    /// time of the last try, and says whether to try now.
    struct Gate {
        var wasOnline: Bool?
        var lastTry: Date?

        mutating func shouldTry(online: Bool, now: Date) -> Bool {
            let back = AutoRetry.cameBack(was: wasOnline, now: online)
            wasOnline = online
            guard back, AutoRetry.mayRetry(now: now, last: lastTry) else { return false }
            lastTry = now
            return true
        }
    }
}

/// Watches the device's connection and says when the internet has come back. It only reads whether there is
/// a connection; it sends nothing anywhere.
final class NetworkWatch: @unchecked Sendable {
    static let shared = NetworkWatch()

    private let monitor = NWPathMonitor()
    private let queue = DispatchQueue(label: "weatherfrog.networkwatch")
    /// Only touched on `queue`.
    private var gate = AutoRetry.Gate()
    private var started = false

    /// Calls `onBack` on the main thread each time the internet comes back, at most once every 30 seconds.
    /// Call once, on the main thread.
    func start(onBack: @escaping @MainActor @Sendable () -> Void) {
        guard !started else { return }
        started = true
        monitor.pathUpdateHandler = { [weak self] path in
            guard let self else { return }
            if self.gate.shouldTry(online: path.status == .satisfied, now: Date()) {
                Task { @MainActor in onBack() }
            }
        }
        monitor.start(queue: queue)
    }
}
