import XCTest
@testable import CameraTransfer

/// Crop zoom: after a crop drag the photo is scaled and moved so the crop frame fills the canvas.
final class PhotoEditCropZoomTests: XCTestCase {
    private let phone = CGSize(width: 390, height: 500)
    private let margin = PhotoEditCropZoom.margin

    private func assertCentredAndFitting(photo: CGSize, crop: PhotoEditRect, canvas: CGSize,
                                         file: StaticString = #filePath, line: UInt = #line) {
        let frame = PhotoEditCropZoom.frame(photo: photo, crop: crop, canvas: canvas)
        let shown = PhotoEditCropZoom.cropRect(crop, in: frame)
        // Centred.
        XCTAssertEqual(shown.midX, canvas.width / 2, accuracy: 0.01, file: file, line: line)
        XCTAssertEqual(shown.midY, canvas.height / 2, accuracy: 0.01, file: file, line: line)
        // Inside the margin, touching it on at least one axis unless the zoom limit stops it.
        XCTAssertLessThanOrEqual(shown.width, canvas.width - 2 * margin + 0.01, file: file, line: line)
        XCTAssertLessThanOrEqual(shown.height, canvas.height - 2 * margin + 0.01, file: file, line: line)
        let fitScale = min(canvas.width / photo.width, canvas.height / photo.height)
        let zoom = frame.width / (photo.width * fitScale)
        if zoom < PhotoEditCropZoom.maximumScale - 0.001 {
            let touches = abs(shown.width - (canvas.width - 2 * margin)) < 0.01 || abs(shown.height - (canvas.height - 2 * margin)) < 0.01
            XCTAssertTrue(touches, "the crop is as large as fits", file: file, line: line)
        }
        // The photo keeps its aspect ratio.
        XCTAssertEqual(frame.width / frame.height, photo.width / photo.height, accuracy: 0.001, file: file, line: line)
    }

    func testFullCropShowsTheWholePhotoInsideTheMargin() {
        let photo = CGSize(width: 6000, height: 4000)
        assertCentredAndFitting(photo: photo, crop: .full, canvas: phone)
        let frame = PhotoEditCropZoom.frame(photo: photo, crop: .full, canvas: phone)
        XCTAssertEqual(frame.width, phone.width - 2 * margin, accuracy: 0.01, "a landscape photo is limited by the width")
    }

    func testSmallCropZoomsIn() {
        let photo = CGSize(width: 6000, height: 4000)
        let crop = PhotoEditRect(x: 0.6, y: 0.1, width: 0.25, height: 0.3)
        assertCentredAndFitting(photo: photo, crop: crop, canvas: phone)
        let frame = PhotoEditCropZoom.frame(photo: photo, crop: crop, canvas: phone)
        XCTAssertGreaterThan(frame.width, phone.width * 2, "the photo is shown larger than fitted")
    }

    func testTurnedPhotoUsesItsTurnedShape() {
        // A quarter-turned 6000 x 4000 photo is displayed 4000 x 6000; the crop is normalised to that.
        let turned = CGSize(width: 4000, height: 6000)
        let crop = PhotoEditRect(x: 0.1, y: 0.5, width: 0.8, height: 0.2)
        assertCentredAndFitting(photo: turned, crop: crop, canvas: phone)
        // Flips keep the size; a mirrored crop is centred the same way.
        let mirrored = PhotoEditRect(x: 1 - crop.maxX, y: crop.y, width: crop.width, height: crop.height)
        assertCentredAndFitting(photo: turned, crop: mirrored, canvas: phone)
        let a = PhotoEditCropZoom.frame(photo: turned, crop: crop, canvas: phone)
        let b = PhotoEditCropZoom.frame(photo: turned, crop: mirrored, canvas: phone)
        XCTAssertEqual(a.width, b.width, accuracy: 0.001)
    }

    func testExtremeAspectRatios() {
        let pano = CGSize(width: 20000, height: 2000)
        assertCentredAndFitting(photo: pano, crop: PhotoEditRect(x: 0.4, y: 0, width: 0.2, height: 1), canvas: phone)
        let tall = CGSize(width: 1000, height: 12000)
        assertCentredAndFitting(photo: tall, crop: PhotoEditRect(x: 0, y: 0.45, width: 1, height: 0.05), canvas: phone)
        let iPadLandscape = CGSize(width: 1180, height: 700)
        assertCentredAndFitting(photo: CGSize(width: 3000, height: 3000), crop: PhotoEditRect(x: 0.2, y: 0.2, width: 0.3, height: 0.6), canvas: iPadLandscape)
    }

    func testZoomIsLimited() {
        let photo = CGSize(width: 6000, height: 4000)
        let tiny = PhotoEditRect(x: 0.5, y: 0.5, width: 0.05, height: 0.05)
        let frame = PhotoEditCropZoom.frame(photo: photo, crop: tiny, canvas: phone)
        let fitted = photo.width * min(phone.width / photo.width, phone.height / photo.height)
        XCTAssertLessThanOrEqual(frame.width / fitted, PhotoEditCropZoom.maximumScale + 0.001)
        let shown = PhotoEditCropZoom.cropRect(tiny, in: frame)
        XCTAssertEqual(shown.midX, phone.width / 2, accuracy: 0.01, "still centred at the limit")
    }

    func testDegenerateSizesDoNotCrash() {
        XCTAssertEqual(PhotoEditCropZoom.frame(photo: .zero, crop: .full, canvas: phone), CGRect(origin: .zero, size: phone))
        XCTAssertEqual(PhotoEditCropZoom.frame(photo: CGSize(width: 10, height: 10), crop: .full, canvas: .zero), .zero)
        let zeroCrop = PhotoEditCropZoom.frame(photo: CGSize(width: 10, height: 10), crop: PhotoEditRect(x: 0, y: 0, width: 0, height: 0), canvas: phone)
        XCTAssertTrue(zeroCrop.width.isFinite && zeroCrop.height.isFinite)
    }

    func testCanvasWaitsAMomentAndRespectsReduceMotion() throws {
        XCTAssertEqual(PhotoEditCropZoom.delay, 0.5, accuracy: 0.001)
        let app = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("CameraTransfer", isDirectory: true)
        let canvas = try String(contentsOf: app.appendingPathComponent("UI/Editor/Photo/PhotoEditorCanvas.swift"), encoding: .utf8)
        XCTAssertTrue(canvas.contains("if reduceMotion {\n                cropHold = nil"), "with Reduce Motion the zoom jumps, without animation")
    }
}
