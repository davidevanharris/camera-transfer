import Foundation
import CoreGraphics

/// Runs the second look for small moving subjects (SmallSubjectSearch.swift) over bursts that qualify, one burst
/// at a time, inside the app-wide analysis limit (`AnalysisGate`). Cancel the calling task to stop; every frame of
/// a searched burst is written to the cache with its `SecondLook` mark, so a burst is searched once per version.
struct SmallSubjectRefresher: Sendable {
    let source: CullSource
    let cache: CullAnalysisCache
    let analyzer: FrameAnalyzing
    var config: CullConfig
    /// The chosen detector, for the closer look (nil or Built-in: motion and carry-over only).
    var detection: (any SubjectDetectionProviding)? = SubjectDetectorCenter.shared
    /// Size the motion copies are decoded at (they are reduced to `MotionSubjectFinder.Config.size`).
    var motionPixelSize = 320

    typealias Entry = (item: CullItem, analysis: FrameAnalysis)

    /// What one burst's search did (for the log and the timing check).
    struct Outcome: Sendable {
        var frames = 0
        var found = false
        var movement = false
        var detectorFrames = 0
        var reanalysed = 0
        var seconds: Double = 0
    }

    /// Whether the closer look (detector crops) may run now: not when the device is hot, memory is low, or within 10
    /// seconds of a memory warning. Motion and carry-over still run. Pure.
    static func allowsCloserLook(thermal: ProcessInfo.ThermalState, availableMB: Double?, secondsSinceWarning: TimeInterval?) -> Bool {
        if thermal == .serious || thermal == .critical { return false }
        if let availableMB, availableMB < AnalysisLoad.lowMemoryMB { return false }
        if let seconds = secondsSinceWarning, seconds < 10 { return false }
        return true
    }

    /// Searches every burst in `bursts` (frames in capture order) and delivers each burst's updated analyses.
    func run(_ bursts: [[Entry]], deliver: @escaping @Sendable ([(CullContentID, FrameAnalysis)], Outcome) async -> Void) async {
        for burst in bursts {
            if Task.isCancelled { return }
            guard SmallSubjectSearch.qualifies(burst.map(\.analysis)) else { continue }
            if let (updates, outcome) = await search(burst) {
                for (index, update) in updates.enumerated() { cache.store(update, forKey: burst[index].item.analysisKey) }
                cache.flush()
                await deliver(Array(zip(burst.map(\.item.id), updates)), outcome)
            }
        }
    }

    /// One burst: motion, the closer look on a few frames, carry-over, then the frames with a subject are analysed
    /// again with it. nil when stopped part-way (nothing is written then).
    func search(_ burst: [Entry]) async -> ([FrameAnalysis], Outcome)? {
        let started = DispatchTime.now().uptimeNanoseconds
        var outcome = Outcome(frames: burst.count)
        let motionConfig = MotionSubjectFinder.Config()
        // 1. Motion on small grey copies.
        var greys: [LumaImage] = []
        for entry in burst {
            if Task.isCancelled { return nil }
            let grey = try? await AnalysisGate.shared.run {
                let loaded = try await source.image(for: entry.item, maxPixelSize: motionPixelSize, purpose: .analysis)
                return LumaRenderer.render(loaded.image, region: NormRect(x: 0, y: 0, width: 1, height: 1), maxLongEdge: motionConfig.size)
            }
            guard let grey = grey ?? nil else { greys = []; break }
            greys.append(grey)
        }
        let sameSize = greys.count == burst.count && Set(greys.map { "\($0.width)x\($0.height)" }).count == 1
        let motion = sameSize ? MotionSubjectFinder.burst(greys, config: motionConfig)
            : MotionSubjectFinder.BurstMotion(boxes: burst.map { _ in nil }, movement: false)
        greys = []
        outcome.movement = motion.movement

        // 2. Frames that found their subject themselves anchor the rest. With none, the closer look on a few frames,
        // around the moving region or on overlapping tiles.
        let plan = SmallSubjectSearch.anchorPlan(burst.map(\.analysis), motion: motion.boxes)
        var detections = plan.anchors
        let anchored = !detections.isEmpty
        let blindTiles = SmallSubjectSearch.allowsBlindTiles(burst.map(\.analysis))
        let info = ProcessInfo.processInfo
        if !anchored, let detection, motion.found || blindTiles,
           Self.allowsCloserLook(thermal: info.thermalState, availableMB: AnalysisLoad.availableMemoryMB(),
                                 secondsSinceWarning: AnalysisMemoryPressure.shared.secondsSinceWarning()) {
            let frames = motion.found ? SmallSubjectSearch.detectorFrames(count: burst.count, motion: motion.boxes)
                : SmallSubjectSearch.detectorFrames(count: burst.count, motion: burst.map { _ in nil })
            for index in frames {
                if Task.isCancelled { return nil }
                let box = motion.boxes[index]
                let config = self.config
                let found: [SubjectDetection]? = try? await AnalysisGate.shared.run {
                    let loaded = try await source.image(for: burst[index].item, maxPixelSize: config.workingSize, purpose: .analysis)
                    return try await CullBlockingWork.run(.analysis) { () -> [SubjectDetection]? in
                        autoreleasepool {
                            let regions = box.map { [SmallSubjectTiles.focusRegion(around: $0, imageWidth: loaded.image.width, imageHeight: loaded.image.height)] }
                                ?? SmallSubjectTiles.grid()
                            guard let perRegion = detection.modelDetections(in: loaded.image, regions: regions) else { return nil }
                            return SmallSubjectTiles.merge(perRegion, minimumScore: box == nil ? SmallSubjectTiles.gridMinimumScore : SmallSubjectTiles.focusMinimumScore)
                        }
                    }
                }
                guard let found = found ?? nil else { continue }
                outcome.detectorFrames += 1
                if let best = SmallSubjectSearch.best(found) { detections[index] = best }
            }
        }

        // 3. Carry-over, then 4. the frames with a subject analysed again with it.
        let hints = SmallSubjectSearch.combine(count: burst.count, detections: detections, motion: motion.boxes)
        let found = hints.contains { $0 != nil }
        outcome.found = found
        var updates: [FrameAnalysis] = []
        for (index, entry) in burst.enumerated() {
            if Task.isCancelled { return nil }
            // A frame's own subject is not changed, unless it contradicts the moving subject (`anchorPlan`).
            let replaces = plan.replace.contains(index)
            guard !SmallSubjectSearch.hasOwnSubject(entry.analysis) || replaces, var hint = hints[index] else {
                updates.append(SmallSubjectSearch.mark(entry.analysis, source: nil, burstFound: found, movement: motion.movement))
                continue
            }
            hint.replacesDetector = replaces
            let config = self.config
            let analyzer = self.analyzer
            let redone: FrameAnalysis? = try? await AnalysisGate.shared.run {
                let loaded = try await source.image(for: entry.item, maxPixelSize: config.workingSize, purpose: .analysis)
                try Task.checkCancellation()
                return try await CullBlockingWork.run(.analysis) { try analyzer.analyze(loaded, config: config, hint: hint) }
            }
            if Task.isCancelled { return nil }
            guard var analysis = redone else {
                updates.append(SmallSubjectSearch.mark(entry.analysis, source: nil, burstFound: found, movement: motion.movement))
                continue
            }
            outcome.reanalysed += 1
            // Filled in later by their own passes; kept as they were.
            analysis.human = analysis.human ?? entry.analysis.human
            updates.append(SmallSubjectSearch.mark(analysis, source: analysis.subjectMethod == .burstTrack ? hint.source : nil,
                                                   burstFound: found, movement: motion.movement))
        }
        outcome.seconds = Double(DispatchTime.now().uptimeNanoseconds - started) / 1e9
        return (updates, outcome)
    }
}
