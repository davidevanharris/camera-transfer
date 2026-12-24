import XCTest
import ImageIO
import CoreImage
import AVFoundation
import UniformTypeIdentifiers
@testable import CameraTransfer

/// Creator and copyright on shared copies: settings, metadata keys, merging without location,
/// watermark placement, and a synthetic JPEG written and read back.
final class CreatorCreditTests: XCTestCase {
    private var directory: URL!
    private let sample = CreatorCredit(creator: "Sample Photographer", copyright: "\u{00A9} 2026 Sample Photographer")

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("credit-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    private func freshDefaults() -> UserDefaults {
        UserDefaults(suiteName: "credit-\(UUID().uuidString)")!
    }

    // MARK: Setting

    func testDefaultIsEmptyAndWatermarkOff() {
        let credit = CreatorCredit.load(from: freshDefaults())
        XCTAssertEqual(credit.creator, "")
        XCTAssertEqual(credit.copyright, "")
        XCTAssertTrue(credit.isEmpty)
        XCTAssertFalse(credit.watermarkOn)
        XCTAssertNil(credit.watermarkText)
        XCTAssertTrue(CreatorCreditMetadata.dictionary(for: credit).isEmpty)
    }

    func testSaveAndLoad() {
        let defaults = freshDefaults()
        var credit = sample
        credit.watermarkOn = true
        credit.corner = .topLeft
        credit.size = .large
        credit.save(to: defaults)
        XCTAssertEqual(CreatorCredit.load(from: defaults), credit)
    }

    func testCleanTrimsJoinsLinesAndCaps() {
        XCTAssertEqual(CreatorCredit.clean("  Sample\nPhotographer  "), "Sample Photographer")
        XCTAssertEqual(CreatorCredit.clean("   \n "), "")
        XCTAssertEqual(CreatorCredit.clean(String(repeating: "a", count: 500)).count, CreatorCredit.maxLength)
        XCTAssertTrue(CreatorCredit(creator: "  ", copyright: "\n").isEmpty)
    }

    func testWatermarkTextPrefersCopyright() {
        var credit = sample
        XCTAssertNil(credit.watermarkText)
        credit.watermarkOn = true
        XCTAssertEqual(credit.watermarkText, "\u{00A9} 2026 Sample Photographer")
        credit.copyright = ""
        XCTAssertEqual(credit.watermarkText, "\u{00A9} Sample Photographer")
        credit.creator = ""
        XCTAssertNil(credit.watermarkText)
    }

    // MARK: Metadata

    func testDictionaryUsesImageIOKeys() throws {
        let dictionary = CreatorCreditMetadata.dictionary(for: sample)
        let tiff = try XCTUnwrap(dictionary[kCGImagePropertyTIFFDictionary as String] as? [String: Any])
        XCTAssertEqual(tiff[kCGImagePropertyTIFFArtist as String] as? String, "Sample Photographer")
        XCTAssertEqual(tiff[kCGImagePropertyTIFFCopyright as String] as? String, "\u{00A9} 2026 Sample Photographer")
        let iptc = try XCTUnwrap(dictionary[kCGImagePropertyIPTCDictionary as String] as? [String: Any])
        XCTAssertEqual(iptc[kCGImagePropertyIPTCByline as String] as? [String], ["Sample Photographer"])
        XCTAssertEqual(iptc[kCGImagePropertyIPTCCopyrightNotice as String] as? String, "\u{00A9} 2026 Sample Photographer")
        XCTAssertNil(dictionary[kCGImagePropertyGPSDictionary as String])
        XCTAssertNil(dictionary[kCGImagePropertyExifDictionary as String])
    }

    func testDictionaryOnlyCopyright() throws {
        let dictionary = CreatorCreditMetadata.dictionary(for: CreatorCredit(copyright: "All rights reserved"))
        let tiff = try XCTUnwrap(dictionary[kCGImagePropertyTIFFDictionary as String] as? [String: Any])
        XCTAssertNil(tiff[kCGImagePropertyTIFFArtist as String])
        XCTAssertEqual(tiff[kCGImagePropertyTIFFCopyright as String] as? String, "All rights reserved")
    }

    func testMergeKeepsExistingFieldsAndNeverBringsLocationBack() throws {
        let original: [String: Any] = [
            kCGImagePropertyGPSDictionary as String: [kCGImagePropertyGPSLatitude as String: 10.0],
            kCGImagePropertyTIFFDictionary as String: [kCGImagePropertyTIFFMake as String: "SampleCam",
                                                       kCGImagePropertyTIFFArtist as String: "Old Name"],
            kCGImagePropertyIPTCDictionary as String: [kCGImagePropertyIPTCCity as String: "Sample City",
                                                       kCGImagePropertyIPTCKeywords as String: ["bird"]]
        ]
        let stripped = ShareCopies.withoutLocation(original)
        let merged = CreatorCreditMetadata.merged(into: stripped, credit: sample)
        XCTAssertNil(merged[kCGImagePropertyGPSDictionary as String])
        let tiff = try XCTUnwrap(merged[kCGImagePropertyTIFFDictionary as String] as? [String: Any])
        XCTAssertEqual(tiff[kCGImagePropertyTIFFMake as String] as? String, "SampleCam")
        XCTAssertEqual(tiff[kCGImagePropertyTIFFArtist as String] as? String, "Sample Photographer")
        let iptc = try XCTUnwrap(merged[kCGImagePropertyIPTCDictionary as String] as? [String: Any])
        XCTAssertNil(iptc[kCGImagePropertyIPTCCity as String])
        XCTAssertEqual(iptc[kCGImagePropertyIPTCKeywords as String] as? [String], ["bird"])
        XCTAssertEqual(iptc[kCGImagePropertyIPTCCopyrightNotice as String] as? String, "\u{00A9} 2026 Sample Photographer")
    }

    func testMergeWithEmptyCreditChangesNothing() {
        let original: [String: Any] = [kCGImagePropertyOrientation as String: 1]
        let merged = CreatorCreditMetadata.merged(into: original, credit: CreatorCredit())
        XCTAssertEqual(merged.count, 1)
        XCTAssertNil(merged[kCGImagePropertyTIFFDictionary as String])
    }

    func testCopyOptions() {
        let stripping = CreatorCreditMetadata.copyOptions(credit: sample, keepLocation: false)
        XCTAssertEqual(stripping[kCGImageMetadataShouldExcludeGPS] as? Bool, true)
        XCTAssertEqual(stripping[kCGImageDestinationMergeMetadata] as? Bool, true)
        XCTAssertNotNil(stripping[kCGImageDestinationMetadata])
        let keeping = CreatorCreditMetadata.copyOptions(credit: sample, keepLocation: true)
        XCTAssertNil(keeping[kCGImageMetadataShouldExcludeGPS])
        XCTAssertNil(CreatorCreditMetadata.imageMetadata(for: CreatorCredit()))
    }

    func testVideoMetadataReplacesCreditItems() {
        let old = AVMutableMetadataItem()
        old.identifier = .commonIdentifierCopyrights
        old.value = "Old" as NSString
        let title = AVMutableMetadataItem()
        title.identifier = .commonIdentifierTitle
        title.value = "Sample Title" as NSString
        let items = CreatorCreditMetadata.videoMetadata(existing: [old, title], credit: sample)
        XCTAssertTrue(items.contains { $0.identifier == .commonIdentifierTitle })
        let copyrights = items.filter { $0.identifier == .commonIdentifierCopyrights }
        XCTAssertEqual(copyrights.count, 1)
        XCTAssertEqual(copyrights.first?.value as? String, "\u{00A9} 2026 Sample Photographer")
        XCTAssertEqual(items.first { $0.identifier == .commonIdentifierCreator }?.value as? String, "Sample Photographer")
        XCTAssertEqual(CreatorCreditMetadata.videoMetadata(existing: [title], credit: CreatorCredit()).count, 1)
    }

    // MARK: Watermark maths

    func testFontSizeFollowsShortSide() {
        let size = CGSize(width: 6000, height: 4000)
        XCTAssertEqual(CreatorWatermark.fontSize(imageSize: size, size: .small), 88, accuracy: 0.01)
        XCTAssertEqual(CreatorWatermark.fontSize(imageSize: size, size: .medium), 128, accuracy: 0.01)
        XCTAssertEqual(CreatorWatermark.fontSize(imageSize: size, size: .large), 180, accuracy: 0.01)
        XCTAssertEqual(CreatorWatermark.fontSize(imageSize: CGSize(width: 100, height: 80), size: .small), 10)
    }

    func testFrameInEachCorner() {
        let image = CGSize(width: 1000, height: 800)
        let text = CGSize(width: 200, height: 40)
        XCTAssertEqual(CreatorWatermark.frame(imageSize: image, textSize: text, corner: .topLeft, margin: 20),
                       CGRect(x: 20, y: 20, width: 200, height: 40))
        XCTAssertEqual(CreatorWatermark.frame(imageSize: image, textSize: text, corner: .topRight, margin: 20),
                       CGRect(x: 780, y: 20, width: 200, height: 40))
        XCTAssertEqual(CreatorWatermark.frame(imageSize: image, textSize: text, corner: .bottomLeft, margin: 20),
                       CGRect(x: 20, y: 740, width: 200, height: 40))
        XCTAssertEqual(CreatorWatermark.frame(imageSize: image, textSize: text, corner: .bottomRight, margin: 20),
                       CGRect(x: 780, y: 740, width: 200, height: 40))
    }

    func testFrameStaysInsideSmallImages() {
        let frame = CreatorWatermark.frame(imageSize: CGSize(width: 100, height: 50), textSize: CGSize(width: 300, height: 80),
                                           corner: .bottomRight, margin: 10)
        XCTAssertGreaterThanOrEqual(frame.minX, 0)
        XCTAssertGreaterThanOrEqual(frame.minY, 0)
        XCTAssertLessThanOrEqual(frame.maxX, 100)
        XCTAssertLessThanOrEqual(frame.maxY, 50)
    }

    func testFittedShrinksOnlyWhenTooWide() {
        XCTAssertEqual(CreatorWatermark.fitted(fontSize: 40, widthAtSize: 300, available: 600), 40)
        XCTAssertEqual(CreatorWatermark.fitted(fontSize: 40, widthAtSize: 800, available: 400), 20, accuracy: 0.001)
    }

    func testFlippedToBottomLeftOrigin() {
        XCTAssertEqual(CreatorWatermark.flipped(CGRect(x: 10, y: 20, width: 100, height: 30), imageHeight: 500),
                       CGRect(x: 10, y: 450, width: 100, height: 30))
    }

    func testUprightProperties() throws {
        let properties: [String: Any] = [kCGImagePropertyOrientation as String: 6,
                                         kCGImagePropertyTIFFDictionary as String: [kCGImagePropertyTIFFOrientation as String: 6]]
        let out = CreatorCreditWriter.uprightProperties(properties, width: 30, height: 40)
        XCTAssertEqual(out[kCGImagePropertyOrientation as String] as? Int, 1)
        let tiff = try XCTUnwrap(out[kCGImagePropertyTIFFDictionary as String] as? [String: Any])
        XCTAssertEqual(tiff[kCGImagePropertyTIFFOrientation as String] as? Int, 1)
        XCTAssertEqual(out[kCGImagePropertyPixelWidth as String] as? Int, 30)
    }

    // MARK: Files

    /// A dark synthetic JPEG with a location and a camera make.
    private func syntheticJPEG(width: Int = 400, height: Int = 300) throws -> Data {
        let context = try XCTUnwrap(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                              space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                              bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        context.setFillColor(CGColor(red: 0.05, green: 0.05, blue: 0.05, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let image = try XCTUnwrap(context.makeImage())
        let data = NSMutableData()
        let destination = try XCTUnwrap(CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil))
        let properties: [String: Any] = [
            kCGImagePropertyGPSDictionary as String: [kCGImagePropertyGPSLatitude as String: 10.0,
                                                      kCGImagePropertyGPSLatitudeRef as String: "N",
                                                      kCGImagePropertyGPSLongitude as String: 20.0,
                                                      kCGImagePropertyGPSLongitudeRef as String: "E"],
            kCGImagePropertyTIFFDictionary as String: [kCGImagePropertyTIFFMake as String: "SampleCam"]
        ]
        CGImageDestinationAddImage(destination, image, properties as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        return data as Data
    }

    /// A string field read back through image metadata (EXIF, IPTC or XMP, whichever holds it).
    private func readBack(_ url: URL, _ dictionary: CFString, _ key: CFString) -> String? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        if let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any],
           let group = properties[dictionary as String] as? [String: Any] {
            if let text = group[key as String] as? String { return text }
            if let list = group[key as String] as? [String], let first = list.first { return first }
        }
        guard let metadata = CGImageSourceCopyMetadataAtIndex(source, 0, nil),
              let tag = CGImageMetadataCopyTagMatchingImageProperty(metadata, dictionary, key),
              let value = CGImageMetadataTagCopyValue(tag) else { return nil }
        if let text = value as? String { return text }
        if let list = value as? [CGImageMetadataTag], let first = list.first {
            return CGImageMetadataTagCopyValue(first) as? String
        }
        return nil
    }

    private func hasLocation(_ url: URL) -> Bool {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any] else { return false }
        return properties[kCGImagePropertyGPSDictionary as String] != nil
    }

    func testShareCopyWritesCreditAndDropsLocation() throws {
        let data = try syntheticJPEG()
        let url = directory.appendingPathComponent("copy.jpg")
        XCTAssertEqual(CreatorCreditWriter.writeShareCopy(data, to: url, keepLocation: false, credit: sample), true)
        XCTAssertEqual(readBack(url, kCGImagePropertyTIFFDictionary, kCGImagePropertyTIFFArtist), "Sample Photographer")
        XCTAssertEqual(readBack(url, kCGImagePropertyTIFFDictionary, kCGImagePropertyTIFFCopyright), "\u{00A9} 2026 Sample Photographer")
        XCTAssertFalse(hasLocation(url))
    }

    func testShareCopyKeepsLocationWhenAsked() throws {
        let data = try syntheticJPEG()
        let url = directory.appendingPathComponent("kept.jpg")
        XCTAssertEqual(CreatorCreditWriter.writeShareCopy(data, to: url, keepLocation: true, credit: sample), true)
        XCTAssertTrue(hasLocation(url))
        XCTAssertEqual(readBack(url, kCGImagePropertyTIFFDictionary, kCGImagePropertyTIFFArtist), "Sample Photographer")
    }

    func testShareCopyWithEmptyCreditLeavesItToTheOldPath() throws {
        XCTAssertNil(CreatorCreditWriter.writeShareCopy(try syntheticJPEG(), to: directory.appendingPathComponent("none.jpg"),
                                                        keepLocation: false, credit: CreatorCredit()))
    }

    func testReEncodedJPEGReadsBackAllFields() throws {
        // The path Quick Share and the editor use: properties merged, then the image encoded.
        let data = try syntheticJPEG()
        let source = try XCTUnwrap(CGImageSourceCreateWithData(data as CFData, nil))
        let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
        let original = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any] ?? [:]
        let properties = CreatorCreditMetadata.merged(into: ShareCopies.withoutLocation(original), credit: sample)
        let url = directory.appendingPathComponent("encoded.jpg")
        let destination = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, image, properties as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        XCTAssertEqual(readBack(url, kCGImagePropertyTIFFDictionary, kCGImagePropertyTIFFArtist), "Sample Photographer")
        XCTAssertEqual(readBack(url, kCGImagePropertyTIFFDictionary, kCGImagePropertyTIFFCopyright), "\u{00A9} 2026 Sample Photographer")
        XCTAssertEqual(readBack(url, kCGImagePropertyIPTCDictionary, kCGImagePropertyIPTCCopyrightNotice), "\u{00A9} 2026 Sample Photographer")
        XCTAssertEqual(readBack(url, kCGImagePropertyIPTCDictionary, kCGImagePropertyIPTCByline), "Sample Photographer")
        XCTAssertEqual(readBack(url, kCGImagePropertyTIFFDictionary, kCGImagePropertyTIFFMake), "SampleCam")
        XCTAssertFalse(hasLocation(url))
    }

    private func brightest(_ image: CGImage, in rect: CGRect) -> Int {
        let width = image.width, height = image.height
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let context = CGContext(data: &pixels, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        var best = 0
        // `rect` is top-left origin; the buffer's first row is the top row.
        for y in Int(rect.minY)..<Int(rect.maxY) {
            for x in Int(rect.minX)..<Int(rect.maxX) {
                best = max(best, Int(pixels[(y * width + x) * 4]))
            }
        }
        return best
    }

    func testWatermarkDrawsInTheChosenCornerOnly() throws {
        let data = try syntheticJPEG()
        let source = try XCTUnwrap(CGImageSourceCreateWithData(data as CFData, nil))
        let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
        var credit = sample
        XCTAssertTrue(CreatorWatermark.applying(to: image, credit: credit) === image)
        credit.watermarkOn = true
        credit.corner = .bottomRight
        credit.size = .large
        let marked = CreatorWatermark.applying(to: image, credit: credit)
        XCTAssertEqual(marked.width, 400)
        XCTAssertEqual(marked.height, 300)
        XCTAssertGreaterThan(brightest(marked, in: CGRect(x: 200, y: 250, width: 200, height: 50)), 150)
        XCTAssertLessThan(brightest(marked, in: CGRect(x: 0, y: 0, width: 150, height: 100)), 60)
    }

    func testWatermarkedShareCopyIsWrittenUpright() throws {
        var credit = sample
        credit.watermarkOn = true
        let url = directory.appendingPathComponent("marked.jpg")
        XCTAssertEqual(CreatorCreditWriter.writeShareCopy(try syntheticJPEG(), to: url, keepLocation: false, credit: credit), true)
        XCTAssertFalse(hasLocation(url))
        XCTAssertEqual(readBack(url, kCGImagePropertyTIFFDictionary, kCGImagePropertyTIFFArtist), "Sample Photographer")
        let source = try XCTUnwrap(CGImageSourceCreateWithURL(url as CFURL, nil))
        let properties = try XCTUnwrap(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any])
        XCTAssertEqual((properties[kCGImagePropertyOrientation as String] as? NSNumber)?.intValue ?? 1, 1)
    }

    func testCoreImageWatermarkKeepsExtent() {
        let image = CIImage(color: CIColor(red: 0, green: 0, blue: 0)).cropped(to: CGRect(x: 0, y: 0, width: 600, height: 400))
        var credit = sample
        credit.watermarkOn = true
        let marked = CreatorWatermark.applying(to: image, credit: credit)
        XCTAssertEqual(marked.extent, image.extent)
        XCTAssertEqual(CreatorWatermark.applying(to: image, credit: sample).extent, image.extent)
    }
}
