import XCTest
@testable import CameraTransfer

// Photo Coach: the prompt holds the facts, the check rejects invented numbers and invented settings, the
// rules stand in for any line that fails and for the whole answer when the model cannot run, and the review
// of the body of work is built from Learn's counts. A fake model stands in for Apple's: nothing here runs the
// real on-device model. All data is synthetic.

private let coachCamera = LearnCamera(key: "TEST MAKER|TEST-COACH", name: "Test coach body", family: .omSystem)

private let shutterSetup = CoachGuideSetup(guideName: "Test", title: "Birds in flight", slot: "C2",
                                           settings: ["Shutter speed: 1/2000 s", "AF area: small", "Drive: sequential"],
                                           ruleIDs: ["motion.animalShutter", "focus.smallSubjects"])

/// A blurred, slightly tilted heron at 1/250 s and 600 mm equivalent, with highlights kept.
private func blurredHeron() -> PhotoCoachFacts {
    var facts = PhotoCoachFacts()
    facts.camera = coachCamera
    facts.cameraName = coachCamera.name
    facts.focalLength = 300
    facts.focalLength35 = 600
    facts.exposureTime = 1.0 / 250
    facts.fNumber = 6.3
    facts.iso = 800
    facts.program = .aperturePriority
    facts.format = .raw
    facts.analysed = true
    facts.subjectKind = .animal
    facts.subjectNoun = "heron"
    facts.subjectFound = true
    facts.subjectArea = 0.12
    facts.subjectCentreX = 0.4
    facts.subjectCentreY = 0.5
    facts.motionBlurred = true
    facts.eyes = .open
    facts.clippedHighlights = 0.01
    facts.clippedShadows = 0.0
    facts.horizonTilt = 2.4
    facts.guideSetups = [shutterSetup]
    return facts
}

private final class PromptRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: [String] = []
    var prompts: [String] { lock.lock(); defer { lock.unlock() }; return stored }
    func add(_ prompt: String) { lock.lock(); stored.append(prompt); lock.unlock() }
}

private struct FakeCoachModel: CoachLanguageModel {
    var reason: String?
    var photo: CoachPhotoDraft?
    var review: CoachReviewDraft?
    let recorder = PromptRecorder()

    struct Failed: Error {}

    func unavailableReason() -> String? { reason }

    func photoDraft(instructions: String, prompt: String) async throws -> CoachPhotoDraft {
        recorder.add(prompt)
        guard let photo else { throw Failed() }
        return photo
    }

    func reviewDraft(instructions: String, prompt: String) async throws -> CoachReviewDraft {
        recorder.add(prompt)
        guard let review else { throw Failed() }
        return review
    }
}

/// A synthetic profile: 200 shots at 400 mm equivalent and 1/200 s, half of them blurred (Learn's
/// "slow shutter speeds at long focal lengths" rule fires), every fourth kept.
private func coachProfile() -> LearnProfile {
    var builder = LearnProfileBuilder()
    for index in 0..<200 {
        var shot = LearnShot(ref: .file("Test/\(index).JPG"), camera: coachCamera)
        shot.focalLength35 = 400
        shot.focalLength = 200
        shot.exposureTime = 1.0 / 200
        shot.iso = 1600
        shot.program = .aperturePriority
        shot.date = Date(timeIntervalSince1970: 1_790_000_000 + Double(index) * 30)
        var cull = LearnCullSignals()
        cull.blurred = index % 2 == 0
        cull.subjectFound = true
        cull.animal = true
        shot.cull = cull
        shot.decision = index % 4 == 0 ? .keep : .reject
        builder.add(shot)
    }
    return builder.finish(updated: nil)
}

final class PhotoCoachTests: XCTestCase {
    // MARK: Numbers

    func testNumbersAreReadAndNormalised() {
        XCTAssertEqual(CoachCheck.numbers(in: "1/250 s at f/5.6, ISO 3,200"), ["1", "250", "5.6", "3200"])
        XCTAssertEqual(CoachCheck.numbers(in: "\u{2212}0.70 EV and 2.0°"), ["0.7", "2"])
        XCTAssertEqual(CoachCheck.numbers(in: "OM-5, C2."), ["5", "2"])
        XCTAssertEqual(CoachCheck.numbers(in: "no numbers here"), [])
        XCTAssertEqual(CoachCheck.normalise("5,6"), "5.6")
        XCTAssertEqual(CoachCheck.normalise("1,240"), "1240")
    }

    func testInventedNumbersAreRejected() {
        let allowed = CoachCheck.allowedNumbers(CoachPrompt.photoFacts(blurredHeron()))
        XCTAssertNil(CoachCheck.failure("The heron blurred at 1/250 s.", allowed: allowed))
        XCTAssertEqual(CoachCheck.failure("Shoot at 1/4000 s next time.", allowed: allowed), .inventedNumber("4000"))
        XCTAssertEqual(CoachCheck.failure("About 40% of your shots blur.", allowed: allowed), .inventedNumber("40"))
        XCTAssertEqual(CoachCheck.failure("Take five frames each time.", allowed: allowed), .spelledNumber("five"))
        XCTAssertNil(CoachCheck.failure("Take two or three frames.", allowed: allowed))
        XCTAssertEqual(CoachCheck.failure("   ", allowed: allowed), .empty)
        XCTAssertEqual(CoachCheck.failure(String(repeating: "a", count: 300), allowed: allowed), .tooLong)
    }

    func testSettingsMustComeFromTheGuide() {
        let lines = shutterSetup.settings
        XCTAssertTrue(CoachCheck.settingMatches("Shutter speed: 1/2000 s", guideLines: lines))
        XCTAssertTrue(CoachCheck.settingMatches("af area: small", guideLines: lines))
        XCTAssertFalse(CoachCheck.settingMatches("Menu 2 > Bird detection: on", guideLines: lines))
        XCTAssertFalse(CoachCheck.settingMatches("", guideLines: lines))
    }

    // MARK: Prompt

    func testPhotoPromptHoldsTheFactsAndSuggestions() {
        let prompt = CoachPrompt.photoPrompt(blurredHeron())
        for expected in ["Camera: Test coach body", "Shutter speed: 1/250 s", "Aperture: f/6.3", "ISO: 800",
                         "300 mm (600 mm 35 mm equivalent)", "Subject: heron", "Motion blur: yes",
                         "Horizon: tilted 2.4° (right side higher)", "Highlights: kept",
                         "Suggested shutter speed to freeze it: 1/1250 s or faster",
                         "Camera setup Birds in flight (Test guide, C2): Shutter speed: 1/2000 s"] {
            XCTAssertTrue(prompt.contains(expected), "missing: \(expected)\n\(prompt)")
        }
        XCTAssertFalse(prompt.contains("Lens:"), "unknown facts are left out")
        XCTAssertFalse(prompt.contains("Drive mode"), "drive mode is not known")
    }

    func testUnanalysedPhotoSaysSo() {
        var facts = PhotoCoachFacts()
        facts.cameraName = "Test"
        facts.exposureTime = 1.0 / 60
        let prompt = CoachPrompt.photoPrompt(facts)
        XCTAssertTrue(prompt.contains("has not been analysed by Cull"))
        XCTAssertTrue(RuleBasedPhotoCoach.advice(facts).changeNext.isEmpty, "no faults claimed without an analysis")
    }

    func testFactsStayWithinTheBudget() {
        let lines = (0..<500).map { "Fact number \($0) with some words" }
        let kept = CoachPrompt.trimmed(lines)
        XCTAssertLessThan(kept.count, lines.count)
        XCTAssertLessThanOrEqual(kept.reduce(0) { $0 + $1.count + 3 }, CoachPrompt.maxFactCharacters)
        XCTAssertEqual(kept.first, lines.first, "the most important lines are kept")
    }

    // MARK: Rules

    func testRuleBasedAdviceForABlurredHeron() {
        let advice = RuleBasedPhotoCoach.advice(blurredHeron())
        XCTAssertEqual(advice.changeNext.first?.text, "Use 1/1250 s or faster.")
        XCTAssertEqual(advice.changeNext.first?.setting, "Shutter speed: 1/2000 s")
        XCTAssertTrue(advice.changeNext.contains { $0.text == "Level the horizon when you shoot." })
        XCTAssertTrue(advice.doneWell.contains { $0.text == "The eyes are open." })
        XCTAssertFalse(advice.doneWell.contains { $0.text.contains("sharp") }, "a blurred subject is never praised as sharp")
        XCTAssertEqual(advice.edit?.text, "Straighten by 2.4°.")
        XCTAssertEqual(advice.authorship, .rules(reason: nil))
        XCTAssertLessThanOrEqual(advice.changeNext.count, 3)
        XCTAssertLessThanOrEqual(advice.doneWell.count, 3)
    }

    func testSuggestedNumbers() {
        var facts = blurredHeron()
        XCTAssertEqual(CoachSuggest.shutter(for: facts).map(LearnText.shutter), "1/1250 s")
        facts.focalLength35 = 50
        facts.focalLength = 50
        facts.subjectKind = .person
        facts.exposureTime = 1.0 / 30
        XCTAssertEqual(CoachSuggest.shutter(for: facts).map(LearnText.shutter), "1/100 s")
        facts.exposureBias = -0.3
        XCTAssertEqual(CoachSuggest.ev(CoachSuggest.compensation(for: facts)), "\u{2212}1 EV")
        facts.exposureBias = nil
        XCTAssertEqual(CoachSuggest.ev(CoachSuggest.compensation(for: facts)), "\u{2212}0.7 EV")
    }

    // MARK: The model, faked

    func testValidModelAnswerIsUsedAndLabelled() async {
        let draft = CoachPhotoDraft(
            doneWell: [CoachDraftLine(text: "The heron fills a good part of the frame.", reason: "It covers 12% of the frame.")],
            changeNext: [CoachDraftLine(text: "Use 1/1250 s or faster.", reason: "The heron moved at 1/250 s.", setting: "Shutter speed: 1/2000 s"),
                         CoachDraftLine(text: "Level the camera.", reason: "The horizon is tilted 2.4°.")],
            edit: CoachDraftLine(text: "Straighten by 2.4°.", reason: "A level horizon looks deliberate."))
        let model = FakeCoachModel(photo: draft)
        let advice = await AppleIntelligencePhotoCoach(model: model).advice(for: blurredHeron())
        XCTAssertEqual(advice.authorship, .model)
        XCTAssertEqual(advice.changeNext.map(\.text), ["Use 1/1250 s or faster.", "Level the camera."])
        XCTAssertTrue(advice.allItems.allSatisfy { $0.author == .onDeviceModel })
        XCTAssertEqual(model.recorder.prompts.count, 1)
        XCTAssertTrue(model.recorder.prompts[0].contains("Shutter speed: 1/250 s"))
        XCTAssertTrue(advice.authorship.label.contains("Apple Intelligence on this device"))
    }

    func testInventedNumberFallsBackToTheRulesLine() async {
        let draft = CoachPhotoDraft(
            doneWell: [],
            changeNext: [CoachDraftLine(text: "Shoot at 1/4000 s.", reason: "Herons are fast."),
                         CoachDraftLine(text: "Level the camera.", reason: "The horizon is tilted 2.4°.")],
            edit: CoachDraftLine(text: "Crop 30% tighter.", reason: ""))
        let advice = await AppleIntelligencePhotoCoach(model: FakeCoachModel(photo: draft)).advice(for: blurredHeron())
        let rules = RuleBasedPhotoCoach.advice(blurredHeron())
        XCTAssertEqual(advice.changeNext.first, rules.changeNext.first, "the invented 1/4000 s is replaced by the rules' line")
        XCTAssertEqual(advice.changeNext[1].text, "Level the camera.")
        XCTAssertEqual(advice.edit, rules.edit, "the invented 30% edit is replaced")
        XCTAssertEqual(advice.doneWell, rules.doneWell, "no model lines: the rules' lines")
        XCTAssertFalse(advice.allItems.contains { $0.text.contains("4000") || $0.text.contains("30%") })
        guard case .mixed(let replaced) = advice.authorship else { return XCTFail("expected mixed authorship") }
        XCTAssertGreaterThan(replaced, 0)
    }

    func testInventedSettingIsRejected() async {
        let draft = CoachPhotoDraft(
            doneWell: [],
            changeNext: [CoachDraftLine(text: "Use a faster shutter speed.", reason: "The heron moved.", setting: "Custom menu > Bird mode: on")],
            edit: nil)
        let advice = await AppleIntelligencePhotoCoach(model: FakeCoachModel(photo: draft)).advice(for: blurredHeron())
        XCTAssertNotEqual(advice.changeNext.first?.setting, "Custom menu > Bird mode: on")
        XCTAssertEqual(advice.changeNext.first?.author, .appRules)
    }

    func testDroppedFaultsAreKept() async {
        let draft = CoachPhotoDraft(doneWell: [], changeNext: [CoachDraftLine(text: "Use 1/1250 s or faster.", reason: "")], edit: nil)
        let advice = await AppleIntelligencePhotoCoach(model: FakeCoachModel(photo: draft)).advice(for: blurredHeron())
        let rules = RuleBasedPhotoCoach.advice(blurredHeron())
        XCTAssertEqual(advice.changeNext.count, rules.changeNext.count, "the tilt the model left out still appears")
        XCTAssertEqual(advice.changeNext.last, rules.changeNext.last)
    }

    func testUnavailableModelIsNeverAsked() async {
        let model = FakeCoachModel(reason: "This device cannot run Apple Intelligence.")
        let advice = await AppleIntelligencePhotoCoach(model: model).advice(for: blurredHeron())
        XCTAssertTrue(model.recorder.prompts.isEmpty)
        XCTAssertEqual(advice.authorship, .rules(reason: "This device cannot run Apple Intelligence."))
        XCTAssertTrue(advice.authorship.label.hasPrefix("Written by the app's rules"))
        XCTAssertEqual(advice.changeNext, RuleBasedPhotoCoach.advice(blurredHeron()).changeNext)
    }

    func testModelErrorFallsBackToTheRules() async {
        let advice = await AppleIntelligencePhotoCoach(model: FakeCoachModel()).advice(for: blurredHeron())
        XCTAssertEqual(advice.authorship, .rules(reason: AppleIntelligencePhotoCoach.modelFailed))
        XCTAssertFalse(advice.changeNext.isEmpty)
    }

    // MARK: Body of work

    func testBodyOfWorkFactsFromLearnsCounts() {
        let profile = coachProfile()
        let tips = LearnTipEngine.evaluate(profile)
        let facts = BodyOfWorkFacts.make(profile: profile, tipSet: tips, now: Date(timeIntervalSince1970: 1_790_100_000))
        XCTAssertEqual(facts.photosRead, 200)
        XCTAssertTrue(facts.hasEnough)
        XCTAssertEqual(facts.kept, 50)
        XCTAssertEqual(facts.decided, 200)
        // Every photo is an animal at a long lens, half blurred: both blur rules hold, and Learn shows only the
        // stronger tip of its "blur" group (the animal shutter-speed one); the long-lens one is held back.
        XCTAssertTrue(facts.habits.contains { $0.ruleID == "motion.animalShutter" }, "\(facts.habits.map(\.ruleID))")
        XCTAssertFalse(facts.habits.contains { $0.ruleID == "motion.longLensSlow" }, "one blur tip at a time")
        XCTAssertTrue(facts.metrics.contains { $0.title == LearnMetric.overallBlur.title && $0.part == 100 && $0.whole == 200 })
        XCTAssertEqual(facts.cameras.first?.usualMode, "A")
        XCTAssertEqual(facts.basis, "From 200 photos taken with the Test coach body.")
        let prompt = CoachPrompt.reviewPrompt(facts, habits: 3)
        XCTAssertTrue(prompt.contains("Habit found (Test coach body): Shutter speed for animals and birds."))
        XCTAssertTrue(prompt.contains("Kept 50 of 200 photos decided in Cull (25%)"))
        XCTAssertTrue(prompt.contains("Motion-blurred photos: 50% (100 of 200 photos)"))
    }

    func testRuleBasedReview() {
        let profile = coachProfile()
        let facts = BodyOfWorkFacts.make(profile: profile, tipSet: LearnTipEngine.evaluate(profile))
        let review = RuleBasedPhotoCoach.review(facts)
        XCTAssertFalse(review.habits.isEmpty)
        XCTAssertLessThanOrEqual(review.habits.count, 3)
        XCTAssertLessThanOrEqual(review.practicePlan.count, 4)
        XCTAssertEqual(review.practicePlan.last?.text, "Afterwards, cull the photos and open Learn again.")
        XCTAssertEqual(review.authorship, .rules(reason: nil))
    }

    func testModelReviewIsChecked() async {
        let profile = coachProfile()
        let facts = BodyOfWorkFacts.make(profile: profile, tipSet: LearnTipEngine.evaluate(profile))
        let draft = CoachReviewDraft(
            strengths: [CoachDraftLine(text: "You keep the camera steady on 97% of your shots.", reason: "")],
            habits: [CoachDraftLine(text: "Use faster shutter speeds with long lenses.", reason: "Half of your photos at 1/200 s are blurred.")],
            practicePlan: [CoachDraftLine(text: "Shoot 30 frames of perched birds.")])
        let model = FakeCoachModel(review: draft)
        let review = await AppleIntelligencePhotoCoach(model: model).review(of: facts)
        XCTAssertFalse(review.allItems.contains { $0.text.contains("97%") }, "the invented 97% is rejected")
        XCTAssertEqual(review.habits.first?.text, "Use faster shutter speeds with long lenses.")
        XCTAssertEqual(review.habits.first?.author, .onDeviceModel)
        XCTAssertEqual(model.recorder.prompts.count, 1)
        XCTAssertEqual(review.habits.count, RuleBasedPhotoCoach.review(facts).habits.count, "habits are not dropped")
    }

    func testTooFewPhotosForAReview() {
        let facts = BodyOfWorkFacts.make(profile: LearnProfile(), tipSet: LearnTipSet(tips: [], dismissed: []))
        XCTAssertFalse(facts.hasEnough)
    }

    // MARK: Offline

    /// The coach uses only the on-device model: no Private Cloud Compute, no other model provider, no network.
    func testCoachNeverUsesTheNetworkOrTheCloudModel() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("CameraTransfer", isDirectory: true)
        let folders = ["Core/Learn/Coach", "UI/Learn/Coach"].map { root.appendingPathComponent($0, isDirectory: true) }
        var checked = 0
        for folder in folders {
            for name in try FileManager.default.contentsOfDirectory(atPath: folder.path) where name.hasSuffix(".swift") {
                let text = try String(contentsOf: folder.appendingPathComponent(name), encoding: .utf8)
                let code = text.split(separator: "\n").map { $0.components(separatedBy: "//").first ?? "" }.joined(separator: "\n")
                for token in ["PrivateCloudCompute", "URLSession", "NWConnection", "CoreAILanguageModel", "MLXLanguageModel", "URL(string:"] {
                    XCTAssertFalse(code.contains(token), "\(name) uses \(token)")
                }
                checked += 1
            }
        }
        XCTAssertGreaterThanOrEqual(checked, 7)
    }
}
