import Foundation
import CoreGraphics
@testable import CameraTransfer

/// Deterministic generators and fakes for the culling tests.
enum CullTestSupport {
    /// Linear congruential generator (deterministic across platforms).
    struct LCG {
        var state: UInt64
        mutating func next() -> Double {
            state = (state &* 6364136223846793005 &+ 1442695040888963407)
            return Double(state >> 11) / Double(1 << 53)
        }

        /// Box–Muller normal sample.
        mutating func normal(sigma: Double) -> Double {
            let u1 = max(next(), 1e-12)
            let u2 = next()
            return sigma * (-2 * log(u1)).squareRoot() * cos(2 * Double.pi * u2)
        }
    }

    static func checkerboard(size: Int = 128, square: Int = 8, low: Float = 0.2, high: Float = 0.8) -> LumaImage {
        var image = LumaImage(width: size, height: size)
        for y in 0..<size {
            for x in 0..<size {
                image[x, y] = ((x / square + y / square) % 2 == 0) ? low : high
            }
        }
        return image
    }

    /// Random discs on a grey background ("natural" texture with edges in all directions).
    static func discs(size: Int = 128, count: Int = 60, seed: UInt64 = 42) -> LumaImage {
        var rng = LCG(state: seed)
        var image = LumaImage(width: size, height: size, fill: 0.4)
        for _ in 0..<count {
            let cx = Int(rng.next() * Double(size))
            let cy = Int(rng.next() * Double(size))
            let r = 2 + Int(rng.next() * 14)
            let value = Float(0.1 + 0.8 * rng.next())
            for y in max(0, cy - r)..<min(size, cy + r + 1) {
                for x in max(0, cx - r)..<min(size, cx + r + 1) where (x - cx) * (x - cx) + (y - cy) * (y - cy) < r * r {
                    image[x, y] = value
                }
            }
        }
        return image
    }

    /// Box blur of radius r (edge pixels clamped); `vertical: false` blurs horizontally only (motion blur).
    static func boxBlur(_ image: LumaImage, radius r: Int, horizontal: Bool = true, vertical: Bool = true) -> LumaImage {
        var result = image
        if horizontal {
            let source = result
            for y in 0..<image.height {
                for x in 0..<image.width {
                    var sum: Float = 0
                    for dx in -r...r {
                        sum += source[min(image.width - 1, max(0, x + dx)), y]
                    }
                    result[x, y] = sum / Float(2 * r + 1)
                }
            }
        }
        if vertical {
            let source = result
            for y in 0..<image.height {
                for x in 0..<image.width {
                    var sum: Float = 0
                    for dy in -r...r {
                        sum += source[x, min(image.height - 1, max(0, y + dy))]
                    }
                    result[x, y] = sum / Float(2 * r + 1)
                }
            }
        }
        return result
    }

    static func addNoise(_ image: LumaImage, sigma: Double, seed: UInt64 = 7) -> LumaImage {
        var rng = LCG(state: seed)
        var result = image
        for index in 0..<result.pixels.count {
            let value = Double(result.pixels[index]) + rng.normal(sigma: sigma)
            result.pixels[index] = Float(min(1, max(0, value)))
        }
        return result
    }

    static func scaled(_ image: LumaImage, by factor: Float) -> LumaImage {
        LumaImage(width: image.width, height: image.height, pixels: image.pixels.map { $0 * factor })
    }

    /// A small in-memory CGImage.
    static func cgImage(width: Int = 32, height: Int = 32) -> CGImage {
        let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)!
        context.setFillColor(gray: 0.5, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage()!
    }

    static func temporaryDirectory() -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("CullTests-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    static func item(_ name: String, time: Double? = nil) -> CullItem {
        let date = time.map { Date(timeIntervalSince1970: $0) }
        return CullItem(id: .file(filename: name + ".JPG", captureDate: date, size: 100), name: name, captureDate: date)
    }
}

/// A source that serves tiny images and can fail for chosen items.
final class FakeCullSource: CullSource, @unchecked Sendable {
    let kind: CullSourceKind = .folder
    let title = "Fake"
    let items: [CullItem]
    let failing: Set<String>
    private let lock = NSLock()
    private(set) var imageRequests = 0

    init(items: [CullItem], failing: Set<String> = []) {
        self.items = items
        self.failing = failing
    }

    func loadItems(progress: @escaping @Sendable (Int) -> Void) async throws -> [CullItem] {
        progress(items.count)
        return items
    }

    func image(for item: CullItem, maxPixelSize: Int, purpose: CullImagePurpose) async throws -> CullLoadedImage {
        lock.lock()
        imageRequests += 1
        lock.unlock()
        if failing.contains(item.name) { throw CullImageError.notOnDevice(item.name) }
        return CullLoadedImage(image: CullTestSupport.cgImage())
    }

    var canDelete: Bool { false }
    func delete(_ items: [CullItem]) async -> CullDeleteOutcome { CullDeleteOutcome() }
    func close() {}
}

/// An analyser that returns a fixed sharpness per image call order, counting calls.
final class FakeAnalyzer: FrameAnalyzing, @unchecked Sendable {
    private let lock = NSLock()
    private(set) var calls = 0
    let sharpness: Double

    init(sharpness: Double = 1) {
        self.sharpness = sharpness
    }

    func analyze(_ image: CullLoadedImage, config: CullConfig) throws -> FrameAnalysis {
        lock.lock()
        calls += 1
        lock.unlock()
        var analysis = FrameAnalysis()
        analysis.subjectSharpness = sharpness
        analysis.workingLongEdge = max(image.image.width, image.image.height)
        return analysis
    }
}
