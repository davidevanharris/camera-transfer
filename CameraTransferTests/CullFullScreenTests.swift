import XCTest
import CoreGraphics
@testable import CameraTransfer

/// Full-screen viewer: panes, moving inside the group, keys and linked zoom between images of different sizes.
final class CullFullScreenTests: XCTestCase {
    private let frames = (1...5).map { CullContentID(rawValue: "sample-\($0)") }

    private func assertRect(_ a: CGRect, _ b: CGRect, accuracy: CGFloat = 1e-6, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(a.minX, b.minX, accuracy: accuracy, file: file, line: line)
        XCTAssertEqual(a.minY, b.minY, accuracy: accuracy, file: file, line: line)
        XCTAssertEqual(a.width, b.width, accuracy: accuracy, file: file, line: line)
        XCTAssertEqual(a.height, b.height, accuracy: accuracy, file: file, line: line)
    }

    // MARK: Moving inside the group

    func testSingleStepsStayInsideTheGroup() {
        var panes = CullFullScreenPanes(single: frames[0])
        XCTAssertFalse(panes.step(-1, frames: frames), "no wrap to the previous burst")
        XCTAssertEqual(panes.activeID, frames[0])
        XCTAssertTrue(panes.step(1, frames: frames))
        XCTAssertEqual(panes.activeID, frames[1])
        XCTAssertTrue(panes.step(3, frames: frames))
        XCTAssertEqual(panes.activeID, frames[4])
        XCTAssertFalse(panes.step(1, frames: frames), "stops at the last frame")
        XCTAssertEqual(panes.activeID, frames[4])
        XCTAssertFalse(panes.step(-10, frames: frames), "a step past the start changes nothing")
        XCTAssertEqual(panes.activeID, frames[4])
        XCTAssertEqual(panes.neighbour(-1, frames: frames), frames[3])
        XCTAssertNil(panes.neighbour(1, frames: frames))
    }

    func testStepFromAFrameNoLongerInTheGroupDoesNothing() {
        var panes = CullFullScreenPanes(single: CullContentID(rawValue: "elsewhere"))
        XCTAssertFalse(panes.step(1, frames: frames))
        XCTAssertEqual(panes.activeID.rawValue, "elsewhere")
    }

    // MARK: Panes

    func testCompareStartsWithThePickPinnedAndTheOtherPaneActive() {
        let panes = CullFullScreenPanes(pinned: frames[2], other: frames[0], frames: frames)
        XCTAssertTrue(panes.isComparing)
        XCTAssertEqual(panes.ids, [frames[2], frames[0]])
        XCTAssertEqual(panes.active, 1)
        XCTAssertEqual(panes.otherID, frames[2])
    }

    func testCompareWithoutAChoiceUsesTheNextFrameOrThePreviousAtTheEnd() {
        XCTAssertEqual(CullFullScreenPanes(pinned: frames[1], other: nil, frames: frames).ids, [frames[1], frames[2]])
        XCTAssertEqual(CullFullScreenPanes(pinned: frames[4], other: nil, frames: frames).ids, [frames[4], frames[3]])
        // The same frame or one outside the group is not a valid second pane.
        XCTAssertEqual(CullFullScreenPanes(pinned: frames[1], other: frames[1], frames: frames).ids, [frames[1], frames[2]])
        XCTAssertEqual(CullFullScreenPanes(pinned: frames[1], other: CullContentID(rawValue: "x"), frames: frames).ids, [frames[1], frames[2]])
        // A one-frame group stays single.
        XCTAssertFalse(CullFullScreenPanes(pinned: frames[0], other: nil, frames: [frames[0]]).isComparing)
    }

    func testStepInCompareMovesOnlyTheActivePaneAndSkipsTheOther() {
        var panes = CullFullScreenPanes(pinned: frames[2], other: frames[1], frames: frames)
        XCTAssertTrue(panes.step(1, frames: frames))
        XCTAssertEqual(panes.ids, [frames[2], frames[3]], "skips frame 3, shown in the pinned pane")
        XCTAssertTrue(panes.step(1, frames: frames))
        XCTAssertEqual(panes.ids, [frames[2], frames[4]])
        XCTAssertFalse(panes.step(1, frames: frames))
        XCTAssertEqual(panes.ids, [frames[2], frames[4]])
        // Steer the pinned pane instead.
        panes.activate(0)
        XCTAssertEqual(panes.activeID, frames[2])
        XCTAssertTrue(panes.step(-2, frames: frames))
        XCTAssertEqual(panes.ids, [frames[0], frames[4]])
        XCTAssertFalse(panes.step(-1, frames: frames))
    }

    func testStepThatCanOnlyLandOnTheOtherPaneFails() {
        let two = Array(frames.prefix(2))
        var panes = CullFullScreenPanes(pinned: two[0], other: two[1], frames: two)
        XCTAssertFalse(panes.step(-1, frames: two))
        XCTAssertFalse(panes.step(1, frames: two))
        XCTAssertEqual(panes.ids, two)
    }

    func testActivateSwitchAndShow() {
        var panes = CullFullScreenPanes(pinned: frames[0], other: frames[3], frames: frames)
        panes.activate(5)
        XCTAssertEqual(panes.active, 1, "an invalid pane is ignored")
        panes.switchPane()
        XCTAssertEqual(panes.active, 0)
        panes.show(frames[1])
        XCTAssertEqual(panes.ids, [frames[1], frames[3]])
        // Showing the frame of the other pane swaps the two (never the same frame twice).
        panes.show(frames[3])
        XCTAssertEqual(panes.ids, [frames[3], frames[1]])
        XCTAssertEqual(panes.activeID, frames[3])

        var single = CullFullScreenPanes(single: frames[0])
        single.switchPane()
        XCTAssertEqual(single.active, 0)
        single.show(frames[2])
        XCTAssertEqual(single.ids, [frames[2]])
    }

    func testCompareOffKeepsTheActiveFrame() {
        var panes = CullFullScreenPanes(pinned: frames[0], other: frames[3], frames: frames)
        panes.setCompare(false, frames: frames)
        XCTAssertEqual(panes.ids, [frames[3]])
        XCTAssertEqual(panes.active, 0)
        panes.setCompare(true, frames: frames)
        XCTAssertEqual(panes.ids, [frames[3], frames[4]], "the frame you were on is pinned")
        XCTAssertEqual(panes.active, 1)
    }

    func testReconcileAfterRegrouping() {
        var panes = CullFullScreenPanes(pinned: frames[0], other: frames[3], frames: frames)
        let smaller = [frames[0], frames[1], frames[2]]
        XCTAssertTrue(panes.reconcile(frames: smaller))
        XCTAssertEqual(panes.ids.count, 2)
        XCTAssertEqual(panes.ids[0], frames[0])
        XCTAssertTrue(smaller.contains(panes.ids[1]))
        XCTAssertNotEqual(panes.ids[1], frames[0])
        XCTAssertTrue(panes.reconcile(frames: [frames[0]]))
        XCTAssertEqual(panes.ids, [frames[0]], "one frame left: single")
        XCTAssertEqual(panes.active, 0)
        XCTAssertFalse(panes.reconcile(frames: []))
    }

    func testPositionText() {
        XCTAssertEqual(CullFullScreenPanes.position(of: frames[2], in: frames), "3 of 5")
        XCTAssertNil(CullFullScreenPanes.position(of: CullContentID(rawValue: "x"), in: frames))
    }

    func testLayout() {
        XCTAssertFalse(CullFullScreenLayout.sideBySide(width: 390, height: 844, regularWidth: false), "iPhone portrait: stacked")
        XCTAssertTrue(CullFullScreenLayout.sideBySide(width: 844, height: 390, regularWidth: false), "iPhone landscape")
        XCTAssertTrue(CullFullScreenLayout.sideBySide(width: 834, height: 1194, regularWidth: true), "iPad portrait")
    }

    // MARK: Keys

    func testKeys() {
        XCTAssertEqual(CullFullScreenCommand.command(for: .escape), .close)
        XCTAssertEqual(CullFullScreenCommand.command(for: .left), .step(-1))
        XCTAssertEqual(CullFullScreenCommand.command(for: .right), .step(1))
        // Arrows never leave the group: no burst navigation.
        XCTAssertNil(CullFullScreenCommand.command(for: .up))
        XCTAssertNil(CullFullScreenCommand.command(for: .down))
        XCTAssertNil(CullFullScreenCommand.command(for: .left, modifiers: .command))
        XCTAssertNil(CullFullScreenCommand.command(for: .right, modifiers: .command))
        XCTAssertNil(CullFullScreenCommand.command(for: .returnKey))
        XCTAssertEqual(CullFullScreenCommand.command(for: .tab), .switchPane)
        // The review's key map for decisions.
        XCTAssertEqual(CullFullScreenCommand.command(for: .character("k")), .action(.keep))
        XCTAssertEqual(CullFullScreenCommand.command(for: .character("p")), .action(.keep))
        XCTAssertEqual(CullFullScreenCommand.command(for: .character("x")), .action(.reject))
        XCTAssertEqual(CullFullScreenCommand.command(for: .character("u")), .action(.clear))
        XCTAssertEqual(CullFullScreenCommand.command(for: .character(".")), .action(.favorite))
        XCTAssertEqual(CullFullScreenCommand.command(for: .character("z"), modifiers: .command), .action(.undo))
        XCTAssertEqual(CullFullScreenCommand.command(for: .space), .action(.toggleZoom))
        XCTAssertEqual(CullFullScreenCommand.command(for: .character("c")), .toggleCompare)
        // Whole-burst actions are not available here.
        XCTAssertNil(CullFullScreenCommand.command(for: .character("x"), modifiers: .shift))
        XCTAssertEqual(CullFullScreenCommand.command(for: .character("f")), .focusCheck)
        XCTAssertEqual(CullFullScreenCommand.command(for: .character("l")), .linkedZoom)
    }

    // MARK: Linked zoom

    func testLinkedScaleIsUnchangedForTheSameSize() {
        let image = CGSize(width: 6000, height: 4000)
        let viewport = CGSize(width: 400, height: 600)
        XCTAssertEqual(ZoomMath.linkedScale(0.5, sourceImage: image, sourceViewport: viewport, targetImage: image, targetViewport: viewport),
                       0.5, accuracy: 1e-9)
    }

    func testLinkedZoomShowsTheSameRegionOnImagesOfDifferentSizes() {
        // The same photo decoded at full size and as a smaller preview, in equal panes.
        let large = CGSize(width: 5000, height: 3333)
        let small = CGSize(width: 1600, height: 1066.56)
        let viewport = CGSize(width: 420, height: 380)
        let centre = CGPoint(x: 0.3, y: 0.6)
        let sourceScale: CGFloat = 0.5
        let target = ZoomMath.linkedScale(sourceScale, sourceImage: large, sourceViewport: viewport, targetImage: small, targetViewport: viewport)
        XCTAssertEqual(target, sourceScale * 5000 / 1600, accuracy: 1e-6)
        let a = ZoomMath.visibleRegion(centre: centre, scale: sourceScale, image: large, viewport: viewport)
        let b = ZoomMath.visibleRegion(centre: centre, scale: target, image: small, viewport: viewport)
        assertRect(a, b, accuracy: 1e-4)
        XCTAssertLessThan(a.width, 1, "zoomed in")
    }

    func testLinkedZoomWithDifferentAspectRatiosMatchesTheFittedSide() {
        // 4:3 and 3:2 frames in a 4:3 pane: both fit by width, so the same horizontal extent is shown.
        let fourThree = CGSize(width: 4000, height: 3000)
        let threeTwo = CGSize(width: 3000, height: 2000)
        let viewport = CGSize(width: 400, height: 300)
        let target = ZoomMath.linkedScale(1, sourceImage: fourThree, sourceViewport: viewport, targetImage: threeTwo, targetViewport: viewport)
        XCTAssertEqual(target, 1 / 0.1 * (400.0 / 3000.0), accuracy: 1e-9)
        let a = ZoomMath.visibleRegion(centre: CGPoint(x: 0.5, y: 0.5), scale: 1, image: fourThree, viewport: viewport)
        let b = ZoomMath.visibleRegion(centre: CGPoint(x: 0.5, y: 0.5), scale: target, image: threeTwo, viewport: viewport)
        XCTAssertEqual(a.width, b.width, accuracy: 1e-9)
        XCTAssertEqual(a.midX, b.midX, accuracy: 1e-9)
        XCTAssertEqual(a.midY, b.midY, accuracy: 1e-9)
    }

    func testLinkedFitStaysFit() {
        let a = CGSize(width: 6000, height: 4000)
        let b = CGSize(width: 1200, height: 800)
        let viewport = CGSize(width: 390, height: 420)
        let fitA = ZoomMath.fitScale(image: a, viewport: viewport)
        let fitB = ZoomMath.fitScale(image: b, viewport: viewport)
        XCTAssertEqual(ZoomMath.linkedScale(fitA, sourceImage: a, sourceViewport: viewport, targetImage: b, targetViewport: viewport),
                       fitB, accuracy: 1e-9)
    }

    func testPaneScale() {
        let reference = CGSize(width: 4000, height: 3000)
        let image = CGSize(width: 2000, height: 1500)
        let viewport = CGSize(width: 400, height: 300)
        XCTAssertNil(ZoomMath.paneScale(shared: nil, reference: reference, image: image, viewport: viewport), "fit stays fit")
        XCTAssertEqual(ZoomMath.paneScale(shared: 1, reference: nil, image: image, viewport: viewport), 1, "no reference: as is")
        XCTAssertEqual(ZoomMath.paneScale(shared: 1, reference: reference, image: nil, viewport: viewport), 1, "image not loaded: as is")
        XCTAssertEqual(ZoomMath.paneScale(shared: 1, reference: reference, image: reference, viewport: viewport) ?? 0, 1, accuracy: 1e-9)
        XCTAssertEqual(ZoomMath.paneScale(shared: 1, reference: reference, image: image, viewport: viewport) ?? 0, 2, accuracy: 1e-9)
    }

    func testVisibleRegionAtFitIsTheWholeImage() {
        let image = CGSize(width: 4000, height: 3000)
        let viewport = CGSize(width: 400, height: 300)
        assertRect(ZoomMath.visibleRegion(centre: CGPoint(x: 0.2, y: 0.9), scale: 0.1, image: image, viewport: viewport),
                   CGRect(x: 0, y: 0, width: 1, height: 1))
    }
}
