import Foundation
import CoreImage
import ImageIO
import UniformTypeIdentifiers

// Writing an edited photo to a new file: format, size, quality, colour space, bit depth and
// metadata. The original file is only read.

struct PhotoEditExportOptions: Codable, Hashable, Sendable {
    enum Format: String, Codable, CaseIterable, Sendable, Identifiable {
        case heic, jpeg, png, tiff
        var id: String { rawValue }
        var title: String {
            switch self {
            case .heic: return "HEIC"
            case .jpeg: return "JPEG"
            case .png: return "PNG"
            case .tiff: return "TIFF"
            }
        }
        var fileExtension: String {
            switch self {
            case .heic: return "heic"
            case .jpeg: return "jpg"
            case .png: return "png"
            case .tiff: return "tif"
            }
        }
        var utType: UTType {
            switch self {
            case .heic: return .heic
            case .jpeg: return .jpeg
            case .png: return .png
            case .tiff: return .tiff
            }
        }
        var hasQuality: Bool { self == .heic || self == .jpeg }
        /// 10-bit for HEIC, 16-bit for PNG and TIFF; JPEG is always 8-bit.
        var deepColorTitle: String? {
            switch self {
            case .heic: return "10-bit"
            case .png, .tiff: return "16-bit"
            case .jpeg: return nil
            }
        }
        /// Keeps transparency (background removal).
        var keepsTransparency: Bool { self == .png || self == .tiff }
    }

    enum ColorSpaceChoice: String, Codable, CaseIterable, Sendable, Identifiable {
        case sRGB, displayP3, adobeRGB
        var id: String { rawValue }
        var title: String {
            switch self {
            case .sRGB: return "sRGB"
            case .displayP3: return "Display P3"
            case .adobeRGB: return "Adobe RGB (1998)"
            }
        }
        var cgName: CFString {
            switch self {
            case .sRGB: return CGColorSpace.sRGB
            case .displayP3: return CGColorSpace.displayP3
            case .adobeRGB: return CGColorSpace.adobeRGB1998
            }
        }
        var colorSpace: CGColorSpace { CGColorSpace(name: cgName) ?? CGColorSpaceCreateDeviceRGB() }
    }

    enum Metadata: String, Codable, CaseIterable, Sendable, Identifiable {
        /// Camera, lens, date, location and keywords as in the original.
        case all
        /// As `all` without GPS and IPTC place names.
        case withoutLocation
        /// Only what is needed to show the image correctly.
        case none
        var id: String { rawValue }
        var title: String {
            switch self {
            case .all: return "All, Including Location"
            case .withoutLocation: return "All Except Location"
            case .none: return "None"
            }
        }
    }

    var format: Format = .heic
    /// 0...1 for HEIC and JPEG.
    var quality: Double = 0.9
    /// Longer side in pixels; nil keeps the full size.
    var longEdge: Int?
    var deepColor = false
    var colorSpace: ColorSpaceChoice = .displayP3
    var metadata: Metadata = .all

    init() {}

    static let standard = PhotoEditExportOptions()

    enum CodingKeys: String, CodingKey { case format, quality, longEdge, deepColor, colorSpace, metadata }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        format = (try? c.decodeIfPresent(Format.self, forKey: .format)) ?? .heic
        quality = try c.decodeIfPresent(Double.self, forKey: .quality) ?? 0.9
        longEdge = try c.decodeIfPresent(Int.self, forKey: .longEdge)
        deepColor = try c.decodeIfPresent(Bool.self, forKey: .deepColor) ?? false
        colorSpace = (try? c.decodeIfPresent(ColorSpaceChoice.self, forKey: .colorSpace)) ?? .displayP3
        metadata = (try? c.decodeIfPresent(Metadata.self, forKey: .metadata)) ?? .all
    }

    /// One line for the save sheet ("HEIC, quality 90, Display P3, full size, location kept").
    var summary: String {
        var parts = [format.title]
        if format.hasQuality { parts.append("quality \(Int((quality * 100).rounded()))") }
        if deepColor, let deep = format.deepColorTitle { parts.append(deep) }
        parts.append(colorSpace.title)
        parts.append(longEdge.map { "\($0) px long side" } ?? "full size")
        switch metadata {
        case .all: parts.append("metadata and location kept")
        case .withoutLocation: parts.append("location removed")
        case .none: parts.append("no metadata")
        }
        return parts.joined(separator: ", ")
    }
}

enum PhotoEditExporter {
    /// "IMG_0012-Edited.heic".
    static func fileName(original: String, format: PhotoEditExportOptions.Format, suffix: String = "-Edited") -> String {
        let base = (original as NSString).deletingPathExtension
        return (base.isEmpty ? "Photo" : base) + suffix + "." + format.fileExtension
    }

    /// Metadata for the new file: oriented pixels (orientation 1), new pixel size, and the chosen
    /// amount of the original's metadata. Pure, for tests.
    static func properties(from original: [String: Any], options: PhotoEditExportOptions, pixelSize: CGSize) -> [String: Any] {
        var out: [String: Any] = [kCGImagePropertyOrientation as String: 1]
        guard options.metadata != .none else { return out }
        let keep: [CFString] = [kCGImagePropertyExifDictionary, kCGImagePropertyExifAuxDictionary, kCGImagePropertyTIFFDictionary,
                                kCGImagePropertyGPSDictionary, kCGImagePropertyIPTCDictionary]
        for key in keep {
            if let value = original[key as String] { out[key as String] = value }
        }
        if var tiff = out[kCGImagePropertyTIFFDictionary as String] as? [String: Any] {
            tiff[kCGImagePropertyTIFFOrientation as String] = 1
            tiff[kCGImagePropertyTIFFSoftware as String] = AppIdentity.displayName
            out[kCGImagePropertyTIFFDictionary as String] = tiff
        } else {
            out[kCGImagePropertyTIFFDictionary as String] = [kCGImagePropertyTIFFOrientation as String: 1,
                                                             kCGImagePropertyTIFFSoftware as String: AppIdentity.displayName]
        }
        if var exif = out[kCGImagePropertyExifDictionary as String] as? [String: Any] {
            exif[kCGImagePropertyExifPixelXDimension as String] = Int(pixelSize.width)
            exif[kCGImagePropertyExifPixelYDimension as String] = Int(pixelSize.height)
            out[kCGImagePropertyExifDictionary as String] = exif
        }
        if options.metadata == .withoutLocation {
            out.removeValue(forKey: kCGImagePropertyGPSDictionary as String)
            if var iptc = out[kCGImagePropertyIPTCDictionary as String] as? [String: Any] {
                for key in [kCGImagePropertyIPTCCity, kCGImagePropertyIPTCSubLocation, kCGImagePropertyIPTCProvinceState,
                            kCGImagePropertyIPTCCountryPrimaryLocationName, kCGImagePropertyIPTCCountryPrimaryLocationCode] {
                    iptc.removeValue(forKey: key as String)
                }
                out[kCGImagePropertyIPTCDictionary as String] = iptc
            }
        }
        return out
    }

    /// `image` scaled to the options' long side (never enlarged).
    static func sized(_ image: CIImage, options: PhotoEditExportOptions) -> CIImage {
        guard let longEdge = options.longEdge, longEdge > 0 else { return image }
        return PhotoEditRenderService.fit(image, longEdge: CGFloat(longEdge))
    }

    /// Writes the final image. Throws when Core Image cannot write the format.
    /// `credit`: creator, copyright and watermark for new copies only (empty for Save to Original).
    /// `context` nil: the GPU while the app is in front, drawn again on the processor when the app left the screen
    /// meanwhile (`drawnSafely`), so no failed, black or partial file goes to Photos or Files.
    static func write(_ input: CIImage, originalProperties: [String: Any], to url: URL, options: PhotoEditExportOptions,
                      credit: CreatorCredit = CreatorCredit(), context: CIContext? = nil) throws {
        let draw: (CIContext) throws -> Void = { try writeOnce(input, originalProperties: originalProperties, to: url, options: options,
                                                               credit: credit, context: $0) }
        if let context { return try draw(context) }
        let service = PhotoEditRenderService.shared
        try drawnSafely(gpu: service.gpuSaveContext, processor: service.processorSaveContext, draw)
    }

    /// Runs `draw` with the GPU context while the app is in front. When the app left the screen while it drew (iOS
    /// refuses or cuts short GPU work from an app that is not on screen: an error, or a black or partial image
    /// without one), the result is not trusted: it is drawn again, whole, on the processor, which works in the
    /// background. A failure with the app still in front is the real failure.
    static func drawnSafely(gpu: CIContext, processor: CIContext, _ draw: (CIContext) throws -> Void) throws {
        if BackgroundCompute.cpuOnly { return try draw(processor) }
        let mark = BackgroundCompute.departuresSoFar
        do {
            try draw(gpu)
        } catch {
            guard BackgroundCompute.leftTheApp(since: mark) else { throw error }
            return try draw(processor)
        }
        if BackgroundCompute.leftTheApp(since: mark) { try draw(processor) }
    }

    private static func writeOnce(_ input: CIImage, originalProperties: [String: Any], to url: URL, options: PhotoEditExportOptions,
                                  credit: CreatorCredit, context: CIContext) throws {
        var image = PhotoEditRenderer.atOrigin(sized(input, options: options))
        let extent = image.extent.integral
        image = image.cropped(to: extent)
        if !options.format.keepsTransparency {
            // Opaque formats: transparent areas (if any) become black rather than undefined.
            image = image.composited(over: CIImage(color: CIColor(red: 0, green: 0, blue: 0)).cropped(to: extent))
        }
        image = CreatorWatermark.applying(to: image, credit: credit)
        image = image.settingProperties(CreatorCreditMetadata.merged(into: properties(from: originalProperties, options: options, pixelSize: extent.size),
                                                                    credit: CreatorCreditMetadata.credit(credit, for: options.metadata)))
        let space = options.colorSpace.colorSpace
        let qualityKey = CIImageRepresentationOption(rawValue: kCGImageDestinationLossyCompressionQuality as String)
        let lossy: [CIImageRepresentationOption: Any] = [qualityKey: min(max(options.quality, 0.05), 1)]
        try? FileManager.default.removeItem(at: url)
        switch options.format {
        case .jpeg:
            try context.writeJPEGRepresentation(of: image, to: url, colorSpace: space, options: lossy)
        case .heic:
            if options.deepColor {
                try context.writeHEIF10Representation(of: image, to: url, colorSpace: space, options: lossy)
            } else {
                try context.writeHEIFRepresentation(of: image, to: url, format: .RGBA8, colorSpace: space, options: lossy)
            }
        case .png:
            try context.writePNGRepresentation(of: image, to: url, format: options.deepColor ? .RGBA16 : .RGBA8, colorSpace: space, options: [:])
        case .tiff:
            try context.writeTIFFRepresentation(of: image, to: url, format: options.deepColor ? .RGBA16 : .RGBA8, colorSpace: space, options: [:])
        }
    }

    /// A fresh folder for files made by the editor (removed after they are handed to Photos).
    static func temporaryFolder() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("Photo Edit Exports", isDirectory: true)
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
}
