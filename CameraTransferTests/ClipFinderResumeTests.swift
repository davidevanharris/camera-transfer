import XCTest
@testable import CameraTransfer

/// rv-cullui F3: a video stopped only because another one was opened goes on when it is opened again, also
/// while that stop is still landing; the person's own Stop is kept. Synthetic item with no file (its
/// measuring fails at once, which is enough to see that it started again).
@MainActor
final class ClipFinderResumeTests: XCTestCase {
    private func makeModel() -> (ClipFinderModel, URL) {
        let folder = CullTestSupport.temporaryDirectory()
        let item = BestVideoItem(id: CullContentID(rawValue: "VF|resume"), name: "synthetic", date: nil, duration: 0,
                                 assetIdentifier: nil, url: nil, fileSize: 0, cacheKey: "synthetic-resume-\(UUID().uuidString)")
        return (ClipFinderModel(video: item, cache: ClipCache(directory: folder)), folder)
    }

    private func settle(_ model: ClipFinderModel) async {
        for _ in 0..<400 {
            switch model.phase {
            case .failed, .ready, .stopped: return
            default: try? await Task.sleep(nanoseconds: 5_000_000)
            }
        }
    }

    func testOpenedAgainWhileItsStopLandsItGoesOn() async {
        let (model, folder) = makeModel()
        defer { try? FileManager.default.removeItem(at: folder) }
        model.start()
        model.stopForOther()  // another video was opened
        XCTAssertTrue(model.stoppedForOther)
        model.resumeIfStoppedForOther()  // this one opened again before the stop landed
        await settle(model)
        XCTAssertNotEqual(model.phase, .stopped, "it went on instead of staying Stopped")
        if case .failed = model.phase {} else { XCTFail("it measured again (and failed: there is no file): \(model.phase)") }
        XCTAssertFalse(model.stoppedForOther)
    }

    func testThePersonsStopIsKept() async {
        let (model, folder) = makeModel()
        defer { try? FileManager.default.removeItem(at: folder) }
        model.start()
        model.stop()
        model.resumeIfStoppedForOther()
        XCTAssertFalse(model.stoppedForOther, "the person's Stop is not undone by opening the video")
    }
}
