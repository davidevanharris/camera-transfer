import Foundation
import CoreImage
import simd

// 3D lookup tables: the colour program (and colour-based masks) evaluated on a grid on the CPU,
// applied by Core Image (`CIColorCubeWithColorSpace`) on the GPU. Tables are cached by content.

enum PhotoEditLUT {
    /// Grid size while a slider moves and for the final render.
    static let interactiveDimension = 33
    static let finalDimension = 64

    /// The colour space the tables work in (gamma-encoded Display P3, which holds sRGB and the
    /// cameras' Display P3 JPEGs and HEICs).
    static let colorSpace: CGColorSpace = CGColorSpace(name: CGColorSpace.displayP3) ?? CGColorSpaceCreateDeviceRGB()

    /// RGBA float cube data, red fastest, then green, then blue.
    static func cubeData(dimension n: Int, _ function: (SIMD3<Float>) -> SIMD3<Float>) -> Data {
        let count = n * n * n * 4
        var floats = [Float](repeating: 0, count: count)
        let step = 1 / Float(n - 1)
        floats.withUnsafeMutableBufferPointer { buffer in
            let base = buffer.baseAddress!
            // One blue slice per iteration, in parallel.
            DispatchQueue.concurrentPerform(iterations: n) { b in
                for g in 0..<n {
                    for r in 0..<n {
                        let out = function(SIMD3(Float(r) * step, Float(g) * step, Float(b) * step))
                        let index = ((b * n + g) * n + r) * 4
                        base[index] = out.x
                        base[index + 1] = out.y
                        base[index + 2] = out.z
                        base[index + 3] = 1
                    }
                }
            }
        }
        return floats.withUnsafeBufferPointer { Data(buffer: $0) }
    }

    /// Applies a cube to an image.
    static func apply(_ data: Data, dimension: Int, to image: CIImage) -> CIImage {
        image.applyingFilter("CIColorCubeWithColorSpace", parameters: [
            "inputCubeDimension": dimension,
            "inputCubeData": data,
            "inputColorSpace": colorSpace
        ])
    }

    // MARK: Cache

    private final class Box {
        let data: Data
        init(_ data: Data) { self.data = data }
    }

    private static let cache: NSCache<NSString, Box> = {
        let cache = NSCache<NSString, Box>()
        cache.countLimit = 24
        // A 64-point table is 4 MB: at most about 32 MB of tables are kept.
        cache.totalCostLimit = cacheCostLimit
        // Made again from the look when next needed.
        ImageCacheRegistry.shared.register(cache, name: "Editor colour tables")
        return cache
    }()

    /// Bytes of colour tables kept in memory.
    static let cacheCostLimit = 32 * 1024 * 1024

    /// A cached cube for `key`, made with `make` when missing.
    static func cached(key: String, dimension: Int, make: () -> Data) -> Data {
        let fullKey = "\(dimension)|\(key)" as NSString
        if let box = cache.object(forKey: fullKey) { return box.data }
        let data = make()
        cache.setObject(Box(data), forKey: fullKey, cost: data.count)
        return data
    }

    /// The table of a group's colour program, nil when the program changes nothing.
    static func colorCube(for group: PhotoEditAdjustmentGroup, dimension: Int) -> Data? {
        let program = PhotoEditColorProgram(group: group)
        guard !program.isIdentity else { return nil }
        let key = colorKey(group)
        return cached(key: key, dimension: dimension) {
            cubeData(dimension: dimension) { program.apply($0) }
        }
    }

    /// A key of only what the colour program reads.
    static func colorKey(_ group: PhotoEditAdjustmentGroup) -> String {
        let colourSections: Set<PhotoEditSection> = [.light, .color, .hsl, .grading, .blackWhite, .levels]
        let values = group.values
            .filter { key, _ in PhotoEditParam(key).section.map { colourSections.contains($0) } ?? false }
            .sorted { $0.key < $1.key }
            .map { "\($0.key)=\($0.value)" }
            .joined(separator: ";")
        let curves = [group.curves.rgb, group.curves.red, group.curves.green, group.curves.blue]
            .map { $0.points.map { "\($0.x),\($0.y)" }.joined(separator: " ") }
            .joined(separator: "|")
        return "colour:" + values + "#" + curves
    }
}
