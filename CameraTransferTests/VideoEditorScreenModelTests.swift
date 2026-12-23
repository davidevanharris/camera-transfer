import XCTest
@testable import CameraTransfer

/// The editor screen's model (no UI): edits as undo steps, drags as one step, selection, ranges, keys.
@MainActor
final class VideoEditorScreenModelTests: XCTestCase {
    private func t(_ seconds: Double) -> EditorTime { EditorTime(seconds: seconds) }
    private var root: URL!
    /// Closed after each test so no preview build keeps running into the next one.
    private var models: [VideoEditorModel] = []

    override func setUp() {
        super.setUp()
        root = FileManager.default.temporaryDirectory.appendingPathComponent("editor-model-\(UUID().uuidString)", isDirectory: true)
    }

    override func tearDown() {
        for model in models { model.close() }
        models.removeAll()
        try? FileManager.default.removeItem(at: root)
        super.tearDown()
    }

    private func makeModel() -> VideoEditorModel {
        var project = EditorProject(title: "Model")
        project.clips = [
            .video(.file("/tmp/a.mov"), range: EditorTimeRange(start: t(2), end: t(6)), mediaDuration: t(20), name: "a"),
            .video(.file("/tmp/b.mov"), range: EditorTimeRange(start: .zero, end: t(3)), mediaDuration: t(20), name: "b")
        ]
        let model = VideoEditorModel(project: project, store: EditorProjectStore(root: root))
        models.append(model)
        return model
    }

    func testEditsAreUndoStepsAndNoOpsAreNot() {
        let model = makeModel()
        XCTAssertFalse(model.edit("Nothing") { _ in }, "no change, no step")
        XCTAssertFalse(model.history.canUndo)
        model.playhead = t(5)
        model.blade()
        XCTAssertEqual(model.project.clips.count, 3)
        XCTAssertEqual(model.history.undoName, "Blade")
        model.selection = .clip(model.project.clips[1].id)
        model.deleteSelection()
        XCTAssertEqual(model.project.clips.count, 2)
        XCTAssertEqual(model.selection, .none, "the deleted clip is no longer selected")
        XCTAssertEqual(model.toast?.canUndo, true)
        model.undo()
        model.undo()
        XCTAssertEqual(model.project.clips.map(\.name), ["a", "b"])
        model.redo()
        XCTAssertEqual(model.project.clips.count, 3)
    }

    func testDuplicateWhileEditsAreUnsavedCopiesWhatIsOnScreen() throws {
        let model = makeModel()
        let store = EditorProjectStore(root: root)
        let originalID = model.project.id
        model.playhead = t(5)
        model.blade()
        XCTAssertEqual(model.project.clips.count, 3)
        // The autosave waits a second; duplicating before then must not copy the older state.
        let copy = try model.duplicateProject(title: "Model Copy")

        XCTAssertNotEqual(copy.id, originalID)
        XCTAssertEqual(try store.load(copy.id).clips.count, 3, "the copy includes the edit not yet autosaved")
        XCTAssertEqual(try store.load(copy.id).title, "Model Copy")
        XCTAssertEqual(try store.load(originalID).clips.count, 3, "the open project keeps its edit")
        XCTAssertEqual(model.project.id, originalID, "the editor keeps editing the original, not the copy")
        XCTAssertEqual(model.project.title, "Model")
        XCTAssertEqual(Set(store.list().map(\.id)), [originalID, copy.id])

        // Later edits change only the original.
        model.undo()
        model.close()
        XCTAssertEqual(try store.load(originalID).clips.count, 2)
        XCTAssertEqual(try store.load(copy.id).clips.count, 3, "the copy is its own project")
    }

    func testDragTrimIsOneUndoStepWithSnapping() {
        let model = makeModel()
        let a = model.project.clips[0].id
        model.zoom = EditorTimelineZoom(pointsPerSecond: 100)
        model.playhead = t(3)
        model.beginGesture("Trim End")
        model.dragTrim(clipID: a, start: false, delta: t(-0.5))
        model.dragTrim(clipID: a, start: false, delta: t(-0.95))
        XCTAssertEqual(model.project.clips[0].timelineDuration, t(3), "snapped to the playhead at 3 s")
        model.endGesture()
        XCTAssertEqual(model.history.undoName, "Trim End")
        model.undo()
        XCTAssertEqual(model.project.clips[0].timelineDuration, t(4))
        XCTAssertFalse(model.history.canUndo, "one drag, one step")
        model.snapping = false
        model.beginGesture("Trim End")
        model.dragTrim(clipID: a, start: false, delta: t(-0.95))
        model.endGesture()
        XCTAssertEqual(model.project.clips[0].timelineDuration, t(3.05))
    }

    func testLiveSliderChangesAreOneStep() {
        let model = makeModel()
        let a = model.project.clips[0].id
        for value in stride(from: 0.9, through: 0.3, by: -0.1) {
            model.live("Volume", ended: false) { $0.clips[0].audio.volume = value }
        }
        model.live("Volume", ended: true) { _ in }
        XCTAssertEqual(model.project.clips[0].audio.volume, 0.3, accuracy: 1e-9)
        model.undo()
        XCTAssertEqual(model.project.clips.first { $0.id == a }?.audio.volume, 1)
        XCTAssertFalse(model.history.canUndo)
    }

    func testRangesAndTrimToPlayhead() {
        let model = makeModel()
        model.playhead = t(1)
        model.setRangeStart()
        model.playhead = t(5)
        model.setRangeEnd()
        XCTAssertEqual(model.range, EditorTimeRange(start: t(1), end: t(5)))
        model.selectClipRange()
        XCTAssertEqual(model.range, EditorTimeRange(start: t(4), end: t(7)), "the clip under the playhead")
        model.selection = .none
        model.range = EditorTimeRange(start: t(3), end: t(5))
        model.deleteSelection()
        XCTAssertEqual(model.duration, t(5))
        XCTAssertNil(model.range)

        let fresh = makeModel()
        fresh.selection = .clip(fresh.project.clips[0].id)
        fresh.playhead = t(1)
        fresh.trimStartToPlayhead()
        XCTAssertEqual(fresh.project.clips[0].sourceRange.start, t(3))
        fresh.playhead = t(2)
        fresh.trimEndToPlayhead()
        XCTAssertEqual(fresh.project.clips[0].timelineDuration, t(2))
    }

    func testMoveEarlierLaterAndAttributes() {
        let model = makeModel()
        let b = model.project.clips[1].id
        model.moveEarlier(b)
        XCTAssertEqual(model.project.clips.first?.id, b)
        model.moveLater(b)
        XCTAssertEqual(model.project.clips.last?.id, b)
        model.selection = .clip(model.project.clips[0].id)
        model.updateClip(model.project.clips[0].id, name: "Color") { $0.color.saturation = 0 }
        model.copyAttributes()
        model.selection = .clip(b)
        model.pasteAttributes(.color)
        XCTAssertEqual(model.project.clips[1].color.saturation, 0)
    }

    func testKeyMap() {
        XCTAssertEqual(EditorKeyMap.action(for: .space, modifiers: []), .playPause)
        XCTAssertEqual(EditorKeyMap.action(for: .character("j"), modifiers: []), .playBackward)
        XCTAssertEqual(EditorKeyMap.action(for: .character("K"), modifiers: []), .stop)
        XCTAssertEqual(EditorKeyMap.action(for: .character("l"), modifiers: []), .playForward)
        XCTAssertEqual(EditorKeyMap.action(for: .character("i"), modifiers: []), .trimStart)
        XCTAssertEqual(EditorKeyMap.action(for: .character("I"), modifiers: .shift), .rangeStart)
        XCTAssertEqual(EditorKeyMap.action(for: .character("o"), modifiers: []), .trimEnd)
        XCTAssertEqual(EditorKeyMap.action(for: .character("b"), modifiers: []), .blade)
        XCTAssertEqual(EditorKeyMap.action(for: .character("z"), modifiers: .command), .undo)
        XCTAssertEqual(EditorKeyMap.action(for: .character("Z"), modifiers: [.command, .shift]), .redo)
        XCTAssertEqual(EditorKeyMap.action(for: .character(","), modifiers: []), .previousFrame)
        XCTAssertEqual(EditorKeyMap.action(for: .character("."), modifiers: []), .nextFrame)
        XCTAssertEqual(EditorKeyMap.action(for: .delete, modifiers: .shift), .replaceWithGap)
        XCTAssertEqual(EditorKeyMap.action(for: .character("v"), modifiers: [.command, .option]), .pasteAttributes)
        XCTAssertNil(EditorKeyMap.action(for: .character("v"), modifiers: .command), "plain paste is left to text fields")
        XCTAssertNil(EditorKeyMap.action(for: .character("q"), modifiers: []))
        for action in EditorKeyAction.allCases {
            XCTAssertFalse(action.title.isEmpty)
            XCTAssertFalse(action.keys.isEmpty)
        }
    }

    func testCropAndShapePresets() {
        XCTAssertEqual(EditorCropPreset.square.rect(for: CGSize(width: 1920, height: 1080), turns: 0).width, 0.5625, accuracy: 1e-9)
        XCTAssertEqual(EditorCropPreset.wide.rect(for: CGSize(width: 1080, height: 1920), turns: 0).height, 0.31640625, accuracy: 1e-6)
        XCTAssertEqual(EditorCropPreset.wide.rect(for: CGSize(width: 1080, height: 1920), turns: 1), .full, "turned: already 16:9")
        XCTAssertEqual(EditorProjectShape.portrait.size(longSide: 1920), CGSize(width: 1080, height: 1920))
        var settings = EditorProjectSettings()
        settings.renderWidth = 1080
        settings.renderHeight = 1350
        XCTAssertEqual(EditorProjectShape.from(settings), .fourFive)
        XCTAssertEqual(EditorPiPPreset.full.scale, 1)
    }
}
