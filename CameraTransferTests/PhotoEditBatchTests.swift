import XCTest
import CoreImage
import ImageIO
@testable import CameraTransfer

/// Applying edits to many photos and exporting them (generated images in a temporary folder).
final class PhotoEditBatchTests: XCTestCase {
    private func tempFolder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("batch-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func writeJPEG(_ name: String, in folder: URL, red: CGFloat = 0.4) throws -> URL {
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        let image = CIImage(color: CIColor(red: red, green: 0.5, blue: 0.6, alpha: 1, colorSpace: space)!).cropped(to: CGRect(x: 0, y: 0, width: 64, height: 48))
        let url = folder.appendingPathComponent(name)
        try PhotoEditRenderService.shared.context.writeJPEGRepresentation(of: image, to: url, colorSpace: space, options: [:])
        return url
    }

    private var look: PhotoEditDocument {
        var doc = PhotoEditDocument()
        doc.global[.exposure] = 1
        doc.global[.saturation] = -100
        doc.geometry.crop = PhotoEditRect(x: 0, y: 0, width: 0.5, height: 0.5)
        return doc
    }

    func testMergedKeepsWhatWasNotChosen() {
        var existing = PhotoEditDocument()
        existing.global[.contrast] = 40
        existing.geometry.straighten = 2
        let merged = PhotoEditBatch.merged(existing: existing, source: look, sections: [.light], sourceIsRAW: false, targetIsRAW: false)
        XCTAssertEqual(merged.global[.exposure], 1)
        XCTAssertEqual(merged.global[.contrast], 0, "the light section is the source's")
        XCTAssertEqual(merged.global[.saturation], 0, "colour was not chosen")
        XCTAssertEqual(merged.geometry.straighten, 2)
        XCTAssertTrue(merged.geometry.crop.isFull)
        XCTAssertEqual(PhotoEditBatch.merged(existing: existing, source: nil, sections: [.light], sourceIsRAW: false, targetIsRAW: false), existing)
    }

    func testApplyStoresEditsWithHistoryAndLeavesFilesAlone() throws {
        let folder = try tempFolder()
        let store = PhotoEditStore(directory: folder.appendingPathComponent("store"))
        let a = try writeJPEG("A.jpg", in: folder)
        let before = try Data(contentsOf: a)
        let doc = try PhotoEditBatch.apply(look, sections: [.light, .color], sourceIsRAW: false, to: a, store: store, label: "Batch")
        XCTAssertEqual(doc.global[.exposure], 1)
        let record = try XCTUnwrap(try store.load(.forFile(a)))
        XCTAssertEqual(record.document.global[.saturation], -100)
        XCTAssertEqual(record.history?.entries.count, 2, "the previous state is an undoable step")
        XCTAssertEqual(record.history?.undoLabel, "Batch")
        XCTAssertEqual(try Data(contentsOf: a), before, "the original file is never written")
        // Applying again on top keeps the earlier history.
        var second = PhotoEditDocument()
        second.global[.vibrance] = 30
        _ = try PhotoEditBatch.apply(second, sections: [.color], sourceIsRAW: false, to: a, store: store, label: "Batch 2")
        let again = try XCTUnwrap(try store.load(.forFile(a)))
        XCTAssertEqual(again.document.global[.exposure], 1)
        XCTAssertEqual(again.document.global[.vibrance], 30)
        XCTAssertEqual(again.document.global[.saturation], 0)
        XCTAssertEqual(again.history?.entries.count, 3)
    }

    func testExportWritesNewFilesWithoutClashes() throws {
        let folder = try tempFolder()
        let out = folder.appendingPathComponent("out", isDirectory: true)
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        let sub = folder.appendingPathComponent("other", isDirectory: true)
        try FileManager.default.createDirectory(at: sub, withIntermediateDirectories: true)
        let a = try writeJPEG("IMG_1.jpg", in: folder)
        let b = try writeJPEG("IMG_1.jpg", in: sub, red: 0.9)
        var options = PhotoEditExportOptions()
        options.format = .jpeg
        let first = PhotoEditBatch.export(a, document: look, options: options, folder: out)
        let second = PhotoEditBatch.export(b, document: look, options: options, folder: out)
        XCTAssertNil(first.problem)
        XCTAssertNil(second.problem)
        let f1 = try XCTUnwrap(first.file), f2 = try XCTUnwrap(second.file)
        XCTAssertNotEqual(f1, f2, "the same name from two folders does not overwrite")
        XCTAssertEqual(f1.lastPathComponent, "IMG_1-Edited.jpg")
        let src = try XCTUnwrap(CGImageSourceCreateWithURL(f1 as CFURL, nil))
        let props = try XCTUnwrap(CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [String: Any])
        XCTAssertEqual(props[kCGImagePropertyPixelWidth as String] as? Int, 32, "cropped to half")
        let missing = PhotoEditBatch.export(folder.appendingPathComponent("gone.jpg"), document: look, options: options, folder: out)
        XCTAssertNotNil(missing.problem)
    }

    func testSummaryWording() {
        XCTAssertEqual(PhotoEditBatch.summary(applied: 2, exported: nil, destination: nil, problems: [], stopped: false),
                       "Edit settings stored for 2 photos (their original files are unchanged).")
        let text = PhotoEditBatch.summary(applied: 0, exported: 3, destination: "Photos",
                                          problems: [PhotoEditBatchItemResult(name: "x.jpg", problem: "unreadable")], stopped: true)
        XCTAssertEqual(text, "Exported 3 new files to Photos. 1 could not be done: x.jpg: unreadable. Stopped before the end; the rest were not changed.")
        XCTAssertEqual(PhotoEditBatch.summary(applied: 0, exported: nil, destination: nil, problems: [], stopped: false), "Nothing was changed.")
    }

    func testCutoutExportIsTransparentOutsideTheSubject() throws {
        let folder = try tempFolder()
        let a = try writeJPEG("C.jpg", in: folder)
        let original = try PhotoEditOriginal.openFile(a, source: .file(a), sourceID: .forFile(a))
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        let mask = CIImage(color: CIColor(red: 1, green: 1, blue: 1, alpha: 1, colorSpace: space)!).cropped(to: CGRect(x: 0, y: 0, width: 16, height: 24))
            .composited(over: CIImage(color: CIColor(red: 0, green: 0, blue: 0, alpha: 1, colorSpace: space)!).cropped(to: CGRect(x: 0, y: 0, width: 32, height: 24)))
        var doc = PhotoEditDocument()
        doc.geometry.flipHorizontal = true
        let image = try XCTUnwrap(PhotoEditSaver.renderFull(doc, original: original, options: PhotoEditRenderOptions(fullSize: original.fullSize), cutout: mask))
        var left = [Float](repeating: 0, count: 4), right = [Float](repeating: 0, count: 4)
        let ctx = PhotoEditRenderService.shared.context
        left.withUnsafeMutableBytes { ctx.render(image, toBitmap: $0.baseAddress!, rowBytes: 16, bounds: CGRect(x: 8, y: 24, width: 1, height: 1), format: .RGBAf, colorSpace: space) }
        right.withUnsafeMutableBytes { ctx.render(image, toBitmap: $0.baseAddress!, rowBytes: 16, bounds: CGRect(x: 56, y: 24, width: 1, height: 1), format: .RGBAf, colorSpace: space) }
        // Flipped: the subject (left half of the original) is now on the right.
        XCTAssertLessThan(left[3], 0.05)
        XCTAssertGreaterThan(right[3], 0.95)
    }
}
