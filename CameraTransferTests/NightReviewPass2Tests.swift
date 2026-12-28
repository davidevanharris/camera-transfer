import XCTest
import Photos
@testable import CameraTransfer

/// Second review pass: the rules behind the fixes (PhotoKit itself is not reachable in unit tests).
final class NightReviewPass2Tests: XCTestCase {

    // MARK: T7 — only the owner's own iPhone photos stand for where the owner was

    func testOnlyPhotosAddedAsTheyWereTakenCountAsTheOwnersPosition() {
        let taken = Date(timeIntervalSince1970: 1_800_000_000)
        XCTAssertTrue(TravelOwnPhone.isOwn(sourceType: .typeUserLibrary, created: taken, added: taken.addingTimeInterval(2)),
                      "taken with the Camera: added at once")
        XCTAssertFalse(TravelOwnPhone.isOwn(sourceType: .typeUserLibrary, created: taken, added: taken.addingTimeInterval(3 * 86_400)),
                       "AirDropped or saved from Messages days later: someone else's position")
        XCTAssertFalse(TravelOwnPhone.isOwn(sourceType: .typeCloudShared, created: taken, added: taken),
                       "a Shared Album item is someone else's")
        XCTAssertFalse(TravelOwnPhone.isOwn(sourceType: .typeiTunesSynced, created: taken, added: nil))
        XCTAssertTrue(TravelOwnPhone.isOwn(sourceType: .typeUserLibrary, created: taken, added: nil),
                      "no added date (before iOS 26): only the library check")
        XCTAssertFalse(TravelOwnPhone.isOwn(sourceType: .typeUserLibrary, created: taken, added: taken.addingTimeInterval(-3600)),
                       "added long before it was taken: its date was changed, not taken here")
    }

    // MARK: T4 — dates changed by hand are shown, and can be left out

    func testADateChangedByHandIsToldFromATimeZone() {
        let reading = Date(timeIntervalSince1970: 1_800_000_000)
        // As imported: the reading in some zone (whole quarter hours).
        XCTAssertFalse(TravelFixPlanner.dateChangedByHand(current: reading.addingTimeInterval(-5 * 3600), cameraClock: reading, appWritten: nil))
        XCTAssertFalse(TravelFixPlanner.dateChangedByHand(current: reading.addingTimeInterval(5.75 * 3600), cameraClock: reading, appWritten: nil))
        // Changed in Photos by 7 minutes, or by more than any zone.
        XCTAssertTrue(TravelFixPlanner.dateChangedByHand(current: reading.addingTimeInterval(-5 * 3600 + 420), cameraClock: reading, appWritten: nil))
        XCTAssertTrue(TravelFixPlanner.dateChangedByHand(current: reading.addingTimeInterval(3 * 86_400), cameraClock: reading, appWritten: nil))
        // This app wrote it last (Adjust Capture Time by 7 minutes): not by hand; changed after that: by hand.
        let written = reading.addingTimeInterval(420)
        XCTAssertFalse(TravelFixPlanner.dateChangedByHand(current: written, cameraClock: reading, appWritten: written))
        XCTAssertTrue(TravelFixPlanner.dateChangedByHand(current: written.addingTimeInterval(3600), cameraClock: reading, appWritten: written))
    }

    func testThePreviewListsHandChangedDatesAndCanLeaveThemOut() {
        let reading = Date(timeIntervalSince1970: 1_800_000_000)
        let timeline = TravelTimeline(samples: [])
        let clock = CameraHomeClock(cameraKey: "sony", zoneIdentifier: "UTC", fixedOffsetSeconds: 3600, confirmed: true)
        let imported = TravelItem(id: "imported", cameraKey: "sony", cameraClock: reading, currentDate: reading, hasLocation: true)
        let byHand = TravelItem(id: "byHand", cameraKey: "sony", cameraClock: reading, currentDate: reading.addingTimeInterval(600),
                                hasLocation: true)
        let plan = TravelFixPlanner.plan(items: [imported, byHand], timeline: timeline, clocks: ["sony": clock], options: TravelOptions())
        XCTAssertEqual(plan.timeMoves, 2, "behaviour unchanged: both would move")
        XCTAssertEqual(plan.changedByHand, ["byHand"])
        let kept = plan.leavingDates(of: plan.changedByHand)
        XCTAssertEqual(kept.changes.map(\.id), ["imported"], "the hand-set date is left as it is")
        XCTAssertTrue(kept.changedByHand.isEmpty)
    }

    func testLeavingADateOutStillAddsItsLocation() {
        let location = TravelApproxLocation(latitude: 1, longitude: 2, radiusMetres: 300, method: .nearest, timeGap: 60)
        var plan = TravelPlan(total: 1)
        plan.changes = [TravelChange(id: "a", previousDate: Date(timeIntervalSince1970: 0), newDate: Date(timeIntervalSince1970: 3600),
                                     localOffsetSeconds: nil, localOffsetApproximate: false, location: location)]
        plan.changedByHand = ["a"]
        let kept = plan.leavingDates(of: ["a"])
        XCTAssertEqual(kept.changes.count, 1)
        XCTAssertNil(kept.changes[0].newDate)
        XCTAssertEqual(kept.changes[0].location, location)
    }

    // MARK: Library Tools — an expired change token keeps prints and subjects

    private func asset(_ id: String, at created: Int64, w: Int = 4000, edited: Bool = false, name: String? = nil,
                       raw: Bool = false) -> LTAsset {
        LTAsset(id: id, kind: .photo, created: created, width: w, height: 3000, edited: edited, name: name,
                rawName: raw ? name : nil, mainIsRAW: raw)
    }

    func testARebuildKeepsTheResultsOfPicturesThatDidNotChange() {
        let store = LTIndexStore(directory: FileManager.default.temporaryDirectory.appendingPathComponent("lt-\(UUID().uuidString)"))
        defer { try? FileManager.default.removeItem(at: store.directory) }
        let month = LTShardKey.key(for: 1_769_000_000)
        var manifest = LTIndexStore.Manifest()
        store.insert([asset("same", at: 1_769_000_000), asset("edited", at: 1_769_000_100), asset("gone", at: 1_769_000_200)], manifest: &manifest)
        store.saveManifest(manifest)
        let print = Data([1, 2, 3])
        store.savePrints(["same": print, "edited": print, "gone": print], month: month)
        let subject = LTSubjectResult(subject: nil, confidence: 0.5)
        store.saveSubjects(["same": subject, "edited": subject, "gone": subject], month: month)

        store.rebuildKeepingAnalysis()
        XCTAssertTrue(store.assets(month).isEmpty, "the records are made again")
        XCTAssertEqual(store.prints(month).count, 3, "results wait for the new pass")
        // An interrupted rebuild that is started again keeps what the results were made from.
        store.rebuildKeepingAnalysis()

        var rebuilt = LTIndexStore.Manifest()
        store.insert([asset("same", at: 1_769_000_000), asset("edited", at: 1_769_000_100, edited: true)], manifest: &rebuilt)
        store.saveManifest(rebuilt)
        store.finishRebuild(months: rebuilt.months)
        XCTAssertEqual(Set(store.prints(month).keys), ["same"], "kept for the unchanged picture only")
        XCTAssertEqual(Set(store.subjects(month).keys), ["same"])
        // A second finish (a normal pass) changes nothing.
        store.finishRebuild(months: rebuilt.months)
        XCTAssertEqual(Set(store.prints(month).keys), ["same"])
    }

    // MARK: Library Check — a RAW and its JPEG either side of a month boundary

    func testASplitPairAcrossAMonthBoundaryIsFound() {
        let boundary: Int64 = 1_769_904_000 // 1 Feb 2026 00:00 UTC
        let raw = asset("raw", at: boundary - 1, name: "DSC0001.ARW", raw: true)
        let jpeg = asset("jpeg", at: boundary, name: "DSC0001.JPG")
        XCTAssertNotEqual(LTShardKey.key(for: raw.created), LTShardKey.key(for: jpeg.created))
        var accumulator = LTHealthAccumulator(now: boundary + 86_400)
        accumulator.add(month: [asset("early", at: boundary - 86_400, name: "DSC0000.JPG"), raw])
        accumulator.add(month: [jpeg, asset("later", at: boundary + 600, name: "DSC0002.JPG")])
        let report = accumulator.report()
        XCTAssertEqual(report.items(.splitPairs).map(\.assetIDs), [["raw", "jpeg"]])
        XCTAssertTrue(report.items(.rawWithoutJPEG).isEmpty, "the RAW is not also listed as RAW-only")
    }

    func testARAWAtAMonthsEndWithNoJPEGIsStillListed() {
        let boundary: Int64 = 1_769_904_000
        var accumulator = LTHealthAccumulator(now: boundary + 86_400)
        accumulator.add(month: [asset("raw", at: boundary - 1, name: "DSC0001.ARW", raw: true)])
        XCTAssertEqual(accumulator.report().items(.rawWithoutJPEG).map(\.id), ["raw"], "listed even when no month follows")
        accumulator.add(month: [asset("other", at: boundary + 1, name: "DSC0009.JPG")])
        XCTAssertEqual(accumulator.report().items(.rawWithoutJPEG).map(\.id), ["raw"])
        XCTAssertTrue(accumulator.report().items(.splitPairs).isEmpty)
    }

    // MARK: Photo editor — the newer of this app's two edits opens, never silently

    private func edit(_ exposure: Double) -> PhotoEditDocument {
        var document = PhotoEditDocument()
        document.global[.exposure] = exposure
        return document
    }

    private func record(_ document: PhotoEditDocument, savedAt: Date) -> PhotoEditRecord {
        PhotoEditRecord(source: .photos(localIdentifier: "A/L0/001"), sourceName: "IMG_0001.HEIC", sourceSize: 3_000_000,
                        document: document,
                        saves: [PhotoEditSaveEvent(kind: .photosEdit, date: savedAt, asset: "A/L0/001", detail: "")])
    }

    func testANewerEditOfThisAppInPhotosWinsOverTheOneKeptHere() {
        let kept = record(edit(0.5), savedAt: Date(timeIntervalSince1970: 1_000))
        let plan = PhotoEditOpening.plan(record: kept, fileSize: 3_000_000, otherAppEdit: false, recipeFromPhotos: edit(1.0),
                                         recipeDate: Date(timeIntervalSince1970: 9_000))
        XCTAssertTrue(plan.document.sameEdit(as: edit(1.0)), "the edit saved later on another device opens")
        XCTAssertEqual(plan.note, PhotoEditOpening.photosNewerNote)
        XCTAssertTrue(plan.versions.contains { $0.document.sameEdit(as: edit(0.5)) }, "the one kept here is not lost")
    }

    func testTheKeptEditWinsWhenNewerAndThePhotosOneIsKept() {
        let kept = record(edit(0.5), savedAt: Date(timeIntervalSince1970: 9_000))
        let plan = PhotoEditOpening.plan(record: kept, fileSize: 3_000_000, otherAppEdit: false, recipeFromPhotos: edit(1.0),
                                         recipeDate: Date(timeIntervalSince1970: 1_000))
        XCTAssertTrue(plan.document.sameEdit(as: edit(0.5)))
        XCTAssertEqual(plan.note, PhotoEditOpening.localNewerNote)
        XCTAssertTrue(plan.versions.contains { $0.document.sameEdit(as: edit(1.0)) })

        let unknown = PhotoEditOpening.plan(record: kept, fileSize: 3_000_000, otherAppEdit: false, recipeFromPhotos: edit(1.0))
        XCTAssertEqual(unknown.note, PhotoEditOpening.unknownOrderNote, "an unknown order is said, not hidden")
    }

    func testTheSameEditInBothPlacesOpensQuietly() {
        let kept = record(edit(0.5), savedAt: Date(timeIntervalSince1970: 1_000))
        let plan = PhotoEditOpening.plan(record: kept, fileSize: 3_000_000, otherAppEdit: false, recipeFromPhotos: edit(0.5),
                                         recipeDate: Date(timeIntervalSince1970: 9_000))
        XCTAssertNil(plan.note)
        XCTAssertTrue(plan.document.sameEdit(as: edit(0.5)))
    }

    // MARK: Library Analysis — a run left "running" by a closed app goes on when the screen opens

    func testARunLeftRunningByAClosedAppGoesOnAsTheScreenSays() {
        var state = LARunState()
        state.phase = .running
        XCTAssertTrue(LAResumeRule.resumesOnReturn(state, isRunning: false), "the screen said: it goes on when the app is open again")
        XCTAssertFalse(LAResumeRule.resumesOnReturn(state, isRunning: true))
        state.phase = .paused
        state.pauseReason = .user
        XCTAssertFalse(LAResumeRule.resumesOnReturn(state, isRunning: false), "the person's Pause holds")
        state.pauseReason = .expired
        XCTAssertTrue(LAResumeRule.resumesOnReturn(state, isRunning: false))
        state.phase = .finished
        XCTAssertFalse(LAResumeRule.resumesOnReturn(state, isRunning: false))
    }

    // MARK: Keys on real buttons — off while typing and under a sheet

    func testKeysOnRealButtonsAreOffWhileTypingAndUnderASheet() {
        XCTAssertFalse(ShortcutHelp.isActive(KeyShortcuts.storyPlay, presenterKeysOn: true, whileTyping: true),
                       "Space in a text field types a space, it does not play the story")
        XCTAssertFalse(ShortcutHelp.isActive(KeyShortcuts.storyRemove, presenterKeysOn: false, whileTyping: false),
                       "Delete in the Save sheet does not remove a moment behind it")
        XCTAssertTrue(ShortcutHelp.isActive(KeyShortcuts.storyUndo, presenterKeysOn: true, whileTyping: true), "⌘Z still works")
        XCTAssertTrue(ShortcutHelp.isActive(KeyShortcuts.importMain, presenterKeysOn: true, whileTyping: false))
        XCTAssertFalse(ShortcutHelp.isActive(KeyShortcuts.importMain, presenterKeysOn: true, whileTyping: true),
                       "Return in a text field does not start an import")
    }
}
