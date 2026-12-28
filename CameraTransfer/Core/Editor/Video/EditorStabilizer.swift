import Foundation
import AVFoundation
import Vision
import CoreImage

// Video editor: stabilisation analysis with Vision (on device). Each sampled frame is registered against the
// one before it (`VNTranslationalImageRegistrationRequest`), the camera path is smoothed, and the clip is
// moved by the difference and zoomed in so the edges stay covered.
//
// What it does not do, said plainly in the summary: it corrects sideways and up-down shake only. Rotation,
// zoom and rolling-shutter wobble are not corrected, and fast pans can make it worse (turn it off then).

enum EditorStabilizer {
    /// Pure: smoothed path by a centred moving average of `radius` samples each side.
    static func smooth(_ values: [Double], radius: Int) -> [Double] {
        guard radius > 0, values.count > 2 else { return values }
        var prefix = [0.0]
        for value in values { prefix.append(prefix[prefix.count - 1] + value) }
        return values.indices.map { index in
            let low = max(0, index - radius), high = min(values.count - 1, index + radius)
            return (prefix[high + 1] - prefix[low]) / Double(high - low + 1)
        }
    }

    /// Pure: from frame-to-frame moves (fractions of the frame, y up) to corrections, the zoom that hides the
    /// edges, and how much jitter was removed (0...1).
    static func corrections(moves: [(x: Double, y: Double)], radius: Int, maximumZoom: Double = 1.25)
        -> (x: [Double], y: [Double], zoom: Double, reduction: Double) {
        var pathX: [Double] = [0], pathY: [Double] = [0]
        for move in moves.dropFirst() {
            pathX.append(pathX[pathX.count - 1] + move.x)
            pathY.append(pathY[pathY.count - 1] + move.y)
        }
        if moves.isEmpty { return ([], [], 1, 0) }
        let smoothX = smooth(pathX, radius: radius), smoothY = smooth(pathY, radius: radius)
        var cx = zip(smoothX, pathX).map { $0 - $1 }
        var cy = zip(smoothY, pathY).map { $0 - $1 }
        let largest = max(cx.map(abs).max() ?? 0, cy.map(abs).max() ?? 0)
        var zoom = 1 + 2 * largest + 0.01
        if zoom > maximumZoom {
            // Limit the correction to what the zoom can hide.
            let limit = (maximumZoom - 1.01) / 2
            cx = cx.map { min(limit, max(-limit, $0)) }
            cy = cy.map { min(limit, max(-limit, $0)) }
            zoom = maximumZoom
        }
        func jitter(_ path: [Double]) -> Double {
            guard path.count > 2 else { return 0 }
            var total = 0.0
            for index in 1..<(path.count - 1) {
                let second = path[index - 1] - 2 * path[index] + path[index + 1]
                total += second * second
            }
            return sqrt(total / Double(path.count - 2))
        }
        let before = jitter(pathX) + jitter(pathY)
        let after = jitter(zip(pathX, cx).map { $0 + $1 }) + jitter(zip(pathY, cy).map { $0 + $1 })
        let reduction = before > 1e-9 ? max(0, min(1, 1 - after / before)) : 0
        return (cx, cy, zoom, reduction)
    }

    static func summary(reduction: Double, zoom: Double, shake: Double) -> String {
        let crop = Int(((zoom - 1) * 100).rounded())
        if shake < 0.0005 {
            return "Little shake found, so little changes. Rotation and rolling-shutter wobble are not corrected."
        }
        return "Shake reduced by about \(Int((reduction * 100).rounded())) % (sideways and up-down only; rotation and rolling-shutter wobble are not corrected). The picture is enlarged by \(crop) % to hide the edges."
    }

    /// Analyses the clip's source range. `progress` gets 0...1.
    static func analyze(_ asset: AVAsset, range: EditorTimeRange, smoothing: Double = 1.0,
                        progress: @escaping @Sendable (Double) -> Void = { _ in }) async throws -> EditorStabilization {
        guard let track = try await asset.loadTracks(withMediaType: .video).first else { throw EditorMediaError.noVideo }
        let (size, transform, fps) = try await track.load(.naturalSize, .preferredTransform, .nominalFrameRate)
        let frameRate = VideoFrameRate.usable(fps)
        let step = max(1, Int((frameRate / 10).rounded()))
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
        ])
        output.alwaysCopiesSampleData = false
        reader.add(output)
        reader.timeRange = range.cmTimeRange
        guard reader.startReading() else { throw reader.error ?? EditorMediaError.unreadable("video") }
        let handler = VNSequenceRequestHandler()
        let display = CGRect(origin: .zero, size: size).applying(transform)
        let displayWidth = max(1, abs(display.width)), displayHeight = max(1, abs(display.height))
        var previous: CVPixelBuffer?
        var times: [Double] = []
        var moves: [(x: Double, y: Double)] = []
        var index = 0
        let total = max(0.001, range.duration.seconds)
        while let sample = output.copyNextSampleBuffer() {
            try Task.checkCancellation()
            defer { index += 1 }
            guard index % step == 0, let buffer = CMSampleBufferGetImageBuffer(sample) else { continue }
            let time = CMSampleBufferGetPresentationTimeStamp(sample).seconds
            var move = (x: 0.0, y: 0.0)
            if let previous {
                let request = VNTranslationalImageRegistrationRequest(targetedCVPixelBuffer: buffer)
                try? handler.performBackgroundSafe([request], on: previous)
                if let observation = request.results?.first as? VNImageTranslationAlignmentObservation {
                    // Pixels in the stored orientation, y up -> displayed orientation, y up.
                    let t = observation.alignmentTransform
                    let down = CGPoint(x: t.tx, y: -t.ty)
                    let shown = CGPoint(x: transform.a * down.x + transform.c * down.y, y: transform.b * down.x + transform.d * down.y)
                    // The alignment moves this frame onto the previous one: the camera moved the other way.
                    move = (x: -Double(shown.x / displayWidth), y: Double(shown.y / displayHeight))
                }
            }
            previous = buffer
            times.append(time)
            moves.append(move)
            progress(min(1, (time - range.start.seconds) / total))
        }
        if reader.status == .failed { throw reader.error ?? EditorMediaError.unreadable("video") }
        let radius = max(1, Int((smoothing * 10).rounded()))
        let result = corrections(moves: moves, radius: radius)
        let shake = moves.map { abs($0.x) + abs($0.y) }.reduce(0, +) / Double(max(1, moves.count))
        return EditorStabilization(sourceTimes: times, correctionX: result.x, correctionY: result.y, strength: 1,
                                   zoom: result.zoom, summary: summary(reduction: result.reduction, zoom: result.zoom, shake: shake),
                                   enabled: true)
    }
}
