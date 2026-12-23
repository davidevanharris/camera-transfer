import Foundation
#if canImport(UIKit)
import UIKit
#endif

/// Remembers when iOS last warned that memory is short (a memory warning, or the system's memory-pressure
/// event). For a while after that, photo analysis runs one photo at a time (`AnalysisLoad.pressureLimited`):
/// each photo being analysed holds a decoded image, Vision buffers and grey copies (about 100 to 250 MB on a
/// 2048 px working image), and several of them on top of the review images can run the app out of memory
/// (crash reports of 2026-12-20). Nothing is cancelled; new photos start one at a time until the warning is old.
final class AnalysisMemoryPressure: @unchecked Sendable {
    static let shared = AnalysisMemoryPressure()

    /// How long after a warning analysis stays at one photo at a time.
    static let quietSeconds: TimeInterval = 60

    private let lock = NSLock()
    private var lastWarning: Date?
    private var started = false
    private var pressureSource: DispatchSourceMemoryPressure?
    private var observer: NSObjectProtocol?

    init() {}

    /// Starts listening (once). Called by `AnalysisLoad.currentConcurrency()`, so it is listening whenever
    /// photos are analysed.
    func startListening() {
        lock.lock()
        guard !started else { lock.unlock(); return }
        started = true
        lock.unlock()
        let source = DispatchSource.makeMemoryPressureSource(eventMask: [.warning, .critical], queue: .global(qos: .utility))
        source.setEventHandler { [weak self] in self?.record() }
        source.resume()
        #if canImport(UIKit)
        let token = NotificationCenter.default.addObserver(forName: UIApplication.didReceiveMemoryWarningNotification,
                                                           object: nil, queue: nil) { [weak self] _ in self?.record() }
        #endif
        lock.lock()
        pressureSource = source
        #if canImport(UIKit)
        observer = token
        #endif
        lock.unlock()
    }

    /// A warning came now (or at `date`).
    func record(at date: Date = Date()) {
        lock.lock()
        lastWarning = date
        lock.unlock()
    }

    /// Seconds since the last warning, nil when there was none.
    func secondsSinceWarning(now: Date = Date()) -> TimeInterval? {
        lock.lock()
        defer { lock.unlock() }
        return lastWarning.map { now.timeIntervalSince($0) }
    }

    /// Forgets the last warning (tests).
    func reset() {
        lock.lock()
        lastWarning = nil
        lock.unlock()
    }
}

extension AnalysisLoad {
    /// One photo at a time for `AnalysisMemoryPressure.quietSeconds` after a memory warning. A warning dated in
    /// the future (clock change) counts as recent. Always at least 1.
    static func pressureLimited(_ base: Int, secondsSinceWarning: TimeInterval?) -> Int {
        guard let seconds = secondsSinceWarning, seconds.isFinite else { return max(1, base) }
        return seconds < AnalysisMemoryPressure.quietSeconds ? 1 : max(1, base)
    }

    /// Fewer photos at once on devices with little memory, whatever is free at the moment: four photos started
    /// while memory looked free can all reach their peak together. Up to about 4 GB: 2; up to about 6 GB: 3.
    /// Always at least 1.
    static func deviceLimited(_ base: Int, physicalMemory bytes: UInt64) -> Int {
        let gigabytes = Double(bytes) / 1_073_741_824
        guard gigabytes > 0 else { return max(1, base) }
        if gigabytes <= 4.5 { return max(1, min(base, 2)) }
        if gigabytes <= 6.5 { return max(1, min(base, 3)) }
        return max(1, base)
    }
}
