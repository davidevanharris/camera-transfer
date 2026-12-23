import XCTest
@testable import CameraTransfer

/// The video editor's project model: times, coding, migration, the store, versions, the import API and undo.
final class VideoEditorModelTests: XCTestCase {
    private func t(_ seconds: Double) -> EditorTime { EditorTime(seconds: seconds) }

    private func video(_ name: String, _ start: Double, _ end: Double, media: Double = 60) -> EditorClip {
        .video(.file("/tmp/\(name).mov"), range: EditorTimeRange(start: t(start), end: t(end)), mediaDuration: t(media), name: name)
    }

    private func richProject() -> EditorProject {
        var project = EditorProject(title: "Trip")
        var a = video("a", 1, 5)
        a.speed = 2
        a.audio.fadeIn = t(0.5)
        a.audio.keyframes = [EditorVolumeKeyframe(time: t(0.5), gain: 0.4)]
        a.transform.crop = EditorRect(x: 0.1, y: 0.1, width: 0.8, height: 0.8)
        a.transform.keyframes = [EditorTransformKeyframe(time: .zero, scale: 1), EditorTransformKeyframe(time: t(2), scale: 1.2, positionX: 0.1)]
        a.color.exposure = 0.5
        a.color.look = .tealOrange
        a.transitionToNext = EditorTransition(kind: .wipeLeft, duration: t(0.5))
        var b = EditorClip.photo(.photos("ABC/L0/001"), duration: t(3), name: "photo")
        b.transform.fill = true
        let c = EditorClip.titleClip(EditorTitle(text: "The End", style: .credits), duration: t(4))
        project.clips = [a, b, c]
        project.connect(video("broll", 0, 2), at: t(1))
        project.addAudio(EditorAudioItem(role: .music, media: .projectFile("song.m4a"), sourceRange: EditorTimeRange(start: .zero, duration: t(30)),
                                         mediaDuration: t(30), anchor: .absolute(.zero), duckUnderSpeech: true), at: .zero, anchored: false)
        project.addMarker(at: t(1.5), name: "Look here", kind: .toDo)
        project.captions.segments = [EditorCaption(anchor: EditorAnchor(clipID: a.id, offset: t(0.2)), duration: t(1), text: "Hello")]
        project.analysis.speech["file:/tmp/a.mov"] = [EditorTimeRange(start: t(1), end: t(2))]
        project.origin = EditorProjectOrigin(source: "Story Edit", detail: "test")
        return project
    }

    // MARK: Time

    func testTimeIsExactForCommonFrameRates() {
        XCTAssertEqual(EditorFrameRate.fps29_97.frameDuration.ticks, 8008)
        XCTAssertEqual(EditorFrameRate.fps23_976.frameDuration.ticks, 10010)
        XCTAssertEqual(EditorFrameRate.fps59_94.frameDuration.ticks, 4004)
        XCTAssertEqual(EditorFrameRate.fps25.frameDuration.ticks, 9600)
        XCTAssertEqual(EditorFrameRate.fps60.frameDuration.ticks, 4000)
        let tenFrames = EditorTime.frames(10, at: .fps29_97)
        XCTAssertEqual(tenFrames.frameIndex(.fps29_97), 10)
        XCTAssertEqual(EditorTime(tenFrames.cmTime), tenFrames)
        XCTAssertEqual(t(1.017).flooredToFrame(.fps30), t(1))
        XCTAssertEqual(t(1.02).roundedToFrame(.fps30), EditorTime.frames(31, at: .fps30))
        XCTAssertEqual(EditorFrameRate.nearest(to: 29.98), .fps29_97)
        XCTAssertEqual(EditorFrameRate.nearest(to: 59.9), .fps59_94)
    }

    func testTimeWords() {
        XCTAssertEqual(EditorTimeText.clock(t(65.9)), "1:05")
        XCTAssertEqual(EditorTimeText.timecode(t(12) + EditorTime.frames(7, at: .fps30), rate: .fps30), "0:12 +07f")
        // A 4-second clip never reads like 4 minutes.
        XCTAssertEqual(EditorTimeText.timecode(t(4), rate: .fps30), "0:04 +00f")
        XCTAssertEqual(EditorTimeText.duration(t(4)), "4.0 s")
        XCTAssertEqual(EditorTimeText.spoken(t(65)), "1 minute 5 seconds")
        XCTAssertEqual(EditorTimeText.spoken(t(1)), "1 second")
        XCTAssertEqual(EditorTimeText.duration(t(4.5)), "4.5 s")
    }

    func testRangeMaths() {
        let a = EditorTimeRange(start: t(1), end: t(3))
        let b = EditorTimeRange(start: t(2), end: t(5))
        XCTAssertEqual(a.intersection(b), EditorTimeRange(start: t(2), end: t(3)))
        XCTAssertNil(a.intersection(EditorTimeRange(start: t(3), end: t(4))), "touching ranges do not overlap")
        XCTAssertTrue(a.contains(t(1)))
        XCTAssertFalse(a.contains(t(3)), "half-open")
        XCTAssertEqual(EditorTimeRange(start: t(2), end: t(1)).duration, .zero)
    }

    // MARK: Coding and migration

    func testProjectRoundTripsExactly() throws {
        let project = richProject()
        let data = try EditorProjectCoding.encode(project)
        let decoded = try EditorProjectCoding.decode(data)
        XCTAssertEqual(decoded, project)
        XCTAssertEqual(try EditorProjectCoding.encode(decoded), data, "stable bytes after a round trip")
    }

    func testMigratesFormatOne() throws {
        let id = UUID()
        let json = """
        {"title":"Old","created":"2026-01-01T10:00:00Z","settings":{"renderWidth":1280,"renderHeight":720,"frameRate":{"numerator":25,"denominator":1}},
         "clips":[{"id":"\(id.uuidString)","kind":"video","media":{"appFile":{"_0":"OM-3/A.MOV"}},
                   "sourceRange":{"start":240000,"duration":480000},"volume":0.5,"muted":true}]}
        """
        let project = try EditorProjectCoding.decode(Data(json.utf8))
        XCTAssertEqual(project.schemaVersion, EditorProject.currentSchemaVersion)
        XCTAssertEqual(project.title, "Old")
        XCTAssertEqual(project.settings.renderWidth, 1280)
        XCTAssertEqual(project.settings.frameRate, .fps25)
        XCTAssertEqual(project.clips.count, 1)
        XCTAssertEqual(project.clips[0].id, id)
        XCTAssertEqual(project.clips[0].media, .appFile("OM-3/A.MOV"))
        XCTAssertEqual(project.clips[0].audio.volume, 0.5, "format 1 kept volume on the clip")
        XCTAssertTrue(project.clips[0].audio.muted)
        XCTAssertEqual(project.clips[0].timelineDuration, t(2))
        XCTAssertEqual(project.clips[0].speed, 1)
        XCTAssertTrue(project.connected.isEmpty)
        XCTAssertFalse(project.settings.matchFirstClip, "saved projects keep their size")
    }

    func testRefusesNewerFormat() {
        let json = #"{"schemaVersion": 99, "title": "Future"}"#
        XCTAssertThrowsError(try EditorProjectCoding.decode(Data(json.utf8))) { error in
            XCTAssertEqual(error as? EditorProjectError, .newerVersion(99))
            XCTAssertTrue(error.localizedDescription.contains("newer version"))
        }
    }

    func testDamagedFileIsUnreadable() {
        XCTAssertThrowsError(try EditorProjectCoding.decode(Data("{not json".utf8))) { error in
            guard case .unreadable = error as? EditorProjectError else { return XCTFail("\(error)") }
        }
    }

    // MARK: Store

    private func temporaryStore() -> EditorProjectStore {
        EditorProjectStore(root: FileManager.default.temporaryDirectory.appendingPathComponent("editor-store-\(UUID().uuidString)", isDirectory: true))
    }

    func testStoreSavesListsVersionsAndDeletes() throws {
        let store = temporaryStore()
        defer { try? FileManager.default.removeItem(at: store.root) }
        var project = richProject()
        try store.save(project)
        XCTAssertEqual(try store.load(project.id), project)
        XCTAssertEqual(store.list().map(\.id), [project.id])
        XCTAssertEqual(store.list().first?.clipCount, 3)

        let version = try store.saveVersion(project, name: "Before music")
        project.title = "Changed"
        try store.save(project)
        XCTAssertEqual(store.versions(of: project.id).map(\.name), ["Before music"])
        let restored = try store.loadVersion(version.id, of: project.id)
        XCTAssertEqual(restored.title, "Trip")
        XCTAssertEqual(restored.id, project.id)

        let copy = try store.duplicate(project.id, title: "Copy")
        XCTAssertNotEqual(copy.id, project.id)
        XCTAssertEqual(store.list().count, 2)

        // Media copied into a project stays inside its folder.
        let outside = store.root.deletingLastPathComponent().appendingPathComponent("song-\(UUID().uuidString).m4a")
        try Data([1, 2, 3]).write(to: outside)
        defer { try? FileManager.default.removeItem(at: outside) }
        let ref = try store.importMedia(from: outside, into: project.id)
        guard case .projectFile(let name) = ref else { return XCTFail("\(ref)") }
        XCTAssertTrue(FileManager.default.fileExists(atPath: store.mediaFolder(project.id).appendingPathComponent(name).path))

        try store.delete(project.id)
        XCTAssertEqual(store.list().map(\.id), [copy.id])
        XCTAssertTrue(FileManager.default.fileExists(atPath: outside.path), "the chosen file is never deleted")
    }

    func testStoreFallsBackToThePreviousSave() throws {
        let store = temporaryStore()
        defer { try? FileManager.default.removeItem(at: store.root) }
        var project = richProject()
        try store.save(project)
        project.title = "Second"
        try store.save(project)
        try Data("damaged".utf8).write(to: store.folder(project.id).appendingPathComponent("project.json"))
        XCTAssertEqual(try store.load(project.id).title, "Trip", "the copy from before the last save")
    }

    @MainActor
    func testAutosaverWritesOnFlush() throws {
        let store = temporaryStore()
        defer { try? FileManager.default.removeItem(at: store.root) }
        let saver = EditorAutosaver(store: store, delay: .seconds(60))
        var project = richProject()
        saver.schedule(project)
        project.title = "Latest"
        saver.schedule(project)
        XCTAssertThrowsError(try store.load(project.id), "nothing written before the delay")
        saver.flush()
        XCTAssertEqual(try store.load(project.id).title, "Latest")
    }

    // MARK: Undo

    func testUndoRedoBySnapshots() {
        var history = EditorHistory()
        var project = richProject()
        let original = project
        history.record(project, name: "Split")
        _ = try? project.split(at: t(0.5))
        XCTAssertEqual(project.clips.count, 4)
        history.record(project, name: "Delete")
        project.deleteClips([project.clips[0].id])
        XCTAssertEqual(history.undoName, "Delete")

        project = history.undo(current: project)!.project
        XCTAssertEqual(project.clips.count, 4)
        project = history.undo(current: project)!.project
        XCTAssertEqual(project, original)
        XCTAssertFalse(history.canUndo)
        XCTAssertEqual(history.redoName, "Split")
        project = history.redo(current: project)!.project
        XCTAssertEqual(project.clips.count, 4)

        // A new edit clears Redo.
        history.record(project, name: "Trim")
        XCTAssertFalse(history.canRedo)
        // A gesture that changed nothing leaves no step.
        history.discardLastIfUnchanged(project)
        XCTAssertEqual(history.undoName, "Split")
    }

    func testUnlimitedUndo() {
        var history = EditorHistory()
        var project = EditorProject(title: "Many")
        project.clips = [video("a", 0, 30)]
        for _ in 0..<500 {
            history.record(project, name: "Trim")
            project.rippleTrimEnd(project.clips[0].id, by: -EditorTime.frames(1, at: .fps30))
        }
        var steps = 0
        while let step = history.undo(current: project) {
            project = step.project
            steps += 1
        }
        XCTAssertEqual(steps, 500)
        XCTAssertEqual(project.clips[0].timelineDuration, t(30))
    }

    // MARK: Import API

    func testImportBuildsAProjectWithCaptions() throws {
        let documents = URL(fileURLWithPath: "/var/mobile/Documents")
        XCTAssertEqual(EditorProjectImport.mediaRef(photosIdentifier: nil, fileURL: documents.appendingPathComponent("OM-3/P1.MOV"), documents: documents),
                       .appFile("OM-3/P1.MOV"))
        XCTAssertEqual(EditorProjectImport.mediaRef(photosIdentifier: "XYZ", fileURL: nil, documents: documents), .photos("XYZ"))
        XCTAssertEqual(EditorProjectImport.mediaRef(photosIdentifier: nil, fileURL: URL(fileURLWithPath: "/tmp/x.mov"), documents: documents),
                       .file("/tmp/x.mov"))

        let clips = [
            EditorImportClip(media: .photos("A"), start: 10, end: 14, mediaDuration: 60, label: "Moment 1", note: "okay, hold on"),
            EditorImportClip(media: .photos("B"), start: 3, end: 3.001),
            EditorImportClip(media: .photos("B"), start: 5, end: 8, mediaDuration: 20, label: "Moment 2")
        ]
        let captions = [EditorImportCaption(clipIndex: 0, start: 11, end: 12.5, text: "okay, hold on"),
                        EditorImportCaption(clipIndex: 1, start: 3, end: 4, text: "dropped with its clip")]
        let project = EditorProjectImport.makeProject(title: "Story", clips: clips, transition: .crossDissolve, captions: captions, origin: "Story Edit")
        XCTAssertEqual(project.clips.count, 2, "a clip shorter than a frame is left out")
        XCTAssertEqual(project.clips[0].note, "okay, hold on")
        XCTAssertEqual(project.clips[0].transitionToNext?.kind, .crossDissolve)
        XCTAssertNil(project.clips[1].transitionToNext, "no transition after the last clip")
        XCTAssertEqual(project.captions.segments.count, 1)
        XCTAssertEqual(project.captions.segments[0].anchor, EditorAnchor(clipID: project.clips[0].id, offset: t(1)))
        XCTAssertEqual(project.captions.segments[0].duration, t(1.5))
        XCTAssertEqual(project.origin?.source, "Story Edit")
        XCTAssertTrue(project.settings.matchFirstClip)
        XCTAssertEqual(project.duration, t(4) + t(3) - t(0.5))

        let store = temporaryStore()
        defer { try? FileManager.default.removeItem(at: store.root) }
        let saved = try EditorProjectImport.importAndSave(title: "Story", clips: clips, origin: "Story Edit", store: store)
        XCTAssertEqual(try store.load(saved.id).clips.count, 2)
    }
}
