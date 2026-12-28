import XCTest
import ImageIO
import UniformTypeIdentifiers
import PDFKit
@testable import CameraTransfer

// Overnight review: bugs proven with tests that use only what the app had before the fixes, so each one
// was run against the unfixed code first (it failed there) and passes with the fix. Synthetic data only.

// MARK: - Photo editor

@MainActor
final class NightReviewPhotoEditorTests: XCTestCase {
    private var folders: [URL] = []

    override func tearDown() {
        for folder in folders { try? FileManager.default.removeItem(at: folder) }
        folders = []
        super.tearDown()
    }

    private func temporaryFolder() -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("night-editor-\(UUID().uuidString)", isDirectory: true)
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

    /// Edit RAW Instead / Edit JPEG Instead opens the other file in the same editor. A mask group selected
    /// before stayed selected, past the end of the new file's groups: the next slider move crashed.
    func testOpeningTheOtherFileStartsAtTheMainGroup() async throws {
        let url = try samplePhoto()
        let model = try await opened(url, store: PhotoEditStore(directory: temporaryFolder()))
        model.addMaskedGroup(.radial)
        XCTAssertEqual(model.groupIndex, 1)
        await model.open()
        XCTAssertEqual(model.loadState, .ready)
        XCTAssertLessThan(model.groupIndex, model.document.groups.count, "a slider would write past the end of the groups")
        guard model.groupIndex < model.document.groups.count else { return }
        model.setLive(.exposure, 0.5)
    }

    /// The preview kept showing the file opened before, while saves rendered the new one.
    func testOpeningTheOtherFileShowsThatFile() async throws {
        let url = try samplePhoto(width: 300, height: 200)
        let model = try await opened(url, store: PhotoEditStore(directory: temporaryFolder()))
        let wide = try XCTUnwrap(model.base?.extent)
        XCTAssertGreaterThan(wide.width, wide.height)
        let portrait = try samplePhoto(name: "IMG_0002.JPG", width: 200, height: 300)
        try FileManager.default.removeItem(at: url)
        try FileManager.default.copyItem(at: portrait, to: url)
        await model.open()
        let tall = try XCTUnwrap(model.base?.extent)
        XCTAssertGreaterThan(tall.height, tall.width, "the preview still showed the file opened before")
    }

    /// Opening a photo that was edited in Photos since, then closing, deleted the edit kept in this app.
    func testOpeningAPhotoEditedElsewhereKeepsThisAppsEarlierEdit() {
        let record = PhotoEditRecord(source: .photos(localIdentifier: "A/L0/001"), sourceName: "IMG_0001.HEIC", sourceSize: 3_000_000,
                                     document: brightened())
        let plan = PhotoEditOpening.plan(record: record, fileSize: 3_000_000, otherAppEdit: true, recipeFromPhotos: nil)
        XCTAssertTrue(plan.document.isIdentity)
        XCTAssertTrue(plan.versions.contains { $0.document.sameEdit(as: brightened()) },
                      "closing would otherwise delete the only copy of the earlier settings")
    }

    /// One preset this version cannot read made every preset vanish, and saving a new one wiped them all.
    func testAPresetThisVersionCannotReadIsNeverWipedBySavingAnother() throws {
        let folder = temporaryFolder()
        let store = PhotoEditStore(directory: folder)
        try store.saveUserPresets([PhotoEditPreset(name: "Warm", document: brightened(), sections: [.light])])
        let url = folder.appendingPathComponent("presets.json")
        var array = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [Any])
        array.append(["name": 5, "future": true])
        try JSONSerialization.data(withJSONObject: array).write(to: url)

        let reopened = PhotoEditStore(directory: folder)
        XCTAssertEqual(reopened.userPresets().map(\.name), ["Warm"], "one unreadable preset hides none of the others")
        XCTAssertThrowsError(try reopened.saveUserPresets(reopened.userPresets() + [PhotoEditPreset(name: "New", document: brightened(),
                                                                                                    sections: [.light])]))
        let after = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [Any])
        XCTAssertEqual(after.count, 2)
    }

    /// Batch export left out an adjustment whose mask Vision did not find, and still reported success.
    func testBatchExportNeverLeavesOutAMaskVisionDidNotFind() throws {
        let url = try samplePhoto(width: 64, height: 64)
        var document = PhotoEditDocument()
        var group = PhotoEditAdjustmentGroup(name: "People")
        group[.exposure] = 1
        group.mask = PhotoEditMask(components: [PhotoEditMaskComponent(shape: .ai(.people))])
        document.groups.append(group)
        let result = PhotoEditBatch.export(url, document: document, options: PhotoEditExportOptions(), folder: temporaryFolder(),
                                           store: PhotoEditStore(directory: temporaryFolder()))
        XCTAssertNotNil(result.problem, "a gradient has no people: the export would silently lack the People adjustment")
        XCTAssertNil(result.file)
    }
}

// MARK: - Video editor

@MainActor
final class NightReviewVideoEditorTests: XCTestCase {
    private func t(_ seconds: Double) -> EditorTime { EditorTime(seconds: seconds) }
    private var root: URL!
    private var models: [VideoEditorModel] = []

    override func setUp() {
        super.setUp()
        root = FileManager.default.temporaryDirectory.appendingPathComponent("night-video-\(UUID().uuidString)", isDirectory: true)
    }

    override func tearDown() {
        for model in models { model.close() }
        models.removeAll()
        try? FileManager.default.removeItem(at: root)
        super.tearDown()
    }

    private func video(_ name: String, _ start: Double, _ end: Double, media: Double = 20) -> EditorClip {
        .video(.file("/tmp/\(name).mov"), range: EditorTimeRange(start: t(start), end: t(end)), mediaDuration: t(media), name: name)
    }

    private func makeModel() -> VideoEditorModel {
        var project = EditorProject(title: "Model")
        project.clips = [video("a", 2, 6), video("b", 0, 3)]
        let model = VideoEditorModel(project: project, store: EditorProjectStore(root: root))
        models.append(model)
        return model
    }

    /// A caption or stabilize job finishing during a drag was thrown away by the drag's next step.
    func testAnEditDuringADragIsNotUndoneByTheDrag() {
        let model = makeModel()
        let a = model.project.clips[0].id, b = model.project.clips[1].id
        model.beginGesture("Trim End")
        model.updateGesture { _ = $0.rippleTrimEnd(a, by: EditorTime(seconds: -0.5)) }
        model.edit("Delete") { _ = $0.deleteClips([b]) }
        model.updateGesture { _ = $0.rippleTrimEnd(a, by: EditorTime(seconds: -1)) }
        model.endGesture()
        XCTAssertEqual(model.project.clips.count, 1, "the deleted clip came back with the drag's next step")
    }

    /// A drag the system cancelled never ended; the next drag then started from the old snapshot.
    func testADragThatNeverEndedDoesNotRevertTheNextOne() {
        let model = makeModel()
        let b = model.project.clips[1].id
        model.beginGesture("Rename drag")
        model.updateGesture { $0.title = "After the first drag" }
        model.beginGesture("Trim")
        model.updateGesture { _ = $0.deleteClips([b]) }
        model.endGesture()
        XCTAssertEqual(model.project.title, "After the first drag")
        XCTAssertEqual(model.project.clips.count, 1)
    }

    /// A blade cut beside a transition shortened the transition and moved everything after the cut.
    func testACutBesideATransitionNeverMovesTheRestOfTheEdit() throws {
        var project = EditorProject(title: "T")
        project.clips = [video("a", 0, 10), video("b", 0, 10)]
        project.clips[0].transitionToNext = EditorTransition(kind: .crossDissolve, duration: t(1))
        let before = project.duration
        XCTAssertEqual(before, t(19))
        XCTAssertThrowsError(try project.split(at: t(9.4)), "a 0.4 s piece beside a 1 s dissolve")
        XCTAssertEqual(project.duration, before, "nothing after the cut may move")
        XCTAssertEqual(project.clips.count, 2, "a refused cut changes nothing")
        try project.split(at: t(14))
        XCTAssertEqual(project.duration, before)
        XCTAssertEqual(project.clips.count, 3)
    }
}

// MARK: - Learn

final class NightReviewLearnTests: XCTestCase {
    /// Opening the Manuals screen again while a manual's index was being made deleted the unfinished file;
    /// the build then failed and the manual was left unsearchable.
    func testTidyingDuringABuildKeepsTheIndex() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("learn-tidy-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let pdf = root.appendingPathComponent("manual.pdf")
        try makeManualPDF(pages: (0..<30).map { ["Page \($0) about autofocus and drive modes"] }, to: pdf)
        let store = LearnManualIndexStore(directory: root.appendingPathComponent("Index", isDirectory: true))
        let id = UUID()
        var tidied = false
        XCTAssertNoThrow(try store.build(id, pdf: pdf) { done, _ in
            if done >= 2, !tidied {
                tidied = true
                store.removeLeftovers(keeping: [id])
            }
        })
        XCTAssertTrue(tidied)
        XCTAssertTrue(store.isReady(id))
    }

    func testTidyStillRemovesAStoppedBuildsLeftover() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("learn-tidy-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = LearnManualIndexStore(directory: root)
        try store.prepareDirectory()
        let id = UUID()
        FileManager.default.createFile(atPath: store.partialURL(id).path, contents: Data("x".utf8))
        store.removeLeftovers(keeping: [id])
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.partialURL(id).path))
    }

    /// An unreadable profile came back empty while every photo stayed marked as read: it never filled again.
    func testAnUnreadableLearnProfileIsReadAgainFromTheStart() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("learn-store-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = LearnStore(directory: directory)
        store.markRead(["a"])
        store.update { $0.photos.photosRead = 1 }
        XCTAssertTrue(store.hasRead("a"))
        try Data("{\"photos\":".utf8).write(to: directory.appendingPathComponent("profile.json"))
        let reopened = LearnStore(directory: directory)
        XCTAssertEqual(reopened.load().photos.photosRead, 0)
        XCTAssertFalse(reopened.hasRead("a"), "an empty profile with every photo marked read never fills again")
    }

    /// About You asks the bank's three probes; the score counted two of them against four older checks, so
    /// a new photographer who got every one right never moved up a level.
    func testAllThreeProbesRightMovesUpFromJustStarting() {
        let bank = LearnQuizBank.shared
        var values: [String: [String]] = [LearnQuiz.level: ["new"]]
        for id in bank.probes {
            guard let question = bank.question(id), case .check(let correct) = question.asCheck.kind else { continue }
            values[id] = [correct]
        }
        let answers = LearnQuiz.finishAboutYou(values, previous: LearnAnswers(), now: Date(timeIntervalSince1970: 1_800_000_000))
        let result = LearnQuiz.score(answers)
        XCTAssertEqual(result.checksAnswered, bank.probes.count, "every probe asked is counted")
        XCTAssertEqual(result.level, .improving)
    }
}

// MARK: - Time left (outside review, round 2 #B19 and #B20), Fix Times date range

final class NightReviewTimeLeftTests: XCTestCase {
    /// #B19: a held retry rolls progress back; the figure must stay sane for the work really left.
    func testTimeLeftStaysSaneAfterProgressRollsBack() {
        var estimate = TimeEstimate()
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        let total = 1_000.0
        for second in 0...40 { estimate.add(done: Double(second), total: total, at: start.addingTimeInterval(Double(second))) }
        XCTAssertTrue(estimate.isSettled)
        estimate.add(done: 30, total: total, at: start.addingTimeInterval(41))
        for second in 42...120 {
            estimate.add(done: 30 + Double(second - 41), total: total, at: start.addingTimeInterval(Double(second)))
            guard let shown = estimate.shownSeconds else { continue }
            let truth = total - (30 + Double(second - 41))
            XCTAssertGreaterThan(shown, truth / 3, "at \(second) s: \(estimate.text)")
            XCTAssertLessThan(shown, truth * 3, "at \(second) s: \(estimate.text)")
        }
    }

    /// #B20: with a report only every 20 s, a figure still appears within 80 s.
    func testTimeLeftAppearsWithSparseReports() {
        var estimate = TimeEstimate()
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        var shownAt: TimeInterval?
        for step in 0...10 {
            let t = Double(step) * 20
            estimate.add(done: t, total: 10_000, at: start.addingTimeInterval(t))
            if shownAt == nil, estimate.isSettled { shownAt = t }
        }
        XCTAssertNotNil(shownAt)
        XCTAssertLessThanOrEqual(shownAt ?? .infinity, 80)
    }
}

@MainActor
final class NightReviewTravelScopeTests: XCTestCase {
    /// Fix Times' date range kept the time of day the pickers opened at: the first and last days were cut.
    func testADateRangeCoversWholeDays() throws {
        let calendar = Calendar.current
        let afternoon = try XCTUnwrap(calendar.date(from: DateComponents(year: 2030, month: 3, day: 9, hour: 15)))
        let model = TravelTimesModel(library: TravelSampleLibrary(), mode: .library,
                                     defaults: try XCTUnwrap(UserDefaults(suiteName: "night-travel-scope")), clocks: [:], now: afternoon)
        model.start = try XCTUnwrap(calendar.date(from: DateComponents(year: 2030, month: 3, day: 1, hour: 15)))
        model.end = afternoon
        guard case .dates(let from, let to) = model.scope else { return XCTFail("not a date range") }
        XCTAssertEqual(from, calendar.date(from: DateComponents(year: 2030, month: 3, day: 1)), "1 March before 15:00 was left out")
        XCTAssertEqual(to, calendar.date(from: DateComponents(year: 2030, month: 3, day: 10)), "9 March after 15:00 was left out")
    }
}
