import Foundation

// Scene measures for landscapes and architecture, on the whole-frame luminance image: how level the
// horizon is, whether verticals lean or converge (keystoning), clipped sky, contrast (haze) and how sharp
// the corners are relative to the centre. Pure and deterministic. On the device Vision's horizon request
// is preferred for the horizon; the edge-based estimate here is the fallback and the only source for
// verticals.

/// Whole-frame measures, cached with the analysis.
struct SceneMeasures: Codable, Hashable, Sendable {
    /// Horizon tilt in degrees (sign: + = the right side is higher); nil when no clear horizon was found.
    var horizonTilt: Double?
    /// "vision" (VNDetectHorizonRequest) or "edges" (this file).
    var horizonSource: String?
    /// Mean lean of near-vertical lines from vertical, in degrees; nil without enough vertical lines.
    var verticalTilt: Double?
    /// Half the difference between the left and right halves' vertical leans (keystoning), degrees.
    var verticalConvergence: Double?
    /// Share of the top third of the frame clipped to white.
    var skyClipped: Double = 0
    /// Luminance range between the 1st and 99th percentile (0...1): low = flat or hazy.
    var contrastRange: Double = 0
    /// Texture-normalised detail of the whole frame (`FocusMeasures.detail`).
    var frameDetail: Double = 0
    /// Mean sharpness of the four corner cells / the centre cell (3×3 grid).
    var cornerToCentre: Double?
}

enum SceneGeometry {
    /// Edges weaker than this (luma difference over 2 px) are ignored.
    static let minEdge: Float = 0.06
    /// A direction counts when at least this share of all edge energy lies within ±1.5° of it.
    static let minSupport = 0.06
    /// Lines within this many degrees of horizontal / vertical are considered.
    static let window = 20.0

    static func measure(_ frame: LumaImage, grid: [Double]? = nil) -> SceneMeasures {
        var result = SceneMeasures()
        guard frame.width >= 16, frame.height >= 16 else { return result }
        let lines = lineAngles(frame)
        result.horizonTilt = lines.horizontal
        if lines.horizontal != nil { result.horizonSource = "edges" }
        switch (lines.left, lines.right) {
        case let (l?, r?):
            result.verticalTilt = (l + r) / 2
            result.verticalConvergence = abs(l - r) / 2
        case let (l?, nil):
            result.verticalTilt = l
        case let (nil, r?):
            result.verticalTilt = r
        case (nil, nil):
            break
        }
        result.skyClipped = skyClipped(frame)
        result.contrastRange = contrastRange(frame)
        result.frameDetail = FocusMeasure.measure(frame).detail
        let cells = grid ?? FocusMeasure.grid(frame)
        if cells.count == 9, cells[4] > 0 {
            result.cornerToCentre = (cells[0] + cells[2] + cells[6] + cells[8]) / 4 / cells[4]
        }
        return result
    }

    /// Dominant near-horizontal line angle (whole frame) and near-vertical leans (left and right halves),
    /// degrees; nil where there is not enough support.
    static func lineAngles(_ image: LumaImage) -> (horizontal: Double?, left: Double?, right: Double?) {
        let bins = Int(window * 2 / 0.5) + 1  // 0.5° bins over ±window
        var horizontal = [Double](repeating: 0, count: bins)
        var left = [Double](repeating: 0, count: bins)
        var right = [Double](repeating: 0, count: bins)
        var total = 0.0
        var totalLeft = 0.0
        var totalRight = 0.0
        let w = image.width, h = image.height
        guard w >= 3, h >= 3, image.pixels.count >= w * h else { return (nil, nil, nil) }
        let half = w / 2
        for y in 1..<(h - 1) {
            for x in 1..<(w - 1) {
                let gx = image.pixels[y * w + x + 1] - image.pixels[y * w + x - 1]
                let gy = image.pixels[(y + 1) * w + x] - image.pixels[(y - 1) * w + x]
                let m2 = Double(gx * gx + gy * gy)
                guard m2 >= Double(minEdge * minEdge) else { continue }
                total += m2
                if x < half { totalLeft += m2 } else { totalRight += m2 }
                // Line direction (−gy, gx); doubled angle folds the 180° ambiguity. Image y points down,
                // so the angle is negated to make "+" mean the right side is higher.
                let c2 = Double(gy * gy - gx * gx)
                let s2 = Double(-2 * gx * gy)
                let alpha = -0.5 * atan2(s2, c2) * 180 / .pi  // (−90, 90]
                if abs(alpha) <= window {
                    horizontal[bin(alpha)] += m2
                } else if abs(alpha) >= 90 - window {
                    let lean = alpha > 0 ? alpha - 90 : alpha + 90
                    if x < half { left[bin(lean)] += m2 } else { right[bin(lean)] += m2 }
                }
            }
        }
        return (peak(horizontal, total: total), peak(left, total: totalLeft), peak(right, total: totalRight))
    }

    private static func bin(_ angle: Double) -> Int {
        // Clamped as a Double first: a NaN or huge angle must not reach `Int(_:)`.
        Int.clamped(((angle + window) / 0.5).rounded(), to: 0...Int(window * 2 / 0.5))
    }

    /// The smoothed histogram's peak, refined by the weighted mean within ±1.5°; nil without support.
    static func peak(_ histogram: [Double], total: Double) -> Double? {
        guard total > 0, histogram.count >= 7 else { return nil }
        var smoothed = histogram
        for index in histogram.indices {
            var sum = 0.0
            for k in max(0, index - 1)...min(histogram.count - 1, index + 1) { sum += histogram[k] }
            smoothed[index] = sum
        }
        guard let best = smoothed.indices.max(by: { smoothed[$0] < smoothed[$1] }) else { return nil }
        var weight = 0.0
        var moment = 0.0
        for k in max(0, best - 3)...min(histogram.count - 1, best + 3) {
            weight += histogram[k]
            moment += histogram[k] * (Double(k) * 0.5 - window)
        }
        guard weight / total >= minSupport, weight > 0 else { return nil }
        return moment / weight
    }

    /// Share of the top third clipped to white.
    static func skyClipped(_ image: LumaImage) -> Double {
        let rows = max(1, image.height / 3)
        var clipped = 0
        for index in 0..<(rows * image.width) where image.pixels[index] >= FocusMeasure.highlightClip { clipped += 1 }
        return Double(clipped) / Double(rows * image.width)
    }

    /// 99th minus 1st percentile of luminance.
    static func contrastRange(_ image: LumaImage) -> Double {
        var histogram = [Int](repeating: 0, count: 256)
        for value in image.pixels { histogram[Int.clamped(Double(value) * 255, to: 0...255)] += 1 }
        let count = image.pixels.count
        var seen = 0
        var low: Int?
        var high = 255
        for (level, n) in histogram.enumerated() {
            seen += n
            if low == nil && Double(seen) >= 0.01 * Double(count) { low = level }
            if Double(seen) >= 0.99 * Double(count) { high = level; break }
        }
        return Double(high - (low ?? 0)) / 255
    }
}
