import XCTest
@testable import CameraTransfer

/// Cull Options' one motion-blur choice over the two stored settings.
final class MotionBlurChoiceTests: XCTestCase {
    /// Every combination of the two stored values.
    func testEveryStoredCombination() {
        XCTAssertEqual(MotionBlurChoice(strictSharpness: false, wingBlurIntentional: true), .forgiveWingsAndPanning)
        XCTAssertEqual(MotionBlurChoice(strictSharpness: true, wingBlurIntentional: true), .countAllBlur)
        XCTAssertEqual(MotionBlurChoice(strictSharpness: true, wingBlurIntentional: false), .countAllBlur)
        XCTAssertEqual(MotionBlurChoice(strictSharpness: false, wingBlurIntentional: false), .forgivePanningOnly)
    }

    func testDefaultsReadAsForgive() {
        let defaults = UserDefaults(suiteName: "MotionBlurChoiceTests")!
        defaults.removePersistentDomain(forName: "MotionBlurChoiceTests")
        let config = CullPreferences.config(defaults).blur
        XCTAssertEqual(MotionBlurChoice(strictSharpness: config.strictSharpness,
                                        wingBlurIntentional: config.wingBlurIntentional), .forgiveWingsAndPanning)
    }

    func testPickableChoicesRoundTrip() throws {
        for choice in MotionBlurChoice.pickable {
            let values = try XCTUnwrap(choice.stored)
            XCTAssertEqual(MotionBlurChoice(strictSharpness: values.strictSharpness,
                                            wingBlurIntentional: values.wingBlurIntentional), choice)
        }
    }

    private func config(_ choice: MotionBlurChoice) throws -> CullBlurConfig {
        let values = try XCTUnwrap(choice.stored)
        var config = CullBlurConfig()
        config.strictSharpness = values.strictSharpness
        config.wingBlurIntentional = values.wingBlurIntentional
        return config
    }

    /// What each pickable choice does in the blur judge: forgive waives wing and panning blur, count all waives none.
    func testStoredValuesMatchBlurJudgeBehaviour() throws {
        let wings = CullBlurVerdict(kind: .partMotion, certain: true)
        let panning = CullBlurVerdict(kind: .panning, certain: true)
        let forgive = try config(.forgiveWingsAndPanning)
        XCTAssertTrue(CullBlurJudge.waivesMotionPenalty(wings, config: forgive))
        XCTAssertTrue(CullBlurJudge.waivesMotionPenalty(panning, config: forgive))
        let countAll = try config(.countAllBlur)
        XCTAssertFalse(CullBlurJudge.waivesMotionPenalty(wings, config: countAll))
        XCTAssertFalse(CullBlurJudge.waivesMotionPenalty(panning, config: countAll))
        XCTAssertFalse(CullBlurJudge.protectsFromSoftSuggestion(wings, config: countAll))
    }

    /// The older state keeps its behaviour while it stays stored: panning forgiven, wings counted.
    func testOlderStateBehaviour() {
        var older = CullBlurConfig()
        older.strictSharpness = false
        older.wingBlurIntentional = false
        XCTAssertEqual(MotionBlurChoice(strictSharpness: older.strictSharpness,
                                        wingBlurIntentional: older.wingBlurIntentional), .forgivePanningOnly)
        XCTAssertFalse(CullBlurJudge.waivesMotionPenalty(CullBlurVerdict(kind: .partMotion, certain: true), config: older))
        XCTAssertTrue(CullBlurJudge.waivesMotionPenalty(CullBlurVerdict(kind: .panning, certain: true), config: older))
    }

    /// The older state is left untouched: picking it again writes nothing.
    func testOlderStateWritesNothing() {
        XCTAssertNil(MotionBlurChoice.forgivePanningOnly.stored)
        XCTAssertFalse(MotionBlurChoice.pickable.contains(.forgivePanningOnly))
    }

    func testOptionsShowOlderStateOnlyWhileStored() {
        XCTAssertEqual(MotionBlurChoice.options(current: .forgiveWingsAndPanning), [.forgiveWingsAndPanning, .countAllBlur])
        XCTAssertEqual(MotionBlurChoice.options(current: .countAllBlur), [.forgiveWingsAndPanning, .countAllBlur])
        XCTAssertEqual(MotionBlurChoice.options(current: .forgivePanningOnly),
                       [.forgiveWingsAndPanning, .countAllBlur, .forgivePanningOnly])
    }

    func testTitles() {
        XCTAssertEqual(MotionBlurChoice.forgiveWingsAndPanning.title, "Forgive wings & panning")
        XCTAssertEqual(MotionBlurChoice.countAllBlur.title, "Count all blur")
    }
}
