import Foundation

/// A luminance image, values 0...1, row-major, top row first.
struct LumaImage: Sendable {
    let width: Int
    let height: Int
    var pixels: [Float]

    init(width: Int, height: Int, pixels: [Float]) {
        precondition(pixels.count == width * height, "pixel count must match size")
        self.width = width
        self.height = height
        self.pixels = pixels
    }

    /// A size that is not positive, overflows or is over `AnalysisBudget` gives an empty 0 × 0 image (nothing allocated).
    init(width: Int, height: Int, fill: Float = 0) {
        guard let count = AnalysisBudget.pixelCount(width: width, height: height) else {
            self.init(width: 0, height: 0, pixels: [])
            return
        }
        self.init(width: width, height: height, pixels: [Float](repeating: fill, count: count))
    }

    subscript(x: Int, y: Int) -> Float {
        get { pixels[y * width + x] }
        set { pixels[y * width + x] = newValue }
    }
}

/// Focus and exposure measures of a region.
struct FocusMeasures: Equatable, Sendable {
    /// Noise-corrected gradient energy at two scales (geometric mean), divided by squared mean brightness.
    var sharpness: Double = 0
    var noiseSigma: Double = 0
    /// Structure-tensor anisotropy of the gradients (0 = edges in all directions, 1 = all in one direction).
    var anisotropy: Double = 0
    var mean: Double = 0
    var clippedHighlights: Double = 0
    var clippedShadows: Double = 0
    /// Texture-normalised sharpness: (sqrt(T1' × T2') / T8')², the fine-scale gradient energy relative to
    /// the energy of the structure that survives an 8× reduction. How much of the region is textured
    /// cancels out, so sky or water around the subject does not dilute it. 0 when the region has too
    /// little structure to judge (see `minStructure`).
    var detail: Double = 0
    /// T8' / (mean + 0.05)²: how much coarse structure the region has.
    var structure: Double = 0
}

/// Focus maths on luminance images. Pure and deterministic; used on the subject crop (working resolution)
/// and on the whole frame (lower resolution).
///
/// Sharpness = sqrt(T1' × T2') / (mean + 0.05)², where Ts is the (weighted) mean Sobel gradient energy at
/// scale s (1 = as given, 2 = 2×2 box-downsampled) and Ts' = max(0, Ts − 24σ²/s²) removes the energy that
/// white noise of standard deviation σ adds (a Sobel kernel's squared weights sum to 12 per axis). σ is
/// estimated with Immerkær's operator, which ignores straight edges. The coarse scale keeps high-ISO
/// grain from looking like detail; dividing by brightness makes it insensitive to exposure differences.
enum FocusMeasure {
    static let highlightClip: Float = 250.0 / 255.0
    static let shadowClip: Float = 5.0 / 255.0
    /// Below this much coarse structure (T8' / (mean + 0.05)²) a region is noise or flat: `detail` is 0.
    static let minStructure = 0.001

    static func measure(_ image: LumaImage, weights: [Float]? = nil) -> FocusMeasures {
        guard image.width >= 8, image.height >= 8 else { return FocusMeasures() }
        // Copies at half size and below: a third of the image again as Floats (weights as many again).
        AnalysisTrail.shared.note(.sharpness, width: image.width, height: image.height,
                                  bytes: image.pixels.count * MemoryLayout<Float>.size / 3 * (weights == nil ? 1 : 2))
        if let weights { precondition(weights.count == image.pixels.count, "weights must match the image") }
        var result = FocusMeasures()

        let stats = exposure(image, weights: weights)
        guard stats.totalWeight > 0 else { return result }
        result.mean = stats.mean
        result.clippedHighlights = stats.high
        result.clippedShadows = stats.low

        let sigma = noiseSigma(image, weights: weights)
        result.noiseSigma = sigma

        let fine = gradientEnergy(image, weights: weights)
        let coarseImage = downsample2(image)
        let coarseWeights = weights.map { downsampleWeights($0, width: image.width, height: image.height) }
        let coarse = gradientEnergy(coarseImage, weights: coarseWeights)

        let noiseEnergy = 24 * sigma * sigma
        let t1 = max(0, fine.energy - noiseEnergy)
        let t2 = max(0, coarse.energy - noiseEnergy / 4)
        let brightness = stats.mean + 0.05
        result.sharpness = (t1 * t2).squareRoot() / (brightness * brightness)

        // Texture-normalised detail: divide by the coarsest available level (8×, else 4×).
        var levelImage = coarseImage
        var levelWeights = coarseWeights
        var scale = 2.0
        var deepest: (energy: Double, scale: Double)?
        while scale < 8, levelImage.width / 2 >= 8, levelImage.height / 2 >= 8 {
            let next = downsample2(levelImage)
            levelWeights = levelWeights.map { downsampleWeights($0, width: levelImage.width, height: levelImage.height) }
            levelImage = next
            scale *= 2
            deepest = (gradientEnergy(levelImage, weights: levelWeights).energy, scale)
        }
        if let deepest {
            let td = max(0, deepest.energy - noiseEnergy / (deepest.scale * deepest.scale))
            result.structure = td / (brightness * brightness)
            if td > 0, result.structure >= minStructure {
                let ratio = min(1, (t1 * t2).squareRoot() / td)
                result.detail = ratio * ratio
            }
        }

        let trace = coarse.jxx + coarse.jyy
        if trace > 0 {
            let diff = coarse.jxx - coarse.jyy
            result.anisotropy = min(1, (diff * diff + 4 * coarse.jxy * coarse.jxy).squareRoot() / trace)
        }
        return result
    }

    /// Sharpness of each cell of a 3×3 grid, row-major (where in the frame the focus is).
    static func grid(_ image: LumaImage, cells: Int = 3) -> [Double] {
        // 1 to 32 cells a side: 0 would divide by zero, a huge count would be multiplied and allocated.
        let cells = min(max(1, cells), 32)
        var result: [Double] = []
        let cw = image.width / cells
        let ch = image.height / cells
        guard cw >= 8, ch >= 8 else { return [Double](repeating: 0, count: cells * cells) }
        for row in 0..<cells {
            for column in 0..<cells {
                var pixels = [Float](repeating: 0, count: cw * ch)
                for y in 0..<ch {
                    let source = (row * ch + y) * image.width + column * cw
                    for x in 0..<cw { pixels[y * cw + x] = image.pixels[source + x] }
                }
                result.append(measure(LumaImage(width: cw, height: ch, pixels: pixels)).sharpness)
            }
        }
        return result
    }

    // MARK: Building blocks

    struct ExposureStats {
        var mean: Double
        var high: Double
        var low: Double
        var totalWeight: Double
    }

    static func exposure(_ image: LumaImage, weights: [Float]?) -> ExposureStats {
        var sum = 0.0
        var total = 0.0
        var high = 0.0
        var low = 0.0
        image.pixels.withUnsafeBufferPointer { pixels in
            for index in 0..<pixels.count {
                let w = Double(weights?[index] ?? 1)
                if w <= 0 { continue }
                let v = pixels[index]
                sum += w * Double(v)
                total += w
                if v >= highlightClip { high += w }
                if v <= shadowClip { low += w }
            }
        }
        guard total > 0 else { return ExposureStats(mean: 0, high: 0, low: 0, totalWeight: 0) }
        return ExposureStats(mean: sum / total, high: high / total, low: low / total, totalWeight: total)
    }

    /// Immerkær (1996) fast noise variance estimation: σ = sqrt(π/2) / 6 × mean |I ∗ N|,
    /// N = [1 −2 1; −2 4 −2; 1 −2 1]. Straight edges cancel out.
    static func noiseSigma(_ image: LumaImage, weights: [Float]?) -> Double {
        let w = image.width
        let h = image.height
        // Under 3 × 3 there is no inner pixel (and `1..<(h - 1)` would stop the app).
        guard w >= 3, h >= 3, image.pixels.count >= w * h, weights.map({ $0.count >= w * h }) ?? true else { return 0 }
        var sum = 0.0
        var total = 0.0
        image.pixels.withUnsafeBufferPointer { p in
            for y in 1..<(h - 1) {
                let row = y * w
                for x in 1..<(w - 1) {
                    let index = row + x
                    let weight = Double(weights?[index] ?? 1)
                    if weight <= 0 { continue }
                    let a = p[index - w - 1] - 2 * p[index - w] + p[index - w + 1]
                    let b = -2 * p[index - 1] + 4 * p[index] - 2 * p[index + 1]
                    let c = p[index + w - 1] - 2 * p[index + w] + p[index + w + 1]
                    sum += weight * Double(abs(a + b + c))
                    total += weight
                }
            }
        }
        guard total > 0 else { return 0 }
        return (Double.pi / 2).squareRoot() / 6 * (sum / total)
    }

    struct GradientStats {
        var energy: Double = 0
        var jxx: Double = 0
        var jyy: Double = 0
        var jxy: Double = 0
    }

    /// Weighted mean Sobel energy (Gx² + Gy²) and the structure tensor sums.
    static func gradientEnergy(_ image: LumaImage, weights: [Float]?) -> GradientStats {
        let w = image.width
        let h = image.height
        guard w >= 3, h >= 3 else { return GradientStats() }
        var stats = GradientStats()
        var total = 0.0
        image.pixels.withUnsafeBufferPointer { p in
            for y in 1..<(h - 1) {
                let row = y * w
                for x in 1..<(w - 1) {
                    let index = row + x
                    let weight = Double(weights?[index] ?? 1)
                    if weight <= 0 { continue }
                    let tl = p[index - w - 1], tc = p[index - w], tr = p[index - w + 1]
                    let ml = p[index - 1], mr = p[index + 1]
                    let bl = p[index + w - 1], bc = p[index + w], br = p[index + w + 1]
                    let gx = Double((tr + 2 * mr + br) - (tl + 2 * ml + bl))
                    let gy = Double((bl + 2 * bc + br) - (tl + 2 * tc + tr))
                    stats.energy += weight * (gx * gx + gy * gy)
                    stats.jxx += weight * gx * gx
                    stats.jyy += weight * gy * gy
                    stats.jxy += weight * gx * gy
                    total += weight
                }
            }
        }
        guard total > 0 else { return GradientStats() }
        stats.energy /= total
        return stats
    }

    /// 2×2 box average (odd last row/column dropped).
    static func downsample2(_ image: LumaImage) -> LumaImage {
        let w = image.width / 2
        let h = image.height / 2
        guard w > 0, h > 0 else { return LumaImage(width: 0, height: 0, pixels: []) }
        var out = [Float](repeating: 0, count: w * h)
        let sw = image.width
        image.pixels.withUnsafeBufferPointer { p in
            for y in 0..<h {
                for x in 0..<w {
                    let i = (2 * y) * sw + 2 * x
                    out[y * w + x] = (p[i] + p[i + 1] + p[i + sw] + p[i + sw + 1]) * 0.25
                }
            }
        }
        return LumaImage(width: w, height: h, pixels: out)
    }

    /// Pixels of the subject far enough in from its outline to be measured: each weight becomes the smallest
    /// within `radius` pixels (a square minimum filter, done per axis). The outline itself mixes in the
    /// background, so a sharp background next to a soft subject would read as subject detail.
    static func eroded(_ weights: [Float], width: Int, height: Int, radius: Int) -> [Float] {
        guard radius > 0, width > 0, height > 0, weights.count == width * height else { return weights }
        var rows = weights
        for y in 0..<height {
            let row = y * width
            for x in 0..<width {
                var low = weights[row + x]
                for dx in max(0, x - radius)...min(width - 1, x + radius) where weights[row + dx] < low { low = weights[row + dx] }
                rows[row + x] = low
            }
        }
        var out = rows
        for y in 0..<height {
            for x in 0..<width {
                var low = rows[y * width + x]
                for dy in max(0, y - radius)...min(height - 1, y + radius) where rows[dy * width + x] < low { low = rows[dy * width + x] }
                out[y * width + x] = low
            }
        }
        return out
    }

    /// `eroded`, unless that leaves less than `minShare` of the weight (a thin or tiny subject): then the
    /// weights as they are.
    static func inner(_ weights: [Float], width: Int, height: Int, radius: Int, minShare: Float = 0.25) -> [Float] {
        let inside = eroded(weights, width: width, height: height, radius: radius)
        let before = weights.reduce(0, +)
        return before > 0 && inside.reduce(0, +) >= minShare * before ? inside : weights
    }

    static func downsampleWeights(_ weights: [Float], width: Int, height: Int) -> [Float] {
        downsample2(LumaImage(width: width, height: height, pixels: weights)).pixels
    }
}

/// A subject mask in normalised image coordinates (top row first), sampled to weight pixels.
struct SubjectMask: Sendable {
    let width: Int
    let height: Int
    /// 0...1 per cell.
    let values: [Float]

    /// Nearest-cell value at normalised (x, y); 0 outside a finite position (`Int(_:)` of NaN would stop the app).
    func value(atX x: Double, y: Double) -> Float {
        guard width > 0, height > 0, x.isFinite, y.isFinite, values.count >= width * height else { return 0 }
        // Clamped before the conversion: a far-off position must not overflow `Int`.
        let cx = Int(min(Double(width - 1), max(0, x * Double(width))))
        let cy = Int(min(Double(height - 1), max(0, y * Double(height))))
        return values[cy * width + cx]
    }

    /// Fraction of cells set (> 0.5).
    var areaFraction: Double {
        guard !values.isEmpty else { return 0 }
        return Double(values.filter { $0 > 0.5 }.count) / Double(values.count)
    }

    /// Bounding box of cells > 0.5, nil when empty.
    var boundingBox: NormRect? {
        var minX = width, minY = height, maxX = -1, maxY = -1
        for y in 0..<height {
            for x in 0..<width where values[y * width + x] > 0.5 {
                minX = min(minX, x)
                maxX = max(maxX, x)
                minY = min(minY, y)
                maxY = max(maxY, y)
            }
        }
        guard maxX >= 0 else { return nil }
        return NormRect(x: Double(minX) / Double(width),
                        y: Double(minY) / Double(height),
                        width: Double(maxX - minX + 1) / Double(width),
                        height: Double(maxY - minY + 1) / Double(height))
    }

    /// A rectangle as a mask (1 inside).
    static func box(_ rect: NormRect, resolution: Int = 64) -> SubjectMask {
        let resolution = min(1024, max(1, resolution))
        var values = [Float](repeating: 0, count: resolution * resolution)
        for y in 0..<resolution {
            let ny = (Double(y) + 0.5) / Double(resolution)
            guard ny >= rect.y, ny <= rect.y + rect.height else { continue }
            for x in 0..<resolution {
                let nx = (Double(x) + 0.5) / Double(resolution)
                if nx >= rect.x && nx <= rect.x + rect.width {
                    values[y * resolution + x] = 1
                }
            }
        }
        return SubjectMask(width: resolution, height: resolution, values: values)
    }

    /// Centre-weighted fallback: a Gaussian bump (σ = 0.2 of the frame) centred in the frame.
    static func centreWeighted(resolution: Int = 64) -> SubjectMask {
        let resolution = min(1024, max(1, resolution))
        var values = [Float](repeating: 0, count: resolution * resolution)
        for y in 0..<resolution {
            let dy = (Double(y) + 0.5) / Double(resolution) - 0.5
            for x in 0..<resolution {
                let dx = (Double(x) + 0.5) / Double(resolution) - 0.5
                values[y * resolution + x] = Float(exp(-(dx * dx + dy * dy) / (2 * 0.2 * 0.2)))
            }
        }
        return SubjectMask(width: resolution, height: resolution, values: values)
    }

    /// Per-pixel weights for an image (or a crop of it) of `width` × `height` pixels covering `region`
    /// of the frame. `inverted` weights the background instead.
    /// Empty (nothing allocated) when the size is not positive, overflows or is over `AnalysisBudget.maxPixels`:
    /// callers check the count and skip that measurement.
    func weights(width: Int, height: Int, region: NormRect = NormRect(x: 0, y: 0, width: 1, height: 1), inverted: Bool = false) -> [Float] {
        guard let count = AnalysisBudget.pixelCount(width: width, height: height) else { return [] }
        AnalysisTrail.shared.note(.weights, width: width, height: height, bytes: count * MemoryLayout<Float>.size)
        var result = [Float](repeating: 0, count: count)
        for y in 0..<height {
            let ny = region.y + (Double(y) + 0.5) / Double(height) * region.height
            for x in 0..<width {
                let nx = region.x + (Double(x) + 0.5) / Double(width) * region.width
                let v = value(atX: nx, y: ny)
                result[y * width + x] = inverted ? 1 - v : v
            }
        }
        return result
    }
}
