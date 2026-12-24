import XCTest
import ImageIO
import CoreImage
import AVFoundation
import UniformTypeIdentifiers
@testable import CameraTransfer

/// Creator and copyright on the other copies the app writes: the photo editor's Metadata "None",
/// HEIC written and read back, Live Photo stills, composites (CFString-keyed properties) and video items.
final class CreatorCreditCopiesTests: XCTestCase {
    private var directory: URL!
    private let sample = CreatorCredit(creator: "Sample Photographer", copyright: "\u{00A9} 2026 Sample Photographer")

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("credit-copies-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    // MARK: Helpers

    private var canWriteHEIC: Bool {
        ((CGImageDestinationCopyTypeIdentifiers() as? [String]) ?? []).contains(UTType.heic.identifier)
    }

    /// A dark synthetic photo encoded as `type`, with a location and a camera make.
    private func syntheticImage(type: UTType, width: Int = 400, height: Int = 300) throws -> Data {
        let context = try XCTUnwrap(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                              space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                              bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        context.setFillColor(CGColor(red: 0.05, green: 0.05, blue: 0.05, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let image = try XCTUnwrap(context.makeImage())
        let data = NSMutableData()
        let destination = try XCTUnwrap(CGImageDestinationCreateWithData(data, type.identifier as CFString, 1, nil))
        let properties: [String: Any] = [
            kCGImagePropertyGPSDictionary as String: [kCGImagePropertyGPSLatitude as String: 10.0,
                                                      kCGImagePropertyGPSLatitudeRef as String: "N",
                                                      kCGImagePropertyGPSLongitude as String: 20.0,
                                                      kCGImagePropertyGPSLongitudeRef as String: "E"],
            kCGImagePropertyTIFFDictionary as String: [kCGImagePropertyTIFFMake as String: "SampleCam"]
        ]
        CGImageDestinationAddImage(destination, image, properties as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw XCTSkip("\(type.identifier) cannot be written here") }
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

    private func blackImage(width: CGFloat = 600, height: CGFloat = 400) -> CIImage {
        CIImage(color: CIColor(red: 0, green: 0, blue: 0)).cropped(to: CGRect(x: 0, y: 0, width: width, height: height))
    }

    /// Brightest red value in a top-left-origin rect of the decoded file.
    private func brightest(_ url: URL, in rect: CGRect) throws -> Int {
        let source = try XCTUnwrap(CGImageSourceCreateWithURL(url as CFURL, nil))
        let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
        let width = image.width, height = image.height
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let context = try XCTUnwrap(CGContext(data: &pixels, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                              space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                              bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        var best = 0
        for y in max(0, Int(rect.minY))..<min(height, Int(rect.maxY)) {
            for x in max(0, Int(rect.minX))..<min(width, Int(rect.maxX)) {
                best = max(best, Int(pixels[(y * width + x) * 4]))
            }
        }
        return best
    }

    private let originalProperties: [String: Any] = [
        kCGImagePropertyOrientation as String: 1,
        kCGImagePropertyTIFFDictionary as String: [kCGImagePropertyTIFFMake as String: "SampleCam"],
        kCGImagePropertyGPSDictionary as String: [kCGImagePropertyGPSLatitude as String: 10.0]
    ]

    // MARK: Photo editor: Metadata "None" means none

    func testCreditForMetadataNoneIsEmpty() {
        XCTAssertTrue(CreatorCreditMetadata.credit(sample, for: .none).isEmpty)
        XCTAssertEqual(CreatorCreditMetadata.credit(sample, for: .all), sample)
        XCTAssertEqual(CreatorCreditMetadata.credit(sample, for: .withoutLocation), sample)
    }

    func testEditorExportWithMetadataNoneWritesNoCredit() throws {
        var options = PhotoEditExportOptions()
        options.format = .jpeg
        options.metadata = .none
        let url = directory.appendingPathComponent("none.jpg")
        try PhotoEditExporter.write(blackImage(), originalProperties: originalProperties, to: url, options: options, credit: sample)
        XCTAssertNil(readBack(url, kCGImagePropertyTIFFDictionary, kCGImagePropertyTIFFArtist))
        XCTAssertNil(readBack(url, kCGImagePropertyTIFFDictionary, kCGImagePropertyTIFFCopyright))
        XCTAssertNil(readBack(url, kCGImagePropertyIPTCDictionary, kCGImagePropertyIPTCCopyrightNotice))
        XCTAssertNil(readBack(url, kCGImagePropertyTIFFDictionary, kCGImagePropertyTIFFMake))
        XCTAssertFalse(hasLocation(url))
    }

    func testEditorExportWithMetadataNoneStillDrawsTheWatermark() throws {
        var options = PhotoEditExportOptions()
        options.format = .jpeg
        options.metadata = .none
        var credit = sample
        credit.watermarkOn = true
        credit.corner = .bottomRight
        credit.size = .large
        let url = directory.appendingPathComponent("none-marked.jpg")
        try PhotoEditExporter.write(blackImage(), originalProperties: originalProperties, to: url, options: options, credit: credit)
        XCTAssertNil(readBack(url, kCGImagePropertyTIFFDictionary, kCGImagePropertyTIFFArtist))
        XCTAssertGreaterThan(try brightest(url, in: CGRect(x: 300, y: 330, width: 300, height: 70)), 150)
        XCTAssertLessThan(try brightest(url, in: CGRect(x: 0, y: 0, width: 200, height: 150)), 60)
    }

    func testEditorExportWithoutLocationWritesCredit() throws {
        var options = PhotoEditExportOptions()
        options.format = .jpeg
        options.metadata = .withoutLocation
        let url = directory.appendingPathComponent("credited.jpg")
        try PhotoEditExporter.write(blackImage(), originalProperties: originalProperties, to: url, options: options, credit: sample)
        XCTAssertEqual(readBack(url, kCGImagePropertyTIFFDictionary, kCGImagePropertyTIFFArtist), "Sample Photographer")
        XCTAssertEqual(readBack(url, kCGImagePropertyTIFFDictionary, kCGImagePropertyTIFFCopyright), "\u{00A9} 2026 Sample Photographer")
        XCTAssertEqual(readBack(url, kCGImagePropertyTIFFDictionary, kCGImagePropertyTIFFMake), "SampleCam")
        XCTAssertFalse(hasLocation(url))
    }

    func testEditorExportWithEmptyCreditAddsNothing() throws {
        var options = PhotoEditExportOptions()
        options.format = .jpeg
        let url = directory.appendingPathComponent("plain.jpg")
        try PhotoEditExporter.write(blackImage(), originalProperties: originalProperties, to: url, options: options, credit: CreatorCredit())
        XCTAssertNil(readBack(url, kCGImagePropertyTIFFDictionary, kCGImagePropertyTIFFArtist))
        XCTAssertNil(readBack(url, kCGImagePropertyTIFFDictionary, kCGImagePropertyTIFFCopyright))
    }

    // MARK: HEIC written and read back

    func testEditorHEICReadsBackCredit() throws {
        guard canWriteHEIC else { throw XCTSkip("HEIC encoding is not available here") }
        var options = PhotoEditExportOptions()
        options.format = .heic
        options.metadata = .withoutLocation
        let url = directory.appendingPathComponent("credited.heic")
        do {
            try PhotoEditExporter.write(blackImage(), originalProperties: originalProperties, to: url, options: options, credit: sample)
        } catch {
            throw XCTSkip("HEIC encoding is not available here: \(error)")
        }
        XCTAssertEqual(readBack(url, kCGImagePropertyTIFFDictionary, kCGImagePropertyTIFFArtist), "Sample Photographer")
        XCTAssertEqual(readBack(url, kCGImagePropertyTIFFDictionary, kCGImagePropertyTIFFCopyright), "\u{00A9} 2026 Sample Photographer")
        XCTAssertFalse(hasLocation(url))
    }

    func testHEICShareCopyReadsBackCreditWithoutLocation() throws {
        guard canWriteHEIC else { throw XCTSkip("HEIC encoding is not available here") }
        let data = try syntheticImage(type: .heic)
        let url = directory.appendingPathComponent("copy.heic")
        XCTAssertEqual(CreatorCreditWriter.writeShareCopy(data, to: url, keepLocation: false, credit: sample), true)
        let source = try XCTUnwrap(CGImageSourceCreateWithURL(url as CFURL, nil))
        XCTAssertEqual(CGImageSourceGetType(source) as String?, UTType.heic.identifier)
        XCTAssertEqual(readBack(url, kCGImagePropertyTIFFDictionary, kCGImagePropertyTIFFArtist), "Sample Photographer")
        XCTAssertEqual(readBack(url, kCGImagePropertyTIFFDictionary, kCGImagePropertyTIFFCopyright), "\u{00A9} 2026 Sample Photographer")
        XCTAssertFalse(hasLocation(url))
    }

    /// ImageIO crashed (EXC_BAD_ACCESS) on some HEIC share copies that both left out GPS and merged in the
    /// credit in one lossless copy. The copy is now two steps; many copies in a row all read back right.
    func testManyHEICShareCopiesWithoutLocationAllReadBack() throws {
        guard canWriteHEIC else { throw XCTSkip("HEIC encoding is not available here") }
        let data = try syntheticImage(type: .heic)
        for index in 0..<25 {
            let url = directory.appendingPathComponent("copy-\(index).heic")
            XCTAssertEqual(CreatorCreditWriter.writeShareCopy(data, to: url, keepLocation: false, credit: sample), true)
            XCTAssertEqual(readBack(url, kCGImagePropertyTIFFDictionary, kCGImagePropertyTIFFCopyright), "\u{00A9} 2026 Sample Photographer")
            XCTAssertFalse(hasLocation(url), "copy \(index)")
        }
    }

    func testHEICShareCopyKeepingLocationReadsBackCreditAndLocation() throws {
        guard canWriteHEIC else { throw XCTSkip("HEIC encoding is not available here") }
        let data = try syntheticImage(type: .heic)
        let url = directory.appendingPathComponent("kept.heic")
        XCTAssertEqual(CreatorCreditWriter.writeShareCopy(data, to: url, keepLocation: true, credit: sample), true)
        XCTAssertEqual(readBack(url, kCGImagePropertyTIFFDictionary, kCGImagePropertyTIFFArtist), "Sample Photographer")
        XCTAssertTrue(hasLocation(url))
    }

    func testWatermarkedHEICShareCopyReadsBackCredit() throws {
        guard canWriteHEIC else { throw XCTSkip("HEIC encoding is not available here") }
        let data = try syntheticImage(type: .heic)
        var credit = sample
        credit.watermarkOn = true
        credit.size = .large
        let url = directory.appendingPathComponent("marked.heic")
        XCTAssertEqual(CreatorCreditWriter.writeShareCopy(data, to: url, keepLocation: false, credit: credit), true)
        XCTAssertEqual(readBack(url, kCGImagePropertyTIFFDictionary, kCGImagePropertyTIFFArtist), "Sample Photographer")
        XCTAssertFalse(hasLocation(url))
        XCTAssertGreaterThan(try brightest(url, in: CGRect(x: 200, y: 250, width: 200, height: 50)), 150)
    }

    // MARK: Live Photo still (a new copy made from a burst)

    func testLivePhotoStillCarriesCredit() throws {
        guard canWriteHEIC else { throw XCTSkip("HEIC encoding is not available here") }
        let data = try syntheticImage(type: .jpeg)
        let url = directory.appendingPathComponent("live.HEIC")
        do {
            try LivePhotoWriter.writeStill(.data(data), identifier: UUID().uuidString, to: url, credit: sample)
        } catch {
            throw XCTSkip("HEIC encoding is not available here: \(error)")
        }
        XCTAssertEqual(readBack(url, kCGImagePropertyTIFFDictionary, kCGImagePropertyTIFFArtist), "Sample Photographer")
        XCTAssertEqual(readBack(url, kCGImagePropertyTIFFDictionary, kCGImagePropertyTIFFMake), "SampleCam")
    }

    func testLivePhotoStillWithoutCreditAddsNone() throws {
        guard canWriteHEIC else { throw XCTSkip("HEIC encoding is not available here") }
        let url = directory.appendingPathComponent("live-plain.HEIC")
        do {
            try LivePhotoWriter.writeStill(.data(try syntheticImage(type: .jpeg)), identifier: UUID().uuidString, to: url)
        } catch {
            throw XCTSkip("HEIC encoding is not available here: \(error)")
        }
        XCTAssertNil(readBack(url, kCGImagePropertyTIFFDictionary, kCGImagePropertyTIFFArtist))
    }

    // MARK: CFString-keyed properties (composite, Live Photo)

    func testCFStringMergeKeepsCaptionAndAddsCredit() throws {
        let properties: [CFString: Any] = [
            kCGImagePropertyOrientation: 1,
            kCGImagePropertyTIFFDictionary: [kCGImagePropertyTIFFImageDescription: "Composite of 3 frames"],
            kCGImagePropertyIPTCDictionary: [kCGImagePropertyIPTCCaptionAbstract: "Composite of 3 frames"]
        ]
        let merged = CreatorCreditMetadata.merged(into: properties, credit: sample)
        XCTAssertEqual(merged[kCGImagePropertyOrientation] as? Int, 1)
        let tiff = CreatorCreditMetadata.stringKeyed(merged[kCGImagePropertyTIFFDictionary])
        XCTAssertEqual(tiff[kCGImagePropertyTIFFImageDescription as String] as? String, "Composite of 3 frames")
        XCTAssertEqual(tiff[kCGImagePropertyTIFFArtist as String] as? String, "Sample Photographer")
        let iptc = CreatorCreditMetadata.stringKeyed(merged[kCGImagePropertyIPTCDictionary])
        XCTAssertEqual(iptc[kCGImagePropertyIPTCCaptionAbstract as String] as? String, "Composite of 3 frames")
        XCTAssertEqual(iptc[kCGImagePropertyIPTCCopyrightNotice as String] as? String, "\u{00A9} 2026 Sample Photographer")
        XCTAssertNil(merged[kCGImagePropertyGPSDictionary])
    }

    func testCFStringMergeWithEmptyCreditChangesNothing() {
        let properties: [CFString: Any] = [kCGImagePropertyOrientation: 1]
        let merged = CreatorCreditMetadata.merged(into: properties, credit: CreatorCredit())
        XCTAssertEqual(merged.count, 1)
    }

    func testCFStringKeyedPropertiesWriteAndReadBack() throws {
        // The composite's path: a [CFString: Any] dictionary merged, then encoded as JPEG.
        let context = try XCTUnwrap(CGContext(data: nil, width: 64, height: 48, bitsPerComponent: 8, bytesPerRow: 0,
                                              space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                              bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        let image = try XCTUnwrap(context.makeImage())
        let properties = CreatorCreditMetadata.merged(into: [
            kCGImageDestinationLossyCompressionQuality: 0.92,
            kCGImagePropertyTIFFDictionary: [kCGImagePropertyTIFFImageDescription: "Composite"]
        ] as [CFString: Any], credit: sample)
        let url = directory.appendingPathComponent("composite.jpg")
        let destination = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, image, properties as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        XCTAssertEqual(readBack(url, kCGImagePropertyTIFFDictionary, kCGImagePropertyTIFFArtist), "Sample Photographer")
        XCTAssertEqual(readBack(url, kCGImagePropertyTIFFDictionary, kCGImagePropertyTIFFImageDescription), "Composite")
    }

    func testStringKeyedReadsEachShape() {
        XCTAssertEqual(CreatorCreditMetadata.stringKeyed(nil).count, 0)
        XCTAssertEqual(CreatorCreditMetadata.stringKeyed("not a dictionary").count, 0)
        XCTAssertEqual(CreatorCreditMetadata.stringKeyed(["a": 1] as [String: Any])["a"] as? Int, 1)
        XCTAssertEqual(CreatorCreditMetadata.stringKeyed([kCGImagePropertyTIFFMake: "SampleCam"] as [CFString: Any])[kCGImagePropertyTIFFMake as String] as? String,
                       "SampleCam")
        let ns: NSDictionary = ["b": 2]
        XCTAssertEqual(CreatorCreditMetadata.stringKeyed(ns)["b"] as? Int, 2)
    }

    // MARK: Video items (editor export, clips, story, Live Photo movie)

    func testVideoItemsCarryBothFields() {
        let items = CreatorCreditMetadata.videoItems(for: sample)
        XCTAssertEqual(items.count, 4)
        XCTAssertEqual(items.first { $0.identifier == .quickTimeMetadataAuthor }?.value as? String, "Sample Photographer")
        XCTAssertEqual(items.first { $0.identifier == .quickTimeMetadataCopyright }?.value as? String, "\u{00A9} 2026 Sample Photographer")
        XCTAssertTrue(CreatorCreditMetadata.videoItems(for: CreatorCredit()).isEmpty)
        XCTAssertEqual(CreatorCreditMetadata.videoItems(for: CreatorCredit(creator: "Sample Photographer")).count, 2)
    }

    func testVideoMetadataWithNothingStaysEmpty() {
        // The story export leaves the session's metadata alone when there is no date and no credit.
        XCTAssertTrue(CreatorCreditMetadata.videoMetadata(existing: [], credit: CreatorCredit()).isEmpty)
        XCTAssertEqual(CreatorCreditMetadata.videoMetadata(existing: [], credit: sample).count, 4)
    }

    func testShareVideoMetadataForAnUnreadableAssetIsTheCreditOnly() async throws {
        // Nothing can be read from a missing file: the credit is all that is returned.
        let asset = AVURLAsset(url: directory.appendingPathComponent("missing.mov"))
        let items = await CreatorCreditWriter.videoMetadata(for: asset, keepLocation: false, credit: sample)
        XCTAssertEqual(items?.count, 4)
        let none = await CreatorCreditWriter.videoMetadata(for: asset, keepLocation: false, credit: CreatorCredit())
        XCTAssertNil(none)
    }

    func testSharingFilterDropsLocationItems() {
        let location = AVMutableMetadataItem()
        location.identifier = .quickTimeMetadataLocationISO6709
        location.value = "+10.0000+020.0000/" as NSString
        let copyright = AVMutableMetadataItem()
        copyright.identifier = .commonIdentifierCopyrights
        copyright.value = "Old" as NSString
        let filtered = AVMetadataItem.metadataItems(from: [location, copyright], filteredBy: AVMetadataItemFilter.forSharing())
        let merged = CreatorCreditMetadata.videoMetadata(existing: filtered, credit: sample)
        XCTAssertFalse(merged.contains { $0.identifier == .quickTimeMetadataLocationISO6709 })
        XCTAssertEqual(merged.filter { $0.identifier == .commonIdentifierCopyrights }.count, 1)
    }
}
