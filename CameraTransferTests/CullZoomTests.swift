import XCTest
import CoreGraphics
@testable import CameraTransfer

/// Shared review zoom: normalised centre + scale -> content offset, for different image and viewport sizes.
final class CullZoomTests: XCTestCase {
    private let landscape = CGSize(width: 4000, height: 3000)
    private let portrait = CGSize(width: 3000, height: 4500)
    private let phone = CGSize(width: 400, height: 300)

    private func assertPoint(_ a: CGPoint, _ b: CGPoint, accuracy: CGFloat = 1e-6, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(a.x, b.x, accuracy: accuracy, file: file, line: line)
        XCTAssertEqual(a.y, b.y, accuracy: accuracy, file: file, line: line)
    }

    func testFitAndRange() {
        XCTAssertEqual(ZoomMath.fitScale(image: landscape, viewport: phone), 0.1, accuracy: 1e-9)
        let range = ZoomMath.scaleRange(image: landscape, viewport: phone)
        XCTAssertEqual(range.lowerBound, 0.1, accuracy: 1e-9)
        XCTAssertEqual(range.upperBound, 4, accuracy: 1e-9)
        XCTAssertEqual(ZoomMath.clampScale(nil, image: landscape, viewport: phone), 0.1, accuracy: 1e-9)
        XCTAssertEqual(ZoomMath.clampScale(10, image: landscape, viewport: phone), 4, accuracy: 1e-9)
        // A tiny image is never shown smaller than 100% ... nor forced larger than fit.
        let tiny = CGSize(width: 100, height: 50)
        XCTAssertEqual(ZoomMath.scaleRange(image: tiny, viewport: phone).lowerBound, 1, accuracy: 1e-9)
    }

    func testCentreAtOneHundredPercent() {
        assertPoint(ZoomMath.contentOffset(centre: CGPoint(x: 0.5, y: 0.5), scale: 1, image: landscape, viewport: phone),
                    CGPoint(x: 1800, y: 1350))
        assertPoint(ZoomMath.contentOffset(centre: CGPoint(x: 0.25, y: 0.75), scale: 2, image: landscape, viewport: phone),
                    CGPoint(x: 0.25 * 8000 - 200, y: 0.75 * 6000 - 150))
    }

    func testClampedAtTheEdges() {
        assertPoint(ZoomMath.contentOffset(centre: .zero, scale: 1, image: landscape, viewport: phone), .zero)
        assertPoint(ZoomMath.contentOffset(centre: CGPoint(x: 1, y: 1), scale: 1, image: landscape, viewport: phone),
                    CGPoint(x: 3600, y: 2700))
        // At fit the content equals the viewport: nothing to scroll whatever the centre.
        assertPoint(ZoomMath.contentOffset(centre: CGPoint(x: 0.9, y: 0.1), scale: 0.1, image: landscape, viewport: phone), .zero)
        // Content narrower than the viewport is centred with an inset (negative offset).
        let wide = CGSize(width: 1000, height: 300)
        assertPoint(ZoomMath.contentOffset(centre: CGPoint(x: 0.9, y: 0.5), scale: 0.1, image: landscape, viewport: wide),
                    CGPoint(x: -300, y: 0))
    }

    func testSameNormalisedCentreShowsTheSamePartOfDifferentImages() {
        // Frames of slightly different pixel size (or orientation) keep the same relative position.
        let centre = CGPoint(x: 0.4, y: 0.6)
        for image in [landscape, CGSize(width: 4100, height: 3080), portrait] {
            for viewport in [phone, CGSize(width: 1024, height: 700)] {
                let offset = ZoomMath.contentOffset(centre: centre, scale: 1, image: image, viewport: viewport)
                assertPoint(ZoomMath.centre(offset: offset, scale: 1, image: image, viewport: viewport), centre)
                // The viewport's middle is at 40% / 60% of the content.
                XCTAssertEqual((offset.x + viewport.width / 2) / image.width, 0.4, accuracy: 1e-9)
                XCTAssertEqual((offset.y + viewport.height / 2) / image.height, 0.6, accuracy: 1e-9)
            }
        }
    }

    func testRoundTripClampsToTheImage() {
        let offset = ZoomMath.contentOffset(centre: CGPoint(x: 0.01, y: 0.99), scale: 1, image: landscape, viewport: phone)
        let centre = ZoomMath.centre(offset: offset, scale: 1, image: landscape, viewport: phone)
        // Clamped: the visible centre is as close to the corner as the image allows.
        assertPoint(centre, CGPoint(x: 200.0 / 4000, y: (3000 - 150.0) / 3000))
    }

    func testHeadLockOffsetsAndFallsBack() {
        let shared = CGPoint(x: 0.5, y: 0.4)
        let measuredOn = CGPoint(x: 0.45, y: 0.35)
        // Off: same position.
        assertPoint(ZoomMath.paneCentre(shared: shared, sharedAnchor: measuredOn, frameAnchor: CGPoint(x: 0.7, y: 0.2), headLock: false), shared)
        // On: same offset from this frame's anchor.
        assertPoint(ZoomMath.paneCentre(shared: shared, sharedAnchor: measuredOn, frameAnchor: CGPoint(x: 0.7, y: 0.2), headLock: true),
                    CGPoint(x: 0.75, y: 0.25))
        // Uncertain anchor on either side: same position.
        assertPoint(ZoomMath.paneCentre(shared: shared, sharedAnchor: nil, frameAnchor: CGPoint(x: 0.7, y: 0.2), headLock: true), shared)
        assertPoint(ZoomMath.paneCentre(shared: shared, sharedAnchor: measuredOn, frameAnchor: nil, headLock: true), shared)
        // Clamped to the image.
        assertPoint(ZoomMath.paneCentre(shared: CGPoint(x: 0.9, y: 0.1), sharedAnchor: CGPoint(x: 0.5, y: 0.5),
                                        frameAnchor: CGPoint(x: 0.8, y: 0.2), headLock: true), CGPoint(x: 1, y: 0))
    }

    func testStateDefaults() {
        XCTAssertFalse(CullZoomState.fit.isZoomed)
        var state = CullZoomState(revision: 3)
        state.scale = 1
        XCTAssertTrue(state.isZoomed)
        XCTAssertEqual(state.revision, 3)
    }
}
