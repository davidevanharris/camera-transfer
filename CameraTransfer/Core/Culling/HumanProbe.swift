import Foundation
import CoreGraphics
import Vision

// The two cheap Vision requests behind `HumanEvidence` (hand pose, body pose; both iOS 14 and later, so
// available at the iOS 17 deployment target), and the refresh that adds them to analyses saved before they
// existed. Same pattern as `GazeRefresh`: a small image, only these requests, the saved analysis written back
// with every other field as it was and the same analysis version. Everything runs on the device; nothing
// identifies anyone.

enum HumanProbe {
    /// Joints below this confidence are ignored.
    static let minJointConfidence: Float = 0.3
    static let maxHands = 4

    /// Pose boxes in frame coordinates (top-left origin) from recognised joints (Vision's origin is bottom-left).
    static func poseBox(_ points: [VNRecognizedPoint]) -> HumanPoseBox? {
        let good = points.filter { $0.confidence >= minJointConfidence }
        guard !good.isEmpty else { return nil }
        let xs = good.map { Double($0.location.x) }
        let ys = good.map { 1 - Double($0.location.y) }
        guard let minX = xs.min(), let maxX = xs.max(), let minY = ys.min(), let maxY = ys.max() else { return nil }
        return HumanPoseBox(box: NormRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY), joints: good.count)
    }

    static func observe(handler: VNImageRequestHandler) -> HumanEvidence {
        var result = HumanEvidence()
        let hands = VNDetectHumanHandPoseRequest()
        hands.maximumHandCount = maxHands
        if (try? handler.performBackgroundSafe([hands])) != nil, let found = hands.results {
            result.hands = found.compactMap { observation in
                (try? observation.recognizedPoints(.all)).flatMap { poseBox(Array($0.values)) }
            }
        }
        let bodies = VNDetectHumanBodyPoseRequest()
        if (try? handler.performBackgroundSafe([bodies])) != nil, let found = bodies.results {
            result.bodies = found.prefix(maxHands).compactMap { observation in
                (try? observation.recognizedPoints(.all)).flatMap { poseBox(Array($0.values)) }
            }
        }
        return result
    }

    static func observe(_ image: CGImage) -> HumanEvidence {
        observe(handler: VNImageRequestHandler(cgImage: image, orientation: .up, options: [:]))
    }
}

enum HumanRefresh {
    /// A saved animal result with no hand / body pose evidence yet. Photos you marked "Treat as animal" are left alone.
    static func needsRefresh(_ analysis: FrameAnalysis) -> Bool {
        guard let kind = analysis.kind, kind.kind == .animal, kind.source != .you else { return false }
        return analysis.human == nil
    }

    static func select(_ entries: [(id: CullContentID, analysis: FrameAnalysis)]) -> [CullContentID] {
        entries.filter { needsRefresh($0.analysis) }.map(\.id)
    }

    /// The analysis with the pose evidence filled in; every other field is exactly as it was. An empty result is
    /// still stored, so the photo is not looked at again.
    static func merge(_ analysis: FrameAnalysis, human: HumanEvidence) -> FrameAnalysis {
        var result = analysis
        result.human = human
        return result
    }

    /// "Checking for people in 40 photos".
    static func progressLine(photos: Int) -> String {
        "Checking for people in \(photos.formatted()) \(photos == 1 ? "photo" : "photos")"
    }
}

/// Runs the refresh over photos with bounded concurrency that obeys `AnalysisLoad`. Cancel the calling task to
/// stop; results are written to the cache as they come, so a stopped run goes on where it stopped.
struct HumanRefresher: Sendable {
    let source: CullSource
    let cache: CullAnalysisCache
    var maxPixelSize = 800
    var batchSize = 12

    typealias Entry = (item: CullItem, analysis: FrameAnalysis)

    func run(_ work: [Entry], deliver: @escaping @Sendable (Int, [(CullContentID, FrameAnalysis)]) async -> Void) async {
        guard !work.isEmpty else { return }
        let source = self.source
        let cache = self.cache
        let size = maxPixelSize
        let job: @Sendable (Entry) async -> (CullContentID, FrameAnalysis?) = { entry in
            if Task.isCancelled { return (entry.item.id, nil) }
            // A photo whose analysis ended the app twice is left as it is (AnalysisCrashLoop).
            if AnalysisCrashLoop.shared.shouldGiveUp(analysisKey: entry.item.analysisKey) { return (entry.item.id, nil) }
            do {
                // The same app-wide limit as the main analysis (`AnalysisGate`).
                let found = try await AnalysisGate.shared.run {
                    let loaded = try await source.image(for: entry.item, maxPixelSize: size, purpose: .analysis)
                    try Task.checkCancellation()
                    return try await CullBlockingWork.run(.analysis) {
                        AnalysisTrail.shared.run(job: .peopleCheck, photoHash: AnalysisCrashLoop.hash(entry.item.analysisKey)) {
                            AnalysisTrail.shared.note(.humanProbe, width: loaded.image.width, height: loaded.image.height)
                            return autoreleasepool { HumanProbe.observe(loaded.image) }
                        }
                    }
                }
                let updated = HumanRefresh.merge(entry.analysis, human: found)
                cache.store(updated, forKey: entry.item.analysisKey)
                return (entry.item.id, updated)
            } catch {
                return (entry.item.id, nil)
            }
        }
        var done = 0
        var pending: [(CullContentID, FrameAnalysis)] = []
        await withTaskGroup(of: (CullContentID, FrameAnalysis?).self) { group in
            var next = 0
            var inFlight = 0
            while next < work.count && inFlight < AnalysisLoad.currentConcurrency() {
                let entry = work[next]
                next += 1
                inFlight += 1
                group.addTask { await job(entry) }
            }
            while let finished = await group.next() {
                inFlight -= 1
                if Task.isCancelled {
                    group.cancelAll()
                } else {
                    done += 1
                    if let analysis = finished.1 { pending.append((finished.0, analysis)) }
                    while next < work.count && inFlight < AnalysisLoad.currentConcurrency() {
                        let entry = work[next]
                        next += 1
                        inFlight += 1
                        group.addTask { await job(entry) }
                    }
                }
                if pending.count >= batchSize {
                    let batch = pending
                    pending = []
                    await deliver(done, batch)
                }
            }
        }
        cache.flush()
        await deliver(done, pending)
    }
}
