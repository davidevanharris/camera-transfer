import Foundation
import ImageIO
import UniformTypeIdentifiers

// Quick share: smaller JPEG/HEIC copies for sharing, written to a temporary folder with ImageIO.
// Originals are only read. Location (GPS and IPTC place fields) is removed by default.

enum QuickShareFormat: String, CaseIterable, Codable, Sendable {
    case jpeg
    case heic

    var typeIdentifier: String {
        switch self {
        case .jpeg: return UTType.jpeg.identifier
        case .heic: return UTType.heic.identifier
        }
    }

    var fileExtension: String {
        switch self {
        case .jpeg: return "jpg"
        case .heic: return "heic"
        }
    }

    /// Whether ImageIO can write this format here (HEIC needs a hardware encoder on some devices).
    var isSupported: Bool {
        let types = CGImageDestinationCopyTypeIdentifiers() as? [String] ?? []
        return types.contains(typeIdentifier)
    }
}

struct QuickShareOptions: Equatable, Sendable {
    /// Longest side in pixels; nil keeps the original size. Images are never enlarged.
    var longEdge: Int? = 2048
    var format: QuickShareFormat = .jpeg
    /// 0...1
    var quality: Double = 0.85
    /// Remove GPS and IPTC place fields.
    var stripLocation = true
    /// Remove camera/lens serial numbers and maker notes.
    var stripSerialNumbers = true

    init() {}

    static let presets: [(name: String, longEdge: Int?)] = [("Small", 1080), ("Medium", 2048), ("Large", 4096), ("Full size", nil)]
}

struct QuickShareResult: Equatable, Sendable {
    var sourceURL: URL
    var outputURL: URL?
    var width: Int?
    var height: Int?
    var format: QuickShareFormat?
    /// HEIC was asked for but cannot be written here, so JPEG was used.
    var usedFallbackFormat = false
    var error: String?
    /// The source could be read and decoded (a failure happened while writing).
    var didDecode = false
}

enum QuickSharePlanner {
    /// Output size for a source size: scaled so the long side is at most `longEdge`, never enlarged.
    static func targetSize(width: Int, height: Int, longEdge: Int?) -> (width: Int, height: Int) {
        guard width > 0, height > 0 else { return (0, 0) }
        guard let longEdge, longEdge > 0, max(width, height) > longEdge else { return (width, height) }
        let scale = Double(longEdge) / Double(max(width, height))
        if width >= height {
            return (longEdge, max(1, Int((Double(height) * scale).rounded())))
        }
        return (max(1, Int((Double(width) * scale).rounded())), longEdge)
    }

    /// Unique output names in order ("P5010001.jpg", "P5010001-2.jpg"...).
    static func outputNames(for sources: [URL], format: QuickShareFormat) -> [String] {
        var taken: Set<String> = []
        return sources.map { url in
            let stem = FileNameCleaner.clean(url.deletingPathExtension().lastPathComponent, fallback: "photo")
            var name = stem + "." + format.fileExtension
            var n = 2
            while taken.contains(name.uppercased()) {
                name = "\(stem)-\(n).\(format.fileExtension)"
                n += 1
            }
            taken.insert(name.uppercased())
            return name
        }
    }

    /// Metadata for the output: orientation reset (pixels are already rotated), sizes updated,
    /// location and serial numbers removed as asked.
    static func outputProperties(from source: [String: Any], width: Int, height: Int, options: QuickShareOptions) -> [String: Any] {
        var properties = source
        let orientationKey = kCGImagePropertyOrientation as String
        properties[orientationKey] = 1
        properties[kCGImagePropertyPixelWidth as String] = width
        properties[kCGImagePropertyPixelHeight as String] = height
        properties.removeValue(forKey: kCGImagePropertyDepth as String)
        let tiffKey = kCGImagePropertyTIFFDictionary as String
        if var tiff = properties[tiffKey] as? [String: Any] {
            tiff[kCGImagePropertyTIFFOrientation as String] = 1
            properties[tiffKey] = tiff
        }
        let exifKey = kCGImagePropertyExifDictionary as String
        if var exif = properties[exifKey] as? [String: Any] {
            exif[kCGImagePropertyExifPixelXDimension as String] = width
            exif[kCGImagePropertyExifPixelYDimension as String] = height
            if options.stripSerialNumbers {
                exif.removeValue(forKey: kCGImagePropertyExifBodySerialNumber as String)
                exif.removeValue(forKey: kCGImagePropertyExifLensSerialNumber as String)
                exif.removeValue(forKey: kCGImagePropertyExifCameraOwnerName as String)
                exif.removeValue(forKey: kCGImagePropertyExifMakerNote as String)
            }
            properties[exifKey] = exif
        }
        if options.stripLocation {
            properties.removeValue(forKey: kCGImagePropertyGPSDictionary as String)
            let iptcKey = kCGImagePropertyIPTCDictionary as String
            if var iptc = properties[iptcKey] as? [String: Any] {
                for key in [kCGImagePropertyIPTCCity, kCGImagePropertyIPTCSubLocation, kCGImagePropertyIPTCProvinceState,
                            kCGImagePropertyIPTCCountryPrimaryLocationCode, kCGImagePropertyIPTCCountryPrimaryLocationName] {
                    iptc.removeValue(forKey: key as String)
                }
                properties[iptcKey] = iptc
            }
        }
        if options.stripSerialNumbers {
            let auxKey = kCGImagePropertyExifAuxDictionary as String
            if var aux = properties[auxKey] as? [String: Any] {
                aux.removeValue(forKey: kCGImagePropertyExifAuxSerialNumber as String)
                aux.removeValue(forKey: "LensSerialNumber")
                aux.removeValue(forKey: "OwnerName")
                properties[auxKey] = aux
            }
            for key in Array(properties.keys) where key.hasPrefix("{Maker") {
                properties.removeValue(forKey: key)
            }
        }
        properties[kCGImageDestinationLossyCompressionQuality as String] = min(max(options.quality, 0), 1)
        return properties
    }
}

/// Writes share copies into its own temporary folder; `cleanUp()` removes only that folder.
final class QuickShareExporter {
    let folder: URL

    init(parent: URL = FileManager.default.temporaryDirectory.appendingPathComponent("QuickShare", isDirectory: true)) {
        folder = parent.appendingPathComponent(UUID().uuidString, isDirectory: true)
    }

    func export(_ sources: [URL], options: QuickShareOptions,
                isCancelled: () -> Bool = { Task.isCancelled },
                progress: (Int, Int) -> Void = { _, _ in }) -> [QuickShareResult] {
        var format = options.format
        var fallback = false
        if !format.isSupported {
            format = .jpeg
            fallback = true
        }
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        } catch {
            return sources.map { QuickShareResult(sourceURL: $0, error: error.localizedDescription) }
        }
        let names = QuickSharePlanner.outputNames(for: sources, format: format)
        var results: [QuickShareResult] = []
        for (index, source) in sources.enumerated() {
            if isCancelled() {
                results.append(QuickShareResult(sourceURL: source, error: "Cancelled"))
                continue
            }
            progress(index, sources.count)
            let outputURL = folder.appendingPathComponent(names[index])
            var result = exportOne(source, to: outputURL, format: format, options: options)
            result.usedFallbackFormat = fallback && result.error == nil
            if format == .heic, result.error != nil, result.didDecode {
                // Some devices list HEIC but cannot encode it: retry as JPEG.
                let jpegURL = outputURL.deletingPathExtension().appendingPathExtension(QuickShareFormat.jpeg.fileExtension)
                if !FileManager.default.fileExists(atPath: jpegURL.path) {
                    var retry = exportOne(source, to: jpegURL, format: .jpeg, options: options)
                    if retry.error == nil {
                        retry.usedFallbackFormat = true
                        result = retry
                    }
                }
            }
            results.append(result)
        }
        return results
    }

    private func exportOne(_ sourceURL: URL, to outputURL: URL, format: QuickShareFormat, options: QuickShareOptions) -> QuickShareResult {
        let accessing = sourceURL.startAccessingSecurityScopedResource()
        defer { if accessing { sourceURL.stopAccessingSecurityScopedResource() } }
        func failure(_ text: String) -> QuickShareResult { QuickShareResult(sourceURL: sourceURL, error: text) }
        guard let source = CGImageSourceCreateWithURL(sourceURL as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
              CGImageSourceGetCount(source) > 0 else { return failure("Not an image this device can read.") }
        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any] ?? [:]
        let width = (properties[kCGImagePropertyPixelWidth as String] as? NSNumber)?.intValue ?? 0
        let height = (properties[kCGImagePropertyPixelHeight as String] as? NSNumber)?.intValue ?? 0
        let orientation = (properties[kCGImagePropertyOrientation as String] as? NSNumber)?.intValue ?? 1
        // Orientations 5-8 swap width and height.
        let (orientedWidth, orientedHeight) = orientation >= 5 ? (height, width) : (width, height)
        let target = QuickSharePlanner.targetSize(width: orientedWidth, height: orientedHeight, longEdge: options.longEdge)
        let maxPixel = max(target.width, target.height)
        var thumbnailOptions: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true
        ]
        if maxPixel > 0 { thumbnailOptions[kCGImageSourceThumbnailMaxPixelSize] = maxPixel }
        guard var image = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbnailOptions as CFDictionary) else {
            return failure("The image could not be decoded.")
        }
        let credit = CreatorCredit.current
        image = CreatorWatermark.applying(to: image, credit: credit)
        let output = CreatorCreditMetadata.merged(into: QuickSharePlanner.outputProperties(from: properties, width: image.width, height: image.height, options: options), credit: credit)
        guard let destination = CGImageDestinationCreateWithURL(outputURL as CFURL, format.typeIdentifier as CFString, 1, nil) else {
            var result = failure("Cannot write \(format.rawValue.uppercased()) here.")
            result.didDecode = true
            return result
        }
        CGImageDestinationAddImage(destination, image, output as CFDictionary)
        guard CGImageDestinationFinalize(destination) else {
            try? FileManager.default.removeItem(at: outputURL)
            var result = failure("Writing the copy failed.")
            result.didDecode = true
            return result
        }
        return QuickShareResult(sourceURL: sourceURL, outputURL: outputURL, width: image.width, height: image.height, format: format)
    }

    /// Removes this exporter's temporary folder (call after the share sheet closes).
    func cleanUp() {
        try? FileManager.default.removeItem(at: folder)
    }
}
