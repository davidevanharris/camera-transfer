import Foundation

// Intervalometer / timelapse / bulb planning: schedule math, capture times, total duration and a
// storage estimate, plus a runner that fires a `ShutterTrigger` (camera remotes plug in later).

/// What the user specifies. Any two of count / interval / duration determine the third (with all
/// three, count and interval win).
struct IntervalPlanInput: Equatable, Sendable {
    var count: Int?
    /// Seconds from one shot's start to the next.
    var interval: TimeInterval?
    /// Shooting time from the first shot's start to the last shot's start.
    var duration: TimeInterval?
    /// Exposure per frame (bulb length, or the shutter speed); 0 = short.
    var exposure: TimeInterval = 0
    var startDelay: TimeInterval = 0
    /// Time the camera needs between the end of one exposure and the next shot (writing, AF).
    var minimumGap: TimeInterval = 0.5
    /// Average bytes per shot (e.g. from earlier files of this camera, RAW+JPEG together).
    var bytesPerShot: Int64?

    init(count: Int? = nil, interval: TimeInterval? = nil, duration: TimeInterval? = nil, exposure: TimeInterval = 0,
         startDelay: TimeInterval = 0, minimumGap: TimeInterval = 0.5, bytesPerShot: Int64? = nil) {
        self.count = count
        self.interval = interval
        self.duration = duration
        self.exposure = exposure
        self.startDelay = startDelay
        self.minimumGap = minimumGap
        self.bytesPerShot = bytesPerShot
    }

    /// Timelapse from the clip the user wants: `clipSeconds * fps` frames over `shootingTime`.
    static func timelapse(clipSeconds: Double, fps: Double, shootingTime: TimeInterval, exposure: TimeInterval = 0,
                          startDelay: TimeInterval = 0, bytesPerShot: Int64? = nil) -> IntervalPlanInput {
        IntervalPlanInput(count: max(Int(saturating: (clipSeconds * fps).rounded()), 1), duration: shootingTime, exposure: exposure,
                          startDelay: startDelay, bytesPerShot: bytesPerShot)
    }
}

enum IntervalPlanError: Error, Equatable, LocalizedError {
    case needTwoOfCountIntervalDuration
    case invalidValue(String)
    /// The interval is shorter than exposure + minimum gap.
    case intervalTooShort(minimum: TimeInterval)
    case tooManyShots(Int)

    var errorDescription: String? {
        switch self {
        case .needTwoOfCountIntervalDuration: return "Enter two of: number of shots, interval, duration."
        case .invalidValue(let name): return "\(name) must be a positive number."
        case .intervalTooShort(let minimum): return String(format: "The interval must be at least %.1f s (exposure plus camera time).", minimum)
        case .tooManyShots(let n): return "\(n) shots is more than the planner supports (100000)."
        }
    }
}

struct IntervalPlan: Equatable, Sendable {
    var count: Int
    var interval: TimeInterval
    var exposure: TimeInterval
    var startDelay: TimeInterval
    /// Offsets of each shot's start from the moment the plan is started (start delay included).
    var shotOffsets: [TimeInterval]
    /// From start until the last exposure ends.
    var totalDuration: TimeInterval
    var estimatedBytes: Int64?

    /// Absolute shot times for a start moment.
    func shotTimes(startingAt start: Date) -> [Date] { shotOffsets.map { start.addingTimeInterval($0) } }

    /// Length of the clip these frames make at `fps`.
    func clipLength(fps: Double) -> TimeInterval { fps > 0 ? Double(count) / fps : 0 }
}

enum IntervalPlanner {
    static let maxShots = 100_000

    static func plan(_ input: IntervalPlanInput) throws -> IntervalPlan {
        func positive(_ value: Double?, _ name: String) throws -> Double? {
            guard let value else { return nil }
            guard value.isFinite, value > 0 else { throw IntervalPlanError.invalidValue(name) }
            return value
        }
        guard input.exposure >= 0, input.exposure.isFinite else { throw IntervalPlanError.invalidValue("Exposure") }
        guard input.startDelay >= 0, input.startDelay.isFinite else { throw IntervalPlanError.invalidValue("Start delay") }
        if let count = input.count, count < 1 { throw IntervalPlanError.invalidValue("Number of shots") }
        let givenInterval = try positive(input.interval, "Interval")
        let givenDuration = input.duration
        if let givenDuration, !(givenDuration.isFinite && givenDuration >= 0) { throw IntervalPlanError.invalidValue("Duration") }

        var count = 0
        var finalInterval: TimeInterval = 0
        if let c = input.count, let i = givenInterval {
            count = c
            finalInterval = i
        } else if let c = input.count, let d = givenDuration {
            count = c
            if c == 1 {
                finalInterval = max(input.exposure + input.minimumGap, 0.001)
            } else {
                guard d > 0 else { throw IntervalPlanError.invalidValue("Duration") }
                finalInterval = d / Double(c - 1)
            }
        } else if let i = givenInterval, let d = givenDuration {
            // Saturating: a tiny interval over a long time is more than Int can hold, and is refused just below.
            count = min(Int(saturating: (d / i + 1e-9).rounded(.down)), Int.max - 1) + 1
            finalInterval = i
        } else {
            throw IntervalPlanError.needTwoOfCountIntervalDuration
        }
        if count > maxShots { throw IntervalPlanError.tooManyShots(count) }
        let minimum = input.exposure + max(input.minimumGap, 0)
        if count > 1 && finalInterval + 1e-9 < minimum { throw IntervalPlanError.intervalTooShort(minimum: minimum) }

        let offsets = (0..<count).map { input.startDelay + Double($0) * finalInterval }
        let total = (offsets.last ?? input.startDelay) + input.exposure
        let bytes = input.bytesPerShot.map { $0 * Int64(count) }
        return IntervalPlan(count: count, interval: finalInterval, exposure: input.exposure, startDelay: input.startDelay,
                            shotOffsets: offsets, totalDuration: total, estimatedBytes: bytes)
    }

    /// Typical bytes per shot from earlier files (e.g. importer items of this camera): the mean size of
    /// one shot, where a RAW+JPEG pair counts as one shot.
    static func averageShotBytes(_ items: [ImportItem]) -> Int64? {
        let photos = items.filter { $0.kind != .video }
        let shots = Dictionary(grouping: photos, by: { $0.directory + "|" + $0.stem })
        guard !shots.isEmpty else { return nil }
        var total: Int64 = 0
        for files in shots.values {
            for file in files { total += file.size }
        }
        return total / Int64(shots.count)
    }
}

// MARK: - Running

/// Fires the camera (Bluetooth remote, Wi-Fi API...). `exposure` > 0 asks for a bulb exposure.
protocol ShutterTrigger: AnyObject {
    func trigger(exposure: TimeInterval) async throws
}

/// Time source for the runner, so tests do not wait.
protocol IntervalClock: AnyObject {
    var now: Date { get }
    func sleep(until date: Date) async throws
}

final class SystemIntervalClock: IntervalClock {
    init() {}
    var now: Date { Date() }
    func sleep(until date: Date) async throws {
        let seconds = date.timeIntervalSinceNow
        if seconds > 0 { try await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000)) }
    }
}

struct IntervalRunReport: Equatable, Sendable {
    var fired: [Int] = []
    /// Shots skipped because the previous one ran past their time.
    var skipped: [Int] = []
    var failures: [Int: String] = [:]
    var cancelled = false
}

/// Runs a plan. Times are absolute from the start, so a slow trigger does not shift later shots; a
/// shot whose time has passed by more than `lateTolerance` is skipped (not fired late).
final class IntervalRunner {
    let trigger: ShutterTrigger
    let clock: IntervalClock
    var lateTolerance: TimeInterval = 0.5

    init(trigger: ShutterTrigger, clock: IntervalClock = SystemIntervalClock()) {
        self.trigger = trigger
        self.clock = clock
    }

    func run(_ plan: IntervalPlan, onShot: (Int) -> Void = { _ in }) async -> IntervalRunReport {
        var report = IntervalRunReport()
        let start = clock.now
        for (index, time) in plan.shotTimes(startingAt: start).enumerated() {
            if Task.isCancelled { report.cancelled = true; break }
            if clock.now.timeIntervalSince(time) > lateTolerance {
                report.skipped.append(index)
                continue
            }
            do {
                try await clock.sleep(until: time)
            } catch {
                report.cancelled = true
                break
            }
            if Task.isCancelled { report.cancelled = true; break }
            do {
                try await trigger.trigger(exposure: plan.exposure)
                report.fired.append(index)
                onShot(index)
            } catch is CancellationError {
                report.cancelled = true
                break
            } catch {
                report.failures[index] = error.localizedDescription
            }
        }
        return report
    }
}
