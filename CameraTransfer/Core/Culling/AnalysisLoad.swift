import Foundation
import os

// How hard photo analysis works the device, and how long it says it will take. Pure and unit-tested.

enum AnalysisLoad {
    /// How many photos are analysed at once: about half the cores (2 to 4), one when the device is hot,
    /// half when Low Power Mode is on. Always at least 1.
    static func concurrency(cores: Int, thermal: ProcessInfo.ThermalState, lowPower: Bool) -> Int {
        var count = min(4, max(2, cores / 2))
        switch thermal {
        case .serious, .critical: count = 1
        case .fair: count = max(1, count - 1)
        default: break
        }
        if lowPower { count = max(1, count / 2) }
        return max(1, count)
    }

    /// The limit right now (read again each time a photo finishes, so heat and Low Power Mode count).
    static func currentConcurrency() -> Int {
        let info = ProcessInfo.processInfo
        let base = concurrency(cores: info.activeProcessorCount, thermal: info.thermalState, lowPower: info.isLowPowerModeEnabled)
        let gentleBase = gentle(base, scrolling: GentleScroll.shared.isGentle())
        let pressure = AnalysisMemoryPressure.shared
        pressure.startListening()
        let device = deviceLimited(gentleBase, physicalMemory: info.physicalMemory)
        let recent = pressureLimited(device, secondsSinceWarning: pressure.secondsSinceWarning())
        let memory = memoryLimited(recent, availableMB: availableMemoryMB())
        return backgroundLimited(memory, background: BackgroundCompute.isBackground)
    }

    /// One photo at a time while the app is not on screen (the overnight run, a cull finishing after the person
    /// left): iOS gives an app in the background far less memory, and every crash report of the overnight run
    /// ended in an allocation that failed on the analysis queue.
    static func backgroundLimited(_ base: Int, background: Bool) -> Int {
        background ? 1 : max(1, base)
    }

    /// In the background a photo is not started with less than this much memory left (MB): one photo's decode,
    /// Vision buffers and grey copies need a few hundred MB at their peak.
    static let backgroundMinMemoryMB: Double = 600

    /// True when a photo must not start now and the work should pause instead (keeping everything saved so far):
    /// whenever the address space is nearly used up (`AddressSpaceGate`: the cause of every allocation crash in the
    /// device reports, which the memory figure below cannot see), and in the background when memory is short; in
    /// front a short memory only makes the photo wait, as before. Unknown memory (Simulator) never pauses on its
    /// own; a value that is not a number does.
    static func shouldPause(background: Bool, availableMB: Double?,
                            addressSpaceFull: Bool = AddressSpaceGate.shared.isNearlyFull()) -> Bool {
        if addressSpaceFull { return true }
        guard background, let availableMB else { return false }
        return !(availableMB >= backgroundMinMemoryMB)
    }

    /// Megabytes this app may still use before iOS ends it, or nil when iOS does not say (Simulator, Mac).
    static func availableMemoryMB() -> Double? {
        let bytes = os_proc_available_memory()
        return bytes > 0 ? Double(bytes) / 1_048_576 : nil
    }

    /// Fewer photos at once when little memory is left. Several jobs analyse photos (the main analysis,
    /// the people check, the gaze refresh) and each holds decoded images and Vision buffers; together
    /// they ran the app out of memory on a device (crash reports of 2026-12-20). Always at least 1.
    static func memoryLimited(_ base: Int, availableMB: Double?) -> Int {
        guard let availableMB else { return max(1, base) }
        if availableMB < lowMemoryMB { return 1 }
        if availableMB < comfortableMemoryMB { return max(1, min(base, 2)) }
        return max(1, base)
    }

    static let lowMemoryMB: Double = 1024
    static let comfortableMemoryMB: Double = 2048
    /// Below this, a new photo waits (see `waitForMemory`).
    static let criticalMemoryMB: Double = 350

    /// True when a new photo should not start yet.
    static func shouldWaitForMemory(availableMB: Double?) -> Bool {
        guard let availableMB else { return false }
        return availableMB < criticalMemoryMB
    }

    /// Before a photo is decoded for analysis: waits while memory is nearly used up, at most `limit`
    /// seconds (then goes on, one photo is better than a stalled run). Photos already being analysed
    /// finish in that time and give their memory back.
    static func waitForMemory(limit: TimeInterval = 20) async {
        let started = Date()
        // Photos already being analysed give address space back too when they finish.
        while shouldWaitForMemory(availableMB: availableMemoryMB()) || AddressSpaceGate.shared.isNearlyFull(),
              Date().timeIntervalSince(started) < limit, !Task.isCancelled {
            try? await Task.sleep(nanoseconds: 500_000_000)
        }
    }

    /// One photo at a time while the results list is being scrolled (see `GentleScroll`).
    static func gentle(_ base: Int, scrolling: Bool) -> Int {
        scrolling ? 1 : max(1, base)
    }

    /// Seconds between re-ranking the results while photos are still being analysed: at least 4, and four
    /// times what the last ranking took (a big library ranks less often); 1.5 once analysis is over.
    static func rerankInterval(lastRankSeconds: Double, analysing: Bool) -> Double {
        guard analysing else { return 1.5 }
        let last = lastRankSeconds.isFinite ? max(0, lastRankSeconds) : 0
        return min(30, max(4, 4 * last))
    }
}

/// Lets something through at most once per `interval` seconds.
struct Throttle: Sendable {
    var interval: TimeInterval
    private var last: Date?

    init(interval: TimeInterval) { self.interval = interval }

    mutating func allow(_ now: Date = Date()) -> Bool {
        if let last, now.timeIntervalSince(last) < interval { return false }
        last = now
        return true
    }
}

/// The time the question before an analysis names. It used a flat 0.1 seconds a photo; it now uses what
/// this device measured in earlier runs, else a deliberately slow guess, and names a range.
enum AnalysisEstimate {
    /// With nothing measured yet: seconds per photo (slow on purpose; iCloud downloads and RAW decoding take time).
    static let defaultSecondsPerPhoto = 0.6
    /// A range around the estimate: faster and slower ends.
    static let lowFactor = 0.7
    static let highFactor = 1.6
    /// Narrower when measured on this device.
    static let measuredLowFactor = 0.8
    static let measuredHighFactor = 1.4
    /// Runs shorter than this many photos say too little to learn from.
    static let minPhotosToLearn = 20
    /// How many photos an earlier average counts for at most (newer runs still matter).
    static let maxWeight = 2_000.0
    static let rateKey = "analysis.secondsPerPhoto"
    static let weightKey = "analysis.secondsPerPhoto.weight"

    /// The running average after one more run (seconds spent on `photos` newly analysed photos).
    static func updated(rate: Double?, weight: Double, seconds: Double, photos: Int) -> (rate: Double, weight: Double)? {
        guard photos >= minPhotosToLearn, seconds.isFinite, seconds > 0 else { return nil }
        let perPhoto = seconds / Double(photos)
        guard let rate, rate.isFinite, rate > 0 else { return (perPhoto, min(Double(photos), maxWeight)) }
        let old = min(max(0, weight), maxWeight)
        return ((rate * old + perPhoto * Double(photos)) / (old + Double(photos)), min(old + Double(photos), maxWeight))
    }

    static func storedRate(_ defaults: UserDefaults = .standard) -> Double? {
        let value = defaults.double(forKey: rateKey)
        return value.isFinite && value > 0 ? value : nil
    }

    static func record(seconds: Double, photos: Int, defaults: UserDefaults = .standard) {
        guard let next = updated(rate: storedRate(defaults), weight: defaults.double(forKey: weightKey), seconds: seconds, photos: photos) else { return }
        defaults.set(next.rate, forKey: rateKey)
        defaults.set(next.weight, forKey: weightKey)
    }

    /// "20 minutes", "1 hour", "1.5 hours": rounded up (5 minutes, then half hours).
    static func duration(_ seconds: Double) -> String {
        if seconds > 3_600_000 { return "over 1,000 hours" }
        let minutes = Int(saturating: (max(0, seconds.isNaN ? 0 : seconds) / 60).rounded(.up))
        if minutes < 60 {
            let rounded = max(5, ((minutes + 4) / 5) * 5)
            return rounded >= 60 ? "1 hour" : "\(rounded) minutes"
        }
        let halves = max(2, (minutes + 29) / 30)
        let hours = Double(halves) / 2
        if halves % 2 == 0 { let whole = halves / 2; return whole == 1 ? "1 hour" : "\(whole) hours" }
        return "\(Int(hours)).5 hours"
    }

    /// "Roughly 2 hours to 4 hours" is shortened to "Roughly 2 to 4 hours" when both ends share a unit.
    static func rangeText(photos: Int, measured: Double?) -> String {
        let perPhoto = measured ?? defaultSecondsPerPhoto
        let total = Double(max(0, photos)) * perPhoto
        let low = duration(total * (measured == nil ? lowFactor : measuredLowFactor))
        let high = duration(total * (measured == nil ? highFactor : measuredHighFactor))
        if low == high { return "Roughly \(high)" }
        for unit in [" minutes", " hours"] where low.hasSuffix(unit) && high.hasSuffix(unit) {
            return "Roughly \(low.dropLast(unit.count)) to \(high)"
        }
        return "Roughly \(low) to \(high)"
    }
}
