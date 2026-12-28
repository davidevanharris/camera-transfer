import XCTest
import UIKit
import ImageIO
import UniformTypeIdentifiers
@testable import CameraTransfer

/// Fixes from the photo editor review: brush strokes past a strong perspective, a file switched
/// during its first decode, batch edits of another file, saves, closing, and wording. Generated
/// photos only.
@MainActor
final class PhotoEditorReviewFixesTests: XCTestCase {
    private var folders: [URL] = []
    private var savedBegin: ((String, @escaping () -> Void) -> UIBackgroundTaskIdentifier)?
    private var savedEnd: ((UIBackgroundTaskIdentifier) -> Void)?

    override func tearDown() {
        for folder in folders { try? FileManager.default.removeItem(at: folder) }
        folders = []
        if let savedBegin { GraceTime.systemBegin = savedBegin }
        if let savedEnd { GraceTime.systemEnd = savedEnd }
        super.tearDown()
    }

    private func temporaryFolder() -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("editor-review-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        folders.append(url)
        return url
    }

    /// JPEG data of a generated gradient (no real photo).
    private func jpegData(width: Int, height: Int) throws -> Data {
        let space = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        let ctx = try XCTUnwrap(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                          bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        for x in stride(from: 0, to: width, by: max(1, width / 300)) {
            ctx.setFillColor(CGColor(red: CGFloat(x) / CGFloat(width), green: 0.5, blue: 0.3, alpha: 1))
            ctx.fill(CGRect(x: x, y: 0, width: max(1, width / 300), height: height))
        }
        let image = try XCTUnwrap(ctx.makeImage())
        let data = NSMutableData()
        let dest = try XCTUnwrap(CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(dest, image, nil)
        XCTAssertTrue(CGImageDestinationFinalize(dest))
        return data as Data
    }

    private func samplePhoto(name: String = "IMG_0001.JPG", width: Int = 300, height: Int = 200) throws -> URL {
        let url = temporaryFolder().appendingPathComponent(name)
        try jpegData(width: width, height: height).write(to: url)
        return url
    }

    private func store() -> PhotoEditStore {
        PhotoEditStore(directory: temporaryFolder())
    }

    private func opened(_ url: URL, store: PhotoEditStore) async throws -> PhotoEditorModel {
        let model = PhotoEditorModel(source: .file(url), store: store)
        await model.open()
        XCTAssertEqual(model.loadState, .ready)
        return model
    }

    private func appSource(_ path: String) throws -> String {
        try String(contentsOf: URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("CameraTransfer/" + path), encoding: .utf8)
    }

    // MARK: 01. Brush strokes past a strong perspective

    func testABrushDraggedPastAStrongPerspectiveStaysNearThePhoto() async throws {
        let model = try await opened(try samplePhoto(), store: store())
        model.setGeometryLive { $0.perspectiveVertical = 100 }
        model.commit("Vertical Perspective 100")
        model.addMaskedGroup(.brush)
        model.beginStroke(atView: PhotoEditPoint(0.5, 0.5), pressure: 1)
        // Dragged on below the canvas, across the line the perspective sends to infinity.
        for y in stride(from: 1.0, through: 6.0, by: 0.01) {
            model.continueStroke(atView: PhotoEditPoint(0.5, y), pressure: 1)
        }
        model.endStroke()
        guard case .brush(let strokes) = try XCTUnwrap(model.selectedComponent).shape else { return XCTFail("a brush mask") }
        let points = strokes.flatMap(\.points)
        XCTAssertGreaterThan(points.count, 1)
        for p in points {
            XCTAssertTrue(p.x.isFinite && p.y.isFinite)
            XCTAssertTrue((-1...2).contains(p.x) && (-1...2).contains(p.y), "stored point \(p.x), \(p.y) is far off the photo")
        }
        for stroke in strokes {
            XCTAssertLessThan(PhotoEditBrushRaster.interpolated(stroke, longSide: 2560, width: 2560, height: 1707).count, 2_000_000)
        }
    }

    func testAStoredStrokeFarOffThePhotoNeedsFewDabs() {
        let far = PhotoEditBrushStroke(points: [PhotoEditBrushPoint(x: 0.5, y: 0.5), PhotoEditBrushPoint(x: 0.5, y: 1e9),
                                               PhotoEditBrushPoint(x: -1e12, y: 0.2), PhotoEditBrushPoint(x: .infinity, y: 0.5),
                                               PhotoEditBrushPoint(x: .nan, y: 0.5), PhotoEditBrushPoint(x: 0.6, y: 0.6)], radius: 0.01)
        let dabs = PhotoEditBrushRaster.interpolated(far, longSide: 1000, width: 1000, height: 800)
        XCTAssertFalse(dabs.isEmpty)
        XCTAssertLessThan(dabs.count, 100_000, "pulled back to just outside the photo")
        for (p, r) in dabs {
            XCTAssertTrue(p.x.isFinite && p.y.isFinite && r.isFinite)
            XCTAssertTrue((-1000...2000).contains(p.x) && (-1000...1800).contains(p.y))
        }
        // An ordinary stroke is unchanged.
        let long = PhotoEditBrushStroke(points: [PhotoEditBrushPoint(x: 0, y: 0.5), PhotoEditBrushPoint(x: 1, y: 0.5)], radius: 0.05)
        XCTAssertEqual(Double(PhotoEditBrushRaster.interpolated(long, longSide: 200, width: 200, height: 100).last!.0.x), 200, accuracy: 0.01)
    }

    // MARK: 04 and 21. Work for a file no longer open is dropped

    func testAFileOpenedAgainDuringTheFirstDecodeNeverShowsTheEarlierPixels() async throws {
        let url = try samplePhoto(width: 6000, height: 4000)
        let model = PhotoEditorModel(source: .file(url), store: store())
        let first = Task { await model.open() }
        while model.loadState != .ready { await Task.yield() }
        try XCTSkipIf(model.base != nil, "the first decode ended before the second open could start")
        // Another file at the same place (as the RAW+JPEG switch opens the pair's other file).
        try jpegData(width: 200, height: 300).write(to: url, options: .atomic)
        let second = Task { await model.open() }
        await first.value
        await second.value
        XCTAssertEqual(model.fullSize, CGSize(width: 200, height: 300))
        let base = try XCTUnwrap(model.base)
        XCTAssertEqual(base.extent.width / base.extent.height, 200.0 / 300.0, accuracy: 0.01, "the preview is of the file now open")
    }

    func testClosingDropsTheDecodeStillRunning() async throws {
        let model = PhotoEditorModel(source: .file(try samplePhoto(width: 6000, height: 4000)), store: store())
        let opening = Task { await model.open() }
        while model.loadState != .ready { await Task.yield() }
        try XCTSkipIf(model.base != nil, "the decode ended before closing")
        model.close()
        await opening.value
        XCTAssertNil(model.base, "nothing decoded for a closed editor is kept")
    }

    func testClosingStopsTheZoomTile() async throws {
        let model = try await opened(try samplePhoto(width: 1200, height: 800), store: store())
        model.requestDetail(rect: PhotoEditRect(x: 0.25, y: 0.25, width: 0.25, height: 0.25), pixels: CGSize(width: 200, height: 200))
        let tile = try XCTUnwrap(model.detailInProgress)
        model.close()
        XCTAssertTrue(tile.isCancelled)
        await tile.value
        XCTAssertNil(model.detailTile)
    }

    // MARK: 11. Closing right after a save keeps its record

    func testClosingRightAfterASaveStoresTheSave() async throws {
        let store = store()
        let url = try samplePhoto()
        let model = try await opened(url, store: store)
        model.set(.exposure, 0.5)
        model.recordFileExport(PhotoEditExportOptions.standard)
        model.close()
        let stored = try XCTUnwrap(try store.load(PhotoEditSourceID.forFile(url)))
        XCTAssertEqual(stored.saves.count, 1, "the save was written when the editor closed, not lost with the delayed write")
        XCTAssertEqual(stored.document.global[.exposure], 0.5)
    }

    // MARK: 03 and 02. One save at a time, with background time

    func testASecondExportWhileOneRunsStartsNothing() async throws {
        var begun: [String] = []
        var ended: [UIBackgroundTaskIdentifier] = []
        savedBegin = GraceTime.systemBegin
        savedEnd = GraceTime.systemEnd
        GraceTime.systemBegin = { name, _ in
            begun.append(name)
            return UIBackgroundTaskIdentifier(rawValue: 7000 + begun.count)
        }
        GraceTime.systemEnd = { ended.append($0) }

        let model = try await opened(try samplePhoto(), store: store())
        model.set(.exposure, 0.3)
        let first = Task { await model.exportFile(export: .standard) }
        let second = Task { await model.exportFile(export: .standard) }
        let a = await first.value
        let b = await second.value
        let written = try XCTUnwrap(a, "the first export writes a file")
        folders.append(written.deletingLastPathComponent())
        XCTAssertNil(b, "the second one, asked for while the first ran, writes nothing")
        XCTAssertEqual(begun, [PhotoEditorModel.saveGraceName], "the export asks iOS for time to finish")
        XCTAssertEqual(ended, [UIBackgroundTaskIdentifier(rawValue: 7001)], "and hands it back")
        XCTAssertFalse(model.isSaving)
    }

    func testSaveButtonsAreGuardedAgainstASecondTap() throws {
        let sheet = try appSource("UI/Editor/Photo/PhotoEditorSheets.swift")
        XCTAssertTrue(sheet.contains("guard !running else { return }"))
        let model = try appSource("UI/Editor/Photo/PhotoEditorModel.swift")
        XCTAssertEqual(model.components(separatedBy: "!isSaving else { return").count - 1, 3, "save as new, save to original and export")
    }

    // MARK: 15. Shortcuts while the photo is not open

    func testOnlyCloseWorksWhenThePhotoCouldNotBeOpened() async throws {
        let missing = temporaryFolder().appendingPathComponent("IMG_0404.JPG")
        let model = PhotoEditorModel(source: .file(missing), store: store())
        await model.open()
        guard case .failed = model.loadState else { return XCTFail("a missing file cannot be opened") }
        XCTAssertTrue(model.allowsShortcut("close"))
        for action in ["save", "undo", "pasteEdits", "rotateLeft", "resetAll"] {
            XCTAssertFalse(model.allowsShortcut(action), action)
        }
        let opened = try await opened(try samplePhoto(), store: store())
        XCTAssertTrue(opened.allowsShortcut("save"))
        XCTAssertTrue(try appSource("UI/Editor/Photo/PhotoEditorView.swift").contains("guard model.allowsShortcut(entry.action) else { return false }"))
    }

    // MARK: 05. Batch edits of another file at the same place

    func testBatchApplyDoesNotBuildOnAnEarlierFilesEdit() throws {
        let store = store()
        let url = try samplePhoto()
        let size = try XCTUnwrap((try FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.int64Value)
        var old = PhotoEditDocument()
        old.global[.exposure] = 0.8
        old.geometry.crop = PhotoEditRect(x: 0.1, y: 0.1, width: 0.5, height: 0.5)
        try store.save(PhotoEditRecord(source: .forFile(url), sourceName: url.lastPathComponent, sourceSize: size + 1234, document: old))
        XCTAssertNil(try PhotoEditBatch.storedRecord(for: url, store: store), "Export keeping each photo's own edit gets none")

        var look = PhotoEditDocument()
        look.global[.contrast] = 25
        let result = try PhotoEditBatch.apply(look, sections: [.light], sourceIsRAW: false, to: url, store: store, label: "Batch: Preset")
        XCTAssertEqual(result.global[.contrast], 25)
        XCTAssertEqual(result.global[.exposure], 0, "the earlier file's exposure is not put on this photo")
        XCTAssertTrue(result.geometry.crop.isFull, "nor its crop")
        let stored = try XCTUnwrap(try store.load(.forFile(url)))
        XCTAssertEqual(stored.sourceSize, size)
        XCTAssertFalse(stored.history?.entries.contains { $0.document.global[.exposure] == 0.8 } ?? false)

        // The same file: its own edit is kept and built on.
        try store.save(PhotoEditRecord(source: .forFile(url), sourceName: url.lastPathComponent, sourceSize: size, document: old))
        XCTAssertNotNil(try PhotoEditBatch.storedRecord(for: url, store: store))
        let same = try PhotoEditBatch.apply(look, sections: [.light], sourceIsRAW: false, to: url, store: store, label: "Batch: Preset")
        XCTAssertFalse(same.geometry.crop.isFull)
    }

    func testBatchWorkIsOffTheMainThreadAndNamesEveryProblem() throws {
        let view = try appSource("UI/Editor/Photo/PhotoEditBatchView.swift")
        XCTAssertTrue(view.contains("PhotoEditBatch.storedRecord(for: url)"))
        XCTAssertFalse(view.contains("PhotoEditStore.shared.load(.forFile(url))"))
        XCTAssertFalse(view.contains("PhotoEditBatchItemResult(name: \"\""), "every problem has a name")
        XCTAssertFalse(view.contains("try? PhotoEditExporter.temporaryFolder()"), "a missing folder is said, not exported as 0")
        let a = PhotoEditBatchItemResult(name: "IMG_0001.JPG", problem: "x")
        let b = PhotoEditBatchItemResult(name: "IMG_0001.JPG", problem: "y")
        XCTAssertNotEqual(a.id, b.id, "two problems with one file name stay two entries")
    }

    // MARK: 16. RAW develop is not pasted onto a JPEG

    func testRAWDevelopIsNotPastedOntoAJPEG() async throws {
        var source = PhotoEditDocument()
        source.develop.boost = 0.5
        source.develop.exposure = 1
        let toJPEG = PhotoEditSync.apply(source, to: PhotoEditDocument(), sections: [.rawDevelop], bothRAW: false, targetIsRAW: false)
        XCTAssertTrue(toJPEG.develop.isDefault)
        XCTAssertTrue(toJPEG.isIdentity, "nothing that changes a JPEG was pasted")
        XCTAssertTrue(PhotoEditBatch.merged(existing: nil, source: source, sections: [.rawDevelop], sourceIsRAW: true, targetIsRAW: false).develop.isDefault)
        XCTAssertEqual(PhotoEditBatch.merged(existing: nil, source: source, sections: [.rawDevelop], sourceIsRAW: true, targetIsRAW: true).develop.boost, 0.5)

        let model = try await opened(try samplePhoto(), store: store())
        PhotoEditClipboard.shared.copy(source, sections: [.rawDevelop], fromRAW: true, name: "IMG_0002.CR3")
        model.pasteEdits()
        XCTAssertFalse(model.hasChanges, "a JPEG with only RAW settings pasted is not an edited photo")
    }

    // MARK: 13. A cut-out Vision cannot make

    func testTheCutOutMessagesNameRemoveBackground() {
        let refusal = PhotoEditSaveReadiness.refusal(["a layer image\u{2019}s cut-out"])
        XCTAssertTrue(refusal.contains("turn off Remove Background"))
        XCTAssertFalse(PhotoEditSaveReadiness.refusal(["the Subject mask"]).contains("Remove Background"))
        XCTAssertTrue(PhotoEditSaveReadiness.noCutoutNote.contains("Turn off Remove Background"))
        XCTAssertFalse(PhotoEditSaveReadiness.noCutoutNote.contains("background stays"))
    }

    // MARK: 07. A picked layer image

    func testAPickedLayerImageIsStoredAndAdded() async throws {
        let store = store()
        let model = try await opened(try samplePhoto(), store: store)
        await model.addImageLayer(data: try jpegData(width: 40, height: 20), fileExtension: "jpg")
        let layer = try XCTUnwrap(model.document.layers.first)
        guard case .image(let content) = layer.content else { return XCTFail("an image layer") }
        XCTAssertNotNil(model.layerImages[content.fileName])
        XCTAssertTrue(FileManager.default.fileExists(atPath: store.layerImageURL(content.fileName).path))
    }

    // MARK: 19. Crop edge sliders and a fixed ratio

    func testMovingOneCropEdgeFreesTheRatio() {
        var g = PhotoEditGeometry()
        g.aspect = .square
        g.crop = PhotoEditRect(x: 0.2, y: 0.1, width: 0.6, height: 0.8)
        let moved = PhotoEditorGeometryPanel.movingEdge(g) { r in r.width = 0.4 }
        XCTAssertEqual(moved.crop.width, 0.4, accuracy: 1e-9)
        XCTAssertEqual(moved.aspect, .free, "the square chip no longer matches")
        let unchanged = PhotoEditorGeometryPanel.movingEdge(g) { _ in }
        XCTAssertEqual(unchanged.aspect, .square)
    }

    // MARK: 17, 10, 12. Words and the key photo sheet

    func testTheRAWPanelPointsToTheOpticsTool() {
        XCTAssertFalse(PhotoEditorRAWPanel.noLensProfileNote.contains("in Detail"))
        XCTAssertTrue(PhotoEditorRAWPanel.noLensProfileNote.contains("Optics tool"))
    }

    func testSaveToOriginalSaysALivePhotoLosesItsMotion() {
        XCTAssertEqual(PhotoEditSaveWording.originalDetail(live: false), PhotoEditSaveWording.originalDetail)
        let live = PhotoEditSaveWording.originalDetail(live: true)
        XCTAssertTrue(live.contains("Live Photo"))
        XCTAssertTrue(live.contains("without its motion"))
        XCTAssertTrue(live.contains("Save as New Photo"))
    }

    func testTheKeyPhotoSheetCannotCloseWhileChanging() throws {
        XCTAssertTrue(try appSource("UI/Editor/Photo/LivePhotoKeyPhotoSheet.swift").contains("CloseButton { dismiss() }.disabled(busy)"))
    }
}
