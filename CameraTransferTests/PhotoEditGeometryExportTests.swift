import XCTest
import CoreImage
import ImageIO
@testable import CameraTransfer

final class PhotoEditGeometryExportTests: XCTestCase {
    private let size = CGSize(width: 4000, height: 3000)

    // MARK: Geometry math

    func testTurnedSizesAndOutputSize() {
        XCTAssertEqual(PhotoEditGeometryMath.turnedSize(size, quarterTurns: 1), CGSize(width: 3000, height: 4000))
        XCTAssertEqual(PhotoEditGeometryMath.turnedSize(size, quarterTurns: 2), size)
        XCTAssertEqual(PhotoEditGeometryMath.turnedSize(size, quarterTurns: -1), CGSize(width: 3000, height: 4000))
        var g = PhotoEditGeometry()
        g.quarterTurns = 1
        g.crop = PhotoEditRect(x: 0, y: 0, width: 0.5, height: 0.25)
        XCTAssertEqual(PhotoEditGeometryMath.outputSize(source: size, geometry: g), CGSize(width: 1500, height: 1000))
    }

    func testPointsMapBothWaysThroughEveryStep() {
        var g = PhotoEditGeometry()
        g.quarterTurns = 1
        g.flipHorizontal = true
        g.perspectiveVertical = 40
        g.perspectiveHorizontal = -20
        g.straighten = 7
        g.crop = PhotoEditRect(x: 0.1, y: 0.15, width: 0.7, height: 0.6)
        for p in [PhotoEditPoint(0.5, 0.5), PhotoEditPoint(0.1, 0.9), PhotoEditPoint(0.83, 0.2)] {
            let source = PhotoEditGeometryMath.sourcePoint(forOutput: p, source: size, geometry: g)
            let back = PhotoEditGeometryMath.outputPoint(forSource: source, source: size, geometry: g)
            XCTAssertEqual(back.x, p.x, accuracy: 1e-6)
            XCTAssertEqual(back.y, p.y, accuracy: 1e-6)
        }
    }

    func testIdentityAndSimpleMappings() {
        let g = PhotoEditGeometry()
        let p = PhotoEditGeometryMath.sourcePoint(forOutput: PhotoEditPoint(0.2, 0.7), source: size, geometry: g)
        XCTAssertEqual(p.x, 0.2, accuracy: 1e-9)
        XCTAssertEqual(p.y, 0.7, accuracy: 1e-9)
        var turned = PhotoEditGeometry()
        turned.quarterTurns = 1
        // Clockwise: the original's top-left corner ends at the output's top right.
        let corner = PhotoEditGeometryMath.outputPoint(forSource: PhotoEditPoint(0, 0), source: size, geometry: turned)
        XCTAssertEqual(corner.x, 1, accuracy: 1e-9)
        XCTAssertEqual(corner.y, 0, accuracy: 1e-9)
        var flipped = PhotoEditGeometry()
        flipped.flipHorizontal = true
        XCTAssertEqual(PhotoEditGeometryMath.outputPoint(forSource: PhotoEditPoint(0.2, 0.3), source: size, geometry: flipped).x, 0.8, accuracy: 1e-9)
        var cropped = PhotoEditGeometry()
        cropped.crop = PhotoEditRect(x: 0.5, y: 0.5, width: 0.5, height: 0.5)
        let q = PhotoEditGeometryMath.sourcePoint(forOutput: PhotoEditPoint(0, 0), source: size, geometry: cropped)
        XCTAssertEqual(q.x, 0.5, accuracy: 1e-9)
        XCTAssertEqual(q.y, 0.5, accuracy: 1e-9)
    }

    func testHomographyMapsTheFourCorners() throws {
        let src = PhotoEditGeometryMath.frameCorners(size)
        var g = PhotoEditGeometry()
        g.perspectiveVertical = 60
        let dst = PhotoEditGeometryMath.perspectiveQuad(frame: size, geometry: g)
        let h = try XCTUnwrap(PhotoEditGeometryMath.homography(from: src, to: dst))
        for (a, b) in zip(src, dst) {
            let m = PhotoEditGeometryMath.apply(h, a)
            XCTAssertEqual(m.x, b.x, accuracy: 1e-6)
            XCTAssertEqual(m.y, b.y, accuracy: 1e-6)
        }
        XCTAssertLessThan(dst[0].x, 0, "positive vertical correction widens the top")
        XCTAssertNil(PhotoEditGeometryMath.homography(from: [.zero, .zero, .zero, .zero], to: dst))
    }

    func testStraightenKeepsTheFrameFilled() {
        for degrees in [0.0, 3, -10, 25, 45] {
            let s = PhotoEditGeometryMath.straightenScale(size: size, degrees: degrees)
            XCTAssertGreaterThanOrEqual(s, 1)
            var g = PhotoEditGeometry()
            g.straighten = degrees
            // Every frame corner comes from inside the original.
            for corner in [PhotoEditPoint(0, 0), PhotoEditPoint(1, 0), PhotoEditPoint(1, 1), PhotoEditPoint(0, 1)] {
                let p = PhotoEditGeometryMath.sourcePoint(forOutput: corner, source: size, geometry: g)
                XCTAssertTrue((-1e-6...1 + 1e-6).contains(p.x) && (-1e-6...1 + 1e-6).contains(p.y), "\(degrees)° \(corner) -> \(p)")
            }
        }
        XCTAssertEqual(PhotoEditGeometryMath.straightenScale(size: size, degrees: 0), 1, accuracy: 1e-12)
    }

    func testAspectCrops() {
        let square = PhotoEditGeometryMath.centredCrop(ratio: 1, frame: size)
        XCTAssertEqual(square.width * 4000, square.height * 3000, accuracy: 1e-6)
        XCTAssertEqual(square.height, 1, accuracy: 1e-9)
        XCTAssertEqual(square.x, 0.125, accuracy: 1e-9)
        let wide = PhotoEditGeometryMath.centredCrop(ratio: 16.0 / 9, frame: size)
        XCTAssertEqual(wide.width, 1, accuracy: 1e-9)
        XCTAssertEqual(wide.width * 4000 / (wide.height * 3000), 16.0 / 9, accuracy: 1e-6)
        let fitted = PhotoEditGeometryMath.fit(PhotoEditRect(x: 0.6, y: 0.1, width: 0.3, height: 0.3), ratio: 2, frame: size)
        XCTAssertEqual(fitted.width * 4000 / (fitted.height * 3000), 2, accuracy: 1e-6)
        XCTAssertGreaterThanOrEqual(fitted.x, 0)
        XCTAssertLessThanOrEqual(fitted.maxX, 1 + 1e-9)
        XCTAssertEqual(PhotoEditAspect.original.ratio(frame: size) ?? 0, 4.0 / 3, accuracy: 1e-9)
        XCTAssertNil(PhotoEditAspect.free.ratio(frame: size))
        XCTAssertEqual(PhotoEditRect(x: 0.9, y: -0.2, width: 0.5, height: 2).clampedToUnit(), PhotoEditRect(x: 0.5, y: 0, width: 0.5, height: 1))
    }

    // MARK: Export

    func testExportMetadata() {
        let original: [String: Any] = [
            kCGImagePropertyOrientation as String: 6,
            kCGImagePropertyExifDictionary as String: [kCGImagePropertyExifFNumber as String: 2.8, kCGImagePropertyExifPixelXDimension as String: 6000],
            kCGImagePropertyTIFFDictionary as String: [kCGImagePropertyTIFFModel as String: "Sample Camera", kCGImagePropertyTIFFOrientation as String: 6],
            kCGImagePropertyGPSDictionary as String: [kCGImagePropertyGPSLatitude as String: 1.0],
            kCGImagePropertyIPTCDictionary as String: [kCGImagePropertyIPTCCity as String: "Sample City", kCGImagePropertyIPTCKeywords as String: ["tree"]],
            "{DNG}": ["x": 1]
        ]
        var options = PhotoEditExportOptions()
        let all = PhotoEditExporter.properties(from: original, options: options, pixelSize: CGSize(width: 1200, height: 800))
        XCTAssertEqual(all[kCGImagePropertyOrientation as String] as? Int, 1, "pixels are already oriented")
        let tiff = all[kCGImagePropertyTIFFDictionary as String] as? [String: Any]
        XCTAssertEqual(tiff?[kCGImagePropertyTIFFOrientation as String] as? Int, 1)
        XCTAssertEqual(tiff?[kCGImagePropertyTIFFModel as String] as? String, "Sample Camera")
        let exif = all[kCGImagePropertyExifDictionary as String] as? [String: Any]
        XCTAssertEqual(exif?[kCGImagePropertyExifPixelXDimension as String] as? Int, 1200)
        XCTAssertNotNil(all[kCGImagePropertyGPSDictionary as String])
        XCTAssertNil(all["{DNG}"], "RAW-only metadata is not carried into a rendered file")

        options.metadata = .withoutLocation
        let noLocation = PhotoEditExporter.properties(from: original, options: options, pixelSize: .zero)
        XCTAssertNil(noLocation[kCGImagePropertyGPSDictionary as String])
        let iptc = noLocation[kCGImagePropertyIPTCDictionary as String] as? [String: Any]
        XCTAssertNil(iptc?[kCGImagePropertyIPTCCity as String])
        XCTAssertNotNil(iptc?[kCGImagePropertyIPTCKeywords as String])

        options.metadata = .none
        let none = PhotoEditExporter.properties(from: original, options: options, pixelSize: .zero)
        XCTAssertEqual(none.count, 1)
    }

    func testFileNamesAndSummary() {
        XCTAssertEqual(PhotoEditExporter.fileName(original: "R0001234.DNG", format: .heic), "R0001234-Edited.heic")
        XCTAssertEqual(PhotoEditExporter.fileName(original: "", format: .jpeg), "Photo-Edited.jpg")
        var o = PhotoEditExportOptions()
        o.format = .png
        o.deepColor = true
        o.longEdge = 2048
        o.metadata = .withoutLocation
        XCTAssertEqual(o.summary, "PNG, 16-bit, Display P3, 2048 px long side, location removed")
        let decoded = try? JSONDecoder().decode(PhotoEditExportOptions.self, from: JSONEncoder().encode(o))
        XCTAssertEqual(decoded, o)
    }

    private func sample() -> CIImage {
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        return CIFilter(name: "CISmoothLinearGradient", parameters: [
            "inputPoint0": CIVector(x: 0, y: 0), "inputPoint1": CIVector(x: 120, y: 80),
            "inputColor0": CIColor(red: 0.1, green: 0.3, blue: 0.8, alpha: 1, colorSpace: space)!,
            "inputColor1": CIColor(red: 0.9, green: 0.7, blue: 0.2, alpha: 1, colorSpace: space)!
        ])!.outputImage!.cropped(to: CGRect(x: 0, y: 0, width: 120, height: 80))
    }

    private func written(_ options: PhotoEditExportOptions) throws -> (width: Int, height: Int, depth: Int, props: [String: Any]) {
        let folder = try PhotoEditExporter.temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("out." + options.format.fileExtension)
        try PhotoEditExporter.write(sample(), originalProperties: [kCGImagePropertyOrientation as String: 8], to: url, options: options)
        let src = try XCTUnwrap(CGImageSourceCreateWithURL(url as CFURL, nil))
        let props = try XCTUnwrap(CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [String: Any])
        return (props[kCGImagePropertyPixelWidth as String] as? Int ?? 0, props[kCGImagePropertyPixelHeight as String] as? Int ?? 0,
                props[kCGImagePropertyDepth as String] as? Int ?? 0, props)
    }

    func testWritesEachFormat() throws {
        for format in [PhotoEditExportOptions.Format.jpeg, .png, .tiff] {
            var o = PhotoEditExportOptions()
            o.format = format
            let out = try written(o)
            XCTAssertEqual(out.width, 120, format.title)
            XCTAssertEqual(out.height, 80, format.title)
            XCTAssertEqual(out.props[kCGImagePropertyOrientation as String] as? Int ?? 1, 1, format.title)
        }
    }

    func testSixteenBitAndResize() throws {
        var o = PhotoEditExportOptions()
        o.format = .png
        o.deepColor = true
        XCTAssertEqual(try written(o).depth, 16)
        o.deepColor = false
        o.longEdge = 60
        let small = try written(o)
        XCTAssertEqual(small.width, 60)
        XCTAssertEqual(small.height, 40)
    }

    func testHEICWhereTheSystemCanEncodeIt() throws {
        var o = PhotoEditExportOptions()
        o.format = .heic
        do {
            let out = try written(o)
            XCTAssertEqual(out.width, 120)
        } catch {
            throw XCTSkip("HEIC encoding is not available here: \(error)")
        }
    }
}
