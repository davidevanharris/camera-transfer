import XCTest
@testable import CameraTransfer

/// Best Photos: people who look at the camera rank higher, the amount counts new suggestions only,
/// captions and new album names. Synthetic data only.
final class BestPeopleAndCountTests: XCTestCase {
    private func id(_ n: Int) -> CullContentID { CullContentID(rawValue: "P|\(n)") }
    private let degree = Double.pi / 180

    private func face(_ height: Double = 0.2, yaw: Double? = 0, pitch: Double? = 0, pupil: Double? = nil) -> CullFace {
        CullFace(box: NormRect(x: 0.2, y: 0.2, width: height * 0.8, height: height), yaw: yaw.map { $0 * degree },
                 pitch: pitch.map { $0 * degree }, pupilOffset: pupil)
    }

    // MARK: Looking at the camera

    func testFrontalBeatsTurnedHead() {
        XCTAssertEqual(LookingAtCamera.score(face(yaw: 0, pitch: 0)) ?? -1, 1, accuracy: 0.0001)
        XCTAssertEqual(LookingAtCamera.score(face(yaw: 70)) ?? -1, 0, accuracy: 0.0001)
        let slight = LookingAtCamera.score(face(yaw: 25)) ?? -1
        XCTAssertTrue(slight > 0.3 && slight < 0.9)
        XCTAssertTrue((LookingAtCamera.score(face(yaw: 0, pitch: 35)) ?? 1) < 0.2, "chin up or down")
    }

    func testPupilsCentredHelpAndNothingMeasuredIsNil() {
        XCTAssertNil(LookingAtCamera.score(face(yaw: nil, pitch: nil, pupil: nil)))
        let centred = LookingAtCamera.score(face(yaw: 0, pitch: 0, pupil: 0.05)) ?? -1
        let away = LookingAtCamera.score(face(yaw: 0, pitch: 0, pupil: 0.9)) ?? -1
        XCTAssertEqual(centred, 1, accuracy: 0.0001)
        XCTAssertEqual(away, 1 - LookingAtCamera.pupilShare, accuracy: 0.0001)
        XCTAssertEqual(LookingAtCamera.score(face(yaw: nil, pitch: nil, pupil: 0.05)) ?? -1, 1, accuracy: 0.0001)
    }

    func testOneOfThreeFacesLooking() {
        let faces = [face(yaw: 0), face(yaw: 80), face(yaw: -80)]
        XCTAssertEqual(LookingAtCamera.photoScore(faces) ?? -1, 1.0 / 3.0, accuracy: 0.0001)
    }

    func testTinyBackgroundFaceIsIgnored() {
        let main = face(0.3, yaw: 0)
        let tinyTurned = face(0.02, yaw: 80)
        let smallTurned = face(0.1, yaw: 80)
        XCTAssertEqual(LookingAtCamera.photoScore([main, tinyTurned]) ?? -1, 1, accuracy: 0.0001, "under the clear-face size")
        XCTAssertEqual(LookingAtCamera.photoScore([main, smallTurned]) ?? -1, 1, accuracy: 0.0001, "under half the tallest face")
    }

    func testNoFaceDataIsNeutral() {
        XCTAssertNil(LookingAtCamera.photoScore([]))
        XCTAssertNil(LookingAtCamera.photoScore([face(yaw: nil, pitch: nil)]), "an older saved analysis")
        var facts = BestFacts()
        facts.tallestFace = 0.2
        let neutral = BestPeopleBoost.bonus(strength: 0.12, isPeople: true, facts: facts, normalised: [:])
        facts.lookingAtCamera = LookingAtCamera.neutral
        XCTAssertEqual(neutral, BestPeopleBoost.bonus(strength: 0.12, isPeople: true, facts: facts, normalised: [:]), accuracy: 0.0001)
    }

    func testOldSavedFaceDecodesWithoutHeadPose() throws {
        let old = #"{"box":{"x":0.1,"y":0.1,"width":0.2,"height":0.25},"quality":0.7}"#
        let decoded = try JSONDecoder().decode(CullFace.self, from: Data(old.utf8))
        XCTAssertNil(decoded.yaw)
        XCTAssertNil(decoded.pitch)
        XCTAssertNil(decoded.pupilOffset)
        XCTAssertEqual(FrameAnalysis.currentVersion, 5, "the saved analyses are kept")
    }

    // MARK: The bonus

    private func facts(looking: Double?, eyesOpen: Bool? = true, clipped: Double = 0) -> BestFacts {
        var facts = BestFacts()
        facts.tallestFace = 0.2
        facts.lookingAtCamera = looking
        facts.eyesOpen = eyesOpen
        facts.clippedShare = clipped
        return facts
    }

    func testBonusFavoursLookingAndIsMonotonicInStrength() {
        let looking = BestPeopleBoost.bonus(strength: 0.12, isPeople: true, facts: facts(looking: 1), normalised: [.sharpness: 0.8])
        let away = BestPeopleBoost.bonus(strength: 0.12, isPeople: true, facts: facts(looking: 0), normalised: [.sharpness: 0.8])
        XCTAssertTrue(looking > away && away > 0)
        XCTAssertEqual(looking, 0.12, accuracy: 0.0001)
        var last = -1.0
        for strength in [0.0, 0.05, 0.1, 0.2] {
            let value = BestPeopleBoost.bonus(strength: strength, isPeople: true, facts: facts(looking: 0.7), normalised: [:])
            XCTAssertTrue(value >= last)
            last = value
        }
        XCTAssertEqual(BestPeopleBoost.bonus(strength: 0.12, isPeople: false, facts: facts(looking: 1), normalised: [:]), 0)
    }

    func testNoBonusForClosedEyesSoftFocusOrBadExposure() {
        XCTAssertEqual(BestPeopleBoost.bonus(strength: 0.12, isPeople: true, facts: facts(looking: 1, eyesOpen: false), normalised: [:]), 0)
        XCTAssertEqual(BestPeopleBoost.bonus(strength: 0.12, isPeople: true, facts: facts(looking: 1), normalised: [.sharpness: 0.1]), 0)
        XCTAssertEqual(BestPeopleBoost.bonus(strength: 0.12, isPeople: true, facts: facts(looking: 1, clipped: 0.4), normalised: [:]), 0)
    }

    private func candidate(_ n: Int, signals: [BestSignal: Double], people: Bool, facts: BestFacts = BestFacts()) -> BestCandidate {
        var assessment = BestAssessment()
        assessment.signals = signals
        assessment.facts = facts
        return BestCandidate(id: id(n), time: nil, featurePrint: nil, assessment: assessment, user: BestUserState(), isPeople: people)
    }

    func testSharpLandscapeStillBeatsBlurredPortrait() {
        var settings = BestOfDaySettings()
        settings.peopleBonus = BestPhotosPeople.strength
        let landscape = candidate(1, signals: [.sharpness: 100, .aesthetics: 0.8, .exposure: 1], people: false)
        let blurred = candidate(2, signals: [.sharpness: 1, .aesthetics: 0.5, .exposure: 1], people: true, facts: facts(looking: 1))
        let other = candidate(3, signals: [.sharpness: 50, .aesthetics: 0.4, .exposure: 1], people: false)
        let scored = BestOfDay.scored([landscape, blurred, other], settings: settings)
        let byID = Dictionary(uniqueKeysWithValues: scored.map { ($0.id, $0) })
        XCTAssertEqual(byID[id(2)]?.peopleBonus, 0, "soft focus gets no help")
        XCTAssertTrue((byID[id(1)]?.score ?? 0) > (byID[id(2)]?.score ?? 1))
    }

    func testGoodPortraitLookingAtCameraRisesWithTheBonus() {
        let portrait = candidate(1, signals: [.sharpness: 60, .aesthetics: 0.5], people: true, facts: facts(looking: 1))
        let scene = candidate(2, signals: [.sharpness: 60, .aesthetics: 0.55], people: false)
        let off = BestOfDay.scored([portrait, scene], settings: BestOfDaySettings())
        var on = BestOfDaySettings()
        on.peopleBonus = BestPhotosPeople.strength
        let boosted = BestOfDay.scored([portrait, scene], settings: on)
        XCTAssertEqual(off[0].peopleBonus, 0, "off elsewhere")
        XCTAssertEqual(boosted[0].score - off[0].score, BestPhotosPeople.strength, accuracy: 0.0001)
        XCTAssertEqual(boosted[1].score, off[1].score, accuracy: 0.0001)
    }

    // MARK: The people share

    private func entry(_ n: Int, score: Double, people: Bool, bonus: Double = 0) -> BestScored {
        BestScored(candidate: BestCandidate(id: id(n), time: nil, featurePrint: nil, assessment: BestAssessment(),
                                            user: BestUserState(), isPeople: people),
                   normalised: [:], score: score, tasteAdjustment: 0, peopleBonus: bonus)
    }

    private func mixedDay() -> [BestScored] {
        let scenery = (0..<12).map { entry($0, score: 0.9 - Double($0) * 0.01, people: false) }
        let people = (0..<12).map { entry(100 + $0, score: 0.6 - Double($0) * 0.01, people: true) }
        return scenery + people
    }

    func testPeopleShareRisesWithTheFloor() {
        var settings = BestOfDaySettings()
        settings.listLength = 10
        settings.peopleBalance = .fewer
        settings.spreadPenalty = 0
        let before = BestSelector.select(mixedDay(), settings: settings).peoplePicked
        settings.peopleShareFloor = BestPhotosPeople.minimumShare
        let after = BestSelector.select(mixedDay(), settings: settings).peoplePicked
        XCTAssertTrue(after > before)
        XCTAssertTrue(after >= 5, "people take most of the places when good ones exist")
    }

    func testFloorNeverFillsWithPoorPeoplePhotos() {
        var settings = BestOfDaySettings()
        settings.listLength = 6
        settings.spreadPenalty = 0
        settings.peopleShareFloor = 0.6
        // Their score is only above the floor because of the bonus.
        let day = (0..<10).map { entry($0, score: 0.8, people: false) } + (0..<5).map { entry(100 + $0, score: 0.4, people: true, bonus: 0.1) }
        let selection = BestSelector.select(day, settings: settings)
        XCTAssertEqual(selection.peoplePicked, 0)
        XCTAssertEqual(selection.picks.count, 6)
    }

    func testDefaultsKeepBestOfTheDayUnchanged() throws {
        let settings = BestOfDaySettings()
        XCTAssertEqual(settings.peopleBonus, 0)
        XCTAssertEqual(settings.peopleShareFloor, 0)
        let old = #"{"listLength":50}"#
        let decoded = try JSONDecoder().decode(BestOfDaySettings.self, from: Data(old.utf8))
        XCTAssertEqual(decoded.peopleBonus, 0)
    }

    // MARK: The amount is new suggestions

    func testAmountCountsOnlyNewSuggestions() {
        let ranked = (1...20).map(id)
        let none = BestPhotosPlan.choosePlusFavorites(ranked, dates: [:], amount: 5, minPerDay: 2, existingFavorites: [])
        XCTAssertEqual(none, (1...5).map(id), "no favorites: as before")

        let favorites: Set<CullContentID> = [id(2), id(5), id(7)]
        let some = BestPhotosPlan.choosePlusFavorites(ranked, dates: [:], amount: 5, minPerDay: 2, existingFavorites: favorites)
        XCTAssertEqual(some.filter { !favorites.contains($0) }.count, 5, "five new ones")
        XCTAssertEqual(some.filter { favorites.contains($0) }.count, 3, "all three favorites shown")
        XCTAssertEqual(some, [1, 2, 3, 4, 5, 6, 7, 8].map(id), "rank order")

        let many = Set((1...10).map(id))
        let more = BestPhotosPlan.choosePlusFavorites(ranked, dates: [:], amount: 3, minPerDay: 2, existingFavorites: many)
        XCTAssertEqual(more.count, 13, "more favorites than the amount: 3 new plus all 10")
        XCTAssertEqual(more.filter { !many.contains($0) }, [11, 12, 13].map(id))

        let outside: Set<CullContentID> = [id(900)]
        XCTAssertEqual(BestPhotosPlan.choosePlusFavorites(ranked, dates: [:], amount: 2, minPerDay: 2, existingFavorites: outside),
                       [id(1), id(2)], "favorites that are not listed add nothing")
        XCTAssertEqual(BestPhotosPlan.choosePlusFavorites(ranked, dates: [:], amount: 0, minPerDay: 2, existingFavorites: favorites),
                       [id(2), id(5), id(7)])
    }

    func testBaselineFixesTheFirstSight() {
        var baseline = FavoriteBaseline()
        var state: Set<CullContentID> = [id(1)]
        baseline.observe([id(1), id(2)]) { state.contains($0) }
        state.insert(id(2))
        state.remove(id(1))
        baseline.observe([id(1), id(2), id(3)]) { state.contains($0) }
        XCTAssertEqual(baseline.favorites, [id(1)], "hearting later does not make it an earlier favorite")
    }

    func testSummaryNamesTheEarlierFavorites() {
        let day = BestPhotosPlan.Day(date: Date(timeIntervalSince1970: 1_765_000_000), ids: [id(1)])
        XCTAssertEqual(BestPhotosPlan.summary(picked: 55, photos: 350, videos: 0, days: [day], earlierFavorites: 15),
                       "40 suggested, plus 15 favorites you already had, from 350 photos.")
        XCTAssertEqual(BestPhotosPlan.summary(picked: 41, photos: 350, videos: 0, days: [day], earlierFavorites: 1),
                       "40 suggested, plus 1 favorite you already had, from 350 photos.")
    }

    // MARK: Caption and album name

    func testCaptionCleaningAndItems() {
        XCTAssertNil(ShareCaption.clean("   \n "))
        XCTAssertNil(ShareCaption.clean(nil))
        XCTAssertEqual(ShareCaption.clean("  Hello  "), "Hello")
        XCTAssertEqual(ShareCaption.clean(String(repeating: "a", count: 900))?.count, 500)
        XCTAssertEqual(ShareCaption.limited(String(repeating: "b", count: 600)).count, 500)
        let files: [Any] = ["a.jpg", "b.jpg"]
        XCTAssertEqual(ShareCaption.activityItems(files: files, texts: [], caption: nil).count, 2)
        XCTAssertEqual(ShareCaption.activityItems(files: files, texts: [], caption: "  ").count, 2)
        let withCaption = ShareCaption.activityItems(files: files, texts: ["note"], caption: " Day one ")
        XCTAssertEqual(withCaption.count, 4)
        XCTAssertEqual(withCaption.last as? String, "Day one")
        XCTAssertEqual(ShareCaption.footer, "The caption is sent with the photos. It is not written into them.")
    }

    func testAlbumNames() {
        XCTAssertNil(NewAlbumName.clean("  "))
        XCTAssertFalse(NewAlbumName.canCreate(""))
        XCTAssertEqual(NewAlbumName.clean("  Trip  "), "Trip")
        XCTAssertEqual(NewAlbumName.clean(String(repeating: "x", count: 150))?.count, 100)
        let now = Date(timeIntervalSince1970: 1_765_000_000)
        let suggested = NewAlbumName.initialText(forNewFavorites: true, base: "Best Photos Favorites", now: now)
        XCTAssertTrue(suggested.hasPrefix("Best Photos Favorites, "))
        XCTAssertEqual(NewAlbumName.initialText(forNewFavorites: false, base: "Best Photos Favorites", now: now), "")
        XCTAssertEqual(NewAlbumName.existingMessage("Trip"), "Added to the existing album \u{201C}Trip\u{201D}.")
        XCTAssertEqual(NewAlbumName.createdMessage(count: 3, title: "Trip"), "Added 3 items to the new album \u{201C}Trip\u{201D}.")
        XCTAssertTrue(ShareDestination.newPhotosAlbum(title: "X").isShared == false)
        XCTAssertEqual(ShareFlowText.button(count: 2, destination: .newPhotosAlbum(title: "X")), "Add 2 Items to \u{201C}X\u{201D}")
    }
}
