import XCTest
@testable import WeatherFrog

/// Language Animals: the stage above every quiz (LangStage.swift). The reward for a run of right answers is a
/// pure function of the run, the kind of animal and how much may move; these tests pin it to the web's ladder
/// (web/js/stage-tricks.js, web/tests/test_langplus_stage.py).
final class LangStageTests: XCTestCase {

    // MARK: The ladder

    func testLevelsClimbToThePartyThenGoRoundTheEncore() {
        XCTAssertEqual((0...11).map { LangStage.level(streak: $0) }, [0, 1, 2, 3, 4, 5, 6, 3, 4, 5, 6, 3])
        XCTAssertEqual(LangStage.level(streak: -3), 0)
        XCTAssertEqual(LangStage.levels, [nil, .hop, .flip, .special, .duet, .party, .conga])
        XCTAssertLessThanOrEqual(LangStage.newTricks.count, 4)
    }

    func testRightAnswersClimbTheLadder() {
        let tricks = (1...6).map { LangStage.reward(streak: $0, kind: "Panda", move: "walk", motion: .full).trick }
        XCTAssertEqual(tricks, [.hop, .flip, .special, .duet, .party, .conga])
        let first = LangStage.reward(streak: 1, kind: "Panda", move: "walk", motion: .full)
        XCTAssertEqual(first, LangStageReward(level: 1, trick: .hop, move: "hop", stars: 0, sparkle: true, callOut: false))
        // The animal calls out from the third step up, and only the first step sparkles the name tag.
        XCTAssertEqual((1...6).map { LangStage.reward(streak: $0, kind: "Panda", motion: .full).callOut }, [false, false, true, true, true, true])
        XCTAssertEqual((1...6).map { LangStage.reward(streak: $0, kind: "Panda", motion: .full).sparkle }, [true, false, false, false, false, false])
    }

    func testNoRunIsOnlyALook() {
        let none = LangStage.reward(streak: 0, kind: "Panda", motion: .full)
        XCTAssertEqual(none, LangStageReward(level: 0, trick: .look, move: "look", stars: 0, sparkle: false, callOut: false))
    }

    func testACongaNeedsAFriend() {
        XCTAssertEqual(LangStage.reward(streak: 6, kind: "Koala", motion: .full, friends: 0).trick, .flip)
        XCTAssertEqual(LangStage.reward(streak: 6, kind: "Koala", motion: .full, friends: 2).trick, .conga)
    }

    // MARK: Bodies

    func testBodiesFromTheAnimalList() {
        XCTAssertEqual(LangStageBody.of(kind: "Glass frog", move: "hop"), .frog)
        XCTAssertEqual(LangStageBody.of(kind: "Sloth", move: "climb"), .sloth)
        XCTAssertEqual(LangStageBody.of(kind: "Snake", move: "slither"), .snake)
        XCTAssertEqual(LangStageBody.of(kind: "Bat", move: "fly"), .bat)
        XCTAssertEqual(LangStageBody.of(kind: "Koala", move: "climb"), .quad)
        XCTAssertEqual(LangStageBody.of(kind: "Panda", move: "walk"), .quad)
        XCTAssertEqual(LangStageBody.of(kind: "Capybara", move: "run"), .quad)
        XCTAssertEqual(LangStageBody.of(kind: "Wildcard", move: "fly"), .bird)    // the sihek and the ʻalalā
        XCTAssertEqual(LangStageBody.of(kind: "Wildcard", move: "walk"), .frog)   // the toads and frogs
        XCTAssertEqual(LangStageBody.of(kind: "Wildcard", move: "hop"), .frog)
    }

    func testEveryBodyGetsAMoveItCouldReallyDo() {
        func moves(_ kind: String, _ how: String) -> [String] {
            [2, 4, 6].map { LangStage.reward(streak: $0, kind: kind, move: how, motion: .full).move }
        }
        XCTAssertEqual(moves("Panda", "walk"), ["jump and turn", "jump together", "wave hop"])
        XCTAssertEqual(moves("Glass frog", "hop"), ["jump and turn", "high jump and splash", "wave hop"])
        XCTAssertEqual(moves("Sloth", "climb"), ["slow turn", "arm wave", "arm wave"])
        XCTAssertEqual(moves("Snake", "slither"), ["coil and sway", "rear up", "sway"])
        XCTAssertEqual(moves("Wildcard", "fly"), ["loop the loop", "bob together", "bob"])
        XCTAssertEqual(moves("Bat", "fly"), ["loop", "bob together", "bob"])
        // Snakes and flyers never jump, whatever the trick.
        for body in [LangStageBody.snake, .bird, .bat, .sloth] {
            for trick in [LangStageTrick.hop, .flip, .duet, .conga] {
                XCTAssertFalse(LangStage.move(trick, body: body).contains("jump"), "\(body) \(trick)")
                XCTAssertFalse(LangStage.move(trick, body: body).contains("hop"), "\(body) \(trick)")
            }
        }
    }

    // MARK: Motion

    func testStillShowsStarsAndNothingMoves() {
        for streak in 1...8 {
            let r = LangStage.reward(streak: streak, kind: "Panda", motion: .still)
            XCTAssertEqual(r.trick, .stars)
            XCTAssertEqual(r.stars, min(5, LangStage.level(streak: streak)))
            XCTAssertFalse(r.sparkle)
            XCTAssertFalse(r.callOut)
        }
        XCTAssertEqual(LangStage.finishReward(kind: "Panda", motion: .still).stars, 5)
    }

    func testGentleIsHopsOnly() {
        for streak in 1...8 {
            let r = LangStage.reward(streak: streak, kind: "Glass frog", move: "hop", motion: .gentle)
            XCTAssertEqual(r.trick, .hop)
            XCTAssertEqual(r.stars, 0)
        }
        XCTAssertEqual(LangStage.reward(streak: 4, kind: "Snake", motion: .gentle).move, "bob")
        XCTAssertEqual(LangStage.finishReward(kind: "Panda", motion: .gentle).trick, .hop)
        XCTAssertEqual(LangStage.finishReward(kind: "Panda", motion: .full).trick, .party)
    }

    func testMotionFromTheSettings() {
        XCTAssertEqual(LangStageMotion.from(calm: false, speed: 1, reduceMotion: false), .full)
        XCTAssertEqual(LangStageMotion.from(calm: true, speed: 1, reduceMotion: false), .still)
        XCTAssertEqual(LangStageMotion.from(calm: false, speed: 1, reduceMotion: true), .still)
        XCTAssertEqual(LangStageMotion.from(calm: false, speed: 0, reduceMotion: false), .still)
        XCTAssertEqual(LangStageMotion.from(calm: false, speed: .nan, reduceMotion: false), .still)
        XCTAssertEqual(LangStageMotion.from(calm: false, speed: 2, reduceMotion: false, hopsOnly: true), .gentle)
        XCTAssertEqual(LangStageMotion.from(calm: true, speed: 2, reduceMotion: false, hopsOnly: true), .still)
    }

    func testTheSameValuesAlwaysGiveTheSameReward() {
        for streak in 0...12 {
            for motion in [LangStageMotion.full, .gentle, .still] {
                XCTAssertEqual(LangStage.reward(streak: streak, kind: "Bat", move: "fly", motion: motion),
                               LangStage.reward(streak: streak, kind: "Bat", move: "fly", motion: motion))
            }
        }
    }

    // MARK: The model

    func testAWrongAnswerStartsTheLadderAgainQuietly() {
        let stage = LangStageModel()
        stage.right(); stage.right(); stage.right()
        XCTAssertEqual(stage.event, LangStage.Event(seq: 3, act: .cheer, streak: 3, x: nil))
        stage.wrong(x: 0.8)
        XCTAssertEqual(stage.event, LangStage.Event(seq: 4, act: .look, streak: 0, x: 0.8))
        stage.right()
        XCTAssertEqual(stage.streak, 1)
        XCTAssertEqual(stage.event.act, .cheer)
    }

    func testTheRunnersResultsDriveTheStage() {
        let stage = LangStageModel()
        stage.answered(.seen)
        XCTAssertEqual(stage.event.seq, 0)            // looking at a card is not an answer
        stage.answered(.right); stage.answered(.helped)
        XCTAssertEqual(stage.streak, 2)
        stage.answered(.wrong)
        XCTAssertEqual(stage.streak, 0)
        XCTAssertEqual(stage.event.act, .look)
        stage.answered(.right)
        stage.finish()
        XCTAssertEqual(stage.event, LangStage.Event(seq: 5, act: .finish, streak: 1, x: nil))   // right, helped, wrong, right, finish: five events (a card only looked at is none)
        stage.reset()
        XCTAssertEqual(stage.streak, 0)
    }

    // MARK: What the page is sent

    func testTheScriptTellsThePageItIsAStageAndWhatHappened() {
        let scene = SceneScript.call(day: 20801, mood: "rainy", night: false, speed: 1, calm: false)
        let quiet = LangStage.script(scene: scene, event: LangStage.Event(), motion: .full)
        XCTAssertTrue(quiet.hasSuffix(",\"stage\":true,\"bottomPad\":6});"), quiet)
        XCTAssertFalse(quiet.contains("WFScene.stage("))
        XCTAssertTrue(quiet.hasPrefix("window.WFScene && window.WFScene.set({\"day\":20801,"), quiet)

        let cheer = LangStage.script(scene: scene, event: LangStage.Event(seq: 7, act: .cheer, streak: 7, x: nil), motion: .full)
        XCTAssertTrue(cheer.hasSuffix(" window.WFScene && window.WFScene.stage && window.WFScene.stage({\"seq\":7,\"act\":\"cheer\",\"level\":3,\"streak\":7,\"motion\":\"full\"});"), cheer)

        let look = LangStage.script(scene: scene, event: LangStage.Event(seq: 8, act: .look, streak: 0, x: 1.7), motion: .still)
        XCTAssertTrue(look.hasSuffix("({\"seq\":8,\"act\":\"look\",\"level\":0,\"streak\":0,\"motion\":\"still\",\"x\":1.000});"), look)
        // Two answers never give the same script, so the page is always told.
        XCTAssertNotEqual(cheer, LangStage.script(scene: scene, event: LangStage.Event(seq: 8, act: .cheer, streak: 7, x: nil), motion: .full))
    }
}
