import XCTest
@testable import CameraTransfer

// Learn's quiz, personal weighting and coaching loop: scoring, weighting, drill choice, before/after with
// minimum samples, the skills map and the outing recap. All data is synthetic.

private let day0 = Date(timeIntervalSince1970: 1_790_000_000)   // a fixed moment in 2026

private func day(_ n: Int, hour: Int = 8) -> Date { day0.addingTimeInterval(Double(n) * 86_400 + Double(hour) * 3600) }

private func tip(_ rule: String, _ kind: LearnTipKind = .problem, topic: LearnTopic = .motion, strength: Double = 0.5) -> LearnTip {
    LearnTip(ruleID: rule, camera: learnOM, topic: topic, kind: kind, title: rule, finding: "f", basis: "b", why: "w", tryThis: "t",
             manualSearch: nil, evidence: [], chart: nil, examples: [], sampleSize: 100, metric: 0.3, strength: strength)
}

private func answers(_ values: [String: [String]]) -> LearnAnswers {
    LearnAnswers(values: values, completed: day0)
}

/// Long-lens shots on day `d`, `blurred` of `count` blurred.
private func longLens(days: [(day: Int, count: Int, blurred: Int)]) -> LearnProfile {
    var builder = LearnProfileBuilder()
    for entry in days {
        for index in 0..<entry.count {
            var shot = LearnShot(camera: learnOM)
            shot.date = day(entry.day).addingTimeInterval(Double(index) * 5)
            shot.focalLength35 = 400
            shot.exposureTime = 1.0 / 200
            analysed(&shot) { $0.blurred = index < entry.blurred; $0.subjectFound = true }
            builder.add(shot)
        }
    }
    return builder.finish(updated: nil)
}

final class LearnQuizTests: XCTestCase {
    func testQuestionsAreShortAndChecksHaveOneRightAnswer() {
        XCTAssertGreaterThanOrEqual(LearnQuiz.questions.count, 12)
        XCTAssertLessThanOrEqual(LearnQuiz.questions.count, 16)
        XCTAssertEqual(LearnQuiz.checks.count, 4)
        for question in LearnQuiz.checks {
            guard case .check(let correct) = question.kind else { return XCTFail(question.id) }
            XCTAssertEqual(question.options.filter { $0.id == correct }.count, 1, question.id)
            XCTAssertNotNil(question.explanation, question.id)
            XCTAssertFalse(question.relatedRules.isEmpty, question.id)
            for rule in question.relatedRules { XCTAssertNotNil(LearnRules.rule(rule), rule) }
        }
        XCTAssertEqual(Set(LearnQuiz.questions.map(\.id)).count, LearnQuiz.questions.count)
        for frustration in LearnFrustration.allCases {
            for rule in frustration.rules { XCTAssertNotNil(LearnRules.rule(rule), "\(frustration): \(rule)") }
        }
    }

    func testScoringMovesTheStatedLevelByTheChecks() {
        let shaky = LearnQuiz.score(answers([LearnQuiz.level: ["advanced"], "check.birdShutter": ["250"], "check.egret": ["brighter"],
                                              "check.aperture": ["more"], "check.iso": ["speed"]]))
        XCTAssertEqual(shaky.level, .confident, "half the checks missed: one step down")
        XCTAssertEqual(shaky.checksRight, 2)
        XCTAssertEqual(shaky.missedChecks, ["check.birdShutter", "check.egret"])
        let sure = LearnQuiz.score(answers([LearnQuiz.level: ["new"], "check.birdShutter": ["1000"], "check.egret": ["protect"],
                                             "check.aperture": ["more"], "check.iso": ["speed"]]))
        XCTAssertEqual(sure.level, .improving, "all right: up from just starting")
        XCTAssertEqual(LearnQuiz.score(answers([LearnQuiz.level: ["confident"]])).level, .confident, "no checks: as stated")
    }

    func testAnswersAreKeptOnThisDevice() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("LearnQuiz-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let given = answers([LearnQuiz.subjects: ["wildlife", "family"], LearnQuiz.frustrations: ["noise"]])
        LearnAnswersStore(directory: directory).save(given)
        let loaded = LearnAnswersStore(directory: directory).load()
        XCTAssertEqual(loaded, given)
        XCTAssertEqual(loaded.topSubjects, [.wildlife, .family])
        XCTAssertEqual(loaded.frustrations, [.noise])
    }
}

final class LearnPersonalizerTests: XCTestCase {
    func testAStatedFrustrationConfirmedByThePhotosRanksFirst() {
        let tips = [tip("light.midday", topic: .light, strength: 1), tip("motion.longLensSlow", strength: 0.1),
                    tip("features.rawPlusJPEG", .feature, topic: .features)]
        let plain = LearnPersonalizer.personalize(tips, answers: LearnAnswers())
        XCTAssertEqual(plain.first?.tip.ruleID, "light.midday")
        let personal = LearnPersonalizer.personalize(tips, answers: answers([LearnQuiz.frustrations: ["blurryBirds"]]))
        XCTAssertEqual(personal.first?.tip.ruleID, "motion.longLensSlow")
        XCTAssertEqual(personal.first?.reason, "You said \u{201C}blurry birds or animals\u{201D} frustrates you, and your photos show it too.")
        XCTAssertNil(personal.last?.reason)
    }

    func testFirstNamedFrustrationWeighsMost() {
        let tips = [tip("light.midday", topic: .light), tip("exposure.clippedNoComp", topic: .exposure)]
        let personal = LearnPersonalizer.personalize(tips, answers: answers([LearnQuiz.frustrations: ["blownHighlights", "dullLight"]]))
        XCTAssertEqual(personal.map(\.tip.ruleID), ["exposure.clippedNoComp", "light.midday"])
    }

    func testGoalAndSubjectsWeigh() {
        let tips = [tip("people.blinks", topic: .composition, strength: 0.9), tip("motion.animalShutter", strength: 0.1)]
        let birder = LearnPersonalizer.personalize(tips, answers: answers([LearnQuiz.subjects: ["wildlife"]]))
        XCTAssertEqual(birder.first?.tip.ruleID, "motion.animalShutter", "people tips move down for someone who shoots wildlife only")
        let family = LearnPersonalizer.personalize(tips, answers: answers([LearnQuiz.subjects: ["family"]]))
        XCTAssertEqual(family.first?.tip.ruleID, "people.blinks")
        let goal = LearnPersonalizer.personalize([tip("light.midday", topic: .light, strength: 0.1), tip("focus.missedOverall", topic: .focus, strength: 0.9)],
                                                 answers: answers([LearnQuiz.goal: ["light"]]))
        XCTAssertEqual(goal.first?.tip.ruleID, "light.midday")
        XCTAssertEqual(goal.first?.reason, "You want to get better at light this month.")
    }

    func testGoingWellNeverOutranksWhatToWorkOn() {
        let personal = LearnPersonalizer.personalize([tip("focus.goingWell", .goingWell, topic: .focus), tip("light.midday", topic: .light)],
                                                     answers: answers([LearnQuiz.frustrations: ["missedFocus"]]))
        XCTAssertEqual(personal.map(\.tip.ruleID), ["light.midday", "focus.goingWell"])
        XCTAssertEqual(LearnPersonalizer.next([tip("focus.goingWell", .goingWell)], answers: LearnAnswers()).count, 0)
    }

    func testAdvancedGetsTerseTipsAndMissedChecksUnlockExplanations() {
        let tips = [tip("motion.longLensSlow"), tip("exposure.clippedNoComp", topic: .exposure)]
        let advanced = answers([LearnQuiz.level: ["advanced"], "check.birdShutter": ["1000"], "check.egret": ["brighter"],
                                "check.aperture": ["more"], "check.iso": ["speed"]])
        let personal = LearnPersonalizer.personalize(tips, answers: advanced)
        let blur = personal.first { $0.tip.ruleID == "motion.longLensSlow" }
        let clipped = personal.first { $0.tip.ruleID == "exposure.clippedNoComp" }
        XCTAssertEqual(blur?.showsWhy, false, "advanced: no basics")
        XCTAssertNil(blur?.explainer)
        XCTAssertEqual(clipped?.showsWhy, true, "a missed check brings the explanation back")
        XCTAssertEqual(clipped?.explainer, LearnQuiz.question("check.egret")?.explanation)
        let beginner = LearnPersonalizer.personalize(tips, answers: answers([LearnQuiz.level: ["new"]]))
        XCTAssertTrue(beginner.allSatisfy(\.showsWhy))
    }
}

final class LearnCoachLoopTests: XCTestCase {
    func testDrillFollowsThePersonalOrderThenTheGoal() throws {
        let tips = LearnPersonalizer.personalize([tip("light.midday", topic: .light, strength: 1), tip("focus.smallSubjects", topic: .focus)],
                                                 answers: answers([LearnQuiz.frustrations: ["missedFocus"]]))
        XCTAssertEqual(LearnCoach.chooseDrill(tips, answers: LearnAnswers(), profile: LearnProfile())?.drill.id, "focus-small")
        let profile = longLens(days: [(0, 40, 4)])
        let byGoal = LearnCoach.chooseDrill([], answers: answers([LearnQuiz.goal: ["motion"]]), profile: profile)
        XCTAssertEqual(byGoal?.drill.id, "freeze-birds")
        XCTAssertNil(LearnCoach.chooseDrill([], answers: answers([LearnQuiz.goal: ["motion"]]), profile: LearnProfile()),
                     "no photos to measure: no focus")
        for drill in LearnCoach.drills {
            XCTAssertFalse(drill.steps(for: nil).isEmpty)
            for rule in drill.rules { XCTAssertNotNil(LearnRules.rule(rule), rule) }
        }
    }

    func testBeforeAndAfterFromTheUsersOwnPhotos() throws {
        let before = longLens(days: [(0, 100, 31)])
        let drill = try XCTUnwrap(LearnCoach.drill("freeze-birds"))
        let focus = LearnCoach.start(drill, camera: learnOM, profile: before, now: day(5, hour: 0))
        XCTAssertEqual(focus.baselineWhole, 100)
        XCTAssertEqual(focus.baseline, 0.31, accuracy: 1e-9)

        let few = longLens(days: [(0, 100, 31), (6, 12, 1)])
        let waiting = try XCTUnwrap(LearnCoach.progress(focus, profile: few))
        XCTAssertEqual(waiting.verdict, .notEnough)
        XCTAssertEqual(waiting.text, "Not enough photos yet: 12 of the 30 needed since you started. Keep shooting.")

        let later = longLens(days: [(0, 100, 31), (6, 100, 8), (7, 40, 9)])
        let progress = try XCTUnwrap(LearnCoach.progress(focus, profile: later))
        XCTAssertEqual(progress.verdict, .better)
        XCTAssertEqual(progress.text, "Blurred frames at long focal lengths: 31% → 12% over 140 photos.")

        let same = longLens(days: [(0, 100, 31), (6, 100, 29)])
        XCTAssertEqual(LearnCoach.progress(focus, profile: same)?.verdict, .same)
        let worse = longLens(days: [(0, 100, 31), (6, 100, 50)])
        XCTAssertEqual(LearnCoach.progress(focus, profile: worse)?.verdict, .worse)
    }

    func testTooFewPhotosBeforeIsSaidPlainly() throws {
        let drill = try XCTUnwrap(LearnCoach.drill("freeze-birds"))
        let focus = LearnCoach.start(drill, camera: learnOM, profile: longLens(days: [(0, 10, 3)]), now: day(5, hour: 0))
        let progress = try XCTUnwrap(LearnCoach.progress(focus, profile: longLens(days: [(0, 10, 3), (6, 50, 5)])))
        XCTAssertEqual(progress.verdict, .notEnough)
        XCTAssertEqual(progress.text, "Not enough photos from before you started to compare (10 photos).")
    }

    func testSkillsMapTrendsStrengthsFirst() {
        // Motion: blur 40% earlier, 10% in the last four weeks.
        let profile = longLens(days: [(0, 60, 24), (40, 60, 6)])
        let trends = LearnCoach.trends(profile, now: day(41))
        let motion = trends.first { $0.topic == .motion }
        XCTAssertEqual(motion?.trend, .improving)
        XCTAssertEqual(motion?.recentSample, 60)
        XCTAssertEqual(LearnCoachWording.trendText(motion!), "Motion-blurred photos: 10% in the last 4 weeks (from 60 photos), down from 40%.")
        XCTAssertEqual(trends.first?.recent, 0, "the strongest topic (nothing missed or clipped) comes first")
        XCTAssertEqual(trends.last?.recent, nil, "topics without enough photos come last")
        XCTAssertEqual(trends.first { $0.topic == .features }?.trend, .notEnough)
    }

    func testOutingRecap() throws {
        // Usual blur 40%; the latest outing 5%.
        let profile = longLens(days: [(0, 60, 24), (1, 60, 24), (9, 40, 2)])
        let recap = try XCTUnwrap(LearnCoach.recap(profile))
        XCTAssertEqual(recap.photos, 40)
        XCTAssertTrue(recap.wentWell.contains("Blurred frames at long focal lengths: 5%, your usual is 40%."), "\(recap.wentWell)")
        XCTAssertLessThanOrEqual(recap.wentWell.count, 3)
        XCTAssertNil(recap.tryNext)

        let worse = try XCTUnwrap(LearnCoach.recap(longLens(days: [(0, 60, 6), (9, 40, 20)])))
        XCTAssertEqual(worse.tryNext, "Blurred frames at long focal lengths: 50%, your usual is 10%. Next time: freeze small birds.")
        // Every metric reads as a label, singular or plural ("Clipped highlights", "Focus behind the subject").
        for metric in LearnMetric.allCases {
            let text = LearnCoach.recapTryNext(metric, today: 0.2, usual: 0.08, drill: "Protect highlights")
            XCTAssertEqual(text, "\(metric.title): 20%, your usual is 8%. Next time: protect highlights.")
            XCTAssertFalse(text.contains(" was ") || text.contains(" were "), text)
        }
        XCTAssertEqual(worse.drillID, "freeze-birds")
        XCTAssertEqual(worse.wentWell, ["Nothing stood out from your usual numbers this time."])
        XCTAssertNil(LearnCoach.recap(longLens(days: [(0, 10, 1)])), "no outing with enough photos")
    }

    // MARK: The outing recap on Cull's Finish and Import's done card

    func testOutingCardShowsOnlyForTheseDaysWithEnoughPhotos() throws {
        // Usual blur 40% (days 0 and 1); day 9, 40 photos, 5%.
        let profile = longLens(days: [(0, 60, 24), (1, 60, 24), (9, 40, 2)])
        // Another photo of that day (an hour later): the same outing.
        let card = try XCTUnwrap(LearnOutingRecap.card(profile: profile, learnInUse: true, captureDates: [day(9, hour: 9)]))
        XCTAssertEqual(card.dayKey, LearnTimeline.dayKey(day(9)))
        XCTAssertEqual(card.photos, 40)
        XCTAssertEqual(card.fromLine, "From 40 photos Learn has read.")
        XCTAssertTrue(card.title.hasPrefix("Your Outing \u{00B7} "), card.title)
        XCTAssertTrue(card.wentWell.contains("Blurred frames at long focal lengths: 5%, your usual is 40%."), "\(card.wentWell)")
        XCTAssertFalse(card.wentWell.contains { $0.contains("(from") }, "the photo count is said once, in the first line")
        XCTAssertLessThanOrEqual(card.wentWell.count, 3)
        XCTAssertNil(card.tryNext)

        // The photos just culled are from a day Learn has not read: nothing, even though another day qualifies.
        XCTAssertNil(LearnOutingRecap.card(profile: profile, learnInUse: true, captureDates: [day(20)]))
        // Several days in one import: the newest one Learn has read enough of.
        XCTAssertEqual(LearnOutingRecap.card(profile: profile, learnInUse: true, captureDates: [day(9), day(20)])?.dayKey,
                       LearnTimeline.dayKey(day(9)))
        // Too few photos read of that day (19 of the 20 needed): nothing.
        let few = longLens(days: [(0, 60, 24), (1, 60, 24), (9, 19, 1)])
        XCTAssertNil(LearnOutingRecap.card(profile: few, learnInUse: true, captureDates: [day(9)]))
        XCTAssertNotNil(LearnOutingRecap.card(profile: longLens(days: [(0, 60, 24), (1, 60, 24), (9, 20, 1)]),
                                              learnInUse: true, captureDates: [day(9)]), "20 photos is enough")
        // Nothing earlier to compare with: no numbers to show, so no card.
        XCTAssertNil(LearnOutingRecap.card(profile: longLens(days: [(9, 40, 2)]), learnInUse: true, captureDates: [day(9)]))
        // No dates known: nothing.
        XCTAssertNil(LearnOutingRecap.card(profile: profile, learnInUse: true, captureDates: []))
    }

    func testOutingCardIsOffWhenLearnIsUnusedOrTheCardWasClosed() {
        let profile = longLens(days: [(0, 60, 24), (1, 60, 24), (9, 40, 2)])
        XCTAssertNil(LearnOutingRecap.card(profile: profile, learnInUse: false, captureDates: [day(9)]), "Learn never used")
        XCTAssertNil(LearnOutingRecap.card(profile: LearnProfile(), learnInUse: true, captureDates: [day(9)]), "nothing read")
        let key = LearnTimeline.dayKey(day(9))
        XCTAssertNil(LearnOutingRecap.card(profile: profile, learnInUse: true, captureDates: [day(9)], dismissed: [key]),
                     "closed once, it stays closed for that outing")

        let defaults = UserDefaults(suiteName: "outing-recap-\(UUID().uuidString)")!
        let dismissals = LearnOutingRecapDismissals(defaults: defaults)
        XCTAssertTrue(dismissals.days.isEmpty)
        dismissals.dismiss(key)
        XCTAssertEqual(LearnOutingRecapDismissals(defaults: defaults).days, [key])
        for index in 0..<(LearnOutingRecapDismissals.keep + 5) { dismissals.dismiss(String(format: "2000-01-%02d", index)) }
        XCTAssertEqual(dismissals.days.count, LearnOutingRecapDismissals.keep, "only the newest days are kept")
        XCTAssertTrue(dismissals.days.contains(key), "the newest day stays")
    }

    func testOutingCardLeavesOutTheFillerAndKeepsTheThingToTry() throws {
        // Worse than usual: no "Nothing stood out" filler line, only the thing to try next time.
        let worse = longLens(days: [(0, 60, 6), (9, 40, 20)])
        let card = try XCTUnwrap(LearnOutingRecap.card(profile: worse, learnInUse: true, captureDates: [day(9)]))
        XCTAssertEqual(card.wentWell, [])
        XCTAssertEqual(card.tryNext, "Blurred frames at long focal lengths: 50%, your usual is 10%. Next time: freeze small birds.")
        // The same as usual: nothing beat it and nothing to work on, so no card rather than an empty one.
        let same = longLens(days: [(0, 60, 12), (9, 40, 8)])
        XCTAssertEqual(LearnCoach.recap(same)?.wentWell, [LearnCoach.nothingStoodOut], "Learn's own recap says so")
        XCTAssertNil(LearnOutingRecap.card(profile: same, learnInUse: true, captureDates: [day(9)]))
        // Learn's own recap restricted to a day.
        XCTAssertEqual(LearnCoach.recap(worse, onlyDays: [LearnTimeline.dayKey(day(0))])?.photos, 60)
        XCTAssertNil(LearnCoach.recap(worse, onlyDays: []))
    }

    func testDaysAndWeeksSurviveMergeAndOldProfilesLoad() throws {
        let a = longLens(days: [(0, 10, 1)])
        let b = longLens(days: [(0, 5, 1), (3, 5, 0)])
        let merged = a.merged(with: b)
        let key = LearnTimeline.dayKey(day(0))
        XCTAssertEqual(merged.cameras.first?.days?[key]?["photos"], 15)
        XCTAssertEqual(merged.cameras.first?.days?[key]?[LearnCount.longLensBlurred.rawValue], 2)
        // A profile saved before days and weeks existed still decodes.
        var old = try XCTUnwrap(a.cameras.first)
        old.days = nil
        old.weeks = nil
        let data = try JSONEncoder().encode(old)
        XCTAssertNoThrow(try JSONDecoder().decode(LearnCameraProfile.self, from: data))
    }

    func testCoachStateIsKept() {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("LearnCoach-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let focus = LearnFocus(drillID: "freeze-birds", cameraKey: learnOM.key, cameraName: learnOM.name, started: day0,
                               baselinePart: 3, baselineWhole: 10)
        LearnCoachStore(directory: directory).update { $0.focus = focus; $0.wantsReminder = true }
        let loaded = LearnCoachStore(directory: directory).load()
        XCTAssertEqual(loaded.focus, focus)
        XCTAssertTrue(loaded.wantsReminder)
    }
}
