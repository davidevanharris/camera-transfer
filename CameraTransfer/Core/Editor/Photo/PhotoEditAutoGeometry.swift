import Foundation
import CoreImage
import CoreGraphics
import Vision

// Automatic straightening and perspective. Both are estimates and the UI says what they were
// based on:
// - Straighten: Vision's horizon detection (VNDetectHorizonRequest).
// - Perspective: the app's own line analysis: edges that should be vertical (or horizontal) are
//   found from image gradients, and how much they lean in proportion to their distance from the
//   centre gives the keystone correction. Photos without clear straight lines give no result.

enum PhotoEditAutoGeometry {
    struct Result: Equatable, Sendable {
        var value: Double
        /// Edge samples (or 1 for Vision) the estimate rests on.
        var evidence: Int
    }

    // MARK: Horizon (Vision)

    /// The horizon's angle as Vision reports it, in degrees, or nil.
    static func horizonDegrees(_ image: CGImage) -> Double? {
        // Vision's horizon detector transforms its whole input (an FFT); a crash report ends inside it. It gets
        // only an image of a sane size and shape (the editor hands over at most about 1024 px).
        guard horizonInputUsable(width: image.width, height: image.height) else { return nil }
        let request = VNDetectHorizonRequest()
        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        do {
            try handler.performBackgroundSafe([request])
        } catch {
            return nil
        }
        guard let horizon = request.results?.first else { return nil }
        let degrees = Double(horizon.angle) * 180 / .pi
        return abs(degrees) < 45 ? degrees : nil
    }

    /// Sides of an image Vision's horizon detector is given: each at least 64 px, the long one at most 2048 px,
    /// and no thinner than 1 : 8 (a sliver has no horizon to find).
    static func horizonInputUsable(width: Int, height: Int) -> Bool {
        let short = min(width, height), long = max(width, height)
        return short >= 64 && long <= 2048 && long <= short * 8
    }

    /// Degrees for `PhotoEditGeometry.straighten` that level the horizon Vision finds, or nil.
    /// The direction is checked rather than assumed: the photo is turned both ways and Vision is
    /// asked again; the turn that leaves the smaller tilt wins.
    static func straightenDegrees(for image: CGImage) -> Double? {
        guard let found = horizonDegrees(image) else { return nil }
        return chooseDirection(found: found) { candidate in
            var g = PhotoEditGeometry()
            g.straighten = candidate
            let turned = PhotoEditRenderer.applyGeometry(CIImage(cgImage: image), geometry: g, includeCrop: false)
            guard let cg = PhotoEditRenderService.shared.bitmap(turned, measure: false)?.image else { return nil }
            return horizonDegrees(cg)
        }
    }

    /// Of `found` and `-found`, the straighten value after which `measure` (the tilt left over)
    /// is smaller. Pure apart from `measure`, for tests.
    static func chooseDirection(found: Double, measure: (Double) -> Double?) -> Double {
        if abs(found) < 0.2 { return 0 }
        var best: (degrees: Double, residual: Double)?
        for candidate in [found, -found] {
            let residual = abs(measure(candidate) ?? 45)
            if best == nil || residual < best!.residual { best = (candidate, residual) }
        }
        return best?.degrees ?? found
    }

    // MARK: Lines

    /// Grey values (0...1), rows top to bottom, of `image` scaled to at most `maxSide`.
    static func grey(_ image: CIImage, context: CIContext, maxSide: CGFloat = 480) -> (values: [Float], width: Int, height: Int)? {
        let fitted = PhotoEditRenderService.fit(image, longEdge: maxSide)
        let e = fitted.extent.integral
        let w = Int(e.width), h = Int(e.height)
        guard w >= 16, h >= 16, let space = CGColorSpace(name: CGColorSpace.linearGray) else { return nil }
        var values = [Float](repeating: 0, count: w * h)
        values.withUnsafeMutableBytes { raw in
            guard let base = raw.baseAddress else { return }
            context.render(fitted, toBitmap: base, rowBytes: w * 4, bounds: e, format: .Rf, colorSpace: space)
        }
        return (values, w, h)
    }

    /// Separable Gaussian blur (sigma 1 pixel), edges clamped.
    static func blurred(_ input: [Float], width: Int, height: Int) -> [Float] {
        let kernel: [Float] = [0.0545, 0.2442, 0.4026, 0.2442, 0.0545]
        var temp = [Float](repeating: 0, count: input.count)
        var out = [Float](repeating: 0, count: input.count)
        for y in 0..<height {
            for x in 0..<width {
                var acc: Float = 0
                for i in 0..<5 {
                    let xx = min(width - 1, max(0, x + i - 2))
                    acc += kernel[i] * input[y * width + xx]
                }
                temp[y * width + x] = acc
            }
        }
        for y in 0..<height {
            for x in 0..<width {
                var acc: Float = 0
                for i in 0..<5 {
                    let yy = min(height - 1, max(0, y + i - 2))
                    acc += kernel[i] * temp[yy * width + x]
                }
                out[y * width + x] = acc
            }
        }
        return out
    }

    /// Keystone corrections from straight edges in a grey image (rows top to bottom).
    /// `vertical` and `horizontal` are values for `PhotoEditGeometry.perspectiveVertical` /
    /// `perspectiveHorizontal`, nil when too few clear edges were found.
    static func perspective(grey: [Float], width: Int, height: Int, minimumEvidence: Int = 150) -> (vertical: Result?, horizontal: Result?) {
        guard width >= 16, height >= 16, grey.count == width * height else { return (nil, nil) }
        // A light blur first: Sobel directions on sharp, pixel-stepped edges lean towards the axes,
        // which made the estimate about 20% short.
        let grey = blurred(grey, width: width, height: height)
        var magnitudes: [Float] = []
        magnitudes.reserveCapacity(width * height / 4)
        struct Sample { var u: Double; var f: Double; var slope: Double; var weight: Double; var vertical: Bool }
        var samples: [Sample] = []
        let cx = Double(width - 1) / 2, cy = Double(height - 1) / 2
        func at(_ x: Int, _ y: Int) -> Float { grey[y * width + x] }
        var gradients: [(x: Int, y: Int, gx: Float, gy: Float, m: Float)] = []
        for y in 1..<(height - 1) {
            for x in 1..<(width - 1) {
                // Sobel, with y pointing up (rows run downwards, so the sign of gy is flipped).
                let topLeft: Float = at(x - 1, y - 1), top: Float = at(x, y - 1), topRight: Float = at(x + 1, y - 1)
                let left: Float = at(x - 1, y), right: Float = at(x + 1, y)
                let bottomLeft: Float = at(x - 1, y + 1), bottom: Float = at(x, y + 1), bottomRight: Float = at(x + 1, y + 1)
                let rightColumn: Float = topRight + 2 * right + bottomRight
                let leftColumn: Float = topLeft + 2 * left + bottomLeft
                let gx: Float = rightColumn - leftColumn
                let bottomRow: Float = bottomLeft + 2 * bottom + bottomRight
                let topRow: Float = topLeft + 2 * top + topRight
                let gyDown: Float = bottomRow - topRow
                let gy = -gyDown
                let m = (gx * gx + gy * gy).squareRoot()
                if m > 0.05 {
                    gradients.append((x, y, gx, gy, m))
                    magnitudes.append(m)
                }
            }
        }
        guard magnitudes.count > minimumEvidence else { return (nil, nil) }
        // Keep the strongest quarter of edges.
        let threshold = magnitudes.sorted()[magnitudes.count * 3 / 4]
        for g in gradients where g.m >= threshold {
            let xUp = Double(g.x) - cx
            let yUp = cy - Double(g.y)
            if abs(g.gx) > 3 * abs(g.gy) {
                // A near-vertical edge: its direction is (-gy, gx); lean dx/dy = -gy / gx.
                let lean = -Double(g.gy) / Double(g.gx)
                if abs(xUp) > 0.12 * Double(width) {
                    // f: height of the pixel above the bottom row, 0...1.
                    samples.append(Sample(u: xUp, f: Double(height - 1 - g.y) / Double(height - 1), slope: lean, weight: Double(g.m), vertical: true))
                }
            } else if abs(g.gy) > 3 * abs(g.gx) {
                // A near-horizontal edge: slope dy/dx = -gx / gy.
                let slope = -Double(g.gx) / Double(g.gy)
                if abs(yUp) > 0.12 * Double(height) {
                    // f: distance of the pixel from the left column, 0...1.
                    samples.append(Sample(u: yUp, f: Double(g.x) / Double(width - 1), slope: slope, weight: Double(g.m), vertical: false))
                }
            }
        }
        // A line whose offset from the centre is u0 at the bottom (left) and u0 (1 - k) at the top
        // (right) has, at a pixel a fraction f of the way along, offset u = u0 (1 - k f) and lean
        // -k u0 / L. So k = r L / (1 + r L f) with r = -lean / u. The robust estimate is the
        // weighted median of k over all edge pixels.
        func estimate(_ list: [Sample], length: Double) -> (Double, Int)? {
            guard list.count >= minimumEvidence else { return nil }
            let ks = list.compactMap { s -> (k: Double, weight: Double)? in
                let r = -s.slope / s.u
                let denominator = 1 + r * length * s.f
                guard abs(denominator) > 0.2 else { return nil }
                let k = r * length / denominator
                return abs(k) < 0.9 ? (k, s.weight) : nil
            }.sorted { $0.k < $1.k }
            guard ks.count >= minimumEvidence else { return nil }
            let total = ks.reduce(0) { $0 + $1.weight }
            var running = 0.0
            for item in ks {
                running += item.weight
                if running >= total / 2 { return (item.k, ks.count) }
            }
            return nil
        }
        /// The slider value that makes lines converging by k parallel: widen the narrow end by
        /// 1 / (1 - k) (k > 0) or the other end by 1 - k (k < 0); the quad widens each side by
        /// 0.3 x value / 100 of the frame.
        func sliderValue(_ k: Double) -> Double {
            let widening = k >= 0 ? k / (1 - k) : k
            return min(max(widening / 0.6 * 100, -100), 100)
        }
        var vertical: Result?
        if let found = estimate(samples.filter { $0.vertical }, length: Double(height - 1)) {
            vertical = Result(value: sliderValue(found.0), evidence: found.1)
        }
        var horizontal: Result?
        if let found = estimate(samples.filter { !$0.vertical }, length: Double(width - 1)) {
            horizontal = Result(value: sliderValue(found.0), evidence: found.1)
        }
        return (vertical, horizontal)
    }
}
