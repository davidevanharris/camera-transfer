import Foundation
import CoreGraphics

/// Focus peaking: marks the strongest in-focus edges. The threshold adapts to the image: the top
/// `fraction` of Sobel gradient magnitudes, but never below `minimumGradient` above the noise.
enum FocusPeaking {
    /// Long edge of the overlay (the review shows it stretched over the display image).
    static let overlaySize = 2048

    /// 0 / 1 per pixel (row-major, top row first): 1 where an edge is strong enough to peak.
    static func mask(_ image: LumaImage, fraction: Double = 0.04, minimumGradient: Double = 0.12) -> [UInt8] {
        let w = image.width
        let h = image.height
        var result = [UInt8](repeating: 0, count: w * h)
        guard w >= 3, h >= 3 else { return result }
        var magnitudes = [Float](repeating: 0, count: w * h)
        image.pixels.withUnsafeBufferPointer { p in
            for y in 1..<(h - 1) {
                for x in 1..<(w - 1) {
                    let i = y * w + x
                    let tl = p[i - w - 1], tc = p[i - w], tr = p[i - w + 1]
                    let ml = p[i - 1], mr = p[i + 1]
                    let bl = p[i + w - 1], bc = p[i + w], br = p[i + w + 1]
                    let gx: Float = (tr + 2 * mr + br) - (tl + 2 * ml + bl)
                    let gy: Float = (bl + 2 * bc + br) - (tl + 2 * tc + tr)
                    magnitudes[i] = (gx * gx + gy * gy).squareRoot()
                }
            }
        }
        let sigma = FocusMeasure.noiseSigma(image, weights: nil)
        // Sobel of white noise: each axis has σ × sqrt(12); 4× that magnitude is clearly not noise.
        let noiseFloor = 4 * sigma * 12.0.squareRoot() * 2.0.squareRoot()
        let threshold = max(Double(percentile(magnitudes, 1 - fraction)), minimumGradient, noiseFloor)
        for index in 0..<magnitudes.count where Double(magnitudes[index]) >= threshold && magnitudes[index] > 0 {
            result[index] = 1
        }
        return result
    }

    /// The value below which `q` (0...1) of the values fall (histogram, 1024 bins over 0...max).
    static func percentile(_ values: [Float], _ q: Double) -> Float {
        guard let maximum = values.max(), maximum > 0 else { return 0 }
        let bins = 1024
        var histogram = [Int](repeating: 0, count: bins)
        let scale = Float(bins - 1) / maximum
        for value in values {
            // Clamped before the conversion: `Int(_:)` of NaN (a NaN value, or infinity times a zero scale)
            // stops the app.
            let scaled = value * scale
            histogram[scaled.isNaN ? 0 : Int(min(Float(bins - 1), max(0, scaled)))] += 1
        }
        let target = Int((Double(values.count) * min(1, max(0, q))).rounded(.up))
        var seen = 0
        for (bin, count) in histogram.enumerated() {
            seen += count
            if seen >= target { return Float(bin) / scale }
        }
        return maximum
    }

    /// A transparent RGBA image with peaking pixels in `rgb` (0...255), same size as the mask.
    static func overlayImage(mask: [UInt8], width: Int, height: Int, rgb: (UInt8, UInt8, UInt8) = (255, 40, 40)) -> CGImage? {
        guard width > 0, height > 0, mask.count == width * height else { return nil }
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        for index in 0..<mask.count where mask[index] != 0 {
            // Premultiplied alpha, fully opaque.
            bytes[index * 4] = rgb.0
            bytes[index * 4 + 1] = rgb.1
            bytes[index * 4 + 2] = rgb.2
            bytes[index * 4 + 3] = 255
        }
        let data = Data(bytes) as CFData
        guard let provider = CGDataProvider(data: data) else { return nil }
        return CGImage(width: width,
                       height: height,
                       bitsPerComponent: 8,
                       bitsPerPixel: 32,
                       bytesPerRow: width * 4,
                       space: CGColorSpaceCreateDeviceRGB(),
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                       provider: provider,
                       decode: nil,
                       shouldInterpolate: false,
                       intent: .defaultIntent)
    }

    /// Peaking overlay for a decoded image (renders it to luminance at `overlaySize`).
    static func overlay(for image: CGImage, maxLongEdge: Int = overlaySize) -> CGImage? {
        let full = NormRect(x: 0, y: 0, width: 1, height: 1)
        guard let luma = LumaRenderer.render(image, region: full, maxLongEdge: maxLongEdge) else { return nil }
        return overlayImage(mask: mask(luma), width: luma.width, height: luma.height)
    }
}
