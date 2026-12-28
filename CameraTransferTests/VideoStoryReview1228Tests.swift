import XCTest
@testable import CameraTransfer

/// Video, Story, clip finder and editor export fixes from the 1228 review.
@MainActor
final class VideoStoryReview1228Tests: XCTestCase {

    // MARK: video-story-01: clip finders and keep-awake

    func testOneClipFinderEndingDoesNotLetTheScreenLockWhileAnotherRuns() {
        var calls: [Bool] = []
        let original = KeepAwake.apply
        let reports = KeepAwake.reportsActivity
        KeepAwake.apply = { calls.append($0) }
        KeepAwake.reportsActivity = false
        defer {
            for reason in KeepAwake.Reason.allCases { KeepAwake.end(reason) }
            KeepAwake.apply = original
            KeepAwake.reportsActivity = reports
        }
        for reason in KeepAwake.Reason.allCases { KeepAwake.end(reason) }
        calls = []

        KeepAwake.begin(.clipFinder, owner: "analysis-a")
        KeepAwake.begin(.clipFinder, owner: "analysis-b")
        XCTAssertEqual(calls, [true])
        KeepAwake.end(.clipFinder, owner: "analysis-a")
        XCTAssertTrue(KeepAwake.isKeepingAwake, "the second analysis still runs")
        XCTAssertEqual(calls, [true])
        KeepAwake.end(.clipFinder, owner: "analysis-a")
        XCTAssertTrue(KeepAwake.isKeepingAwake, "ending the same owner twice changes nothing")
        KeepAwake.end(.clipFinder, owner: "analysis-b")
        XCTAssertFalse(KeepAwake.isKeepingAwake)
        XCTAssertEqual(calls, [true, false])
    }

    func testOpeningAnotherVideoStopsTheAnalysisOfTheOneBefore() async {
        let model = BestOfDayModel()
        func item(_ key: String) -> BestVideoItem {
            BestVideoItem(id: CullContentID(rawValue: "VF|\(key)"), name: key, date: nil, duration: 60, assetIdentifier: nil,
                          url: FileManager.default.temporaryDirectory.appendingPathComponent("\(key)-missing.mov"),
                          fileSize: 1, cacheKey: "review1228-\(key)-\(UUID().uuidString)")
        }
        let first = model.clipFinder(for: item("first"))
        let opening = first.start()
        _ = model.clipFinder(for: item("second"))
        await opening?.value
        XCTAssertEqual(first.phase, .idle, "the first video's analysis does not start once another video is opened")
        first.shutDown()
    }
}
