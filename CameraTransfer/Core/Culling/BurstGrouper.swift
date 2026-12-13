import Foundation

/// A frame as burst grouping sees it.
struct BurstFrame: Hashable, Sendable {
    let id: CullContentID
    let cameraKey: String
    /// Capture time in seconds (any epoch), nil when unknown.
    let time: Double?
    let hasSubsecond: Bool
    let frameNumber: Int?
    let name: String

    init(id: CullContentID, cameraKey: String = "camera", time: Double?, hasSubsecond: Bool = true, frameNumber: Int? = nil, name: String = "") {
        self.id = id
        self.cameraKey = cameraKey
        self.time = time
        self.hasSubsecond = hasSubsecond
        self.frameNumber = frameNumber
        self.name = name
    }

    init(item: CullItem) {
        self.init(id: item.id,
                  cameraKey: item.cameraKey,
                  time: item.captureDate?.timeIntervalSince1970,
                  hasSubsecond: item.hasSubsecond,
                  frameNumber: item.frameNumber,
                  name: item.name)
    }
}

/// A burst: consecutive frames of one camera. A single frame is a burst of one.
struct Burst: Identifiable, Hashable, Sendable {
    /// The first frame's id.
    var id: CullContentID { frameIDs[0] }
    var frameIDs: [CullContentID]
    var startTime: Double?
    var cameraKey: String

    var count: Int { frameIDs.count }
}

/// Groups frames into bursts. Pure; thresholds come from `CullConfig`.
enum BurstGrouper {
    /// Distance between two frames' feature prints, nil when either is not analysed yet.
    typealias Distance = (CullContentID, CullContentID) -> Double?

    /// Full grouping: time/counter runs, split at scene changes, then merge near-identical neighbours.
    static func group(_ frames: [BurstFrame], config: CullConfig, distance: Distance = { _, _ in nil }) -> [Burst] {
        var result: [Burst] = []
        for run in timeRuns(frames, config: config) {
            let parts = splitAtSceneChanges(run, config: config, distance: distance)
            result.append(contentsOf: parts.map(makeBurst))
        }
        if config.mergeSimilarBursts {
            result = mergeSimilar(result, frames: frames, config: config, distance: distance)
        }
        return sortBursts(result)
    }

    /// Sorted per camera by time, then frame counter, then name; frames without a time come last.
    static func sorted(_ frames: [BurstFrame]) -> [BurstFrame] {
        frames.sorted { lhs, rhs in
            if lhs.cameraKey != rhs.cameraKey { return lhs.cameraKey < rhs.cameraKey }
            switch (lhs.time, rhs.time) {
            case let (l?, r?) where l != r: return l < r
            case (nil, _?): return false
            case (_?, nil): return true
            default: break
            }
            if let l = lhs.frameNumber, let r = rhs.frameNumber, l != r { return l < r }
            return lhs.name < rhs.name
        }
    }

    /// Runs of frames whose capture times (and frame counters, when known) are continuous.
    static func timeRuns(_ frames: [BurstFrame], config: CullConfig) -> [[BurstFrame]] {
        var runs: [[BurstFrame]] = []
        var current: [BurstFrame] = []
        var intervals: [Double] = []

        func flush() {
            if !current.isEmpty { runs.append(current) }
            current = []
            intervals = []
        }

        for frame in sorted(frames) {
            guard let time = frame.time else {
                flush()
                runs.append([frame])
                continue
            }
            if let previous = current.last, let previousTime = previous.time, previous.cameraKey == frame.cameraKey {
                let gap = time - previousTime
                if gap >= 0,
                   gap <= allowedGap(intervals: intervals, previous: previous, next: frame, config: config),
                   countersContinuous(previous.frameNumber, frame.frameNumber, maxSkip: config.maxCounterSkip) {
                    current.append(frame)
                    intervals.append(gap)
                    continue
                }
            }
            flush()
            current = [frame]
        }
        flush()
        return runs
    }

    /// max(minBurstGap, cadenceMultiplier × median interval), adapting to the burst's own cadence.
    static func allowedGap(intervals: [Double], previous: BurstFrame, next: BurstFrame, config: CullConfig) -> Double {
        var allowed: Double
        if let cadence = median(intervals) {
            allowed = max(config.minBurstGap, config.cadenceMultiplier * cadence)
        } else {
            allowed = max(config.minBurstGap, config.firstIntervalMaxGap)
        }
        if !(previous.hasSubsecond && next.hasSubsecond) {
            allowed = max(allowed, config.wholeSecondSlack)
        }
        return allowed
    }

    /// Counters (0...9999) continue when the next one is 1...maxSkip ahead, wrapping at 10000.
    /// Unknown counters never break a burst.
    static func countersContinuous(_ previous: Int?, _ next: Int?, maxSkip: Int) -> Bool {
        guard let previous, let next else { return true }
        let step = ((next - previous) % 10000 + 10000) % 10000
        return step >= 1 && step <= max(1, maxSkip)
    }

    static func splitAtSceneChanges(_ run: [BurstFrame], config: CullConfig, distance: Distance) -> [[BurstFrame]] {
        guard run.count > 1 else { return [run] }
        var parts: [[BurstFrame]] = []
        var current: [BurstFrame] = [run[0]]
        for index in 1..<run.count {
            if let d = distance(run[index - 1].id, run[index].id), d > config.sceneChangeDistance {
                parts.append(current)
                current = []
            }
            current.append(run[index])
        }
        parts.append(current)
        return parts
    }

    static func mergeSimilar(_ bursts: [Burst], frames: [BurstFrame], config: CullConfig, distance: Distance) -> [Burst] {
        let ordered = sortBursts(bursts)
        let timeByID = Dictionary(frames.map { ($0.id, $0.time) }, uniquingKeysWith: { first, _ in first })
        var result: [Burst] = []
        for burst in ordered {
            if var last = result.last,
               last.cameraKey == burst.cameraKey,
               let lastID = last.frameIDs.last,
               let lastTime = timeByID[lastID] ?? nil,
               let firstTime = timeByID[burst.id] ?? nil,
               firstTime - lastTime >= 0,
               firstTime - lastTime <= config.mergeMaxGap,
               let d = distance(lastID, burst.id),
               d <= config.mergeMaxDistance {
                last.frameIDs.append(contentsOf: burst.frameIDs)
                result[result.count - 1] = last
            } else {
                result.append(burst)
            }
        }
        return result
    }

    /// What to analyse, most useful first: frames of multi-frame time runs (capture order), then single
    /// frames that could still be merged into a burst (a frame of the same camera within `mergeMaxGap`),
    /// then, only with `includeSingles`, every other single.
    static func analysisOrder(_ frames: [BurstFrame], config: CullConfig, includeSingles: Bool) -> [CullContentID] {
        let runs = timeRuns(frames, config: config)
        var first: [CullContentID] = []
        var mergeable: [CullContentID] = []
        var rest: [CullContentID] = []
        for (index, run) in runs.enumerated() {
            if run.count > 1 {
                first.append(contentsOf: run.map(\.id))
                continue
            }
            let frame = run[0]
            var couldMerge = false
            if config.mergeSimilarBursts, let time = frame.time {
                let neighbours = [index > 0 ? runs[index - 1].last : nil, index + 1 < runs.count ? runs[index + 1].first : nil]
                couldMerge = neighbours.contains { neighbour in
                    guard let neighbour, neighbour.cameraKey == frame.cameraKey, let other = neighbour.time else { return false }
                    return abs(other - time) <= config.mergeMaxGap
                }
            }
            if couldMerge {
                mergeable.append(frame.id)
            } else {
                rest.append(frame.id)
            }
        }
        return first + mergeable + (includeSingles ? rest : [])
    }

    static func median(_ values: [Double]) -> Double? {
        guard !values.isEmpty else { return nil }
        let sorted = values.sorted()
        let middle = sorted.count / 2
        return sorted.count % 2 == 1 ? sorted[middle] : (sorted[middle - 1] + sorted[middle]) / 2
    }

    private static func makeBurst(_ frames: [BurstFrame]) -> Burst {
        Burst(frameIDs: frames.map(\.id), startTime: frames.first?.time, cameraKey: frames.first?.cameraKey ?? "")
    }

    /// By start time (unknown last), then camera, then first id.
    private static func sortBursts(_ bursts: [Burst]) -> [Burst] {
        bursts.sorted { lhs, rhs in
            switch (lhs.startTime, rhs.startTime) {
            case let (l?, r?) where l != r: return l < r
            case (nil, _?): return false
            case (_?, nil): return true
            default: break
            }
            if lhs.cameraKey != rhs.cameraKey { return lhs.cameraKey < rhs.cameraKey }
            return lhs.id < rhs.id
        }
    }
}
