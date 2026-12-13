import XCTest
import UIKit
@testable import CameraTransfer

/// Culling v4: favourites, "Best of the day" (normalisation, scoring, diversity, reasons) and the Shared
/// Album share planning. Synthetic ids and file names only.
final class CullV4Tests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_750_000_000)

    private func id(_ name: String) -> CullContentID { CullContentID(rawValue: name) }

    private func file(_ path: String, size: Int64 = 1000) -> CullFileRef {
        let name = (path as NSString).lastPathComponent
        let role: CullFileRole = RawPairing.role(of: name) == .raw ? .raw : .jpeg
        return CullFileRef(url: URL(fileURLWithPath: "/tmp/card/" + path), relativePath: path, role: role, size: size,
                           modified: t0, id: .file(filename: name, captureDate: t0, size: size))
    }

    private func shot(_ paths: [String]) -> CullItem {
        let files = paths.map { file($0) }
        return CullItem(id: files[0].id, name: RawPairing.stem(of: files[0].filename), files: files, captureDate: t0)
    }

    /// A unit feature print pointing mostly along `axis` (distance grows with the angle between axes).
    private func print(_ axis: Int, mix: Float = 0) -> Data {
        var values = [Float](repeating: 0, count: 16)
        values[axis % 16] = 1
        values[(axis + 1) % 16] = mix
        return FeaturePrintMath.quantize(values)
    }

    private func candidate(_ name: String, signals: [BestSignal: Double], minutes: Double = 0, scene: Int? = nil,
                           user: BestUserState = BestUserState(), facts: BestFacts = BestFacts()) -> BestCandidate {
        BestCandidate(id: id(name), time: t0.addingTimeInterval(minutes * 60), featurePrint: scene.map { print($0) },
                      assessment: BestAssessment(signals: signals, exclusion: nil, facts: facts), user: user)
    }

    // MARK: Favourites

    func testFavoritingKeepsAndUnfavoritingLeavesDecision() {
        let a = id("a")
        let on = CullFavoritePlanner.toggle(a, favorites: [], decisions: [a: .reject])
        XCTAssertEqual(on.favoritesAfter, [a: true])
        XCTAssertEqual(on.decisionsAfter, [a: .keep], "favouriting implies keep")
        XCTAssertEqual(on.decisionsBefore, [a: .reject])
        let off = CullFavoritePlanner.toggle(a, favorites: [a], decisions: [a: .keep])
        XCTAssertEqual(off.favoritesAfter, [a: false])
        XCTAssertTrue(off.decisionsAfter.isEmpty, "removing a heart does not change the decision")
        XCTAssertEqual(CullEdit.favorites(on).label, "Favorite")
        XCTAssertEqual(CullEdit.favorites(off).label, "Remove favorite")
    }

    func testFavoriteTopNOnlyChangesWhatDiffers() {
        let a = id("a"), b = id("b")
        let change = CullFavoritePlanner.set(true, ids: [a, b], favorites: [a], decisions: [a: .keep])
        XCTAssertEqual(change.favoritesAfter, [b: true], "an existing Favorite is left alone")
        XCTAssertEqual(change.decisionsAfter, [b: .keep])
        XCTAssertTrue(CullFavoritePlanner.set(true, ids: [a], favorites: [a], decisions: [a: .keep]).isEmpty)
    }

    func testPendingOverlayAndImportedAssets() {
        let a = id("P|a"), b = id("P|b"), c = id("P|c")
        let shown = CullFavoritePlanner.effective(library: [a, b], pending: [b: false, c: true])
        XCTAssertEqual(shown, [a, c])
        let assets = CullFavoritePlanner.assetsToFavorite(imported: [a: "asset-a", b: "asset-b"], favorites: [b])
        XCTAssertEqual(assets, ["asset-b"])
    }

    func testFavoriteStoreRoundTrip() {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("cullv4-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = CullFavoriteStore(directory: directory)
        let fileID = CullContentID.file(filename: "P1.JPG", captureDate: t0, size: 10)
        store.set(true, for: [fileID])
        let reopened = CullFavoriteStore(directory: directory)
        XCTAssertTrue(reopened.isFavorite(filename: "P1.JPG", captureDate: t0, size: 10))
        reopened.set(nil, for: [fileID])
        XCTAssertEqual(CullFavoriteStore(directory: directory).count, 0)
    }

    func testFavoriteKeyIsPeriod() {
        XCTAssertEqual(CullKeyMap.action(for: .character(".")), .favorite)
        XCTAssertNil(CullKeyMap.action(for: .character("."), modifiers: .command))
        XCTAssertEqual(CullKeyMap.action(for: .character("f")), .peaking, "F stays focus peaking")
        XCTAssertTrue(CullKeyMap.help.contains { $0.action == .favorite })
    }

    func testHeartedShotGetsFiveStarsInSidecar() {
        let best = shot(["DCIM/100/P1.JPG"])
        let hearted = shot(["DCIM/100/P2.JPG", "DCIM/100/P2.ORF"])
        let records = CullSidecarPlanner.records(items: [best, hearted], bursts: [[best.id, hearted.id]],
                                                 scores: [best.id: 0.9, hearted.id: 0.2],
                                                 decisions: [best.id: .keep, hearted.id: .keep], favorites: [hearted.id])
        let ratings = Dictionary(records.map { ($0.relativePath, $0.rating) }, uniquingKeysWith: { a, _ in a })
        XCTAssertEqual(ratings["DCIM/100/P2.ORF"], 5)
        XCTAssertEqual(ratings["DCIM/100/P1.JPG"], 5, "the burst's best still gets 5")
    }

    // MARK: Best of the day: normalisation and score

    func testRankNormalisationWithTies() {
        let values = BestOfDay.rankNormalise([id("a"): 3, id("b"): 1, id("c"): 3, id("d"): 0])
        XCTAssertEqual(values[id("d")], 0)
        XCTAssertEqual(values[id("b")] ?? -1, 1.0 / 3, accuracy: 1e-9)
        XCTAssertEqual(values[id("a")] ?? -1, 2.5 / 3, accuracy: 1e-9, "ties share their mean rank")
        XCTAssertEqual(values[id("a")], values[id("c")])
        XCTAssertEqual(BestOfDay.rankNormalise([id("x"): 7]), [id("x"): 0.5])
    }

    func testScoreUsesOnlyAvailableSignalsAndScaleDoesNotMatter() {
        // Raw scales differ wildly; normalisation is by rank, so only the order matters.
        let a = candidate("a", signals: [.sharpness: 0.001, .aesthetics: -0.9])
        let b = candidate("b", signals: [.sharpness: 0.5, .aesthetics: 0.9])
        let c = candidate("c", signals: [.aesthetics: 0.0])
        let scored = Dictionary(uniqueKeysWithValues: BestOfDay.scored([a, b, c], settings: BestOfDaySettings()).map { ($0.id, $0) })
        XCTAssertGreaterThan(scored[id("b")]!.score, scored[id("a")]!.score)
        XCTAssertEqual(scored[id("c")]!.normalised[.aesthetics], 0.5)
        XCTAssertNil(scored[id("c")]!.normalised[.sharpness], "a missing signal is not counted as bad")
        var edited = BestUserState()
        edited.edited = true
        XCTAssertEqual(BestOfDay.score([.aesthetics: 0.5], user: edited, settings: BestOfDaySettings()), 0.53, accuracy: 1e-9)
    }

    // MARK: Best of the day: diversity

    func testPerSceneCapAndPinnedFirst() {
        var settings = BestOfDaySettings()
        settings.listLength = 3
        settings.perSceneCap = 1
        settings.spreadPenalty = 0
        var favorite = BestUserState()
        favorite.favorite = true
        let list = [
            candidate("same1", signals: [.aesthetics: 0.9], minutes: 0, scene: 1),
            candidate("same2", signals: [.aesthetics: 0.8], minutes: 60, scene: 1),
            candidate("other", signals: [.aesthetics: 0.1], minutes: 120, scene: 5),
            candidate("third", signals: [.aesthetics: 0.05], minutes: 180, scene: 9),
            candidate("mine", signals: [.aesthetics: 0.0], minutes: 240, scene: 13, user: favorite)
        ]
        let chosen = BestOfDay.select(BestOfDay.scored(list, settings: settings), settings: settings).map(\.id.rawValue)
        XCTAssertEqual(chosen.first, "mine", "already a Favorite ranks first")
        XCTAssertEqual(chosen, ["mine", "same1", "other", "third"], "one per scene; the favourite does not use up the list")
    }

    func testTimeSpreadPrefersOtherMomentsOfTheDay() {
        var settings = BestOfDaySettings()
        settings.listLength = 2
        settings.perSceneCap = 5
        settings.spreadPenalty = 0.6
        let list = [
            candidate("morning1", signals: [.aesthetics: 1.0], minutes: 0, scene: 1),
            candidate("morning2", signals: [.aesthetics: 0.9], minutes: 1, scene: 3),
            candidate("evening", signals: [.aesthetics: 0.5], minutes: 600, scene: 7)
        ]
        let chosen = BestOfDay.select(BestOfDay.scored(list, settings: settings), settings: settings).map(\.id.rawValue)
        XCTAssertEqual(chosen, ["morning1", "evening"])
        XCTAssertEqual(BestOfDay.spreadWindow([t0, t0.addingTimeInterval(600 * 60)], listLength: 2), 300 * 60)
    }

    // MARK: Best of the day: candidates

    func testCandidatesSkipScreenshotsRejectsUtilityAndPickGroupWinner() {
        var analysis = FrameAnalysis()
        analysis.subjectMethod = .foregroundMask
        analysis.subjectSharpness = 0.05
        var utility = analysis
        utility.isUtility = true
        let ids = ["b1", "b2", "s", "shot", "u", "x"].map(id)
        let analyses = Dictionary(uniqueKeysWithValues: ids.map { ($0, $0 == id("u") ? utility : analysis) })
        var rejected = BestUserState()
        rejected.rejected = true
        var screenshot = BestUserState()
        screenshot.screenshot = true
        let rank = FrameRank(score: 1, relativeSharpness: 1, sharpnessRank: 1, suggestion: .best)
        let groups = [
            BestGroup(frameIDs: [id("b1"), id("b2")], bestID: id("b1"), isSimilarShots: false,
                      ranks: [id("b1"): rank, id("b2"): FrameRank(score: 0.5, relativeSharpness: 0.5, sharpnessRank: 2, suggestion: .soft)]),
            BestGroup(frameIDs: [id("s")], bestID: id("s"), isSimilarShots: false, ranks: [id("s"): rank]),
            BestGroup(frameIDs: [id("shot")], bestID: id("shot"), isSimilarShots: false, ranks: [id("shot"): rank]),
            BestGroup(frameIDs: [id("u")], bestID: id("u"), isSimilarShots: false, ranks: [id("u"): rank]),
            BestGroup(frameIDs: [id("x")], bestID: id("x"), isSimilarShots: false, ranks: [id("x"): rank])
        ]
        let built = BestOfDay.candidates(groups: groups, analyses: analyses,
                                         users: [id("b1"): rejected, id("shot"): screenshot, id("x"): rejected],
                                         dates: [:], assessors: [OnDeviceSignalsAssessor()], config: CullConfig())
        XCTAssertEqual(built.candidates.map(\.id.rawValue).sorted(), ["b2", "s"], "the rejected winner is replaced by the next frame")
        XCTAssertEqual(built.excluded[.screenshot], 1)
        XCTAssertEqual(built.excluded[.utility], 1)
        XCTAssertEqual(built.excluded[.rejected], 2)
        XCTAssertEqual(built.candidates.first { $0.id == id("b2") }?.groupSize, 2)
    }

    func testIntentionalBlurDoesNotUseSharpness() {
        var analysis = FrameAnalysis()
        analysis.subjectMethod = .foregroundMask
        analysis.subjectSharpness = 0.001
        let panning = CullBlurVerdict(kind: .panning, certain: true)
        let assessed = OnDeviceSignalsAssessor().assess(BestFrameContext(id: id("p"), analysis: analysis, eye: .open, blur: panning),
                                                        config: CullConfig())
        XCTAssertNil(assessed.signals[.sharpness])
        XCTAssertEqual(assessed.facts.intentionalBlur, "Panning shot")
        XCTAssertEqual(assessed.signals[.eyesOpen], 1)
        XCTAssertEqual(assessed.signals[.subject], 1)
    }

    // MARK: Best of the day: reasons

    func testReasonComesFromMeasuredSignals() {
        var facts = BestFacts()
        facts.headMeasured = true
        var c = candidate("a", signals: [:], facts: facts)
        c.groupSize = 12
        let entry = BestScored(candidate: c, normalised: [.sharpness: 1.0, .aesthetics: 0.85, .exposure: 0.2], score: 0.8)
        let text = BestOfDayExplainer.reason(entry, settings: BestOfDaySettings())
        XCTAssertEqual(text, "Best of a burst of 12. Sharpness on the eye / head is the best of the day.")

        var favorite = BestUserState()
        favorite.favorite = true
        let pinned = BestScored(candidate: candidate("b", signals: [:], user: favorite), normalised: [.aesthetics: 0.85], score: 0.5)
        XCTAssertEqual(BestOfDayExplainer.reason(pinned, settings: BestOfDaySettings()),
                       "Already a Favorite. Vision's aesthetics score is in the day's top 15%.")

        let plain = BestScored(candidate: candidate("c", signals: [:]), normalised: [.aesthetics: 0.3], score: 0.3)
        XCTAssertEqual(BestOfDayExplainer.reason(plain, settings: BestOfDaySettings()),
                       "No single signal stands out; it ranks well on the combined signals.")
    }

    func testSmileSentence() {
        var facts = BestFacts()
        facts.faces = 3
        facts.smilingEyesOpen = 2
        XCTAssertEqual(BestOfDayExplainer.signalSentence(.smiles, value: 1, facts: facts), "2 of 3 people smiling with eyes open.")
        facts.smilingEyesOpen = 0
        XCTAssertNil(BestOfDayExplainer.signalSentence(.smiles, value: 1, facts: facts))
    }

    func testSettingsWeights() {
        let settings = BestOfDaySettings()
        XCTAssertEqual(settings.weight(.smiles), settings.peopleWeight / 2)
        XCTAssertEqual(settings.weight(BestSignal(rawValue: "pluggedInModel")), settings.otherWeight)
    }

    // MARK: Shared Album sharing

    func testSharePlanning() {
        var used = Set<String>()
        XCTAssertEqual(CullSharePlanner.fileName(original: "IMG_0001.HEIC", dataExtension: "jpeg", used: &used), "IMG_0001.jpeg")
        XCTAssertEqual(CullSharePlanner.fileName(original: "IMG_0001.HEIC", dataExtension: "jpeg", used: &used), "IMG_0001-2.jpeg")
        XCTAssertNil(CullSharePlanner.caption("  \n "))
        XCTAssertEqual(CullSharePlanner.caption(" Day one \n"), "Day one")
        XCTAssertTrue(CullSharePlanner.excludedActivities(onlySharedAlbum: false).isEmpty)
        XCTAssertTrue(CullSharePlanner.excludedActivities(onlySharedAlbum: true).contains(.airDrop))
        XCTAssertTrue(CullSharePlanner.excludedActivities(onlySharedAlbum: true).contains(.saveToCameraRoll))
        let pair = shot(["DCIM/100/P1.ORF", "DCIM/100/P1.JPG"])
        XCTAssertEqual(CullSharePlanner.shareFile(for: pair)?.filename, "P1.JPG", "the JPEG, not the RAW")
    }
}
