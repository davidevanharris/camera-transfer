import XCTest
import Photos
import AVFoundation
@testable import CameraTransfer

/// Interruption matrix for the new flows, in process (qa-deep workflow only). A run is stopped in the
/// middle (the way Pause, Stop or the system ending background work stops it), then a fresh instance
/// reads what is on disk and runs again: the state must be resumable and nothing destructive half done.
/// The same flows are also ended by killing the app in tools/qa-deep/interrupt.sh (QADeepScenarios).
final class QAInterruptionTests: XCTestCase {
    override func setUp() async throws {
        try QA.requireDeep()
        // The library tools need the app's "Full library" mode as well as iOS's Full Access.
        PhotoAccess.setMode(.fullLibrary)
        executionTimeAllowance = 600
    }

    final class Holder: @unchecked Sendable {
        let lock = NSLock()
        var control: LTRunControl?
        var reports = 0
        var calls = 0
    }

    func testLibraryIndexStoppedMidwayResumesWithoutCountingTwice() async throws {
        try XCTSkipUnless(QALibrary.authorized, "Photos access")
        _ = try await QALibrary.seedIfNeeded()
        let folder = try QA.temporaryFolder("index-resume")
        defer { try? FileManager.default.removeItem(at: folder) }
        let expected = PHAsset.fetchAssets(with: LTPhotoKit.fetchOptions()).count
        let holder = Holder()
        let control = LTRunControl(report: { progress in
            holder.lock.lock()
            holder.reports += 1
            let stop = progress.done > 0 && progress.done < progress.total
            let control = holder.control
            holder.lock.unlock()
            if stop { control?.cancel() }
        })
        holder.control = control
        let firstStore = LTIndexStore(directory: folder)
        let first: String = await Task.detached { () -> String in
            do { _ = try LTIndexer.update(store: firstStore, control: control); return "finished" } catch { return "stopped: \(error)" }
        }.value
        let partial = LTIndexStore(directory: folder).manifest()
        // A new store instance (as after a relaunch) resumes.
        let resumedStore = LTIndexStore(directory: folder)
        let resumed = try await Task.detached { () throws -> LTIndexStore.Manifest in
            try LTIndexer.update(store: resumedStore, control: LTRunControl(report: { _ in }))
        }.value
        QA.emit("interrupt", "libraryIndex", [("first", first), ("partialItems", partial.total), ("partialComplete", partial.complete),
                                              ("resumedItems", resumed.total), ("expected", expected)])
        XCTAssertTrue(resumed.complete)
        XCTAssertEqual(resumed.total, expected, "the resumed index holds every item exactly once")
    }

    func testAlbumAddStoppedMidwayAddsTheRestOnceAndUndoIsExact() async throws {
        try XCTSkipUnless(QALibrary.authorized, "Photos access")
        _ = try await QALibrary.seedIfNeeded()
        let countBefore = QALibrary.count()
        let ids = Array(QALibrary.imageIDs().dropFirst(100).prefix(260))
        let title = "QA Stopped Album Add"
        let writer = LTLiveAlbumWriter()
        let holder = Holder()
        var stoppedAt = 0
        do {
            _ = try await LTAlbumAdder.add(ids, toAlbumTitled: title, writer: writer, chunkSize: 50,
                                           isCancelled: {
                                               holder.calls += 1
                                               return holder.calls > 2
                                           },
                                           progress: { done, _ in stoppedAt = done })
            XCTFail("the stopped run throws")
        } catch is CancellationError {
        }
        let afterStop = PHAssetCollection.fetchAssetCollections(with: .album, subtype: .albumRegular, options: nil)
        var partialMembers = 0
        afterStop.enumerateObjects { album, _, _ in
            if album.localizedTitle == title { partialMembers += PHAsset.fetchAssets(in: album, options: nil).count }
        }
        let rest = try await LTAlbumAdder.add(ids, toAlbumTitled: title, writer: writer, chunkSize: 50)
        XCTAssertEqual(rest.alreadyThere, partialMembers, "the second run finds what the stopped run added")
        XCTAssertEqual(rest.added + rest.alreadyThere, ids.count)
        var albums = 0
        var members: Set<String> = []
        PHAssetCollection.fetchAssetCollections(with: .album, subtype: .albumRegular, options: nil).enumerateObjects { album, _, _ in
            guard album.localizedTitle == title else { return }
            albums += 1
            PHAsset.fetchAssets(in: album, options: nil).enumerateObjects { asset, _, _ in members.insert(asset.localIdentifier) }
        }
        XCTAssertEqual(albums, 1, "one album, also after the stop")
        XCTAssertEqual(members, Set(ids))
        // The banner's Undo after the second run only holds that run's photos: the ones the stopped
        // run added stay. (The stopped run never offered Undo.)
        let removed = try await LTAlbumAdder.undo([rest], writer: writer)
        XCTAssertEqual(removed, rest.added)
        QA.emit("interrupt", "albumAdd", [("photos", ids.count), ("stoppedAfter", stoppedAt), ("inAlbumAfterStop", partialMembers),
                                          ("secondRunAdded", rest.added), ("undoRemoved", removed),
                                          ("leftInAlbumAfterUndo", partialMembers)])
        XCTAssertEqual(QALibrary.count(), countBefore, "nothing added to or deleted from the library")
    }

    func testVideoExportStoppedMidwayLeavesNoPartialFile() async throws {
        let folder = try VideoEditorTestMedia.folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let source = folder.appendingPathComponent("long.mov")
        try await VideoEditorTestMedia.video(at: source, width: 320, height: 240, fps: 30, seconds: 20) { frame in (UInt8(frame % 255), 40, 90) }
        let sourceHash = QA.sha256(try Data(contentsOf: source))
        var project = EditorProject(title: "QA stopped export")
        project.settings.renderWidth = 320
        project.settings.renderHeight = 240
        project.settings.frameRate = EditorFrameRate(30)
        project.clips = [EditorClip.video(.file(source.path), range: EditorTimeRange(start: .zero, duration: EditorTime(seconds: 20)),
                                          mediaDuration: EditorTime(seconds: 20), hasAudio: false)]
        let resolver = EditorMediaResolver(documents: folder, projectMedia: folder, allowNetwork: false)
        let built = try await EditorCompositionBuilder.build(EditorRenderPlanner.plan(project),
                                                             provider: EditorAssetProvider(resolver: resolver, useProxies: false),
                                                             preview: false, renderSize: CGSize(width: 320, height: 240))
        var settings = EditorExportSettings()
        settings.codec = .h264
        settings.includeSound = false
        let exporter = EditorExporter()
        let output = folder.appendingPathComponent("stopped.mov")
        final class Progress: @unchecked Sendable { var last = 0.0 }
        let progress = Progress()
        var outcome = "finished"
        do {
            try await exporter.export(built, settings: settings, frameRate: project.settings.frameRate, estimatedBytes: 1_000_000,
                                      to: output) { fraction in
                progress.last = fraction
                if fraction > 0.2 { exporter.cancel() }
            }
        } catch let error as EditorExportError {
            outcome = error == .cancelled ? "cancelled" : "error \(error)"
        } catch {
            outcome = "error \(error)"
        }
        let leftovers = ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).filter { $0 != "long.mov" }
        QA.emit("interrupt", "videoExport", [("outcome", outcome), ("stoppedAt", String(format: "%.2f", progress.last)),
                                             ("leftovers", leftovers.joined(separator: ","))])
        XCTAssertEqual(outcome, "cancelled")
        XCTAssertFalse(FileManager.default.fileExists(atPath: output.path), "no partial export left behind")
        XCTAssertEqual(QA.sha256(try Data(contentsOf: source)), sourceHash, "the source is unchanged")
    }

    func testStoryTranscriptTornByAKillIsReadAsMissingNotAsACrash() throws {
        let folder = try QA.temporaryFolder("transcripts")
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = StoryTranscriptStore(directory: folder)
        let words = StoryFixtures.words(["We are testing a transcript.", "It is synthetic."])
        let transcript = StoryFixtures.transcript(words, duration: 10)
        store.store(transcript, locale: "en-US")
        XCTAssertNotNil(store.transcript(video: transcript.key, locale: "en-US"))
        let files = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
        XCTAssertEqual(files.count, 1)
        guard let file = files.first else { return }
        let data = try Data(contentsOf: file)
        var torn = 0
        for cut in stride(from: 0, to: data.count, by: max(1, data.count / 40)) {
            try data.prefix(cut).write(to: file)
            if StoryTranscriptStore(directory: folder).transcript(video: transcript.key, locale: "en-US") == nil { torn += 1 }
            _ = StoryTranscriptStore(directory: folder).all()
        }
        QA.emit("interrupt", "storyTranscript", [("tornReadsAsMissing", torn)])
        XCTAssertGreaterThan(torn, 0)
    }
}
