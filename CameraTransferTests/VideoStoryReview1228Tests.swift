import XCTest
import CoreImage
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

/// video-story-06: the file an export left is kept after its sheet closes.
@MainActor
final class EditorExportKeepsFileTests: XCTestCase {
    func testClosingTheExportSheetKeepsTheFilePhotosRefusedForTheNextExport() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("export-keep-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let model = VideoEditorModel(project: EditorProject(title: "Keep"), store: EditorProjectStore(root: root))
        defer { model.close() }
        let url = root.appendingPathComponent("Exports/A/Keep.mov")
        let refused = try XCTUnwrap(VideoEditorModel.stateAfterPhotosRefused(EditorExportError.photos("Photos access is off."), url: url))
        model.exportFinished(refused)
        model.resetExport()  // Close, or Export Again
        XCTAssertEqual(model.exportState, .idle)
        XCTAssertEqual(model.lastExportFile, url, "the next export must not remove the only copy of the video")
    }
}

/// video-story-03: an export iOS ended is not reported as stopped by the person.
final class EditorExportStoppedBySystemTests: XCTestCase {
    func testAnExportIOSEndedSaysSoAndNotThatThePersonStoppedIt() {
        guard case .failed(let line) = VideoEditorModel.stateAfterStop(bySystem: true) else { return XCTFail("a failed state") }
        XCTAssertTrue(line.hasPrefix("iOS stopped the export"), line)
        XCTAssertNotEqual(line, EditorExportError.cancelled.localizedDescription)
        XCTAssertEqual(VideoEditorModel.stateAfterStop(bySystem: false), .failed("Stopped. Nothing was saved."))
    }
}

/// video-story-02: Square and back keeps the resolution.
final class EditorProjectShapeRoundTripTests: XCTestCase {
    private func settings(_ size: CGSize) -> EditorProjectSettings {
        var settings = EditorProjectSettings()
        settings.renderWidth = Int(size.width)
        settings.renderHeight = Int(size.height)
        return settings
    }

    func testSquareAndBackKeepsTheResolution() {
        let square = EditorProjectShape.square.size(from: settings(CGSize(width: 1920, height: 1080)))
        XCTAssertEqual(square, CGSize(width: 1080, height: 1080))
        XCTAssertEqual(EditorProjectShape.landscape.size(from: settings(square)), CGSize(width: 1920, height: 1080))
        XCTAssertEqual(EditorProjectShape.portrait.size(from: settings(square)), CGSize(width: 1080, height: 1920))
        XCTAssertEqual(EditorProjectShape.square.size(from: settings(square)), square, "square to square changes nothing")
        let uhd = EditorProjectShape.square.size(from: settings(CGSize(width: 3840, height: 2160)))
        XCTAssertEqual(EditorProjectShape.landscape.size(from: settings(uhd)), CGSize(width: 3840, height: 2160))
        XCTAssertEqual(EditorProjectShape.landscape.size(from: settings(CGSize(width: 1080, height: 1920))), CGSize(width: 1920, height: 1080))
    }
}

/// video-story-07: Command-S says "Saved." only after a save that worked.
@MainActor
final class EditorSaveNowTests: XCTestCase {
    func testSaveSaysSavedOnlyWhenTheSaveWorked() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("save-now-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = EditorProjectStore(root: root)
        let model = VideoEditorModel(project: EditorProject(title: "Saving"), store: store)
        defer { model.close() }
        // Something in the way of the project's folder: the save fails (as on a full disk).
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try Data().write(to: store.folder(model.project.id))
        model.rename("Changed")
        model.saveNow()
        XCTAssertEqual(model.toast?.isError, true, "a failed save is not reported as saved: \(model.toast?.message ?? "")")
        try FileManager.default.removeItem(at: store.folder(model.project.id))
        model.saveNow()
        XCTAssertEqual(model.toast?.isError, false)
        XCTAssertEqual(try store.load(model.project.id).title, "Changed")
    }
}

/// video-story-11: one part that could not be recognised keeps the other captions; a stop ends the job.
final class EditorCaptionPartsTests: XCTestCase {
    func testOnePartsErrorIsNotAStopButACancelIs() async {
        XCTAssertNoThrow(try EditorCaptioner.rethrowIfStopped(EditorCaptionError.failed("busy")), "the next part is tried")
        XCTAssertThrowsError(try EditorCaptioner.rethrowIfStopped(CancellationError()))
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            do {
                try EditorCaptioner.rethrowIfStopped(EditorCaptionError.failed("cancelled by the recogniser"))
                return false
            } catch {
                return error is CancellationError
            }
        }
        let stopped = await task.value
        XCTAssertTrue(stopped, "the recogniser's own error after Cancel ends the job")
    }

    func testTheResultSaysHowManyPartsHaveNoCaptions() {
        XCTAssertEqual(EditorCaptioner.madeLine(count: 0, failedParts: 0), "No speech was recognized.")
        XCTAssertEqual(EditorCaptioner.madeLine(count: 12, failedParts: 0), "Made 12 captions on this device. Check and edit them in Captions.")
        XCTAssertEqual(EditorCaptioner.madeLine(count: 12, failedParts: 2),
                       "Made 12 captions on this device. 2 parts couldn\u{2019}t be recognized and have no captions. Check and edit them in Captions.")
        XCTAssertEqual(EditorCaptioner.madeLine(count: 1, failedParts: 1),
                       "Made 1 caption on this device. 1 part couldn\u{2019}t be recognized and has no captions. Check and edit them in Captions.")
    }
}

/// video-story-08: Search's transcription ending never lets the screen lock while Story's still runs.
@MainActor
final class StoryKeepAwakeOwnersTests: XCTestCase {
    func testClosingSearchKeepsTheScreenOnWhileStoryTranscribes() {
        let original = KeepAwake.apply
        let reports = KeepAwake.reportsActivity
        KeepAwake.apply = { _ in }
        KeepAwake.reportsActivity = false
        defer {
            for reason in KeepAwake.Reason.allCases { KeepAwake.end(reason) }
            KeepAwake.apply = original
            KeepAwake.reportsActivity = reports
        }
        for reason in KeepAwake.Reason.allCases { KeepAwake.end(reason) }
        KeepAwake.begin(.storyEdit, owner: "story-transcribe")
        KeepAwake.begin(.storyEdit, owner: "story-search")
        KeepAwake.end(.storyEdit, owner: "story-search")
        XCTAssertTrue(KeepAwake.active.contains(.storyEdit), "Story's transcription still holds the screen on")
        KeepAwake.end(.storyEdit, owner: "story-transcribe")
        XCTAssertFalse(KeepAwake.isKeepingAwake)
    }
}

/// video-story-16: a photo whose file is gone is counted (the export says so), and a rewrite never removes it first.
final class EditorMissingStillTests: XCTestCase {
    func testAStillWhoseFileIsGoneIsCounted() {
        let renderer = EditorFrameRenderer()
        let gone = FileManager.default.temporaryDirectory.appendingPathComponent("gone-\(UUID().uuidString).jpg")
        let ref = EditorMediaRef.file(gone.path)
        renderer.setStill(file: EditorStillFiles.File(url: gone, owned: false), for: ref)
        XCTAssertEqual(renderer.missingStillCount, 0)
        XCTAssertNil(renderer.still(ref))
        XCTAssertNil(renderer.still(ref))
        XCTAssertEqual(renderer.missingStillCount, 1, "one photo, counted once")
    }

    func testWritingAStillOverAnExistingOneReplacesIt() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("stills-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let image = try XCTUnwrap(CIContext().createCGImage(VideoEditorTestMedia.solid(1, 0, 0, size: CGSize(width: 8, height: 8)),
                                                            from: CGRect(x: 0, y: 0, width: 8, height: 8)))
        let first = try EditorStillFiles.write(image, named: "same", in: folder)
        let second = try EditorStillFiles.write(image, named: "same", in: folder)
        XCTAssertEqual(first, second)
        XCTAssertTrue(FileManager.default.fileExists(atPath: second.path))
        let left = try FileManager.default.contentsOfDirectory(atPath: folder.path)
        XCTAssertEqual(left, [second.lastPathComponent], "no temporary file is left: \(left)")
    }
}

/// video-story-05: when Photos didn't keep the Story video, the sheet does not say nothing was saved.
final class StorySaveFailedWordingTests: XCTestCase {
    func testAVideoPhotosDidNotKeepIsOfferedNotCalledUnsaved() {
        let made = StorySaveFailedWording.line(fileMade: true, versions: 2)
        XCTAssertFalse(made.contains("Nothing was saved"), made)
        XCTAssertTrue(made.contains("Share it or save it to Files"), made)
        XCTAssertEqual(StorySaveFailedWording.line(fileMade: false, versions: 1),
                       "Nothing was saved and nothing was changed. Your edit and its version is still here.")
    }
}

/// video-story-04: the save progress no longer promises editing or leaving, which the sheet does not allow.
final class StorySavingWordingTests: XCTestCase {
    func testTheSaveProgressSaysToKeepTheAppOpen() {
        XCTAssertFalse(StorySaveWording.whileSaving.contains("keep editing"))
        XCTAssertTrue(StorySaveWording.whileSaving.hasPrefix("Keep the app open until this is done."))
    }
}

/// video-story-18: a model error is not described as a failed check.
final class StoryPlanNoteTests: XCTestCase {
    func testAModelErrorIsNotCalledAFailedCheck() {
        XCTAssertFalse(StoryPlanNote.modelFailed.contains("checks"))
        XCTAssertNotEqual(StoryPlanNote.modelFailed, StoryPlanNote.checksFailed)
    }
}
