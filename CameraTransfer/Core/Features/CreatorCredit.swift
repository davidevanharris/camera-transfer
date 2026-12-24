import Foundation
import UniformTypeIdentifiers
import ImageIO
import CoreGraphics
import CoreText
import CoreImage
import AVFoundation

// Creator and copyright on shared copies: one setting (Settings › Sharing). When it is set, every
// copy the app writes for sharing or saving gets the creator and copyright in its metadata, on the
// same path that removes location. Originals are never written. An optional small text watermark
// (off by default) is drawn on copies that are re-encoded.
//
// EXIF stores Artist and Copyright in IFD0 (tags 0x013B and 0x8298); ImageIO exposes those through
// the TIFF dictionary and writes them into the EXIF block of a JPEG or HEIC. IPTC gets By-line and
// Copyright Notice. ImageIO mirrors both into XMP (dc:creator, dc:rights) where the format has it.

enum WatermarkCorner: String, CaseIterable, Codable, Sendable, Identifiable {
    case topLeft, topRight, bottomLeft, bottomRight
    var id: String { rawValue }
    var title: String {
        switch self {
        case .topLeft: return "Top Left"
        case .topRight: return "Top Right"
        case .bottomLeft: return "Bottom Left"
        case .bottomRight: return "Bottom Right"
        }
    }
    var isTop: Bool { self == .topLeft || self == .topRight }
    var isLeft: Bool { self == .topLeft || self == .bottomLeft }
}

enum WatermarkSize: String, CaseIterable, Codable, Sendable, Identifiable {
    case small, medium, large
    var id: String { rawValue }
    var title: String {
        switch self {
        case .small: return "Small"
        case .medium: return "Medium"
        case .large: return "Large"
        }
    }
    /// Text height as a share of the image's shorter side.
    var fraction: CGFloat {
        switch self {
        case .small: return 0.022
        case .medium: return 0.032
        case .large: return 0.045
        }
    }
}

struct CreatorCredit: Equatable, Sendable {
    var creator = ""
    var copyright = ""
    var watermarkOn = false
    var corner: WatermarkCorner = .bottomRight
    var size: WatermarkSize = .small

    init(creator: String = "", copyright: String = "", watermarkOn: Bool = false,
         corner: WatermarkCorner = .bottomRight, size: WatermarkSize = .small) {
        self.creator = creator
        self.copyright = copyright
        self.watermarkOn = watermarkOn
        self.corner = corner
        self.size = size
    }

    static let maxLength = 200

    /// One line, trimmed, at most `maxLength` characters.
    static func clean(_ text: String) -> String {
        let oneLine = text.components(separatedBy: .newlines).joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return String(oneLine.prefix(maxLength))
    }

    var cleanCreator: String { Self.clean(creator) }
    var cleanCopyright: String { Self.clean(copyright) }

    /// Nothing to write: copies are made exactly as before.
    var isEmpty: Bool { cleanCreator.isEmpty && cleanCopyright.isEmpty }

    /// The watermark line when it is on: the copyright text, else the creator ("© " added).
    var watermarkText: String? {
        guard watermarkOn else { return nil }
        if !cleanCopyright.isEmpty { return cleanCopyright }
        if !cleanCreator.isEmpty { return "\u{00A9} " + cleanCreator }
        return nil
    }

    // MARK: Storage

    enum Key {
        static let creator = "creatorCredit.creator"
        static let copyright = "creatorCredit.copyright"
        static let watermarkOn = "creatorCredit.watermarkOn"
        static let corner = "creatorCredit.watermarkCorner"
        static let size = "creatorCredit.watermarkSize"
    }

    static func load(from defaults: UserDefaults = .standard) -> CreatorCredit {
        CreatorCredit(creator: defaults.string(forKey: Key.creator) ?? "",
                      copyright: defaults.string(forKey: Key.copyright) ?? "",
                      watermarkOn: defaults.bool(forKey: Key.watermarkOn),
                      corner: defaults.string(forKey: Key.corner).flatMap(WatermarkCorner.init(rawValue:)) ?? .bottomRight,
                      size: defaults.string(forKey: Key.size).flatMap(WatermarkSize.init(rawValue:)) ?? .small)
    }

    func save(to defaults: UserDefaults = .standard) {
        defaults.set(creator, forKey: Key.creator)
        defaults.set(copyright, forKey: Key.copyright)
        defaults.set(watermarkOn, forKey: Key.watermarkOn)
        defaults.set(corner.rawValue, forKey: Key.corner)
        defaults.set(size.rawValue, forKey: Key.size)
    }

    /// The saved setting (empty until the person types something).
    static var current: CreatorCredit { load() }
}

// MARK: - Metadata

enum CreatorCreditMetadata {
    /// The ImageIO property dictionaries for the credit; empty when there is nothing to write.
    static func dictionary(for credit: CreatorCredit) -> [String: Any] {
        var tiff: [String: Any] = [:]
        var iptc: [String: Any] = [:]
        if !credit.cleanCreator.isEmpty {
            tiff[kCGImagePropertyTIFFArtist as String] = credit.cleanCreator
            iptc[kCGImagePropertyIPTCByline as String] = [credit.cleanCreator]
        }
        if !credit.cleanCopyright.isEmpty {
            tiff[kCGImagePropertyTIFFCopyright as String] = credit.cleanCopyright
            iptc[kCGImagePropertyIPTCCopyrightNotice as String] = credit.cleanCopyright
        }
        var out: [String: Any] = [:]
        if !tiff.isEmpty { out[kCGImagePropertyTIFFDictionary as String] = tiff }
        if !iptc.isEmpty { out[kCGImagePropertyIPTCDictionary as String] = iptc }
        return out
    }

    /// `properties` with the credit added into its TIFF and IPTC dictionaries. Only the creator and
    /// copyright keys are set: nothing else is added, so location removed earlier stays removed.
    static func merged(into properties: [String: Any], credit: CreatorCredit) -> [String: Any] {
        let fields = dictionary(for: credit)
        guard !fields.isEmpty else { return properties }
        var out = properties
        for (key, value) in fields {
            guard let add = value as? [String: Any] else { continue }
            var existing = stringKeyed(out[key])
            existing.merge(add) { _, new in new }
            out[key] = existing
        }
        return out
    }

    /// The same for property dictionaries keyed by the ImageIO constants themselves.
    static func merged(into properties: [CFString: Any], credit: CreatorCredit) -> [CFString: Any] {
        let fields = dictionary(for: credit)
        guard !fields.isEmpty else { return properties }
        var out = properties
        for (key, value) in fields {
            guard let add = value as? [String: Any] else { continue }
            var existing = stringKeyed(out[key as CFString])
            existing.merge(add) { _, new in new }
            out[key as CFString] = existing
        }
        return out
    }

    /// A nested property dictionary with String keys, whichever way it was keyed; empty when absent.
    static func stringKeyed(_ value: Any?) -> [String: Any] {
        if let dictionary = value as? [String: Any] { return dictionary }
        if let dictionary = value as? [CFString: Any] {
            return Dictionary(dictionary.map { ($0.key as String, $0.value) }, uniquingKeysWith: { first, _ in first })
        }
        if let dictionary = value as? NSDictionary {
            var out: [String: Any] = [:]
            for (key, entry) in dictionary {
                if let key = key as? String { out[key] = entry }
            }
            return out
        }
        return [:]
    }

    /// The credit to write for an editor export: none when the person chose Metadata "None" (the
    /// watermark, if on, is still drawn: it is part of the picture, not the file's details).
    static func credit(_ credit: CreatorCredit, for metadata: PhotoEditExportOptions.Metadata) -> CreatorCredit {
        metadata == .none ? CreatorCredit() : credit
    }

    /// The same fields as image metadata, for lossless copies (`CGImageDestinationCopyImageSource`
    /// with `kCGImageDestinationMergeMetadata`). Nil when there is nothing to write.
    static func imageMetadata(for credit: CreatorCredit) -> CGImageMetadata? {
        let fields = dictionary(for: credit)
        guard !fields.isEmpty else { return nil }
        let metadata = CGImageMetadataCreateMutable()
        var any = false
        for (dictionaryName, value) in fields {
            guard let entries = value as? [String: Any] else { continue }
            for (key, entry) in entries {
                if CGImageMetadataSetValueMatchingImageProperty(metadata, dictionaryName as CFString, key as CFString, entry as CFTypeRef) {
                    any = true
                }
            }
        }
        return any ? metadata : nil
    }

    /// Options for a lossless copy: location left out unless kept, credit merged in.
    static func copyOptions(credit: CreatorCredit, keepLocation: Bool) -> [CFString: Any] {
        var options: [CFString: Any] = [:]
        if !keepLocation { options[kCGImageMetadataShouldExcludeGPS] = true }
        if let metadata = imageMetadata(for: credit) {
            options[kCGImageDestinationMetadata] = metadata
            options[kCGImageDestinationMergeMetadata] = true
        }
        return options
    }

    /// Video metadata items for the credit (QuickTime common keys: creator/author and copyright).
    static func videoItems(for credit: CreatorCredit) -> [AVMetadataItem] {
        var items: [AVMetadataItem] = []
        func item(_ identifier: AVMetadataIdentifier, _ value: String) -> AVMetadataItem {
            let item = AVMutableMetadataItem()
            item.identifier = identifier
            item.value = value as NSString
            item.extendedLanguageTag = "und"
            return item
        }
        if !credit.cleanCreator.isEmpty {
            items.append(item(.commonIdentifierCreator, credit.cleanCreator))
            items.append(item(.quickTimeMetadataAuthor, credit.cleanCreator))
        }
        if !credit.cleanCopyright.isEmpty {
            items.append(item(.commonIdentifierCopyrights, credit.cleanCopyright))
            items.append(item(.quickTimeMetadataCopyright, credit.cleanCopyright))
        }
        return items
    }

    /// Identifiers the credit replaces in a video's existing metadata.
    static let videoIdentifiers: Set<AVMetadataIdentifier> = [.commonIdentifierCreator, .quickTimeMetadataAuthor,
                                                              .commonIdentifierCopyrights, .quickTimeMetadataCopyright]

    /// A video's metadata with the credit in place of any creator or copyright items.
    static func videoMetadata(existing: [AVMetadataItem], credit: CreatorCredit) -> [AVMetadataItem] {
        let add = videoItems(for: credit)
        guard !add.isEmpty else { return existing }
        let kept = existing.filter { item in item.identifier.map { !videoIdentifiers.contains($0) } ?? true }
        return kept + add
    }
}

// MARK: - Watermark

enum CreatorWatermark {
    /// Font size for an image: a share of the shorter side, at least 10 px.
    static func fontSize(imageSize: CGSize, size: WatermarkSize) -> CGFloat {
        max(10, min(imageSize.width, imageSize.height) * size.fraction)
    }

    /// Space between the text and the image's edges.
    static func margin(fontSize: CGFloat) -> CGFloat {
        (fontSize * 0.8).rounded()
    }

    /// The font size scaled down so a line `widthAtSize` wide (measured at `fontSize`) fits in
    /// `available`; unchanged when it already fits.
    static func fitted(fontSize: CGFloat, widthAtSize: CGFloat, available: CGFloat) -> CGFloat {
        guard widthAtSize > 0, available > 0, widthAtSize > available else { return fontSize }
        return max(1, fontSize * available / widthAtSize)
    }

    /// The text box's frame, in top-left-origin pixels, kept inside the image.
    static func frame(imageSize: CGSize, textSize: CGSize, corner: WatermarkCorner, margin: CGFloat) -> CGRect {
        let width = min(textSize.width, max(0, imageSize.width - 2 * margin))
        let height = min(textSize.height, max(0, imageSize.height - 2 * margin))
        let x = corner.isLeft ? margin : imageSize.width - margin - width
        let y = corner.isTop ? margin : imageSize.height - margin - height
        return CGRect(x: max(0, x), y: max(0, y), width: width, height: height)
    }

    /// A top-left-origin rect in bottom-left-origin coordinates (Core Graphics, Core Image).
    static func flipped(_ rect: CGRect, imageHeight: CGFloat) -> CGRect {
        CGRect(x: rect.minX, y: imageHeight - rect.maxY, width: rect.width, height: rect.height)
    }

    private struct Line {
        let line: CTLine
        let width: CGFloat
        let ascent: CGFloat
        let descent: CGFloat
        var height: CGFloat { ascent + descent }
    }

    private static func line(_ text: String, fontSize: CGFloat) -> Line {
        let font = CTFontCreateUIFontForLanguage(.emphasizedSystem, fontSize, nil)
            ?? CTFontCreateWithName("Helvetica-Bold" as CFString, fontSize, nil)
        let white = CGColor(red: 1, green: 1, blue: 1, alpha: 0.85)
        let attributes: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): white
        ]
        let ct = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: attributes))
        var ascent: CGFloat = 0
        var descent: CGFloat = 0
        var leading: CGFloat = 0
        let width = CGFloat(CTLineGetTypographicBounds(ct, &ascent, &descent, &leading))
        return Line(line: ct, width: ceil(width), ascent: ceil(ascent), descent: ceil(descent))
    }

    /// The laid-out line and its frame (top-left origin) for an image of `imageSize`.
    private static func layout(_ text: String, imageSize: CGSize, credit: CreatorCredit) -> (Line, CGRect, CGFloat)? {
        guard imageSize.width >= 32, imageSize.height >= 32 else { return nil }
        let start = fontSize(imageSize: imageSize, size: credit.size)
        let gap = margin(fontSize: start)
        let measured = line(text, fontSize: start)
        let size = fitted(fontSize: start, widthAtSize: measured.width, available: imageSize.width - 2 * gap)
        let laid = size == start ? measured : line(text, fontSize: size)
        let box = frame(imageSize: imageSize, textSize: CGSize(width: laid.width, height: laid.height), corner: credit.corner, margin: gap)
        return (laid, box, size)
    }

    /// Draws the text with a soft shadow into `context`, whose origin is bottom-left and whose
    /// height is `height`.
    private static func draw(_ laid: Line, in box: CGRect, context: CGContext, height: CGFloat, fontSize: CGFloat) {
        let rect = flipped(box, imageHeight: height)
        context.saveGState()
        context.setShadow(offset: CGSize(width: 0, height: -max(1, fontSize * 0.06)), blur: max(2, fontSize * 0.25),
                          color: CGColor(red: 0, green: 0, blue: 0, alpha: 0.6))
        context.textPosition = CGPoint(x: rect.minX, y: rect.minY + laid.descent)
        CTLineDraw(laid.line, context)
        context.restoreGState()
    }

    /// `image` with the watermark drawn on it; `image` itself when the watermark is off.
    static func applying(to image: CGImage, credit: CreatorCredit) -> CGImage {
        guard let text = credit.watermarkText else { return image }
        let size = CGSize(width: image.width, height: image.height)
        guard let laidOut = layout(text, imageSize: size, credit: credit) else { return image }
        let (laid, box, fontSize) = laidOut
        let space = image.colorSpace.flatMap { $0.model == .rgb ? $0 : nil } ?? CGColorSpace(name: CGColorSpace.sRGB)!
        // Opaque photos stay opaque (no alpha channel in the written copy).
        let opaque: [CGImageAlphaInfo] = [.none, .noneSkipFirst, .noneSkipLast]
        let alpha: CGImageAlphaInfo = opaque.contains(image.alphaInfo) ? .noneSkipLast : .premultipliedLast
        guard let context = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: space, bitmapInfo: alpha.rawValue)
                ?? CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0,
                             space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: alpha.rawValue) else { return image }
        context.draw(image, in: CGRect(origin: .zero, size: size))
        draw(laid, in: box, context: context, height: size.height, fontSize: fontSize)
        return context.makeImage() ?? image
    }

    /// `image` (its extent at the origin) with the watermark composited over it. Only a small
    /// image of the text is drawn, so full-size photos cost little memory.
    static func applying(to image: CIImage, credit: CreatorCredit) -> CIImage {
        guard let text = credit.watermarkText else { return image }
        let extent = image.extent
        guard extent.width.isFinite, extent.height.isFinite else { return image }
        guard let laidOut = layout(text, imageSize: extent.size, credit: credit) else { return image }
        let (laid, box, fontSize) = laidOut
        // A padded tile so the shadow is not clipped.
        let pad = ceil(max(2, fontSize * 0.25) * 2 + fontSize * 0.06)
        let tileWidth = Int(ceil(box.width + 2 * pad))
        let tileHeight = Int(ceil(box.height + 2 * pad))
        guard tileWidth > 0, tileHeight > 0,
              let context = CGContext(data: nil, width: tileWidth, height: tileHeight, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return image }
        let local = CGRect(x: pad, y: pad, width: box.width, height: box.height)
        draw(laid, in: local, context: context, height: CGFloat(tileHeight), fontSize: fontSize)
        guard let tile = context.makeImage() else { return image }
        let placed = flipped(box, imageHeight: extent.height)
        let overlay = CIImage(cgImage: tile)
            .transformed(by: CGAffineTransform(translationX: extent.minX + placed.minX - pad, y: extent.minY + placed.minY - pad))
        return overlay.composited(over: image).cropped(to: extent)
    }
}

// MARK: - Share copies

enum CreatorCreditWriter {
    /// A share copy of image `data` at `url` with the credit (and watermark when on), location left
    /// out unless kept. Nil when there is nothing to add or the format cannot be written here: the
    /// caller then copies as before.
    static func writeShareCopy(_ data: Data, to url: URL, keepLocation: Bool, credit: CreatorCredit) -> Bool? {
        guard !credit.isEmpty else { return nil }
        guard let source = CGImageSourceCreateWithData(data as CFData, nil), let type = CGImageSourceGetType(source) else { return nil }
        let count = CGImageSourceGetCount(source)
        guard count > 0 else { return nil }
        if credit.watermarkText != nil, count == 1, let written = writeWatermarked(source, type: type, to: url, keepLocation: keepLocation, credit: credit) {
            return written
        }
        if losslessMetadataTypes.contains(type as String) {
            if let destination = CGImageDestinationCreateWithURL(url as CFURL, type, count, nil) {
                let options = CreatorCreditMetadata.copyOptions(credit: credit, keepLocation: keepLocation)
                if CGImageDestinationCopyImageSource(destination, source, options as CFDictionary, nil) { return true }
            }
        } else if let written = writeReencoded(source, type: type, count: count, to: url, keepLocation: keepLocation, credit: credit) {
            return written
        }
        // Fallback: re-add each image with cleaned properties and the credit.
        guard let fallback = CGImageDestinationCreateWithURL(url as CFURL, type, count, nil) else { return nil }
        for index in 0..<count {
            var properties = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [String: Any] ?? [:]
            if !keepLocation { properties = ShareCopies.withoutLocation(properties) }
            CGImageDestinationAddImageFromSource(fallback, source, index, CreatorCreditMetadata.merged(into: properties, credit: credit) as CFDictionary)
        }
        return CGImageDestinationFinalize(fallback)
    }

    /// Formats whose metadata ImageIO rewrites without touching the pixels (`CGImageDestinationCopyImageSource`).
    /// Not HEIC: merging the credit into a HEIC that way crashed inside ImageIO (EXC_BAD_ACCESS, now and then,
    /// with or without leaving out GPS, seen in the iOS 27 Simulator), so HEIC and other formats are encoded
    /// again from their pixels with the cleaned properties, the path the photo editor's exports use.
    static let losslessMetadataTypes: Set<String> = [UTType.jpeg.identifier, UTType.png.identifier, UTType.tiff.identifier]

    /// Every image of `source` decoded and encoded again as `type`, with its own properties, location left
    /// out unless kept, and the credit. Nil when it cannot be done here (the file is then removed).
    private static func writeReencoded(_ source: CGImageSource, type: CFString, count: Int, to url: URL, keepLocation: Bool,
                                       credit: CreatorCredit) -> Bool? {
        guard let destination = CGImageDestinationCreateWithURL(url as CFURL, type, count, nil) else { return nil }
        for index in 0..<count {
            guard let image = CGImageSourceCreateImageAtIndex(source, index, nil) else {
                try? FileManager.default.removeItem(at: url)
                return nil
            }
            var properties = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [String: Any] ?? [:]
            if !keepLocation { properties = ShareCopies.withoutLocation(properties) }
            properties = CreatorCreditMetadata.merged(into: properties, credit: credit)
            properties[kCGImageDestinationLossyCompressionQuality as String] = 0.92
            CGImageDestinationAddImage(destination, image, properties as CFDictionary)
        }
        if CGImageDestinationFinalize(destination) { return true }
        try? FileManager.default.removeItem(at: url)
        return nil
    }

    /// Re-encodes a single image upright with the watermark drawn. Nil when it cannot be done here.
    private static func writeWatermarked(_ source: CGImageSource, type: CFString, to url: URL, keepLocation: Bool, credit: CreatorCredit) -> Bool? {
        var properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any] ?? [:]
        let width = (properties[kCGImagePropertyPixelWidth as String] as? NSNumber)?.intValue ?? 0
        let height = (properties[kCGImagePropertyPixelHeight as String] as? NSNumber)?.intValue ?? 0
        guard width > 0, height > 0 else { return nil }
        let thumbnailOptions: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: max(width, height)
        ]
        guard let decoded = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbnailOptions as CFDictionary) else { return nil }
        let image = CreatorWatermark.applying(to: decoded, credit: credit)
        guard let destination = CGImageDestinationCreateWithURL(url as CFURL, type, 1, nil) else { return nil }
        if !keepLocation { properties = ShareCopies.withoutLocation(properties) }
        properties = uprightProperties(properties, width: image.width, height: image.height)
        properties = CreatorCreditMetadata.merged(into: properties, credit: credit)
        properties[kCGImageDestinationLossyCompressionQuality as String] = 0.92
        CGImageDestinationAddImage(destination, image, properties as CFDictionary)
        if CGImageDestinationFinalize(destination) { return true }
        try? FileManager.default.removeItem(at: url)
        return nil
    }

    /// Properties for pixels that are already upright: orientation 1 and the new size.
    static func uprightProperties(_ properties: [String: Any], width: Int, height: Int) -> [String: Any] {
        var out = properties
        out[kCGImagePropertyOrientation as String] = 1
        out[kCGImagePropertyPixelWidth as String] = width
        out[kCGImagePropertyPixelHeight as String] = height
        out.removeValue(forKey: kCGImagePropertyDepth as String)
        if var tiff = out[kCGImagePropertyTIFFDictionary as String] as? [String: Any] {
            tiff[kCGImagePropertyTIFFOrientation as String] = 1
            out[kCGImagePropertyTIFFDictionary as String] = tiff
        }
        if var exif = out[kCGImagePropertyExifDictionary as String] as? [String: Any] {
            exif[kCGImagePropertyExifPixelXDimension as String] = width
            exif[kCGImagePropertyExifPixelYDimension as String] = height
            out[kCGImagePropertyExifDictionary as String] = exif
        }
        return out
    }

    /// A video's metadata for a share copy with the credit; nil when there is nothing to add (the
    /// export then keeps the asset's own metadata as before).
    /// Without location the asset's own items are first filtered for sharing here too, so nothing the
    /// session's sharing filter would drop comes back through `session.metadata`. (That filter stays on
    /// the session for track-level and timed metadata.)
    static func videoMetadata(for asset: AVAsset, keepLocation: Bool, credit: CreatorCredit) async -> [AVMetadataItem]? {
        guard !credit.isEmpty else { return nil }
        var existing = (try? await asset.load(.metadata)) ?? []
        if !keepLocation { existing = AVMetadataItem.metadataItems(from: existing, filteredBy: AVMetadataItemFilter.forSharing()) }
        return CreatorCreditMetadata.videoMetadata(existing: existing, credit: credit)
    }
}
