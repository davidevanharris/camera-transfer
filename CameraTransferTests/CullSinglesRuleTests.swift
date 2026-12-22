import XCTest
@testable import CameraTransfer

/// A source with no bursts shows its single photos by itself, and the footer offers "Show N single photos".
/// All data is synthetic.
@MainActor
final class CullSinglesRuleTests: XCTestCase {
    private var folder: URL!
    private let base = 1_700_000_000.0
    private var started: [CullSessionModel] = []

    override func setUp() {
        super.setUp()
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("cull-singles-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        GentleScroll.shared.reset()
    }

    override func tearDown() {
        for model in started { model.close() }
        started = []
        GentleScroll.shared.reset()
        try? FileManager.default.removeItem(at: folder)
        super.tearDown()
    }

    private func makeModel() -> CullSessionModel {
        let defaults = UserDefaults(suiteName: "cull-singles-\(UUID().uuidString)")!
        let model = CullSessionModel(analyzer: FakeAnalyzer(),
                                     cache: CullAnalysisCache(directory: folder),
                                     decisionStore: CullDecisionStore(directory: folder),
                                     burstEditStore: CullBurstEditStore(directory: folder),
                                     cameraFilterStore: CullCameraFilterStore(defaults: defaults),
                                     favoriteStore: CullFavoriteStore(directory: folder))
        model.makeBackgroundWork = { nil }
        model.speciesEnabled = { false }
        started.append(model)
        return model
    }

    private func shot(_ name: String, at time: Double) -> CullItem {
        let date = Date(timeIntervalSince1970: time)
        return CullItem(id: .file(filename: name + ".JPG", captureDate: date, size: 100), name: name, captureDate: date,
                        cameraKey: "OM-3", cameraName: "OM-3")
    }

    /// `bursts` bursts of 4 frames (0.1 s apart, 10 minutes between bursts), then `singles` singles 10 minutes apart.
    private func shots(bursts: Int, singles: Int) -> [CullItem] {
        var list: [CullItem] = []
        for b in 0..<bursts {
            for f in 0..<4 { list.append(shot("B\(b)F\(f)", at: base + Double(b) * 600 + Double(f) * 0.1)) }
        }
        for s in 0..<singles { list.append(shot("S\(s)", at: base + 1_000_000 + Double(s) * 600)) }
        return list
    }

    private func waitUntil(_ seconds: TimeInterval = 40, _ condition: () -> Bool) async {
        let end = Date().addingTimeInterval(seconds)
        while !condition(), Date() < end { try? await Task.sleep(nanoseconds: 20_000_000) }
    }

    // MARK: The pure rule

    func testRuleShowsSinglesOnlyWhenThereIsNoBurst() {
        XCTAssertTrue(CullSinglesRule.shouldShowAutomatically(burstSizes: [1, 1, 1]))
        XCTAssertFalse(CullSinglesRule.shouldShowAutomatically(burstSizes: [1, 3, 1]))
        XCTAssertFalse(CullSinglesRule.shouldShowAutomatically(burstSizes: []), "an empty source shows nothing new")
    }

    func testRuleAnySourceOfShowingWins() {
        XCTAssertFalse(CullSinglesRule.showsSingles(preference: false, forced: false, shownForThisSource: false))
        XCTAssertTrue(CullSinglesRule.showsSingles(preference: true, forced: false, shownForThisSource: false))
        XCTAssertTrue(CullSinglesRule.showsSingles(preference: false, forced: true, shownForThisSource: false))
        XCTAssertTrue(CullSinglesRule.showsSingles(preference: false, forced: false, shownForThisSource: true))
    }

    func testButtonWording() {
        XCTAssertEqual(CullScreenWording.showSinglesButton(count: 1), "Show 1 single photo")
        XCTAssertEqual(CullScreenWording.showSinglesButton(count: 12), "Show 12 single photos")
    }

    // MARK: In a session

    func testSourceWithNoBurstsShowsItsSinglePhotos() async {
        let model = makeModel()
        model.start(FakeCullSource(items: shots(bursts: 0, singles: 5)))
        await waitUntil { model.visibleBursts.count == 5 && model.phase == .finished && model.visibleBursts.allSatisfy(\.isReady) }
        XCTAssertTrue(model.showSingles)
        XCTAssertTrue(model.singlesShownForThisSource)
        XCTAssertEqual(model.visibleBursts.count, 5)
        XCTAssertEqual(model.hiddenSinglesCount, 0)
        XCTAssertTrue(model.visibleBursts.allSatisfy(\.isReady), "the singles are analyzed too")
    }

    func testSourceWithBurstsStillHidesSinglesUntilAsked() async {
        let model = makeModel()
        model.start(FakeCullSource(items: shots(bursts: 2, singles: 3)))
        await waitUntil { model.phase == .finished }
        XCTAssertFalse(model.showSingles)
        XCTAssertEqual(model.visibleBursts.count, 2)
        XCTAssertEqual(model.hiddenSinglesCount, 3)

        model.showSinglesForThisSource()
        XCTAssertTrue(model.showSingles)
        XCTAssertEqual(model.hiddenSinglesCount, 0)
        await waitUntil { model.phase == .finished && model.visibleBursts.count == 5 }
        XCTAssertEqual(model.visibleBursts.count, 5)
    }

    func testTheChoiceIsForThisSourceOnly() async {
        let model = makeModel()
        model.start(FakeCullSource(items: shots(bursts: 0, singles: 2)))
        await waitUntil { model.showSingles && model.phase == .finished }
        XCTAssertTrue(model.singlesShownForThisSource)

        model.start(FakeCullSource(items: shots(bursts: 1, singles: 2)))
        XCTAssertFalse(model.singlesShownForThisSource, "a new source starts from the Cull Options switch")
        await waitUntil { model.phase == .finished && !model.bursts.isEmpty }
        XCTAssertFalse(model.showSingles)
        XCTAssertEqual(model.hiddenSinglesCount, 2)
    }
}

/// Round three labels (E3-11, E2-06): what a button does, and one name for each Photos access level.
final class RoundThreeLabelTests: XCTestCase {
    func testAcceptShowsWhatItChanges() {
        XCTAssertEqual(CullBulkWording.acceptTitle((keep: 2, reject: 14)), "Accept: Keep 2, Reject 14")
        XCTAssertEqual(CullBulkWording.acceptButtonTitle((keep: 2, reject: 14), isReady: false), "Analyzing\u{2026}")
    }

    func testOneNameForEachPhotosAccessLevel() {
        XCTAssertEqual(PhotoAccessMode.addOnly.label, "Add to Photos only")
        XCTAssertEqual(PhotoAccessMode.fullLibrary.label, "Full access to Photos")
        XCTAssertEqual(CullPhotosAccessLevel.denied.label, "Add to Photos only")
        XCTAssertEqual(CullPhotosAccessLevel.full.label, "Full access to Photos")
        XCTAssertTrue(LibraryToolsEntry.accessibilityHint(hasFullLibrary: false).contains("Full access to Photos"))
    }

    func testClearMarkReplacesUnmark() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("CameraTransfer/UI/Culling")
        for file in ["BurstReviewView.swift", "CullQuickReviewView.swift", "CullFullScreenViewer.swift"] {
            let text = try String(contentsOf: root.appendingPathComponent(file), encoding: .utf8)
            XCTAssertFalse(text.contains("\"Unmark"), file)
        }
    }
}

/// Accessibility fixes of round three that have a rule behind them.
final class RoundThreeAccessibilityTests: XCTestCase {
    func testFocusNoteStaysLongEnoughToRead() {
        XCTAssertEqual(CullFocusNoteTiming.seconds(voiceOver: false), 3)
        XCTAssertEqual(CullFocusNoteTiming.seconds(voiceOver: true), 5)
        XCTAssertEqual(CullFocusNoteTiming.nanoseconds(voiceOver: false), 3_000_000_000)
    }
}

final class CullFrameLabelTests: XCTestCase {
    func testStateFirstAsAStateNotAVerb() {
        XCTAssertEqual(CullDecision.keep.spoken, "Kept")
        XCTAssertEqual(CullDecision.reject.spoken, "Rejected")
        XCTAssertEqual(CullDecision.undecided.spoken, "Not decided")
        XCTAssertEqual(CullDecision.frameLabel(decision: .keep, favorite: true, suggestion: "Best", eye: "Eye sharp",
                                               name: "P1000123.JPG", format: "JPEG"),
                       "Kept, Favorite, Best, Eye sharp, P1000123.JPG, JPEG")
    }

    func testEmptyPartsAreLeftOut() {
        XCTAssertEqual(CullDecision.frameLabel(decision: .undecided, favorite: false, suggestion: "", eye: nil,
                                               name: "P1.JPG", format: nil),
                       "Not decided, P1.JPG")
    }
}

final class CullDecisionHapticTests: XCTestCase {
    func testKeepAndRejectFeelDifferent() {
        XCTAssertNotEqual(CullHapticPattern.pulse(for: CullDecision.keep), CullHapticPattern.pulse(for: CullDecision.reject))
        XCTAssertEqual(CullHapticPattern.pulse(for: CullDecision.keep).style, .medium)
        XCTAssertEqual(CullHapticPattern.pulse(for: CullDecision.reject).style, .rigid)
        XCTAssertEqual(CullHapticPattern.pulse(for: CullDecision.undecided), CullHapticPattern.pulse(for: CullHapticEvent.decision))
    }
}

/// Error messages say what happened, that photos are safe, and what to do; system text is a detail only.
final class RoundThreeErrorWordingTests: XCTestCase {
    func testAlbumFailureIsOneMessageWithTheReasonAsADetail() {
        let message = NewAlbumName.failureMessage("The operation couldn\u{2019}t be completed.")
        XCTAssertTrue(message.hasPrefix("Not added to the album. The photos themselves are unchanged."))
        XCTAssertTrue(message.hasSuffix("\nDetails: The operation couldn\u{2019}t be completed."))
        XCTAssertFalse(NewAlbumName.failureMessage(nil).contains("Details"))
    }

    func testNotDoneSaysTheItemsAreUnchanged() {
        XCTAssertNil(CullOutcomeWording.notDone(0, "deleted", safe: "still there"))
        XCTAssertEqual(CullOutcomeWording.notDone(1, "deleted", safe: "still there"), "1 could not be deleted and is still there.")
        XCTAssertEqual(CullOutcomeWording.line("Deleted 3 shots", notDone: CullOutcomeWording.notDone(2, "deleted", safe: "still there")),
                       "Deleted 3 shots. 2 could not be deleted and are still there.")
        XCTAssertEqual(CullOutcomeWording.line("Deleted 3 shots", notDone: nil), "Deleted 3 shots.")
    }
}

final class PlainErrorLineTests: XCTestCase {
    func testPlainSentenceFirstSystemTextAsDetail() {
        XCTAssertEqual(PlainError.line("Couldn't save the project. The last saved version is kept.", detail: "Disk full"),
                       "Couldn't save the project. The last saved version is kept.\nDetails: Disk full")
        XCTAssertEqual(PlainError.line("Couldn't add this sound.", detail: nil), "Couldn't add this sound.")
        XCTAssertEqual(PlainError.line("Couldn't add this sound.", detail: ""), "Couldn't add this sound.")
        XCTAssertTrue(EditorCaptionError.failed("x").localizedDescription.hasPrefix("Captions couldn't be made. Your project is unchanged"))
    }
}
