import XCTest
import ImageIO
import Photos
import UniformTypeIdentifiers
@testable import CameraTransfer

/// The editor never changes the wrong photo, never applies an edit twice, and every control does
/// what it says. Pure checks, and the model opened on a generated photo.
@MainActor
final class PhotoEditorFixesTests: XCTestCase {
    private var folders: [URL] = []

    override func tearDown() {
        for folder in folders { try? FileManager.default.removeItem(at: folder) }
        folders = []
        super.tearDown()
    }

    private func temporaryFolder() -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("editor-fixes-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        folders.append(url)
        return url
    }

    /// A small generated JPEG (a gradient; no real photo).
    private func samplePhoto(name: String = "IMG_0001.JPG", width: Int = 300, height: Int = 200) throws -> URL {
        let space = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        let ctx = try XCTUnwrap(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                          bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        for x in 0..<width {
            ctx.setFillColor(CGColor(red: CGFloat(x) / CGFloat(width), green: 0.5, blue: 0.3, alpha: 1))
            ctx.fill(CGRect(x: x, y: 0, width: 1, height: height))
        }
        let image = try XCTUnwrap(ctx.makeImage())
        let url = temporaryFolder().appendingPathComponent(name)
        let dest = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(dest, image, nil)
        XCTAssertTrue(CGImageDestinationFinalize(dest))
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

    private func brightened() -> PhotoEditDocument {
        var doc = PhotoEditDocument()
        doc.global[.exposure] = 0.8
        doc.geometry.crop = PhotoEditRect(x: 0.1, y: 0.1, width: 0.5, height: 0.5)
        return doc
    }

    // MARK: 1. The right Photos item, the right stored edit

    func testAFileMadeAfterItsRecordCannotBeTheRecordedOne() {
        let recorded = Date(timeIntervalSince1970: 1_800_000_000)
        XCTAssertTrue(PhotoEditLinkCheck.fileCanBeTheRecordedOne(fileCreated: recorded.addingTimeInterval(-3600), recordedAt: recorded))
        XCTAssertTrue(PhotoEditLinkCheck.fileCanBeTheRecordedOne(fileCreated: recorded.addingTimeInterval(60), recordedAt: recorded),
                      "a minute of clock slack")
        XCTAssertFalse(PhotoEditLinkCheck.fileCanBeTheRecordedOne(fileCreated: recorded.addingTimeInterval(86_400 * 90), recordedAt: recorded),
                       "a later import that reused the name")
        XCTAssertFalse(PhotoEditLinkCheck.fileCanBeTheRecordedOne(fileCreated: nil, recordedAt: recorded), "unknown is not trusted")
    }

    func testThePhotosItemMustHaveTheFilesNameAndSize() {
        let size = CGSize(width: 6000, height: 4000)
        XCTAssertTrue(PhotoEditLinkCheck.itemMatchesFile(fileName: "IMG_0001.JPG", fileSize: size, primaryNames: ["img_0001.jpg"],
                                                         itemOriginalSize: CGSize(width: 6000, height: 4000)))
        XCTAssertTrue(PhotoEditLinkCheck.itemMatchesFile(fileName: "IMG_0001.JPG", fileSize: size, primaryNames: ["IMG_0001.JPG"],
                                                         itemOriginalSize: CGSize(width: 4000, height: 6000)), "either orientation")
        XCTAssertTrue(PhotoEditLinkCheck.itemMatchesFile(fileName: "IMG_0001.JPG", fileSize: size, primaryNames: ["IMG_0001.JPG"],
                                                         itemOriginalSize: nil), "an edited item's size is not its original's")
        XCTAssertFalse(PhotoEditLinkCheck.itemMatchesFile(fileName: "IMG_0001.JPG", fileSize: size, primaryNames: ["IMG_0001.JPG"],
                                                          itemOriginalSize: CGSize(width: 4608, height: 3456)), "another camera's photo")
        XCTAssertFalse(PhotoEditLinkCheck.itemMatchesFile(fileName: "IMG_0001.JPG", fileSize: size, primaryNames: ["IMG_0002.JPG"],
                                                          itemOriginalSize: nil))
        XCTAssertFalse(PhotoEditLinkCheck.itemMatchesFile(fileName: "R0001234.DNG", fileSize: size, primaryNames: ["R0001234.JPG"],
                                                          itemOriginalSize: nil), "the RAW of a pair is not the item's main photo")
        XCTAssertFalse(PhotoEditLinkCheck.itemMatchesFile(fileName: "IMG_0001.JPG", fileSize: size, primaryNames: [], itemOriginalSize: nil))
    }

    func testEveryReasonSaveToOriginalIsMissingIsExplained() {
        let problems: [PhotoEditLinkCheck.Problem] = [.noRecord, .newerFile, .otherPhoto, .notInPhotos, .needsReadAccess]
        for problem in problems {
            XCTAssertTrue(problem.explanation.hasPrefix("Not available: "))
        }
        XCTAssertEqual(Set(problems.map(\.explanation)).count, problems.count)
        XCTAssertTrue(PhotoEditLinkCheck.Problem.needsReadAccess.explanation.contains("Limited or Full Access"))
        XCTAssertTrue(PhotoEditSaveError.notTheSamePhoto.errorDescription?.contains("Nothing was saved") == true)
    }

    func testSaverChecksTheItemBeforeChangingIt() throws {
        let saver = try String(contentsOf: URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("CameraTransfer/Core/Editor/Photo/PhotoEditSaver.swift"), encoding: .utf8)
        let check = try XCTUnwrap(saver.range(of: "throw PhotoEditSaveError.notTheSamePhoto"))
        let render = try XCTUnwrap(saver.range(of: "PHContentEditingOutput(contentEditingInput"))
        XCTAssertLessThan(check.lowerBound, render.lowerBound)
    }

    func testAStoredEditOfAnotherFileIsNotApplied() {
        let record = PhotoEditRecord(source: .file(path: "Cam/IMG_0001.JPG"), sourceName: "IMG_0001.JPG", sourceSize: 5_000_000,
                                     document: brightened(), versions: [PhotoEditNamedVersion(name: "Warm", document: brightened())])
        let other = PhotoEditOpening.plan(record: record, fileSize: 4_200_000, otherAppEdit: false, recipeFromPhotos: nil)
        XCTAssertTrue(other.document.isIdentity)
        XCTAssertTrue(other.versions.isEmpty)
        XCTAssertTrue(other.storedEditIsForAnotherFile)
        XCTAssertEqual(other.note, PhotoEditOpening.anotherFileNote)

        let same = PhotoEditOpening.plan(record: record, fileSize: 5_000_000, otherAppEdit: false, recipeFromPhotos: nil)
        XCTAssertTrue(same.document.sameEdit(as: brightened()))
        XCTAssertEqual(same.versions.count, 1)
        XCTAssertFalse(same.storedEditIsForAnotherFile)
        XCTAssertNil(same.note)

        let unknown = PhotoEditOpening.plan(record: record, fileSize: nil, otherAppEdit: false, recipeFromPhotos: nil)
        XCTAssertTrue(unknown.document.sameEdit(as: brightened()), "no size to compare: the edit is applied as before")
    }

    func testOpeningADifferentFileAtTheSamePlaceStartsFreshAndKeepsTheOldEdit() async throws {
        let store = store()
        let url = try samplePhoto()
        let size = try XCTUnwrap((try FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.int64Value)
        let id = PhotoEditSourceID.forFile(url)
        try store.save(PhotoEditRecord(source: id, sourceName: url.lastPathComponent, sourceSize: size + 1234, document: brightened()))

        let model = try await opened(url, store: store)
        XCTAssertFalse(model.hasChanges, "the earlier file's crop and exposure are not put on this photo")
        XCTAssertEqual(model.message, PhotoEditOpening.anotherFileNote)
        model.persistNow()
        XCTAssertTrue(try XCTUnwrap(try store.load(id)).document.sameEdit(as: brightened()), "left alone until this photo is edited")

        model.set(.contrast, 20)
        model.persistNow()
        let stored = try XCTUnwrap(try store.load(id))
        XCTAssertEqual(stored.sourceSize, size)
        XCTAssertEqual(stored.document.global[.contrast], 20)
        XCTAssertEqual(stored.document.global[.exposure], 0, "the earlier file's edit is gone once this one is stored")
    }

    func testAFileWithoutARecordIsNotOfferedSaveToOriginal() async throws {
        let model = try await opened(try samplePhoto(), store: store())
        XCTAssertFalse(model.canSaveToOriginal)
        XCTAssertEqual(model.saveToOriginalProblem, .noRecord)
    }

    // MARK: 2. An edit made elsewhere is not applied twice

    func testThisAppsEarlierEditIsNotAppliedOnTopOfAVersionEditedElsewhere() {
        let record = PhotoEditRecord(source: .photos(localIdentifier: "A/L0/001"), sourceName: "IMG_0001.HEIC", sourceSize: 3_000_000,
                                     document: brightened(),
                                     saves: [PhotoEditSaveEvent(kind: .photosEdit, date: Date(timeIntervalSince1970: 1), asset: "A/L0/001", detail: "")])
        let plan = PhotoEditOpening.plan(record: record, fileSize: 3_000_000, otherAppEdit: true, recipeFromPhotos: nil)
        XCTAssertTrue(plan.document.isIdentity, "Photos handed over the rendered version: the crop and exposure are already in it")
        XCTAssertEqual(plan.saves.count, 1, "where it was saved is still listed")
        XCTAssertEqual(plan.note, PhotoEditOpening.editedElsewhereSinceNote)
        XCTAssertFalse(plan.storedEditIsForAnotherFile)

        let fresh = PhotoEditOpening.plan(record: nil, fileSize: 3_000_000, otherAppEdit: true, recipeFromPhotos: nil)
        XCTAssertTrue(fresh.document.isIdentity)
        XCTAssertEqual(fresh.note, PhotoEditOpening.editedElsewhereNote)

        let ours = PhotoEditOpening.plan(record: nil, fileSize: 3_000_000, otherAppEdit: false, recipeFromPhotos: brightened())
        XCTAssertTrue(ours.document.sameEdit(as: brightened()), "this app's own edit in Photos opens with every setting")
        XCTAssertNil(ours.note)
    }

    func testTheQuestionBeforeSavingOverAnotherEditSaysWhatHappens() {
        let onTop = PhotoEditSaveWording.otherEditQuestion(editedOnTop: true)
        XCTAssertFalse(onTop.message.contains("replaces"), "the other edit is in the pixels: it is not replaced")
        XCTAssertTrue(onTop.message.contains("on top of it"))
        XCTAssertTrue(onTop.message.contains("Revert in Photos returns to the original"))
        XCTAssertNotEqual(onTop.button, PhotoEditSaveWording.replaceOtherEditButton)

        let replace = PhotoEditSaveWording.otherEditQuestion(editedOnTop: false)
        XCTAssertEqual(replace.title, PhotoEditSaveWording.replaceOtherEditTitle)
        XCTAssertTrue(replace.message.contains("replaces that edit"), "a file of this app does not contain the other edit")
        XCTAssertEqual(replace.button, PhotoEditSaveWording.replaceOtherEditButton)
    }

    // MARK: 10. Closing with changes asks first

    func testClosingAsksOnlyWhenChangesAreNotSavedOrKept() async throws {
        let store = store()
        let url = try samplePhoto()
        let model = try await opened(url, store: store)
        XCTAssertFalse(model.hasUnsavedChanges, "nothing changed")
        model.setAspect(.square)
        XCTAssertTrue(model.hasUnsavedChanges, "a crop alone is a change to ask about")
        model.recordFileExport(PhotoEditExportOptions.standard)
        XCTAssertFalse(model.hasUnsavedChanges, "saved")
        model.set(.exposure, 0.5)
        XCTAssertTrue(model.hasUnsavedChanges)
        model.discardUnsavedChanges()
        XCTAssertFalse(model.hasUnsavedChanges)
        XCTAssertEqual(model.document.global[.exposure], 0, "back to the last saved state")
        XCTAssertEqual(model.document.geometry.aspect, .square, "the saved crop stays")
        XCTAssertTrue(model.history.canUndo, "Discard is a step of the history")

        // Kept in the app, then opened again: nothing new to ask about.
        model.set(.contrast, 30)
        model.persistNow()
        let again = try await opened(url, store: store)
        XCTAssertEqual(again.document.global[.contrast], 30)
        XCTAssertFalse(again.hasUnsavedChanges)
    }

    func testDiscardOnAnUneditedPhotoLeavesNoStoredEdit() async throws {
        let store = store()
        let url = try samplePhoto()
        let model = try await opened(url, store: store)
        model.set(.exposure, 1)
        model.discardUnsavedChanges()
        XCTAssertFalse(store.hasEdit(PhotoEditSourceID.forFile(url)))
    }

    func testTheCloseQuestionIsShortAndPlain() {
        XCTAssertEqual(PhotoEditCloseWording.save, "Save\u{2026}")
        XCTAssertEqual(PhotoEditCloseWording.keep, "Keep Edit Here, Not in Photos")
        XCTAssertEqual(PhotoEditCloseWording.discard, "Discard")
        XCTAssertTrue(PhotoEditCloseWording.message(canKeep: true).contains("Keep Edit Here keeps them in this app only"))
        XCTAssertTrue(PhotoEditCloseWording.message(canKeep: true).contains("nothing is saved to Photos"))
        XCTAssertFalse(PhotoEditCloseWording.message(canKeep: false).contains("Keep Edit"), "not offered when nothing can be stored")
    }

    // MARK: 5. Saves never leave out a mask or cut-out that is not ready

    private func maskedDocument(_ shapes: [PhotoEditMaskShape], adjusted: Bool = true, enabled: Bool = true) -> PhotoEditDocument {
        var doc = PhotoEditDocument()
        var group = PhotoEditAdjustmentGroup(name: "Mask")
        if adjusted { group[.exposure] = 0.5 }
        group.isEnabled = enabled
        group.mask = PhotoEditMask(components: shapes.map { PhotoEditMaskComponent(shape: $0) })
        doc.groups.append(group)
        return doc
    }

    func testTheAIMasksASaveNeeds() {
        XCTAssertEqual(PhotoEditSaveReadiness.neededAIMasks(maskedDocument([.ai(.background)])), [.subject], "background is the subject inverted")
        XCTAssertEqual(PhotoEditSaveReadiness.neededAIMasks(maskedDocument([.ai(.sky), .ai(.people)])), [.sky, .people])
        XCTAssertEqual(PhotoEditSaveReadiness.neededAIMasks(maskedDocument([.ai(.people)], adjusted: false)), [], "a mask that changes nothing")
        XCTAssertEqual(PhotoEditSaveReadiness.neededAIMasks(maskedDocument([.ai(.people)], enabled: false)), [], "a hidden mask")
        XCTAssertEqual(PhotoEditSaveReadiness.neededAIMasks(maskedDocument([.radial(centre: .centre, radiusX: 0.2, radiusY: 0.2, rotation: 0, feather: 0.5)])), [])
    }

    func testMissingPartsAreNamed() {
        let doc = maskedDocument([.ai(.subject), .ai(.people)])
        XCTAssertEqual(PhotoEditSaveReadiness.missing(doc, aiMasks: [.subject, .people], layerImages: []), [])
        XCTAssertEqual(PhotoEditSaveReadiness.missing(doc, aiMasks: [.subject], layerImages: []), ["the People mask"])

        var layered = PhotoEditDocument()
        layered.layers = [PhotoEditLayer(name: "Cut", content: .image(PhotoEditImageContent(fileName: "a.heic", removeBackground: true))),
                          PhotoEditLayer(name: "Plain", content: .image(PhotoEditImageContent(fileName: "b.heic")))]
        XCTAssertEqual(PhotoEditSaveReadiness.missing(layered, aiMasks: [], layerImages: ["a.heic"]),
                       ["a layer image\u{2019}s cut-out", "a layer image"])
        XCTAssertEqual(PhotoEditSaveReadiness.missing(layered, aiMasks: [], layerImages: ["a.heic", PhotoEditLayerImages.cutoutKey("a.heic"), "b.heic"]), [])
        layered.layers[0].isVisible = false
        layered.layers[1].isVisible = false
        XCTAssertEqual(PhotoEditSaveReadiness.missing(layered, aiMasks: [], layerImages: []), [], "hidden layers are not drawn")
    }

    func testTheRefusalSaysNothingWasSaved() {
        let one = PhotoEditSaveReadiness.refusal(["the Subject mask"])
        XCTAssertTrue(one.hasPrefix("Nothing was saved: the Subject mask is not ready"))
        XCTAssertTrue(one.contains("leave it out"))
        let two = PhotoEditSaveReadiness.refusal(["the Sky (Estimated) mask", "a layer image"])
        XCTAssertTrue(two.contains("the Sky (Estimated) mask and a layer image are not ready"))
        XCTAssertTrue(two.contains("leave them out"))
    }

    func testAnEditWithoutFoundPartsIsReadyAtOnce() async throws {
        let model = try await opened(try samplePhoto(), store: store())
        model.set(.exposure, 0.4)
        let missing = await model.missingSaveParts()
        XCTAssertNil(missing)
    }

    // MARK: 3. Reset in Masks, Retouch and Layers

    func testResetClearsMasksRetouchingAndLayers() async throws {
        let model = try await opened(try samplePhoto(), store: store())
        model.set(.exposure, 0.3)
        model.addMaskedGroup(.radial)
        model.set(.shadows, 20)
        model.document.retouch = [PhotoEditRetouchOperation(kind: .heal, target: PhotoEditPoint(0.3, 0.3), source: PhotoEditPoint(0.4, 0.3))]
        model.commit("Heal")
        model.addTextLayer()
        model.select(.local)
        XCTAssertTrue(model.isEdited(.local))
        XCTAssertTrue(model.isEdited(.retouch))
        XCTAssertTrue(model.isEdited(.layers))

        model.resetSection(.local)
        XCTAssertFalse(model.isEdited(.local))
        XCTAssertEqual(model.groupIndex, 0)
        XCTAssertEqual(model.document.global[.exposure], 0.3, "the whole-photo adjustments stay")
        XCTAssertEqual(model.history.undoLabel, "Reset Masks")

        model.resetSection(.retouch)
        XCTAssertFalse(model.isEdited(.retouch))
        model.resetSection(.layers)
        XCTAssertFalse(model.isEdited(.layers))
        XCTAssertNil(model.selectedLayerID)
        XCTAssertEqual(model.document.layers.count, 0)

        model.undo()
        XCTAssertEqual(model.document.layers.count, 1, "each reset can be undone")
    }

    // MARK: 4. The radial mask outline is where the mask is

    func testTheDrawnEllipseLiesOnTheRenderedOne() {
        let size = CGSize(width: 3000, height: 2000)
        let extent = CGRect(origin: .zero, size: size)
        let unit: CGFloat = 1000
        for rotation in [0.0, 30, 45, -60, 90, 135] {
            let centre = PhotoEditPoint(x: 0.3, y: 0.4)
            let t = PhotoEditMaskRenderer.radialTransform(centre: centre, radiusX: 0.2, radiusY: 0.08, rotation: rotation, extent: extent, unit: unit)
            let back = t.inverted()
            for step in 0..<16 {
                let angle = Double(step) / 16 * 2 * .pi
                let p = PhotoEditMaskRenderer.ellipsePoint(centre: centre, radiusX: 0.2, radiusY: 0.08, rotation: rotation, angle: angle, size: size)
                let ci = CGPoint(x: p.x * size.width, y: (1 - p.y) * size.height).applying(back)
                XCTAssertEqual(hypot(ci.x, ci.y), unit, accuracy: 0.5, "rotation \(rotation), angle \(angle)")
            }
        }
    }

    func testAPositiveTurnLeansTheWidthDownToTheRight() {
        // y down: at +45 degrees the width handle sits right of and below the centre.
        let p = PhotoEditMaskRenderer.ellipsePoint(centre: .centre, radiusX: 0.2, radiusY: 0.1, rotation: 45, angle: 0, size: CGSize(width: 1000, height: 1000))
        XCTAssertGreaterThan(p.x, 0.5)
        XCTAssertGreaterThan(p.y, 0.5)
    }

    // MARK: 11. A fixed crop ratio turns with the photo

    func testAFixedRatioTurnsWithThePhoto() {
        var g = PhotoEditGeometry()
        g.aspect = .r4x3
        g.crop = PhotoEditRect(x: 0, y: 0.1, width: 1, height: 0.8)
        let right = PhotoEditCropMath.turned(g, clockwise: true)
        XCTAssertEqual(right.aspect, .r3x4)
        XCTAssertEqual(PhotoEditCropMath.turned(right, clockwise: false).aspect, .r4x3)
        for (a, b) in [(PhotoEditAspect.r3x2, PhotoEditAspect.r2x3), (.r16x9, .r9x16), (.r4x3, .r3x4)] {
            XCTAssertEqual(a.turned, b)
            XCTAssertEqual(b.turned, a)
        }
        for same in [PhotoEditAspect.free, .original, .square] { XCTAssertEqual(same.turned, same) }
        for unpaired in [PhotoEditAspect.r4x5, .r5x7, .r65x24] { XCTAssertEqual(unpaired.turned, .free, "no 5:4 in the list: unlocked, not snapped back") }
    }

    func testTheTurnedRatioMatchesTheTurnedCrop() {
        var g = PhotoEditGeometry()
        let frame = CGSize(width: 6000, height: 4000)
        g.aspect = .r16x9
        g.crop = PhotoEditGeometryMath.centredCrop(ratio: 16.0 / 9, frame: frame)
        let turned = PhotoEditCropMath.turned(g, clockwise: true)
        let turnedFrame = PhotoEditGeometryMath.turnedSize(frame, quarterTurns: turned.quarterTurns)
        let pixels = turned.crop.width * Double(turnedFrame.width) / (turned.crop.height * Double(turnedFrame.height))
        XCTAssertEqual(pixels, try XCTUnwrap(turned.aspect.ratio(frame: turnedFrame)), accuracy: 0.01)
    }

    // MARK: 9. Batch Export to Files says what really happened

    func testBatchFilesSayWhatBecameOfThem() {
        let waiting = PhotoEditBatch.summary(applied: 0, exported: nil, destination: nil, problems: [], stopped: false, files: .waitingForFolder(12))
        XCTAssertEqual(waiting, "12 new files ready: choose a folder.")
        XCTAssertFalse(waiting.contains("Exported"), "nothing is exported before a folder is chosen")
        XCTAssertEqual(PhotoEditBatch.summary(applied: 2, exported: nil, destination: nil, problems: [], stopped: false, files: .moved(1)),
                       "Edit settings stored for 2 photos (their original files are unchanged). Exported 1 new file to the folder you chose.")
        XCTAssertEqual(PhotoEditBatch.summary(applied: 0, exported: nil, destination: nil, problems: [], stopped: false, files: .noFolderChosen),
                       "No files were exported: no folder was chosen.")
        XCTAssertTrue(PhotoEditBatch.summary(applied: 0, exported: nil, destination: nil, problems: [], stopped: true, files: .failed("The disk is full."))
            .hasPrefix("No files were exported: The disk is full."))
    }

    // MARK: 7. The stored history stays small, and is written off the main thread

    private func brushed(points: Int, exposure: Double) -> PhotoEditDocument {
        var doc = PhotoEditDocument()
        doc.global[.exposure] = exposure
        var group = PhotoEditAdjustmentGroup(name: "Brush")
        group[.exposure] = 0.5
        let stroke = PhotoEditBrushStroke(points: (0..<points).map { PhotoEditBrushPoint(x: Double($0) / Double(points), y: 0.5, pressure: 0.5) })
        group.mask = PhotoEditMask(components: [PhotoEditMaskComponent(shape: .brush(strokes: [stroke]))])
        doc.groups.append(group)
        return doc
    }

    func testStorageWeightCountsBrushPoints() {
        XCTAssertEqual(PhotoEditDocument().storageWeight, 1)
        XCTAssertEqual(brushed(points: 150, exposure: 0).storageWeight, 151)
    }

    func testAHeavyBrushHistoryIsTrimmedByWeight() {
        var h = PhotoEditHistory(initial: PhotoEditDocument())
        for i in 1...100 { h.commit(brushed(points: 6000, exposure: Double(i) / 100), label: "Paint \(i)") }
        let trimmed = h.trimmedForStorage()
        let weight = trimmed.entries.reduce(0) { $0 + $1.document.storageWeight }
        XCTAssertLessThanOrEqual(weight, PhotoEditHistory.persistedWeight)
        XCTAssertGreaterThan(trimmed.entries.count, 1, "recent steps are still kept")
        XCTAssertEqual(trimmed.current, h.current, "the current step is always kept")
        XCTAssertEqual(trimmed.entries.last?.label, "Paint 100", "the newest steps are the ones kept")

        // Undone far back: the redo steps furthest away go first, the current one stays.
        for _ in 0..<60 { h.undo() }
        let back = h.trimmedForStorage()
        XCTAssertEqual(back.current, h.current)
        XCTAssertLessThanOrEqual(back.entries.reduce(0) { $0 + $1.document.storageWeight }, PhotoEditHistory.persistedWeight)

        // One step heavier than the whole budget is still stored.
        var single = PhotoEditHistory(initial: brushed(points: PhotoEditHistory.persistedWeight * 2, exposure: 0))
        single.commit(PhotoEditDocument(), label: "Clear")
        single.undo()
        XCTAssertEqual(single.trimmedForStorage().current, single.current)
    }

    func testWritesHappenInOrderAndReadsWaitForThem() throws {
        let store = store()
        let id = PhotoEditSourceID.file(path: "Cam/IMG_0002.JPG")
        for i in 1...20 {
            var doc = PhotoEditDocument()
            doc.global[.exposure] = Double(i) / 10
            store.storeLater(PhotoEditRecord(source: id, sourceName: "IMG_0002.JPG", document: doc), source: id, failed: { _ in })
        }
        XCTAssertEqual(try XCTUnwrap(try store.load(id)).document.global[.exposure], 2, "the last write wins")
        store.storeLater(nil, source: id, failed: { _ in })
        XCTAssertFalse(store.hasEdit(id))
    }

    func testPersistingDoesNotEncodeOnTheMainThread() throws {
        let source = try String(contentsOf: URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("CameraTransfer/UI/Editor/Photo/PhotoEditorModel.swift"), encoding: .utf8)
        let persist = try XCTUnwrap(source.range(of: "func persistNow()"))
        let rest = String(source[persist.upperBound...].prefix(2000))
        XCTAssertTrue(rest.contains("store.storeLater("))
        XCTAssertFalse(rest.contains("try store.save("), "the history is encoded off the main thread")
    }

    // MARK: 8 and 14. Full-size renders: their own context, cancellable, never stale

    func testFullSizeSavesUseTheContextWithoutCaching() throws {
        let export = try String(contentsOf: URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("CameraTransfer/Core/Editor/Photo/PhotoEditExport.swift"), encoding: .utf8)
        // Saves draw on the no-caching save contexts (the GPU one in front, the processor one once the app left).
        XCTAssertTrue(export.contains("drawnSafely(gpu: service.gpuSaveContext, processor: service.processorSaveContext"))
        XCTAssertFalse(PhotoEditRenderService.shared.exportContext === PhotoEditRenderService.shared.context)
        XCTAssertFalse(PhotoEditRenderService.shared.gpuSaveContext === PhotoEditRenderService.shared.context)
        XCTAssertFalse(PhotoEditRenderService.shared.processorSaveContext === PhotoEditRenderService.shared.context)
        XCTAssertEqual(PhotoEditLUT.cacheCostLimit, 32 * 1024 * 1024)
    }

    func testAZoomTileOfAnOlderEditNeverShows() async throws {
        let model = try await opened(try samplePhoto(width: 1200, height: 800), store: store())
        let rect = PhotoEditRect(x: 0.25, y: 0.25, width: 0.25, height: 0.25)
        model.requestDetail(rect: rect, pixels: CGSize(width: 200, height: 200))
        await model.detailInProgress?.value
        XCTAssertNotNil(model.detailTile, "the tile renders")

        model.requestDetail(rect: rect, pixels: CGSize(width: 200, height: 200))
        let older = try XCTUnwrap(model.detailInProgress)
        model.set(.exposure, 1)
        XCTAssertNil(model.detailTile)
        // The older request has really ended (cancelled or not), so nothing can still arrive from it.
        await older.value
        XCTAssertNil(model.detailTile, "the tile asked for before the change was cancelled")
    }

    // MARK: 12. VoiceOver can crop on iPhone

    func testVoiceOverGetsTheCropEdgesOnIPhone() {
        XCTAssertEqual(PhotoEditorGeometryPanel.compactControls(voiceOver: false), ["Straighten", "Vertical", "Horizontal", "Aspect"])
        let spoken = PhotoEditorGeometryPanel.compactControls(voiceOver: true)
        XCTAssertEqual(spoken.last, "Edges")
        XCTAssertEqual(spoken.firstIndex(of: "Edges"), 4, "the panel shows the crop sliders for choice 4")
    }

    // MARK: Also: presentations on the root, single keys, Export to Files

    private func appSource(_ path: String) throws -> String {
        try String(contentsOf: URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("CameraTransfer/" + path), encoding: .utf8)
    }

    func testToolPanelsHangNoMenuAlertOrPickerThatARenderCanClose() throws {
        for file in ["UI/Editor/Photo/PhotoEditorMaskViews.swift", "UI/Editor/Photo/PhotoEditorLayerViews.swift"] {
            let text = try appSource(file)
            let plainMenus = text.components(separatedBy: "\n").filter { $0.contains(" Menu {") && !$0.contains("StableMenu") }
            XCTAssertEqual(plainMenus, [], file)
            XCTAssertFalse(text.contains(".alert("), file)
            XCTAssertFalse(text.contains("PhotosPicker(selection"), file)
        }
        let root = try appSource("UI/Editor/Photo/PhotoEditorView.swift")
        XCTAssertTrue(root.contains(".alert(\"Rename Mask\""))
        XCTAssertTrue(root.contains(".photosPicker(isPresented: $model.pickingLayerImage"))
        XCTAssertTrue(root.contains(".confirmationDialog(PhotoEditCloseWording.title"))
    }

    func testSingleKeyShortcutsAreOffWhileTyping() throws {
        let root = try appSource("UI/Editor/Photo/PhotoEditorView.swift")
        // The editor's keys come from the shortcut catalogue; every key without a modifier (except the
        // one that closes the editor) is refused while typing.
        XCTAssertTrue(root.contains("if entry.isBareKey && entry.action != \"close\" && singleKeysOff { return false }"))
        XCTAssertTrue(root.contains("model.isTypingText"))
        let bare = KeyShortcuts.entries(in: .photoEditor).filter(\.isBareKey)
        XCTAssertFalse(bare.isEmpty)
        XCTAssertTrue(try appSource("UI/Editor/Photo/PhotoEditorLayerViews.swift").contains("model.isTypingText = on"))
    }

    func testExportToFilesSaysWhenNothingWasExported() throws {
        let sheet = try appSource("UI/Editor/Photo/PhotoEditorSheets.swift")
        XCTAssertTrue(sheet.contains("onCancellation:"))
        XCTAssertTrue(sheet.contains("No file was exported: no folder was chosen."))
        XCTAssertTrue(sheet.contains("removeItem(at: exportedFile.deletingLastPathComponent())"), "only the folder this export made")
        XCTAssertTrue(try appSource("UI/Editor/Photo/PhotoEditBatchView.swift").contains("onCancellation:"))
    }

    // MARK: Night review: a second file in the same editor, kept edits, presets

    func testAnEditFromANewerVersionInPhotosIsNotOpenedAsThisAppsOwn() throws {
        let ours = PHAdjustmentData(formatIdentifier: PhotoEditPhotosFormat.identifier, formatVersion: PhotoEditPhotosFormat.version,
                                    data: try PhotoEditPhotosFormat.encode(brightened()))
        XCTAssertTrue(PhotoEditPhotosFormat.canOpen(ours))
        // Same format name, but a recipe this version cannot read (a newer schema, or damaged).
        let unreadable = PHAdjustmentData(formatIdentifier: PhotoEditPhotosFormat.identifier, formatVersion: PhotoEditPhotosFormat.version,
                                          data: Data("not a recipe".utf8))
        XCTAssertTrue(PhotoEditPhotosFormat.canHandle(unreadable))
        XCTAssertFalse(PhotoEditPhotosFormat.canOpen(unreadable),
                       "Photos would hand over the plain original and Save to Original would replace the newer edit without asking")
        XCTAssertEqual(PhotoEditExistingEdit.classify(hasAdjustments: true, ownAdjustmentData: PhotoEditPhotosFormat.canOpen(unreadable)),
                       .otherApp)
    }

    func testANewPhotoKeepsTheDateAndPlaceTheOriginalHasInPhotos() {
        let corrected = Date(timeIntervalSince1970: 1_800_000_000)
        let place = PhotoExporter.PhotosPlace(latitude: -40, longitude: -120, horizontalAccuracy: 500)
        XCTAssertEqual(PhotoEditSaver.carried(date: corrected, place: place, metadata: .all).date, corrected)
        XCTAssertEqual(PhotoEditSaver.carried(date: corrected, place: place, metadata: .all).place, place)
        XCTAssertEqual(PhotoEditSaver.carried(date: corrected, place: place, metadata: .withoutLocation).date, corrected)
        XCTAssertNil(PhotoEditSaver.carried(date: corrected, place: place, metadata: .withoutLocation).place)
        XCTAssertNil(PhotoEditSaver.carried(date: corrected, place: place, metadata: .none).date)
        let item = PhotoExporter.ExportItem(primary: URL(fileURLWithPath: "/tmp/IMG_0001-Edited.jpg"), kind: .photo, alternateRAW: nil)
        let entry = PhotoExporter.entry(for: item, camera: nil, creationDate: corrected, place: place)
        XCTAssertEqual(entry.creationDate, corrected, "the copy was dated from the file, not the date corrected in Photos")
        XCTAssertEqual(entry.place, place)
    }
}
