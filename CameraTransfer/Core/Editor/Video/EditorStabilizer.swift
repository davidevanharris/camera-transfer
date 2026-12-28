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

    /// The long edge frames are registered at. Registration only needs the coarse picture; full-size 4K frames
    /// (12 MB each, two held at once, plus Vision's own buffers) were read and compared before.
    static let registrationLongEdge = 640

    /// The size the reader scales frames to (stored orientation): at most `longEdge` on the long side, even sides
    /// of at least 2 px, never larger than the video itself. nil for a size that is not finite or not positive.
    static func registrationSize(for natural: CGSize, longEdge: Int = registrationLongEdge) -> CGSize? {
        let width = Double(natural.width), height = Double(natural.height)
        guard width.isFinite, height.isFinite, width >= 1, height >= 1, longEdge >= 2 else { return nil }
        let scale = min(1, Double(longEdge) / max(width, height))
        func even(_ value: Double) -> Int { max(2, Int.clamped((value * scale / 2).rounded(), to: 1...(1 << 15)) * 2) }
        return CGSize(width: even(width), height: even(height))
    }

    /// Analyses the clip's source range. `progress` gets 0...1.
    static func analyze(_ asset: AVAsset, range: EditorTimeRange, smoothing: Double = 1.0,
                        progress: @escaping @Sendable (Double) -> Void = { _ in }) async throws -> EditorStabilization {
        let (_, moves) = try await frameMoves(asset, range: range, progress: progress)
        let radius = max(1, Int.clamped((smoothing * 10).rounded(), to: 1...1000))
        let result = corrections(moves: moves.moves, radius: radius)
        let shake = moves.moves.map { abs($0.x) + abs($0.y) }.reduce(0, +) / Double(max(1, moves.moves.count))
        return EditorStabilization(sourceTimes: moves.times, correctionX: result.x, correctionY: result.y, strength: 1,
                                   zoom: result.zoom, summary: summary(reduction: result.reduction, zoom: result.zoom, shake: shake),
                                   enabled: true)
    }

    /// Frame-to-frame camera moves (fractions of the displayed frame, y up) of about ten frames a second, registered
    /// at `longEdge` (nil: the video's own size, for tests). Also returns the size the frames were registered at.
    static func frameMoves(_ asset: AVAsset, range: EditorTimeRange, longEdge: Int? = registrationLongEdge,
                           progress: @escaping @Sendable (Double) -> Void = { _ in })
        async throws -> (registeredAt: CGSize, moves: (times: [Double], moves: [(x: Double, y: Double)])) {
        guard let track = try await asset.loadTracks(withMediaType: .video).first else { throw EditorMediaError.noVideo }
        let (size, transform, fps) = try await track.load(.naturalSize, .preferredTransform, .nominalFrameRate)
        let frameRate = VideoFrameRate.usable(fps)
        let step = max(1, Int((frameRate / 10).rounded()))
        guard let registered = registrationSize(for: size, longEdge: longEdge ?? Int.clamped(Double(max(size.width, size.height)), to: 2...(1 << 15))) else {
            throw EditorMediaError.unreadable("video")
        }
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
            kCVPixelBufferWidthKey as String: Int(registered.width),
            kCVPixelBufferHeightKey as String: Int(registered.height)
        ])
        // Copies: the previous frame is kept while the next is read, and must not pin the reader's buffer pool.
        output.alwaysCopiesSampleData = true
        // `add` without this check raises an exception that ends the app.
        guard reader.canAdd(output) else { throw EditorMediaError.unreadable("video") }
        reader.add(output)
        reader.timeRange = range.cmTimeRange
        guard reader.startReading() else { throw reader.error ?? EditorMediaError.unreadable("video") }
        let handler = VNSequenceRequestHandler()
        // Moves are fractions of the frame, so the frame's registered size is the one to divide by.
        let display = CGRect(origin: .zero, size: registered).applying(transform)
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
        return (registered, (times, moves))
    }
}
