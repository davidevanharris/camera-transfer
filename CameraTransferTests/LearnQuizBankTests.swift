import XCTest
@testable import CameraTransfer

// Learn's quiz: the bundled question bank, "About You", the adaptive daily practice, spaced repetition, the
// migration of answers saved before skill levels, and advice worded by skill level. All data is synthetic.

private let start = Date(timeIntervalSince1970: 1_790_000_000)   // a fixed moment in 2026
private func day(_ n: Double) -> Date { start.addingTimeInterval(n * 86_400) }

private func bankQuestion(_ id: String, _ skill: LearnQuizSkill, _ difficulty: Int, camera: String? = nil) -> LearnBankQuestion {
    LearnBankQuestion(id: id, skill: skill, difficulty: difficulty, prompt: "Q \(id)?",
                      options: [.init(id: "a", label: "A"), .init(id: "b", label: "B"), .init(id: "c", label: "C")],
                      correct: "a", explanation: "One. Two.", rules: nil, camera: camera, source: camera == nil ? nil : "Manual")
}

/// A small synthetic bank: every skill at every difficulty, plus one camera question.
private func syntheticBank() -> LearnQuizBank {
    var questions: [LearnBankQuestion] = []
    for skill in LearnQuizSkill.allCases {
        for difficulty in 1...3 {
            questions.append(bankQuestion("\(skill.rawValue).\(difficulty)", skill, difficulty))
            questions.append(bankQuestion("\(skill.rawValue).\(difficulty)b", skill, difficulty))
        }
    }
    questions.append(bankQuestion("om3.only", .autofocus, 2, camera: "om-3"))
    let skills = LearnQuizSkill.allCases.map {
        LearnBankSkill(id: $0, title: $0.rawValue.capitalized, basic: "Basic \($0.rawValue).", advanced: "Advanced \($0.rawValue).",
                       practice: "Practise \($0.rawValue).")
    }
    return LearnQuizBank(version: 1, skills: skills, probes: [], questions: questions)
}

final class LearnQuizBankTests: XCTestCase {
    func testTheBundledBankLoadsAndIsSound() throws {
        let bank = LearnQuizBank.bundled()
        XCTAssertGreaterThanOrEqual(bank.questions.count, 150, "the bank file is bundled and decodes")
        let cameras = Set(CameraGuideLibrary.bundled().guides.map(\.id))
        XCTAssertEqual(cameras.count, 5)
        XCTAssertEqual(bank.problems(knownCameras: cameras), [])
        for skill in LearnQuizSkill.allCases {
            XCTAssertGreaterThanOrEqual(bank.questions.filter { $0.skill == skill && $0.camera == nil }.count, 5, skill.rawValue)
        }
        for camera in cameras {
            XCTAssertGreaterThanOrEqual(bank.questions.filter { $0.camera == camera }.count, 5, "camera questions for \(camera)")
        }
        XCTAssertEqual(Set(bank.questions.map(\.difficulty)), [1, 2, 3])
        for question in bank.questions {
            for rule in question.rules ?? [] { XCTAssertNotNil(LearnRules.rule(rule), "\(question.id): \(rule)") }
            let explanation = question.explanation.lowercased()
            XCTAssertFalse(explanation.contains("http") || explanation.contains("www."), question.id)
        }
        // The old knowledge checks keep their ids and right answers, so saved answers carry over.
        for old in LearnQuiz.checks {
            guard case .check(let correct) = old.kind else { return XCTFail(old.id) }
            XCTAssertEqual(bank.question(old.id)?.correct, correct, old.id)
        }
        // The right answer is not always in the same place.
        let positions = Set(bank.questions.compactMap { question in question.options.firstIndex { $0.id == question.correct } })
        XCTAssertGreaterThanOrEqual(positions.count, 3)
    }

    func testABankOfAnotherVersionIsRefusedAndProblemsAreFound() throws {
        let data = Data(#"{"version": 2, "skills": [], "probes": [], "questions": []}"#.utf8)
        XCTAssertThrowsError(try LearnQuizBank.decode(data)) { error in
            XCTAssertEqual(error as? LearnQuizBank.LoadError, .unsupportedVersion(2))
        }
        var bank = syntheticBank()
        bank.questions[0].correct = "z"
        bank.questions[1].explanation = "Only one sentence."
        bank.questions.append(bank.questions[2])
        let problems = bank.problems(knownCameras: ["om-3"])
        XCTAssertTrue(problems.contains { $0.contains("not exactly one right answer") })
        XCTAssertTrue(problems.contains { $0.contains("1 sentences") })
        XCTAssertTrue(problems.contains { $0.contains("duplicate id") })
        XCTAssertEqual(LearnQuizBank.sentenceCount("Use f/2.8 here. It works."), 2, "a decimal does not end a sentence")
    }

    func testAboutYouIsShortAndFillsTheProfile() throws {
        let bank = LearnQuizBank.bundled()
        let questions = LearnQuiz.aboutYou(bank: bank)
        XCTAssertEqual(questions.count, 8)
        XCTAssertEqual(questions.filter(\.isCheck).count, 3)
        XCTAssertEqual(questions.first?.id, LearnQuiz.subjects)
        XCTAssertTrue(questions.contains { $0.id == LearnQuiz.cameras })
        let probe = try XCTUnwrap(bank.question(bank.probes[0]))
        let wrong = try XCTUnwrap(probe.options.first { $0.id != probe.correct })
        let answers = LearnQuiz.finishAboutYou([LearnQuiz.subjects: ["wildlife"], LearnQuiz.cameras: ["om-3", "other"],
                                                LearnQuiz.level: ["advanced"], probe.id: [wrong.id]],
                                               previous: LearnAnswers(), bank: bank, now: start)
        XCTAssertTrue(answers.hasAnswers)
        XCTAssertEqual(answers.cameras, ["om-3"], "\"Another camera\" is not a guide camera")
        let profile = try XCTUnwrap(answers.skillProfile)
        XCTAssertEqual(profile.prior, LearnSkillProfile.prior(for: .advanced))
        XCTAssertEqual(profile.level(probe.skill).answered, 1)
        XCTAssertLessThan(profile.level(probe.skill).rating, profile.prior, "a miss lowers the level")
        XCTAssertTrue(profile.isDue(probe.id, at: day(3)), "a missed check comes back in practice")
    }
}

final class LearnPracticeTests: XCTestCase {
    func testThePickIsDeterministicFiveAndNeverRepeatsInARound() {
        let bank = syntheticBank()
        let a = LearnPractice.pick(bank: bank, profile: LearnSkillProfile(), cameras: [], now: start, seed: 42)
        let b = LearnPractice.pick(bank: bank, profile: LearnSkillProfile(), cameras: [], now: start, seed: 42)
        XCTAssertEqual(a.map(\.id), b.map(\.id), "same seed, same questions")
        XCTAssertEqual(a.count, 5)
        XCTAssertEqual(Set(a.map(\.id)).count, 5)
        XCTAssertNotEqual(LearnPractice.pick(bank: bank, profile: LearnSkillProfile(), cameras: [], now: start, seed: 43).map(\.id),
                          a.map(\.id), "another day, another set")
        XCTAssertTrue(a.allSatisfy { $0.camera == nil }, "camera questions only for owners")
        for skill in Set(a.map(\.skill)) { XCTAssertLessThanOrEqual(a.filter { $0.skill == skill }.count, 2) }

        // Answer everything right, day after day: nothing repeats until the whole bank was seen.
        var profile = LearnSkillProfile()
        var asked: [String] = []
        let eligible = Set(bank.eligible(cameras: []).map(\.id))
        var n = 0.0
        var lastSet: [String] = []
        while asked.count < eligible.count {
            let set = LearnPractice.pick(bank: bank, profile: profile, cameras: [], now: day(n), seed: UInt64(n))
            XCTAssertFalse(set.isEmpty)
            for question in set { profile.record(question, correct: true, at: day(n)) }
            profile.finishPractice(eligible: eligible, at: day(n))
            asked += set.map(\.id)
            lastSet = set.map(\.id)
            n += 1
        }
        // The last set may top up with questions seen longest ago once the unseen ones run out (in any
        // order within that set); every day before it holds only questions never asked.
        let beforeLast = asked.dropLast(lastSet.count)
        XCTAssertEqual(Set(beforeLast).count, beforeLast.count, "no repeat before the bank is used up")
        XCTAssertEqual(Set(asked), eligible, "every question once")
        XCTAssertLessThanOrEqual(asked.count - eligible.count, lastSet.count - 1, "repeats only to fill the last set")
        XCTAssertEqual(profile.rounds, 1, "the round is over")
        XCTAssertTrue(profile.seen.isEmpty)
    }

    func testCameraQuestionsOnlyForOwners() {
        let bank = syntheticBank()
        XCTAssertFalse(bank.eligible(cameras: []).contains { $0.id == "om3.only" })
        XCTAssertTrue(bank.eligible(cameras: ["om-3"]).contains { $0.id == "om3.only" })
        XCTAssertFalse(bank.eligible(cameras: ["a7cr"]).contains { $0.id == "om3.only" })
    }

    func testItAimsAtTheWeakestSkillJustAboveTheLevel() {
        let bank = syntheticBank()
        var profile = LearnSkillProfile()
        for skill in LearnQuizSkill.allCases { profile.skills[skill.rawValue] = LearnSkillLevel(rating: 2.6, answered: 8, correct: 6) }
        profile.skills[LearnQuizSkill.autofocus.rawValue] = LearnSkillLevel(rating: 0.9, answered: 8, correct: 2)
        let set = LearnPractice.pick(bank: bank, profile: profile, cameras: [], now: start, seed: 7)
        let focus = set.filter { $0.skill == .autofocus }
        XCTAssertEqual(focus.count, 2, "the weakest skill gets the most questions it may")
        XCTAssertEqual(LearnPractice.targetDifficulty(profile.level(.autofocus)), 1)
        XCTAssertTrue(focus.allSatisfy { $0.difficulty == 1 }, "just above its level: difficulty 1")
        XCTAssertEqual(LearnPractice.targetDifficulty(LearnSkillLevel(rating: 1.4)), 2, "a step above what you get right")
        XCTAssertEqual(LearnPractice.targetDifficulty(LearnSkillLevel(rating: 3.8)), 3)

        // Interests (wildlife, blurry birds) pull their skills in when levels are even.
        let wildlife = LearnAnswers(values: [LearnQuiz.subjects: ["wildlife"], LearnQuiz.frustrations: ["blurryBirds"]], completed: start)
        let interests = LearnPractice.interests(wildlife)
        XCTAssertGreaterThan(interests[.birdsInFlight] ?? 0, interests[.people] ?? 0)
        let even = LearnPractice.pick(bank: bank, profile: LearnSkillProfile(), cameras: [], interests: interests, now: start, seed: 7)
        XCTAssertGreaterThanOrEqual(even.filter { [.shutter, .birdsInFlight, .fieldcraft, .autofocus].contains($0.skill) }.count, 3)
    }

    func testMissedQuestionsComeBackAfterAFewDays() throws {
        let bank = syntheticBank()
        var profile = LearnSkillProfile()
        let missed = try XCTUnwrap(bank.question("exposure.2"))
        profile.record(missed, correct: false, at: start)
        XCTAssertFalse(profile.isDue(missed.id, at: day(1)), "not the next day")
        XCTAssertFalse(LearnPractice.pick(bank: bank, profile: profile, cameras: [], now: day(1), seed: 1).contains(missed))
        XCTAssertTrue(profile.isDue(missed.id, at: day(2)))
        XCTAssertTrue(LearnPractice.pick(bank: bank, profile: profile, cameras: [], now: day(2), seed: 1).contains(missed),
                      "due: back in the set")
        // Right on review: it comes back later each time, then is retired.
        profile.record(missed, correct: true, at: day(2))
        XCTAssertEqual(profile.history[missed.id]?.due, day(2 + LearnSkillProfile.reviewDays[1]))
        profile.record(missed, correct: true, at: day(7))
        XCTAssertEqual(profile.history[missed.id]?.due, day(7 + LearnSkillProfile.reviewDays[2]))
        profile.record(missed, correct: true, at: day(19))
        XCTAssertNil(profile.history[missed.id]?.due, "learned")
        // Missed again: back to the start.
        profile.record(missed, correct: false, at: day(30))
        XCTAssertEqual(profile.history[missed.id]?.box, 0)
        XCTAssertEqual(profile.history[missed.id]?.due, day(32))
        // At most two reviews in a set.
        for id in ["light.1", "light.2", "macro.1", "macro.2"] {
            profile.record(try XCTUnwrap(bank.question(id)), correct: false, at: start)
        }
        let set = LearnPractice.pick(bank: bank, profile: profile, cameras: [], now: day(40), seed: 3)
        XCTAssertEqual(set.filter { profile.isDue($0.id, at: day(40)) }.count, LearnPractice.maxReviews)
    }

    func testLevelsMoveAndConfidenceGrows() throws {
        let bank = syntheticBank()
        var profile = LearnSkillProfile()
        let hard = try XCTUnwrap(bank.question("iso.3"))
        let easy = try XCTUnwrap(bank.question("iso.1"))
        XCTAssertEqual(profile.level(.iso).confidence, 0)
        profile.record(hard, correct: true, at: start)
        let afterHard = profile.level(.iso).rating
        XCTAssertGreaterThan(afterHard, 1.5, "a hard one right lifts the level")
        var other = LearnSkillProfile()
        other.record(easy, correct: true, at: start)
        XCTAssertLessThan(other.level(.iso).rating - 1.5, afterHard - 1.5, "an easy one right lifts it less")
        for index in 0..<8 { profile.record(index.isMultiple(of: 2) ? hard : easy, correct: false, at: day(Double(index))) }
        XCTAssertEqual(profile.level(.iso).answered, 9)
        XCTAssertGreaterThan(profile.level(.iso).confidence, 0.6)
        XCTAssertEqual(profile.level(.iso).band, .basic)
        XCTAssertEqual(profile.weakest.first, .iso)
        let step = LearnPractice.nextStep(answered: [(hard, false), (bank.question("light.2")!, true)], profile: profile, bank: bank)
        XCTAssertEqual(step, "Practise iso.", "the result names what to practise next")
    }
}

final class LearnSkillMigrationTests: XCTestCase {
    /// About-you.json as the app saved it before skill levels (the 16-question quiz).
    private let oldFile = """
    {"values":{"subjects":["wildlife","travel"],"level":["confident"],"frustrations":["blurryBirds"],"goal":["motion"],
    "check.birdShutter":["250"],"check.egret":["protect"],"check.aperture":["more"],"check.iso":["speed"]},
    "completed":810000000,"skipped":false}
    """

    func testAnOldSavedFileLoadsAndMigrates() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("LearnQuizMigration-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let store = LearnAnswersStore(directory: directory)
        try Data(oldFile.utf8).write(to: store.fileURL)

        let loaded = store.load()
        XCTAssertTrue(loaded.hasAnswers, "old answers still load")
        XCTAssertEqual(loaded.subjects, [.wildlife, .travel])
        XCTAssertNil(loaded.skillProfile, "nothing written until the next save")
        let skills = loaded.skills
        XCTAssertEqual(skills.prior, LearnSkillProfile.prior(for: .confident))
        XCTAssertEqual(skills.level(.shutter).answered, 1, "the old bird shutter check counts")
        XCTAssertLessThan(skills.level(.shutter).rating, skills.prior, "it was missed")
        XCTAssertGreaterThan(skills.level(.exposure).rating, skills.prior, "the egret check was right")
        let completed = try XCTUnwrap(loaded.completed)
        XCTAssertTrue(skills.isDue("check.birdShutter", at: completed.addingTimeInterval(3 * 86_400)), "the missed one comes back")
        XCTAssertFalse(skills.isDue("check.egret", at: completed.addingTimeInterval(30 * 86_400)))

        // Saved with the profile, it reads back the same.
        var updated = loaded
        updated.skillProfile = skills
        store.save(updated)
        XCTAssertEqual(LearnAnswersStore(directory: directory).load(), updated)
        // A file of the new format still loads in the old shape's fields.
        XCTAssertEqual(LearnAnswersStore(directory: directory).load().frustrations, [.blurryBirds])
    }

    func testNoAnswersMigrateToAnEmptyProfile() {
        let skills = LearnAnswers().skills
        XCTAssertTrue(skills.history.isEmpty)
        XCTAssertEqual(skills.prior, LearnSkillProfile.prior(for: nil))
    }
}

final class LearnPersonalizerSkillTests: XCTestCase {
    private func tip(_ rule: String, topic: LearnTopic, strength: Double = 0.5) -> LearnTip {
        LearnTip(ruleID: rule, camera: LearnCamera(key: "OM|OM-3", name: "OM System OM-3", family: .omSystem), topic: topic,
                 kind: .problem, title: rule, finding: "f", basis: "b", why: "w", tryThis: "t", manualSearch: nil, evidence: [],
                 chart: nil, examples: [], sampleSize: 100, metric: 0.3, strength: strength)
    }

    private func answers(focus: Double, shutter: Double, answered: Int = 6) -> LearnAnswers {
        var profile = LearnSkillProfile()
        profile.skills[LearnQuizSkill.autofocus.rawValue] = LearnSkillLevel(rating: focus, answered: answered)
        profile.skills[LearnQuizSkill.shutter.rawValue] = LearnSkillLevel(rating: shutter, answered: answered)
        var answers = LearnAnswers(values: [:], completed: start)
        answers.skillProfile = profile
        return answers
    }

    func testABeginnerGetsTheBasicsAndAnExpertTheAdvancedTip() throws {
        let bank = syntheticBank()
        let tips = [tip("motion.longLensSlow", topic: .motion, strength: 0.9), tip("focus.smallSubjects", topic: .focus, strength: 0.1)]
        let personal = LearnPersonalizer.personalize(tips, answers: answers(focus: 0.7, shutter: 3.2), bank: bank)
        XCTAssertEqual(personal.first?.tip.ruleID, "focus.smallSubjects", "the weak skill's tip moves up")
        let focus = try XCTUnwrap(personal.first { $0.tip.ruleID == "focus.smallSubjects" })
        XCTAssertEqual(focus.depth, .basic)
        XCTAssertEqual(focus.skill, .autofocus)
        XCTAssertTrue(focus.showsWhy)
        XCTAssertEqual(focus.explainer, "Basic autofocus.")
        XCTAssertEqual(focus.reason, "Your quiz answers suggest autofocus is worth working on.")
        XCTAssertNil(focus.advancedTip)
        let motion = try XCTUnwrap(personal.first { $0.tip.ruleID == "motion.longLensSlow" })
        XCTAssertEqual(motion.depth, .advanced)
        XCTAssertFalse(motion.showsWhy, "an expert skips the basics")
        XCTAssertEqual(motion.advancedTip, "Advanced shutter.")
    }

    func testTooFewAnswersChangeNothing() {
        let bank = syntheticBank()
        let tips = [tip("motion.longLensSlow", topic: .motion, strength: 0.9), tip("focus.smallSubjects", topic: .focus, strength: 0.1)]
        let plain = LearnPersonalizer.personalize(tips, answers: LearnAnswers(), bank: bank)
        let barely = LearnPersonalizer.personalize(tips, answers: answers(focus: 0.7, shutter: 3.2, answered: 1), bank: bank)
        XCTAssertEqual(plain.map(\.tip.ruleID), barely.map(\.tip.ruleID))
        XCTAssertTrue(barely.allSatisfy { $0.depth == .standard && $0.advancedTip == nil })
        // The old entry point still works and uses the bundled bank.
        XCTAssertEqual(LearnPersonalizer.personalize(tips, answers: LearnAnswers()).count, 2)
    }

    func testEveryRuleMapsToASkill() {
        for rule in LearnRules.all.map(\.id) where !rule.hasPrefix("people.goingWell") {
            XCTAssertNotNil(LearnQuizSkill.forRule(rule), rule)
        }
        XCTAssertEqual(LearnQuizSkill.forRule("exposure.highISOJPEG"), .iso)
        XCTAssertEqual(LearnQuizSkill.forRule("features.proCapture"), .birdsInFlight)
    }

    func testWordingIsShort() {
        XCTAssertEqual(LearnQuizWording.levelLine(LearnSkillLevel(rating: 0.5, answered: 1)), "Getting started, from 1 answer")
        XCTAssertEqual(LearnQuizWording.score(4, 5), "4 of 5 right")
        XCTAssertEqual(LearnQuizWording.progressLabel(1, 5), "Question 2 of 5")
    }
}
