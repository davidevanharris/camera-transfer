import XCTest
import AVFoundation
import Photos
@testable import CameraTransfer

/// Video editor, Story and small-screen fixes from the December stability round.
final class VideoStoryFixesTests: XCTestCase {

    // MARK: Export never waits forever

    func testExportWaitEndsWhenThePumpsFinish() async {
        let pumps = EditorExporter.PumpCount()
        pumps.enter()
        pumps.enter()
        XCTAssertFalse(pumps.isDone)
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.05) { pumps.leave(); pumps.leave() }
        let finished = await EditorExporter.waitForPumps(poll: .milliseconds(10), grace: .seconds(5),
                                                         done: { pumps.isDone }, shouldStop: { false })
        XCTAssertTrue(finished)
    }

    func testExportWaitGivesUpWhenTheWriterFailsAndThePumpsNeverReturn() async {
        // A failed writer stops calling the ready block, so the pump never leaves.
        let pumps = EditorExporter.PumpCount()
        pumps.enter()
        let started = ContinuousClock.now
        let finished = await EditorExporter.waitForPumps(poll: .milliseconds(10), grace: .milliseconds(100),
                                                         done: { pumps.isDone }, shouldStop: { true })
        XCTAssertFalse(finished)
        XCTAssertLessThan(ContinuousClock.now - started, .seconds(3))
    }

    func testExportWaitLetsARunningPumpLeaveAfterStop() async {
        let pumps = EditorExporter.PumpCount()
        pumps.enter()
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.05) { pumps.leave() }
        let finished = await EditorExporter.waitForPumps(poll: .milliseconds(10), grace: .seconds(5),
                                                         done: { pumps.isDone }, shouldStop: { true })
        XCTAssertTrue(finished)
    }

    func testExportWaitDoesNotSpinWhenTheTaskIsCancelled() async {
        let pumps = EditorExporter.PumpCount()
        pumps.enter()
        let task = Task {
            var polls = 0
            let finished = await EditorExporter.waitForPumps(poll: .milliseconds(20), grace: .milliseconds(200),
                                                             done: { pumps.isDone }, shouldStop: { polls += 1; return Task.isCancelled })
            return (finished, polls)
        }
        task.cancel()
        let (finished, polls) = await task.value
        XCTAssertFalse(finished)
        XCTAssertLessThan(polls, 40, "the wait sleeps between polls even when cancelled")
    }

    // MARK: Play Backwards stops when the writer fails

    func testBackwardsCopyStopsWaitingForAWriterThatEnded() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("reverse-check-\(UUID().uuidString).mov")
        defer { try? FileManager.default.removeItem(at: url) }
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 64, AVVideoHeightKey: 48
        ])
        writer.add(input)
        XCTAssertTrue(writer.startWriting())
        XCTAssertNoThrow(try EditorReversed.checkWriter(writer), "a writing writer is waited for")
        writer.cancelWriting()
        XCTAssertThrowsError(try EditorReversed.checkWriter(writer))
    }

    // MARK: Story: a failed save keeps the earlier saved file

    func testAFailedStorySaveRemovesOnlyItsOwnFolder() throws {
        let first = try StoryExporter.makeFolder()
        let saved = first.appendingPathComponent("Story Edit.mov")
        try Data([1, 2, 3]).write(to: saved)
        let second = try StoryExporter.makeFolder()
        try Data([4]).write(to: second.appendingPathComponent("Story Edit 2.mov"))
        defer { StoryExporter.removeFolder(first) }

        StoryExporter.removeFolder(second)
        StoryExporter.removeFolder(nil)

        XCTAssertFalse(FileManager.default.fileExists(atPath: second.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: saved.path), "the file Share uses is still there")
    }

    // MARK: Renaming the open project from Projects… sticks

    @MainActor
    func testRenamingTheOpenProjectFromProjectsIsSavedAndNotUndoneOnClose() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("rename-open-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = EditorProjectStore(root: root)
        let project = EditorProject(title: "Old Name")
        try store.save(project)
        let model = VideoEditorModel(project: project, store: store)

        model.renameAndSave("New Name")
        XCTAssertEqual(try store.load(project.id).title, "New Name", "the list shows the new name at once")
        model.close()
        XCTAssertEqual(try store.load(project.id).title, "New Name", "closing the editor does not write the old title back")
    }

    // MARK: Story: a transcript with holes is not cached

    func testFailedChunksAreCountedButSilenceIsNot() {
        let noSpeech = NSError(domain: "kAFAssistantErrorDomain", code: 1110)
        let recogniserBusy = NSError(domain: "kAFAssistantErrorDomain", code: 1101)
        XCTAssertEqual(StoryClassicEngine.failedChunkCount([]), 0)
        XCTAssertEqual(StoryClassicEngine.failedChunkCount([noSpeech]), 0, "a quiet chunk is not a hole")
        XCTAssertEqual(StoryClassicEngine.failedChunkCount([noSpeech, recogniserBusy]), 1)
        XCTAssertEqual(StoryClassicEngine.failedChunkCount([recogniserBusy, CancellationError()]), 1)
    }

    // MARK: Story: the iOS 26 transcriber never queues the whole track

    func testBacklogCountsWhatTheConsumerHasTaken() async {
        let backlog = StoryAudioBacklog()
        let (base, input) = AsyncStream.makeStream(of: Int.self, bufferingPolicy: .unbounded)
        let sequence = StoryCountingSequence(base: base, backlog: backlog)
        for value in 1...3 {
            backlog.queued(seconds: 50)
            input.yield(value)
        }
        XCTAssertEqual(backlog.queuedSeconds, 150, accuracy: 0.001)
        var iterator = sequence.makeAsyncIterator()
        let first = await iterator.next()
        XCTAssertEqual(first, 1, "elements pass through unchanged")
        XCTAssertEqual(backlog.queuedSeconds, 100, accuracy: 0.001)
        input.finish()
        _ = await iterator.next()
        _ = await iterator.next()
        let end = await iterator.next()
        XCTAssertNil(end)
        XCTAssertEqual(backlog.queuedSeconds, 0, accuracy: 0.001)
    }

    func testReaderWaitsForRoomAndGoesOnWhenTheAnalyzerTakesAudio() async throws {
        let backlog = StoryAudioBacklog()
        try await backlog.waitForRoom(limit: 120, poll: 1_000_000, stallAfter: 5)   // empty: no wait
        backlog.queued(seconds: 100)
        backlog.queued(seconds: 100)
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.05) { backlog.tookOne() }
        try await backlog.waitForRoom(limit: 120, poll: 5_000_000, stallAfter: 1_000)
        XCTAssertLessThanOrEqual(backlog.queuedSeconds, 120)
    }

    func testReaderStopsWaitingWhenTheAnalyzerStopsTakingAudio() async {
        let backlog = StoryAudioBacklog()
        backlog.queued(seconds: 500)
        do {
            try await backlog.waitForRoom(limit: 120, poll: 1_000_000, stallAfter: 5)
            XCTFail("a stalled analyzer ends the wait")
        } catch {
            XCTAssertTrue(error is StorySpeechError)
        }
    }

    // MARK: DJI Bluetooth: an overwritten waiter is resumed

    func testASecondWaiterForTheSameCharacteristicFailsTheFirst() {
        var waiters: [String: Int] = [:]
        var failed: [Int] = []
        DJIWaiterSlot.store(1, for: "FFF5", in: &waiters) { failed.append($0) }
        XCTAssertEqual(failed, [], "nothing to fail the first time")
        DJIWaiterSlot.store(2, for: "FFF4", in: &waiters) { failed.append($0) }
        DJIWaiterSlot.store(3, for: "FFF5", in: &waiters) { failed.append($0) }
        XCTAssertEqual(failed, [1], "the earlier FFF5 waiter is resumed with an error")
        XCTAssertEqual(waiters, ["FFF5": 3, "FFF4": 2])
    }

    // MARK: Group composite: Save decodes at most about 24 MP per frame

    func testGroupCompositeSaveDecodeIsCapped() {
        XCTAssertEqual(GroupCompositeMath.saveDecodeEdge(pixelEdge: 4032), 4032, "12 MP frames keep their size")
        XCTAssertEqual(GroupCompositeMath.saveDecodeEdge(pixelEdge: 9504), 6048, "61 MP frames are capped")
        XCTAssertEqual(GroupCompositeMath.saveDecodeEdge(pixelEdge: 0), 6048, "unknown size: the cap, not 12 000")
    }

    // MARK: Video editor: preview photos decode at the preview's size

    func testPreviewPhotosDecodeAtThePreviewSizeAndExportIsUnchanged() {
        let preview = EditorCompositionBuilder.previewSize(for: CGSize(width: 3840, height: 2160))
        XCTAssertEqual(EditorCompositionBuilder.stillPixelSize(renderSize: preview, preview: true), max(preview.width, preview.height))
        XCTAssertEqual(EditorCompositionBuilder.stillPixelSize(renderSize: CGSize(width: 1920, height: 1080), preview: false), 3072,
                       "export keeps its 1.6× headroom")
        XCTAssertEqual(EditorCompositionBuilder.stillPixelSize(renderSize: CGSize(width: 3840, height: 2160), preview: false), 4096,
                       "export cap unchanged")
    }

    // MARK: Video export: a video Photos refused is kept for Files and Share

    func testAVideoPhotosRefusedIsOfferedForFilesAndShare() {
        let url = URL(fileURLWithPath: "/tmp/Edit.mov")
        let state = VideoEditorModel.stateAfterPhotosRefused(EditorExportError.photos("Photos access is off."), url: url)
        guard case .done(let kept, let line, let destination)? = state else { return XCTFail("kept as done") }
        XCTAssertEqual(kept, url)
        XCTAssertEqual(destination, .files, "Choose Where to Save… is offered")
        XCTAssertTrue(line.contains("not added to Photos"), line)
        XCTAssertNil(VideoEditorModel.stateAfterPhotosRefused(EditorExportError.failed("x"), url: url), "other failures are unchanged")
        XCTAssertNil(VideoEditorModel.stateAfterPhotosRefused(CancellationError(), url: url))
    }

    // MARK: Search Videos: Transcribe the Other N says when speech access is off

    func testTranscribeOthersStopsAndSaysWhenSpeechAccessIsOff() {
        let message = StorySearchModel.stopMessage(for: StorySpeechError.notAuthorized)
        XCTAssertEqual(message, StorySpeechError.notAuthorized.localizedDescription)
        XCTAssertTrue(message?.contains("Settings") == true, "says where to turn it on")
        XCTAssertNil(StorySearchModel.stopMessage(for: StorySpeechError.failed("one video")), "one video's trouble does not stop the rest")
        XCTAssertNil(StorySearchModel.stopMessage(for: CancellationError()))
    }

    // MARK: Video editor: a Photos request that ends on a degraded picture still answers

    func testPhotosImageRepliesAlwaysEndTheWait() {
        XCTAssertEqual(EditorPhotosImageReply(hasImage: true, info: [PHImageResultIsDegradedKey: true]), .wait)
        XCTAssertEqual(EditorPhotosImageReply(hasImage: true, info: [PHImageResultIsDegradedKey: false]), .image)
        XCTAssertEqual(EditorPhotosImageReply(hasImage: true, info: nil), .image)
        XCTAssertEqual(EditorPhotosImageReply(hasImage: true, info: [PHImageResultIsDegradedKey: true, PHImageCancelledKey: true]), .failed,
                       "cancelled after a degraded picture: no final one follows")
        XCTAssertEqual(EditorPhotosImageReply(hasImage: false, info: [PHImageResultIsDegradedKey: true,
                                                                     PHImageErrorKey: NSError(domain: "test", code: 1)]), .failed)
        XCTAssertEqual(EditorPhotosImageReply(hasImage: false, info: [PHImageResultIsInCloudKey: true]), .notOnDevice)
        XCTAssertEqual(EditorPhotosImageReply(hasImage: false, info: nil), .failed)
    }
}
