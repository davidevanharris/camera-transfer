import XCTest
import UIKit
@testable import CameraTransfer

/// The review-side model: the overlay belongs to the photo on screen only, and goes when the warning is
/// turned off or the photo changes (so no blinking image is left behind).
@MainActor
final class CullClippingWarningModelTests: XCTestCase {
    private let first = CullContentID(rawValue: "F|FIRST")
    private let second = CullContentID(rawValue: "F|SECOND")

    /// A synthetic photo: grey with its left half clipped white.
    private func photo(width: Int = 80, height: Int = 60) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: CGSize(width: width, height: height), format: format).image { context in
            UIColor(white: 0.5, alpha: 1).setFill()
            context.fill(CGRect(x: 0, y: 0, width: width, height: height))
            UIColor.white.setFill()
            context.fill(CGRect(x: 0, y: 0, width: width / 2, height: height))
        }
    }

    private func key(enabled: Bool = true, id: CullContentID?, image: UIImage?, box: NormRect? = nil,
                     reduceMotion: Bool = true) -> CullClippingWarningModel.Key {
        CullClippingWarningModel.Key(enabled: enabled, id: id, image: image.map { ObjectIdentifier($0) },
                                     subjectBox: box, reduceMotion: reduceMotion)
    }

    func testOverlayIsForThePhotoOnScreenOnly() async {
        let model = CullClippingWarningModel()
        let image = photo()
        await model.refresh(key(id: first, image: image, box: NormRect(x: 0, y: 0, width: 0.4, height: 1)), image: image)
        XCTAssertNotNil(model.overlay(for: first))
        XCTAssertNil(model.overlay(for: second))
        XCTAssertTrue(model.showsBadge(for: first))
        XCTAssertFalse(model.showsBadge(for: second))
    }

    func testTurningTheWarningOffDropsTheOverlay() async {
        let model = CullClippingWarningModel()
        let image = photo()
        await model.refresh(key(id: first, image: image, reduceMotion: false), image: image)
        XCTAssertNotNil(model.overlay(for: first))
        await model.refresh(key(enabled: false, id: first, image: image, reduceMotion: false), image: image)
        XCTAssertNil(model.overlayImage)
        XCTAssertNil(model.shownID)
        XCTAssertFalse(model.subjectClipped)
        // On again: measured again.
        await model.refresh(key(id: first, image: image, reduceMotion: false), image: image)
        XCTAssertNotNil(model.overlay(for: first))
    }

    func testAPhotoWithoutAnImageClearsThePreviousOne() async {
        let model = CullClippingWarningModel()
        let image = photo()
        await model.refresh(key(id: first, image: image), image: image)
        XCTAssertNotNil(model.overlay(for: first))
        // The next photo is not decoded yet: nothing from the first one stays on screen.
        await model.refresh(key(id: second, image: nil), image: nil)
        XCTAssertNil(model.overlayImage)
        XCTAssertNil(model.overlay(for: first))
        XCTAssertNil(model.overlay(for: second))
    }

    func testAWellExposedPhotoHasNoOverlayOrBadge() async {
        let model = CullClippingWarningModel()
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let grey = UIGraphicsImageRenderer(size: CGSize(width: 40, height: 30), format: format).image { context in
            UIColor(white: 0.5, alpha: 1).setFill()
            context.fill(CGRect(x: 0, y: 0, width: 40, height: 30))
        }
        await model.refresh(key(id: first, image: grey, box: NormRect(x: 0.2, y: 0.2, width: 0.6, height: 0.6)), image: grey)
        XCTAssertNil(model.overlay(for: first))
        XCTAssertFalse(model.showsBadge(for: first))
    }

    func testMarkersBlinkUnlessReduceMotion() throws {
        let overlay = try XCTUnwrap(ClippingWarning.overlayImage(ClippingWarning.Mask(
            width: 2, height: 1, cells: [ClippingWarning.Mask.highlight, ClippingWarning.Mask.clear])))
        let steady = CullClippingWarningModel.markers(overlay, steady: true)
        XCTAssertNil(steady.images)
        let blinking = CullClippingWarningModel.markers(overlay, steady: false)
        XCTAssertEqual(blinking.images?.count, 2)
        XCTAssertEqual(blinking.duration, CullClippingWarningModel.blinkPeriod, accuracy: 1e-9)
    }
}
