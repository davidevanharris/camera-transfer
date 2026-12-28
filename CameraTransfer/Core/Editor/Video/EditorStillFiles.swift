import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

// Video editor: photos in a project are not kept decoded in memory. When a composition is built, each photo
// is fetched once at the output's size, written to a file in Caches ("Stills") and let go before the next
// one, so a 40-photo slideshow at 4K holds one decoded photo while building instead of all of them (each is
// about 48 MB decoded at 4096 px). While frames render, the renderer decodes a photo from its file when a
// frame needs it and keeps only the last few (`EditorFrameRenderer.stillCacheLimit`).
//
// A file is reused by later builds only when the provider can say which version of the photo it holds
// (Photos' modification date, the file's date and size); otherwise each build writes its own file and the
// renderer that uses it removes it when it goes away.

enum EditorStillFiles {
    struct File: Equatable {
        var url: URL
        /// Written for one build only: the renderer removes it when it is released.
        var owned: Bool
    }

    static var folder: URL { EditorCacheName.folder("Stills") }

    /// The file name for a still at a size, when the photo's version is known (stable across builds).
    static func name(for ref: EditorMediaRef, version: String, maxPixelSize: CGFloat) -> String {
        EditorCacheName.hash("\(ref.cacheKey)|\(version)|\(Int(maxPixelSize.rounded()))")
    }

    /// A file holding `ref` at no more than `maxPixelSize`: an existing one for the same version, else
    /// fetched from `provider` and written now. The decoded image is released before this returns.
    static func file(for ref: EditorMediaRef, maxPixelSize: CGFloat, provider: EditorAssetProviding,
                     in folder: URL = EditorStillFiles.folder) async throws -> File {
        let version = provider.stillVersion(for: ref)
        let base = version.map { name(for: ref, version: $0, maxPixelSize: maxPixelSize) } ?? "build-\(UUID().uuidString)"
        for ext in ["jpg", "png"] {
            let existing = folder.appendingPathComponent(base).appendingPathExtension(ext)
            if version != nil, FileManager.default.fileExists(atPath: existing.path) {
                return File(url: existing, owned: false)
            }
        }
        try Task.checkCancellation()
        let image = try await provider.still(for: ref, maxPixelSize: maxPixelSize)
        let url = try autoreleasepool { try write(image, named: base, in: folder) }
        return File(url: url, owned: version == nil)
    }

    /// JPEG for opaque photos, PNG when the photo has transparency (an overlay), so nothing is lost that a
    /// frame would show. Written to a temporary name and moved into place, so a half-written file is never
    /// read.
    static func write(_ image: CGImage, named base: String, in folder: URL) throws -> URL {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let hasAlpha = !isOpaque(image)
        let type = hasAlpha ? UTType.png : UTType.jpeg
        let url = folder.appendingPathComponent(base).appendingPathExtension(hasAlpha ? "png" : "jpg")
        let temporary = folder.appendingPathComponent(".\(UUID().uuidString)").appendingPathExtension(hasAlpha ? "png" : "jpg")
        guard let destination = CGImageDestinationCreateWithURL(temporary as CFURL, type.identifier as CFString, 1, nil) else {
            throw EditorDerivedError.failed("The photo could not be prepared.")
        }
        let options: [CFString: Any] = hasAlpha ? [:] : [kCGImageDestinationLossyCompressionQuality: 0.95]
        CGImageDestinationAddImage(destination, image, options as CFDictionary)
        guard CGImageDestinationFinalize(destination) else {
            try? FileManager.default.removeItem(at: temporary)
            throw EditorDerivedError.failed("The photo could not be prepared.")
        }
        // Replaced in one step: another build writing the same photo never finds it missing in between.
        do {
            try FileManager.default.moveItem(at: temporary, to: url)
        } catch where FileManager.default.fileExists(atPath: url.path) {
            _ = try FileManager.default.replaceItemAt(url, withItemAt: temporary)
        }
        return url
    }

    /// Whether every pixel is opaque. Photos often come with an alpha channel that is fully opaque (any
    /// rotated photo from Photos does); only a picture that really has see-through parts needs PNG. The
    /// alpha is checked at up to 1024 px, which still finds any see-through area a frame would show.
    static func isOpaque(_ image: CGImage) -> Bool {
        switch image.alphaInfo {
        case .none, .noneSkipFirst, .noneSkipLast: return true
        default: break
        }
        let scale = min(1, 1024 / CGFloat(max(image.width, image.height, 1)))
        let width = max(1, Int((CGFloat(image.width) * scale).rounded()))
        let height = max(1, Int((CGFloat(image.height) * scale).rounded()))
        return autoreleasepool {
            guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                          space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
                  let data = context.data else { return false }
            context.clear(CGRect(x: 0, y: 0, width: width, height: height))
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            let pixels = UnsafeBufferPointer(start: data.assumingMemoryBound(to: UInt8.self), count: width * height * 4)
            var index = 3
            while index < pixels.count {
                if pixels[index] != 255 { return false }
                index += 4
            }
            return true
        }
    }

    /// Decodes a still file fully (so drawing frames does not decode again), or nil when it is gone.
    static func decode(_ url: URL) -> CGImage? {
        autoreleasepool {
            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
            return CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary)
        }
    }
}
