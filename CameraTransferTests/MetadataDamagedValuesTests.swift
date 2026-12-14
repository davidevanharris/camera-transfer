import XCTest
@testable import CameraTransfer

/// Regression (found by DeepFuzzTests): metadata with a non-finite or huge number (a damaged file, a
/// rational with a zero denominator, a numeric string like "1e400") crashed the app in `Int(_:)` while
/// a card was read.
final class MetadataDamagedValuesTests: XCTestCase {
    func testNonFiniteAndHugeValuesAreIgnored() {
        for bad in [Double.nan, .infinity, -.infinity, 1e300] {
            let metadata = ImportMetadata.parse([
                "{Exif}": ["ISOSpeedRatings": [NSNumber(value: bad)], "PixelXDimension": NSNumber(value: bad),
                           "ExposureTime": NSNumber(value: bad)],
                "PixelWidth": NSNumber(value: bad), "PixelHeight": "1e400"
            ])
            XCTAssertNil(metadata.iso)
            XCTAssertNil(metadata.pixelWidth)
            XCTAssertNil(metadata.pixelHeight)
            _ = metadata.exposureText
        }
        let tiny = ImportMetadata.parse(["{Exif}": ["ExposureTime": NSNumber(value: 1e-300)]])
        XCTAssertNil(tiny.exposureText)
    }

    func testOrdinaryValuesStillParse() {
        let metadata = ImportMetadata.parse(["{Exif}": ["ISOSpeedRatings": [NSNumber(value: 400)], "ExposureTime": NSNumber(value: 0.004)],
                                             "PixelWidth": NSNumber(value: 6000), "PixelHeight": NSNumber(value: 4000)])
        XCTAssertEqual(metadata.iso, 400)
        XCTAssertEqual(metadata.pixelWidth, 6000)
        XCTAssertEqual(metadata.exposureText, "1/250 s")
    }
}
