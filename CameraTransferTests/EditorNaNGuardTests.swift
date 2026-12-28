import XCTest
import CoreGraphics
@testable import CameraTransfer

/// Numbers from damaged media or from a view with no size never reach a conversion that stops the app
/// (`Int(NaN)`), a curve that is then saved, or a video size of zero.
final class EditorNaNGuardTests: XCTestCase {

    // MARK: Live Photo key photo: a movie with an indefinite length

    func testLivePhotoIndefiniteLengthBecomesZero() {
        let times = LivePhotoLibrary.usableTimes(duration: .nan, photoTime: nil)
        XCTAssertEqual(times.duration, 0)
        XCTAssertNil(times.photoTime)
        // What the sheet does with them: the starting point and its preview key, which used to be Int(NaN).
        let seconds = times.photoTime ?? times.duration / 2
        XCTAssertTrue(seconds.isFinite)
        XCTAssertEqual(Int(saturating: seconds * 20), 0)
    }

    func testLivePhotoInfiniteOrNegativeLengthBecomesZero() {
        XCTAssertEqual(LivePhotoLibrary.usableTimes(duration: .infinity, photoTime: 1).duration, 0)
        XCTAssertEqual(LivePhotoLibrary.usableTimes(duration: -3, photoTime: 1).duration, 0)
    }

    func testLivePhotoKeyTimeIsKeptInsideTheMovie() {
        XCTAssertEqual(LivePhotoLibrary.usableTimes(duration: 3, photoTime: 1.5).photoTime, 1.5)
        XCTAssertEqual(LivePhotoLibrary.usableTimes(duration: 3, photoTime: 7).photoTime, 3)
        XCTAssertEqual(LivePhotoLibrary.usableTimes(duration: 3, photoTime: -1).photoTime, 0)
        XCTAssertNil(LivePhotoLibrary.usableTimes(duration: 3, photoTime: .nan).photoTime)
    }

    func testSaturatingConversionOfNaNIsZero() {
        XCTAssertEqual(Int(saturating: Double.nan * 20), 0)
        XCTAssertEqual(Int(saturating: Double.infinity), Int.max)
    }

    // MARK: Tone curve: a point from a view with no size

    func testCurveDropsNaNPoints() {
        let curve = PhotoEditCurve(points: [PhotoEditCurvePoint(0, 0), PhotoEditCurvePoint(.nan, .nan),
                                            PhotoEditCurvePoint(0.5, .nan), PhotoEditCurvePoint(1, 1)])
        let normalised = curve.normalised()
        XCTAssertTrue(normalised.points.allSatisfy { $0.x.isFinite && $0.y.isFinite }, "\(normalised.points)")
        XCTAssertNoThrow(try JSONEncoder().encode(normalised), "a curve with NaN cannot be saved")
    }

    // MARK: Story: a picture smaller than 2 pixels

    func testStoryRenderSizeIsNeverZero() {
        let tiny = StoryTimeline.renderSize([CGSize(width: 1, height: 1)])
        XCTAssertGreaterThanOrEqual(tiny.width, 2)
        XCTAssertGreaterThanOrEqual(tiny.height, 2)
        let sliver = StoryTimeline.renderSize([CGSize(width: 4000, height: 1)])
        XCTAssertGreaterThanOrEqual(sliver.height, 2)
        XCTAssertGreaterThanOrEqual(sliver.width, 2)
    }
}
