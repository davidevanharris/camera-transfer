import XCTest
import Photos
@testable import CameraTransfer

final class PhotoEditModelTests: XCTestCase {

    private func edited() -> PhotoEditDocument {
        var doc = PhotoEditDocument()
        doc.global[.exposure] = 0.7
        doc.global[.contrast] = 20
        doc.global[.hslSaturation(.blue)] = -30
        doc.global.curves.rgb = PhotoEditCurve(points: [PhotoEditCurvePoint(0, 0), PhotoEditCurvePoint(0.5, 0.6), PhotoEditCurvePoint(1, 1)])
        doc.develop.temperature = 5200
        doc.geometry.crop = PhotoEditRect(x: 0.1, y: 0.1, width: 0.8, height: 0.7)
        doc.geometry.straighten = 2.5
        var local = PhotoEditAdjustmentGroup(name: "Sky")
        local[.exposure] = -0.5
        local.mask = PhotoEditMask(components: [
            PhotoEditMaskComponent(shape: .linear(start: PhotoEditPoint(0.5, 0), end: PhotoEditPoint(0.5, 0.5))),
            PhotoEditMaskComponent(operation: .subtract, shape: .ai(.subject)),
            PhotoEditMaskComponent(shape: .brush(strokes: [PhotoEditBrushStroke(points: [PhotoEditBrushPoint(x: 0.2, y: 0.2, pressure: 0.5)])]))
        ])
        doc.groups.append(local)
        doc.retouch = [PhotoEditRetouchOperation(kind: .heal, target: PhotoEditPoint(0.3, 0.3), source: PhotoEditPoint(0.4, 0.3))]
        doc.layers = [PhotoEditLayer(name: "Title", content: .text(PhotoEditTextContent(text: "Hello")))]
        doc.modified = Date(timeIntervalSince1970: 1_800_000_000)
        return doc
    }

    // MARK: Recipe

    func testRoundTripKeepsEveryPart() throws {
        let doc = edited()
        let decoded = try PhotoEditDocument.decode(try doc.encoded())
        XCTAssertEqual(decoded, doc)
        XCTAssertEqual(decoded.groups.count, 2)
        XCTAssertEqual(decoded.global[.exposure], 0.7, accuracy: 1e-9)
    }

    func testUneditedRecipesAreEqual() {
        XCTAssertEqual(PhotoEditDocument(), PhotoEditDocument())
        XCTAssertEqual(PhotoEditDocument().global.id, PhotoEditAdjustmentGroup.globalID)
        var other = PhotoEditDocument(groups: [PhotoEditAdjustmentGroup(name: "x")])
        XCTAssertEqual(other.global.id, PhotoEditAdjustmentGroup.globalID, "the first group is always the global one")
        other.groups[0].name = "Global"
        XCTAssertEqual(other, PhotoEditDocument())
    }

    func testDefaultsAreNotStored() {
        var group = PhotoEditAdjustmentGroup()
        group[.exposure] = 1
        group[.exposure] = 0
        group[.levelsInputWhite] = 100
        XCTAssertTrue(group.values.isEmpty)
        XCTAssertTrue(group.isIdentity)
        XCTAssertTrue(PhotoEditDocument().isIdentity)
    }

    func testValuesAreClampedToTheirRange() {
        var group = PhotoEditAdjustmentGroup()
        group[.contrast] = 500
        XCTAssertEqual(group[.contrast], 100)
        group[.exposure] = -.infinity
        XCTAssertEqual(group[.exposure], 0, "a non-finite value falls back to the default")
    }

    func testMissingFieldsTakeDefaults() throws {
        let json = #"{"groups":[{"values":{"light.exposure":1.5}}]}"#
        let doc = try PhotoEditDocument.decode(Data(json.utf8))
        XCTAssertEqual(doc.schema, PhotoEditDocument.currentSchema)
        XCTAssertEqual(doc.global[.exposure], 1.5)
        XCTAssertEqual(doc.global[.levelsInputWhite], 100)
        XCTAssertTrue(doc.geometry.isIdentity)
        XCTAssertTrue(doc.develop.isDefault)
        XCTAssertTrue(doc.develop.lensCorrection)
    }

    func testEmptyRecipeStillHasAGlobalGroup() throws {
        let doc = try PhotoEditDocument.decode(Data("{}".utf8))
        XCTAssertEqual(doc.groups.count, 1)
        XCTAssertTrue(doc.isIdentity)
    }

    func testNewerSchemaIsRefused() {
        let json = #"{"schema":99,"groups":[]}"#
        XCTAssertThrowsError(try PhotoEditDocument.decode(Data(json.utf8))) { error in
            XCTAssertEqual(error as? PhotoEditDocumentError, .newerVersion(99))
        }
    }

    func testDamagedRecipeIsUnreadableNotEmpty() {
        XCTAssertThrowsError(try PhotoEditDocument.decode(Data("{\"groups\": 7}".utf8))) { error in
            guard case .unreadable = error as? PhotoEditDocumentError else { return XCTFail("\(error)") }
        }
    }

    func testUnknownParameterKeysSurviveARoundTrip() throws {
        let json = #"{"groups":[{"values":{"light.exposure":1,"future.magic":42}}]}"#
        let doc = try PhotoEditDocument.decode(Data(json.utf8))
        let again = try PhotoEditDocument.decode(try doc.encoded())
        XCTAssertEqual(again.global.values["future.magic"], 42)
    }

    func testMigrationRemovesAMaskFromTheGlobalGroup() throws {
        var doc = PhotoEditDocument()
        doc.groups[0].mask = PhotoEditMask(components: [PhotoEditMaskComponent(shape: .ai(.people))])
        let decoded = try PhotoEditDocument.decode(try doc.encoded())
        XCTAssertNil(decoded.global.mask)
    }

    func testSectionsOfKeys() {
        XCTAssertEqual(PhotoEditParam.exposure.section, .light)
        XCTAssertEqual(PhotoEditParam.hslHue(.aqua).section, .hsl)
        XCTAssertEqual(PhotoEditParam.gradeBalance.section, .grading)
        XCTAssertEqual(PhotoEditParam("detail.something.new").section, .detail)
        XCTAssertNil(PhotoEditParam("nonsense").section)
        // Every catalogued parameter is in the section its key says.
        for spec in PhotoEditParams.all {
            XCTAssertEqual(spec.param.section, spec.section, spec.param.rawValue)
            XCTAssertTrue(spec.range.contains(spec.defaultValue), spec.param.rawValue)
        }
    }

    func testValueWording() throws {
        let ev = try XCTUnwrap(PhotoEditParam.exposure.spec)
        XCTAssertEqual(ev.format(0.5), "+0.50 EV")
        XCTAssertEqual(ev.format(-1), "\u{2212}1.00 EV")
        XCTAssertEqual(ev.format(0), "0.00 EV")
        let contrast = try XCTUnwrap(PhotoEditParam.contrast.spec)
        XCTAssertEqual(contrast.format(25), "+25")
        XCTAssertEqual(contrast.format(-25), "-25")
        XCTAssertEqual(try XCTUnwrap(PhotoEditParam.gradeHue(.shadows).spec).format(210), "210\u{00B0}")
        XCTAssertEqual(try XCTUnwrap(PhotoEditParam.monochrome.spec).format(1), "On")
    }

    func testResetOneSection() {
        var group = PhotoEditAdjustmentGroup()
        group[.exposure] = 1
        group[.saturation] = 20
        group.curves.red = PhotoEditCurve(points: [PhotoEditCurvePoint(0, 0.1), PhotoEditCurvePoint(1, 1)])
        group.reset(.light)
        XCTAssertEqual(group[.exposure], 0)
        XCTAssertEqual(group[.saturation], 20)
        group.reset(.curve)
        XCTAssertTrue(group.curves.isIdentity)
        XCTAssertFalse(group.isIdentity(in: .color))
        XCTAssertTrue(group.isIdentity(in: .light))
    }

    func testCurveNormalisation() {
        let c = PhotoEditCurve(points: [PhotoEditCurvePoint(1, 1), PhotoEditCurvePoint(0.5, 0.7), PhotoEditCurvePoint(0.505, 0.8), PhotoEditCurvePoint(-1, 0)]).normalised()
        XCTAssertEqual(c.points.map(\.x), [0, 0.505, 1])
        XCTAssertEqual(c.points[1].y, 0.8)
        let single = PhotoEditCurve(points: [PhotoEditCurvePoint(0.5, 0.6)]).normalised()
        XCTAssertEqual(single.points.count, 3)
        XCTAssertTrue(PhotoEditCurve(points: []).normalised().isIdentity)
    }

    // MARK: History

    func testUndoRedoAndBranching() {
        var h = PhotoEditHistory(initial: PhotoEditDocument())
        XCTAssertFalse(h.canUndo)
        var a = PhotoEditDocument(); a.global[.exposure] = 1
        var b = a; b.global[.contrast] = 10
        var c = a; c.global[.saturation] = -20
        XCTAssertTrue(h.commit(a, label: "Exposure"))
        XCTAssertTrue(h.commit(b, label: "Contrast"))
        XCTAssertEqual(h.undoLabel, "Contrast")
        XCTAssertEqual(h.undo(), a)
        XCTAssertEqual(h.redoLabel, "Contrast")
        XCTAssertEqual(h.redo(), b)
        h.undo()
        XCTAssertTrue(h.commit(c, label: "Saturation"))
        XCTAssertFalse(h.canRedo, "a new change after undo drops the redo branch")
        XCTAssertEqual(h.entries.map(\.label), ["Opened", "Exposure", "Saturation"])
        XCTAssertEqual(h.undo(), a)
        XCTAssertEqual(h.undo(), PhotoEditDocument())
        XCTAssertNil(h.undo())
    }

    func testCommittingTheSameRecipeRecordsNothing() {
        var h = PhotoEditHistory(initial: PhotoEditDocument())
        var same = PhotoEditDocument()
        same.modified = Date()
        XCTAssertFalse(h.commit(same, label: "Nothing"))
        XCTAssertEqual(h.entries.count, 1)
    }

    func testHistoryIsUnlimitedInMemoryAndTrimmedOnDisk() throws {
        var h = PhotoEditHistory(initial: PhotoEditDocument())
        for i in 1...260 {
            var d = PhotoEditDocument()
            d.global[.exposure] = Double(i) / 100
            h.commit(d, label: "Step \(i)")
        }
        XCTAssertEqual(h.entries.count, 261)
        for _ in 0..<260 { h.undo() }
        XCTAssertEqual(h.current, PhotoEditDocument(), "every step can be undone")
        for _ in 0..<100 { h.redo() }
        let trimmed = h.trimmedForStorage()
        XCTAssertEqual(trimmed.entries.count, PhotoEditHistory.persistedTail)
        XCTAssertEqual(trimmed.current, h.current, "the current step is always kept")
        let decoded = try JSONDecoder().decode(PhotoEditHistory.self, from: try JSONEncoder().encode(trimmed))
        XCTAssertEqual(decoded, trimmed)
    }

    func testJumpToAHistoryStep() throws {
        var h = PhotoEditHistory(initial: PhotoEditDocument())
        var a = PhotoEditDocument(); a.global[.exposure] = 1
        var b = a; b.global[.contrast] = 30
        h.commit(a, label: "A")
        h.commit(b, label: "B")
        let first = try XCTUnwrap(h.entries.first)
        XCTAssertEqual(h.jump(to: first.id), PhotoEditDocument())
        XCTAssertTrue(h.canRedo)
        XCTAssertEqual(h.redo(), a)
    }

    // MARK: Copy, paste, presets

    func testPasteOnlyChosenSections() {
        let source = edited()
        var target = PhotoEditDocument()
        target.global[.saturation] = 40
        target.geometry.quarterTurns = 1
        let result = PhotoEditSync.apply(source, to: target, sections: [.light, .curve], bothRAW: true)
        XCTAssertEqual(result.global[.exposure], 0.7)
        XCTAssertEqual(result.global[.contrast], 20)
        XCTAssertEqual(result.global.curves, source.global.curves)
        XCTAssertEqual(result.global[.saturation], 40, "colour not chosen: kept")
        XCTAssertEqual(result.global[.hslSaturation(.blue)], 0, "HSL not chosen: not copied")
        XCTAssertEqual(result.geometry.quarterTurns, 1)
        XCTAssertEqual(result.groups.count, 1)
        XCTAssertTrue(result.retouch.isEmpty)
    }

    func testPastingALightSectionReplacesItCompletely() {
        var source = PhotoEditDocument()
        source.global[.exposure] = 1
        var target = PhotoEditDocument()
        target.global[.shadows] = 50
        let result = PhotoEditSync.apply(source, to: target, sections: [.light])
        XCTAssertEqual(result.global[.shadows], 0, "the pasted section is the source's, not a merge")
    }

    func testPastingLocalGroupsGivesNewIdentities() {
        let source = edited()
        let result = PhotoEditSync.apply(source, to: PhotoEditDocument(), sections: [.local, .retouch, .layers, .geometry])
        XCTAssertEqual(result.groups.count, 2)
        XCTAssertNotEqual(result.groups[1].id, source.groups[1].id)
        XCTAssertEqual(result.groups[1].mask, source.groups[1].mask)
        XCTAssertNotEqual(result.retouch[0].id, source.retouch[0].id)
        XCTAssertNotEqual(result.layers[0].id, source.layers[0].id)
        XCTAssertEqual(result.geometry, source.geometry)
    }

    func testRAWWhiteBalanceIsNotPastedOntoAJPEG() {
        var source = PhotoEditDocument()
        source.develop.temperature = 3000
        source.develop.boost = 0.5
        let toJPEG = PhotoEditSync.apply(source, to: PhotoEditDocument(), sections: [.rawDevelop], bothRAW: false)
        XCTAssertNil(toJPEG.develop.temperature)
        XCTAssertEqual(toJPEG.develop.boost, 0.5)
        let toRAW = PhotoEditSync.apply(source, to: PhotoEditDocument(), sections: [.rawDevelop], bothRAW: true)
        XCTAssertEqual(toRAW.develop.temperature, 3000)
    }

    func testEditedSections() {
        let sections = PhotoEditSync.editedSections(edited())
        XCTAssertTrue(sections.isSuperset(of: [.rawDevelop, .light, .curve, .hsl, .geometry, .local, .retouch, .layers]))
        XCTAssertFalse(sections.contains(.grading))
        XCTAssertTrue(PhotoEditSync.editedSections(PhotoEditDocument()).isEmpty)
    }

    func testBuiltInPresetsApplyOnlyTheirSections() {
        XCTAssertFalse(PhotoEditPreset.builtIn.isEmpty)
        XCTAssertEqual(Set(PhotoEditPreset.builtIn.map(\.id)).count, PhotoEditPreset.builtIn.count)
        var target = PhotoEditDocument()
        target.geometry.straighten = 3
        target.global[.texture] = 30
        for preset in PhotoEditPreset.builtIn {
            let result = preset.apply(to: target, bothRAW: false)
            XCTAssertEqual(result.geometry.straighten, 3, preset.name)
            XCTAssertEqual(result.global[.texture], 30, preset.name)
            XCTAssertFalse(result.isIdentity, preset.name)
        }
    }

    // MARK: Storage

    private func temporaryStore() -> PhotoEditStore {
        PhotoEditStore(directory: FileManager.default.temporaryDirectory.appendingPathComponent("edit-store-\(UUID().uuidString)"))
    }

    func testStoreRoundTrip() throws {
        let store = temporaryStore()
        let id = PhotoEditSourceID.file(path: "Ricoh GR IV/R0001234.DNG")
        XCTAssertNil(try store.load(id))
        var history = PhotoEditHistory(initial: PhotoEditDocument())
        history.commit(edited(), label: "Everything")
        let record = PhotoEditRecord(source: id, sourceName: "R0001234.DNG", sourceSize: 25_000_000, document: edited(), history: history,
                                     versions: [PhotoEditNamedVersion(name: "Warm", document: edited())],
                                     saves: [PhotoEditSaveEvent(kind: .newPhoto, date: Date(timeIntervalSince1970: 1), asset: "A/L0/001", detail: "HEIC")])
        try store.save(record)
        XCTAssertTrue(store.hasEdit(id))
        let loaded = try XCTUnwrap(try store.load(id))
        XCTAssertEqual(loaded, record)
        XCTAssertEqual(store.allRecords().count, 1)
        try store.delete(id)
        XCTAssertNil(try store.load(id))
        XCTAssertFalse(store.hasEdit(id))
    }

    func testStoreRefusesARecipeFromANewerVersion() throws {
        let store = temporaryStore()
        let id = PhotoEditSourceID.photos(localIdentifier: "ABC/L0/001")
        try FileManager.default.createDirectory(at: store.url(for: id).deletingLastPathComponent(), withIntermediateDirectories: true)
        let json = #"{"source":{"photos":{"localIdentifier":"ABC/L0/001"}},"document":{"schema":7}}"#
        try Data(json.utf8).write(to: store.url(for: id))
        XCTAssertThrowsError(try store.load(id)) { error in
            XCTAssertEqual(error as? PhotoEditDocumentError, .newerVersion(7))
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: store.url(for: id).path), "left as it is")
    }

    func testADamagedHistoryNeverCostsTheEdit() throws {
        let store = temporaryStore()
        let id = PhotoEditSourceID.file(path: "a.jpg")
        let doc = edited()
        let record = PhotoEditRecord(source: id, sourceName: "a.jpg", document: doc)
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: try PhotoEditDocument.encoder().encode(record)) as? [String: Any])
        object["history"] = ["entries": []]
        try FileManager.default.createDirectory(at: store.url(for: id).deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONSerialization.data(withJSONObject: object).write(to: store.url(for: id))
        let loaded = try XCTUnwrap(try store.load(id))
        XCTAssertEqual(loaded.document, doc)
        XCTAssertNil(loaded.history)
    }

    func testSourceIdentity() {
        let docs = URL(fileURLWithPath: "/nonexistent-edit-test-root/Docs", isDirectory: true)
        let inside = PhotoEditSourceID.forFile(docs.appendingPathComponent("Sony/DSC0001.ARW"), documents: docs)
        XCTAssertEqual(inside, .file(path: "Sony/DSC0001.ARW"))
        let outside = PhotoEditSourceID.forFile(URL(fileURLWithPath: "/nonexistent-edit-test-other/x.jpg"), documents: docs)
        XCTAssertEqual(outside, .file(path: "/nonexistent-edit-test-other/x.jpg"))
        XCTAssertNotEqual(inside.storageName, outside.storageName)
        XCTAssertEqual(inside.storageName, PhotoEditSourceID.file(path: "Sony/DSC0001.ARW").storageName)
        XCTAssertTrue(inside.storageName.hasSuffix(".json"))
        XCTAssertFalse(PhotoEditSourceID.photos(localIdentifier: "a/b").storageName.contains("/"))
    }

    func testUserPresetsAreStoredBuiltInsAreNot() throws {
        let store = temporaryStore()
        var doc = PhotoEditDocument()
        doc.global[.vibrance] = 30
        let mine = PhotoEditPreset(name: "Mine", document: doc, sections: [.color])
        try store.saveUserPresets(PhotoEditPreset.builtIn + [mine])
        XCTAssertEqual(store.userPresets(), [mine])
        XCTAssertEqual(store.allPresets().count, PhotoEditPreset.builtIn.count + 1)
    }

    // MARK: Photos adjustment data

    func testRecipeInPhotosAdjustmentDataRoundTrips() throws {
        let doc = edited()
        let data = try PhotoEditPhotosFormat.encode(doc)
        XCTAssertLessThan(data.count, try doc.encoded().count, "compressed")
        XCTAssertEqual(try PhotoEditPhotosFormat.decode(data), doc)
        let ours = PHAdjustmentData(formatIdentifier: PhotoEditPhotosFormat.identifier, formatVersion: PhotoEditPhotosFormat.version, data: data)
        XCTAssertTrue(PhotoEditPhotosFormat.canHandle(ours))
        let other = PHAdjustmentData(formatIdentifier: "com.apple.photo", formatVersion: "1.0", data: Data())
        XCTAssertFalse(PhotoEditPhotosFormat.canHandle(other))
    }

    func testSaveWordingIsExactAboutWhatChanges() {
        XCTAssertTrue(PhotoEditSaveWording.newPhotoDetail(format: "HEIC").contains("original stays unchanged"))
        XCTAssertTrue(PhotoEditSaveWording.originalDetail.contains("Revert"))
        XCTAssertTrue(PhotoEditSaveWording.originalDetail.contains("file in this app is not changed"))
        XCTAssertTrue(PhotoEditSaveWording.keepDetail.contains("not pixels"))
    }
}
