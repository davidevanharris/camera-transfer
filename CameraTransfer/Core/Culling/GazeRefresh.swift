import Foundation
import CoreGraphics
import Vision

// Looking at the camera for photos analysed earlier. Analyses saved before the gaze fields existed (head
// pose and pupils of each face) rank as "not measured". This refresh looks again, with the face requests
// only, at a small image of each such photo, and writes the result into the saved analysis: same analysis
// version, no other field changed. Everything runs on the device; nothing identifies anyone.

/// What one face request found for a face: where it is and how it is turned.
struct GazeObservation: Equatable, Sendable {
    var box: NormRect
    var yaw: Double?
    var pitch: Double?
    var pupilOffset: Double?
}

enum GazeRefresh {
    /// A face found again counts as the saved face when their boxes overlap at least this much.
    static let minOverlap = 0.3

    /// A saved face that is clear and has no gaze data, and that was not looked at by an earlier refresh.
    static func faceNeedsRefresh(_ face: CullFace) -> Bool {
        BestPeople.isClearFace(face) && face.gazeChecked != true && face.yaw == nil && face.pitch == nil && face.pupilOffset == nil
    }

    /// Photos worth a second look: at least one clear face that lacks gaze data.
    static func needsRefresh(_ analysis: FrameAnalysis) -> Bool {
        (analysis.faces ?? []).contains(where: faceNeedsRefresh)
    }

    /// The ids (in the order given) of the analyses that need the refresh.
    static func select(_ entries: [(id: CullContentID, analysis: FrameAnalysis)]) -> [CullContentID] {
        entries.filter { needsRefresh($0.analysis) }.map(\.id)
    }

    /// The analysis with the gaze fields filled in; every other field is exactly as it was. A saved face takes
    /// the values of the face found at the same place (never the other way round, and a value that was
    /// already there is kept). Every face is marked as looked at.
    static func merge(_ analysis: FrameAnalysis, gaze: [GazeObservation]) -> FrameAnalysis {
        guard var faces = analysis.faces, !faces.isEmpty else { return analysis }
        var taken = Set<Int>()
        for index in faces.indices {
            var best: (index: Int, overlap: Double)?
            for (candidate, found) in gaze.enumerated() where !taken.contains(candidate) {
                let overlap = VisionFrameAnalyzer.overlap(faces[index].box, found.box)
                if overlap >= minOverlap, overlap > (best?.overlap ?? 0) { best = (candidate, overlap) }
            }
            if let best {
                taken.insert(best.index)
                let found = gaze[best.index]
                if faces[index].yaw == nil { faces[index].yaw = found.yaw }
                if faces[index].pitch == nil { faces[index].pitch = found.pitch }
                if faces[index].pupilOffset == nil { faces[index].pupilOffset = found.pupilOffset }
            }
            faces[index].gazeChecked = true
        }
        var result = analysis
        result.faces = faces
        return result
    }

    /// "Checking faces in 1,240 photos".
    static func progressLine(photos: Int) -> String {
        "Checking faces in \(photos.formatted()) \(photos == 1 ? "photo" : "photos")"
    }
}

/// The two Vision requests that give head pose and pupils, on a small image.
enum GazeFaces {
    static let maxFaces = 12

    static func observe(_ image: CGImage) throws -> [GazeObservation] {
        let handler = VNImageRequestHandler(cgImage: image, orientation: .up, options: [:])
        let rectangles = VNDetectFaceRectanglesRequest()
        try handler.performBackgroundSafe([rectangles])
        let found = Array((rectangles.results ?? []).prefix(maxFaces))
        guard !found.isEmpty else { return [] }
        var pupils: [Double?] = found.map { _ in nil }
        let landmarks = VNDetectFaceLandmarksRequest()
        landmarks.inputFaceObservations = found
        if (try? handler.performBackgroundSafe([landmarks])) != nil, let results = landmarks.results, results.count == found.count {
            for (index, result) in results.enumerated() {
                if let marks = result.landmarks { pupils[index] = VisionFrameAnalyzer.pupilOffset(marks) }
            }
        }
        return found.enumerated().map { index, face in
            let b = face.boundingBox
            return GazeObservation(box: NormRect(x: Double(b.minX), y: Double(1 - b.maxY), width: Double(b.width), height: Double(b.height)),
                                   yaw: face.yaw?.doubleValue, pitch: face.pitch?.doubleValue, pupilOffset: pupils[index])
        }
    }
}

/// Runs the refresh over photos: small image, face requests, cache write, in bounded concurrency that obeys
/// `AnalysisLoad` (heat, Low Power Mode, scrolling). Cancel the calling task to stop; results are written to
/// the cache as they come, so a stopped run goes on where it stopped.
struct GazeRefresher: Sendable {
    let source: CullSource
    let cache: CullAnalysisCache
    /// The long edge of the image the faces are found in.
    var maxPixelSize = 800
    var batchInterval: TimeInterval = 0.5
    var batchSize = 24

    typealias Entry = (item: CullItem, analysis: FrameAnalysis)

    /// `deliver` gets how many photos are done and the analyses that changed since the last call.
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
                        try AnalysisTrail.shared.run(job: .gaze, photoHash: AnalysisCrashLoop.hash(entry.item.analysisKey)) {
                            AnalysisTrail.shared.note(.gaze, width: loaded.image.width, height: loaded.image.height)
                            return try autoreleasepool { try GazeFaces.observe(loaded.image) }
                        }
                    }
                }
                let updated = GazeRefresh.merge(entry.analysis, gaze: found)
                cache.store(updated, forKey: entry.item.analysisKey)
                return (entry.item.id, updated)
            } catch {
                // Not readable now (an original in iCloud, a file that is gone): left as it was.
                return (entry.item.id, nil)
            }
        }
        var done = 0
        var pending: [(CullContentID, FrameAnalysis)] = []
        var lastDelivery = Date()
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
                if pending.count >= batchSize || (!pending.isEmpty && Date().timeIntervalSince(lastDelivery) >= batchInterval) {
                    let batch = pending
                    pending = []
                    lastDelivery = Date()
                    await deliver(done, batch)
                }
            }
        }
        cache.flush()
        await deliver(done, pending)
    }
}
