import Foundation
import CoreImage
import CoreGraphics
import simd

// Turning a rendered Core Image recipe into pixels: one Metal-backed CIContext with a half-float
// (extended range) working format, display bitmaps with their histogram and waveform, proxies,
// and colour sampling for the white-balance picker.

/// Histogram, clipping and waveform of a rendered bitmap.
struct PhotoEditHistogram: Equatable, Sendable {
    static let bins = 256
    var red = [Int](repeating: 0, count: 256)
    var green = [Int](repeating: 0, count: 256)
    var blue = [Int](repeating: 0, count: 256)
    var luma = [Int](repeating: 0, count: 256)
    var samples = 0
    /// Share of samples with a channel at 255.
    var highlightClipped: Double = 0
    /// Share of samples with a channel at 0.
    var shadowClipped: Double = 0
    /// Luminance waveform: `waveformColumns` x `waveformRows` counts, row 0 = black.
    var waveform: [UInt32] = []
    var waveformColumns = 0
    var waveformRows = 0

    static let empty = PhotoEditHistogram()

    /// From RGBA8 pixels (premultiplied, opaque photos), sampling at most `sampleLimit` pixels.
    static func compute(pixels: UnsafeRawBufferPointer, width: Int, height: Int, bytesPerRow: Int,
                        sampleLimit: Int = 400_000, waveformColumns: Int = 192, waveformRows: Int = 96) -> PhotoEditHistogram {
        var h = PhotoEditHistogram()
        guard width > 0, height > 0, pixels.count >= bytesPerRow * height else { return h }
        let total = width * height
        let stride = max(1, Int((Double(total) / Double(sampleLimit)).squareRoot().rounded(.up)))
        let columns = min(waveformColumns, width)
        let rows = waveformRows
        var wave = [UInt32](repeating: 0, count: columns * rows)
        var highlight = 0, shadow = 0, count = 0
        for y in Swift.stride(from: 0, to: height, by: stride) {
            let row = y * bytesPerRow
            for x in Swift.stride(from: 0, to: width, by: stride) {
                let i = row + x * 4
                let r = Int(pixels[i]), g = Int(pixels[i + 1]), b = Int(pixels[i + 2])
                let l = min(255, (2126 * r + 7152 * g + 722 * b + 5000) / 10000)
                h.red[r] += 1
                h.green[g] += 1
                h.blue[b] += 1
                h.luma[l] += 1
                if r == 255 || g == 255 || b == 255 { highlight += 1 }
                if r == 0 || g == 0 || b == 0 { shadow += 1 }
                let column = min(columns - 1, x * columns / width)
                let level = min(rows - 1, l * rows / 256)
                wave[level * columns + column] &+= 1
                count += 1
            }
        }
        h.samples = count
        h.highlightClipped = count > 0 ? Double(highlight) / Double(count) : 0
        h.shadowClipped = count > 0 ? Double(shadow) / Double(count) : 0
        h.waveform = wave
        h.waveformColumns = columns
        h.waveformRows = rows
        return h
    }

    /// "0.4% of the photo is pure white in at least one channel" (pure, for tests and VoiceOver).
    static func clippingSentence(highlights: Double, shadows: Double) -> String {
        func percent(_ v: Double) -> String {
            v < 0.001 ? "none" : (v < 0.01 ? String(format: "%.1f%%", v * 100) : "\(Int((v * 100).rounded()))%")
        }
        return "Clipped highlights: \(percent(highlights)). Clipped shadows: \(percent(shadows))."
    }
}

/// A rendered display bitmap (RGBA8, Display P3) and what was measured on it.
struct PhotoEditBitmap {
    let image: CGImage
    let width: Int
    let height: Int
    let pixels: Data
    let histogram: PhotoEditHistogram
}

final class PhotoEditRenderService: @unchecked Sendable {
    static let shared = PhotoEditRenderService()

    /// The preview context; a CPU one while the app is in the background (the GPU is not available
    /// there, and a render or save still under way when the person leaves goes on).
    var context: CIContext { BackgroundCompute.cpuOnly && !injected ? cpuContext : gpuContext }
    /// For full-resolution saves: keeps no intermediate images, so a 60 MP render does not hold
    /// several full-size buffers in the cache shared with the preview. CPU in the background too.
    var exportContext: CIContext { BackgroundCompute.cpuOnly ? cpuExportContext : gpuExportContext }
    /// The export contexts by kind, for a save that must be drawn again on the processor when the app left the
    /// screen while the GPU drew it (`PhotoEditExporter.write`).
    var gpuSaveContext: CIContext { gpuExportContext }
    var processorSaveContext: CIContext { cpuExportContext }
    private let gpuContext: CIContext
    private let gpuExportContext: CIContext
    private let injected: Bool
    // Built with the service, not lazily: a preview render and a save reach them from two threads at once
    // when the app goes to the background, and a lazy var is not safe for that. Cheap until they render.
    private let cpuContext = CIContext(options: [.workingFormat: CIFormat.RGBAh, .useSoftwareRenderer: true,
                                                 .name: "Photo Editor (background)"])
    private let cpuExportContext = CIContext(options: [.workingFormat: CIFormat.RGBAh, .cacheIntermediates: false,
                                                       .useSoftwareRenderer: true, .name: "Photo Editor Export (background)"])
    let displaySpace: CGColorSpace = CGColorSpace(name: CGColorSpace.displayP3) ?? CGColorSpaceCreateDeviceRGB()
    let linearSpace: CGColorSpace = CGColorSpace(name: CGColorSpace.extendedLinearDisplayP3) ?? CGColorSpaceCreateDeviceRGB()

    init(context: CIContext? = nil) {
        injected = context != nil
        gpuContext = context ?? CIContext(options: [
            .workingFormat: CIFormat.RGBAh,
            .name: "Photo Editor"
        ])
        gpuExportContext = CIContext(options: [
            .workingFormat: CIFormat.RGBAh,
            .cacheIntermediates: false,
            .name: "Photo Editor Export"
        ])
        // The preview context keeps intermediate images (tens of MB after a few edits on a large photo): they go
        // on a memory warning, on memory pressure and in the background, and are made again on the next render.
        ImageCacheRegistry.shared.register(owner: self, name: "Photo Editor render caches") { [weak self] in
            self?.clearCaches()
        }
    }

    private let clearLock = NSLock()
    private var clears = 0
    /// How many times the contexts' caches were cleared (tests).
    var cacheClears: Int {
        clearLock.lock()
        defer { clearLock.unlock() }
        return clears
    }

    /// Lets go of the Core Image caches (intermediate images, compiled kernels' buffers). Rendering goes on;
    /// the next render makes again what it needs. The background contexts are left alone (made lazily).
    func clearCaches() {
        gpuContext.clearCaches()
        gpuExportContext.clearCaches()
        clearLock.lock()
        clears += 1
        clearLock.unlock()
    }

    static let maxBitmapPixels = 64_000_000

    /// Renders `image` (its extent, at the origin) into an RGBA8 Display P3 bitmap and measures it.
    func bitmap(_ image: CIImage, measure: Bool = true) -> PhotoEditBitmap? {
        let extent = image.extent.integral
        guard extent.width >= 1, extent.height >= 1, extent.width < 20_000, extent.height < 20_000 else { return nil }
        let width = Int(extent.width), height = Int(extent.height)
        // At most 64 megapixels (256 MB): every caller fits the image first; a larger one is refused, not allocated.
        guard AnalysisBudget.pixelCount(width: width, height: height, limit: PhotoEditRenderService.maxBitmapPixels) != nil else { return nil }
        let bytesPerRow = width * 4
        var data = Data(count: bytesPerRow * height)
        data.withUnsafeMutableBytes { buffer in
            guard let base = buffer.baseAddress else { return }
            context.render(image, toBitmap: base, rowBytes: bytesPerRow, bounds: extent, format: .RGBA8, colorSpace: displaySpace)
        }
        var histogram = PhotoEditHistogram.empty
        if measure {
            histogram = data.withUnsafeBytes { (buffer: UnsafeRawBufferPointer) -> PhotoEditHistogram in
                PhotoEditHistogram.compute(pixels: buffer, width: width, height: height, bytesPerRow: bytesPerRow)
            }
        }
        guard let provider = CGDataProvider(data: data as CFData),
              let cg = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: bytesPerRow,
                               space: displaySpace, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                               provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent) else { return nil }
        return PhotoEditBitmap(image: cg, width: width, height: height, pixels: data, histogram: histogram)
    }

    /// A half-float, extended-range copy of `image` (a proxy that renders fast and keeps
    /// highlights above white).
    func materialize(_ image: CIImage) -> CIImage? {
        let extent = image.extent.integral
        guard extent.width >= 1, extent.height >= 1 else { return nil }
        guard let cg = context.createCGImage(image, from: extent, format: .RGBAh, colorSpace: linearSpace) else { return nil }
        return CIImage(cgImage: cg)
    }

    /// The average linear colour (extended linear Display P3) of `rect` in `image`.
    func averageLinearColor(_ image: CIImage, in rect: CGRect) -> SIMD3<Double>? {
        let r = rect.intersection(image.extent)
        guard !r.isNull, r.width >= 1, r.height >= 1 else { return nil }
        let average = image.applyingFilter("CIAreaAverage", parameters: [kCIInputExtentKey: CIVector(cgRect: r)])
        var pixel = [Float](repeating: 0, count: 4)
        pixel.withUnsafeMutableBytes { buffer in
            guard let base = buffer.baseAddress else { return }
            context.render(average, toBitmap: base, rowBytes: 16, bounds: CGRect(x: 0, y: 0, width: 1, height: 1), format: .RGBAf, colorSpace: linearSpace)
        }
        return SIMD3(Double(pixel[0]), Double(pixel[1]), Double(pixel[2]))
    }

    /// Red where a channel is at 255, blue where one is at 0, clear elsewhere.
    func clippingOverlay(_ bitmap: PhotoEditBitmap) -> CGImage? {
        let width = bitmap.width, height = bitmap.height
        var out = Data(count: width * height * 4)
        bitmap.pixels.withUnsafeBytes { src in
            out.withUnsafeMutableBytes { dst in
                for i in 0..<(width * height) {
                    let o = i * 4
                    let r = src[o], g = src[o + 1], b = src[o + 2]
                    if r == 255 || g == 255 || b == 255 {
                        dst[o] = 255; dst[o + 1] = 0; dst[o + 2] = 0; dst[o + 3] = 255
                    } else if r == 0 || g == 0 || b == 0 {
                        dst[o] = 0; dst[o + 1] = 90; dst[o + 2] = 255; dst[o + 3] = 255
                    }
                }
            }
        }
        guard let provider = CGDataProvider(data: out as CFData) else { return nil }
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
                       space: displaySpace, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    }

    /// `image` scaled so its longer side is at most `longEdge` (never enlarged).
    static func fit(_ image: CIImage, longEdge: CGFloat) -> CIImage {
        let e = image.extent
        let long = max(e.width, e.height)
        guard long > longEdge, long > 0 else { return image }
        let s = longEdge / long
        return PhotoEditRenderer.atOrigin(image.applyingFilter("CILanczosScaleTransform", parameters: [kCIInputScaleKey: s, kCIInputAspectRatioKey: 1.0]))
    }
}
