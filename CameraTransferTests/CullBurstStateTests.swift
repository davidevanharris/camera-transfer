import XCTest
import UIKit
@testable import CameraTransfer

/// What the review shows stays one burst's frames: after a burst loses frames under it, after the open burst's
/// first photo is deleted or moved, after a relaunch, and Next / Previous from a burst the filter no longer
/// lists. Then a seeded fuzz of random actions and lifecycle events against the session, checking that
/// nothing traps, indexes stay in range, the counts add up and the open burst's frames are its own.
/// Synthetic data only.
@MainActor
final class CullBurstStateTests: XCTestCase {
    private var folder: URL!
    private var started: [CullSessionModel] = []

    override func setUp() {
        super.setUp()
        folder = CullTestSupport.temporaryDirectory()
        GentleScroll.shared.reset()
    }

    override func tearDown() {
        for model in started { model.close() }
        started = []
        try? FileManager.default.removeItem(at: folder)
        super.tearDown()
    }

    private final class SceneBox { var background = false }

    private func makeModel(scene: SceneBox = SceneBox(), center: NotificationCenter = NotificationCenter()) -> CullSessionModel {
        let directory = folder.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let defaults = UserDefaults(suiteName: "burst-state-\(UUID().uuidString)")!
        let model = CullSessionModel(analyzer: FakeAnalyzer(), cache: CullAnalysisCache(directory: directory),
                                     decisionStore: CullDecisionStore(directory: directory),
                                     burstEditStore: CullBurstEditStore(directory: directory),
                                     cameraFilterStore: CullCameraFilterStore(defaults: defaults),
                                     favoriteStore: CullFavoriteStore(directory: directory),
                                     lifecycle: center)
        model.makeBackgroundWork = { nil }
        model.speciesEnabled = { false }
        model.appInBackground = { scene.background }
        model.windDown = AnalysisWindDown(grace: BackgroundGracePeriod(begin: { _, _ in .invalid }, end: { _ in }))
        model.releaseImagesInBackground = {}
        started.append(model)
        return model
    }

    /// `count` bursts of `frames` frames, 0.1 s apart, ten minutes between bursts.
    private func bursts(_ count: Int, frames: Int = 5, prefix: String = "B") -> [CullItem] {
        var list: [CullItem] = []
        for b in 0..<count {
            for f in 0..<frames {
                list.append(CullTestSupport.item("\(prefix)\(b)F\(f)", time: 1_700_000_000 + Double(b) * 600 + Double(f) * 0.1))
            }
        }
        return list
    }

    private func analysed(_ items: [CullItem]) async -> CullSessionModel {
        let model = makeModel()
        model.start(FakeCullSource(items: items))
        await model.untilWorkEnds()
        return model
    }

    // MARK: The photo on screen belongs to the open burst

    /// Start a new burst at frame 4 of 6: the burst keeps its id with frames 1 to 3, so the photo on screen
    /// (frame 4) left it. Before, the big photo stayed on frame 4 while the strip showed 1 to 3 and swiping did
    /// nothing ("says there are 6 frames but only shows one").
    func testAFrameThatLeftTheBurstIsReplacedByTheBurstsOpeningFrame() {
        let f = (1...6).map { CullContentID(rawValue: "f\($0)") }
        XCTAssertEqual(CullViewerRules.frameWhenFramesChange(current: f[3], frames: Array(f[0..<3]), best: f[1], firstKept: nil),
                       f[1], "the pick of what is left")
        XCTAssertEqual(CullViewerRules.frameWhenFramesChange(current: f[3], frames: Array(f[0..<3]), best: f[1], firstKept: f[2]),
                       f[2], "your first kept frame")
        XCTAssertNil(CullViewerRules.frameWhenFramesChange(current: f[1], frames: Array(f[0..<3]), best: f[0], firstKept: nil),
                     "still in the burst: stay")
        XCTAssertNil(CullViewerRules.frameWhenFramesChange(current: f[1], frames: [], best: f[0], firstKept: nil))
    }

    func testSplittingTheOpenBurstLeavesTheModelOnFramesOfThatBurst() async {
        let model = await analysed(bursts(1, frames: 6))
        guard let burst = model.visibleBursts.first, burst.count == 6 else { return XCTFail("one burst of six") }
        model.selectedBurstID = burst.id
        let onScreen = burst.frameIDs[3]
        model.rememberOpenFrame(onScreen)
        model.split(burst, before: onScreen)
        let open = model.selectedBurstID.flatMap { model.burst($0) }
        XCTAssertNotNil(open)
        XCTAssertEqual(open?.count, 3)
        XCTAssertFalse(open?.frameIDs.contains(onScreen) ?? true)
        // What the review does when the frames change under it.
        let shown = CullViewerRules.frameWhenFramesChange(current: onScreen, frames: open?.frameIDs ?? [],
                                                         best: open?.bestID ?? onScreen, firstKept: nil)
        XCTAssertTrue(open?.frameIDs.contains(shown ?? onScreen) ?? false, "the photo shown is one of the burst's frames")
    }

    // MARK: Relaunch opens on the pick

    /// A burst opened before its pick was known shows its first frame. That frame must not be saved as yours:
    /// after iOS ends the app, the burst opened on its first frame for good.
    func testOnlyAFrameYouMovedToIsSavedForARelaunch() {
        let a = CullContentID(rawValue: "a"), b = CullContentID(rawValue: "b")
        XCTAssertNil(CullViewerRules.frameToRemember(current: a, openedOn: a, userMoved: false))
        XCTAssertEqual(CullViewerRules.frameToRemember(current: b, openedOn: a, userMoved: false), b)
        XCTAssertEqual(CullViewerRules.frameToRemember(current: a, openedOn: a, userMoved: true), a, "came back to it")
        XCTAssertNil(CullViewerRules.frameToRemember(current: nil, openedOn: a, userMoved: true))
    }

    // MARK: Deleting the open burst's first photo

    /// Finish deleted (or moved) the first photo of the open burst: the review stays on the rest of that burst,
    /// not the first burst of the session.
    func testRemovingTheOpenBurstsFirstPhotoKeepsTheReviewOnThatBurst() async {
        let model = await analysed(bursts(3))
        let list = model.visibleBursts
        XCTAssertEqual(list.count, 3)
        let open = list[1]
        model.selectedBurstID = open.id
        model.removeItems([open.frameIDs[0]])
        XCTAssertEqual(model.selectedBurstID, open.frameIDs[1])
        XCTAssertEqual(model.selectedBurstID.flatMap { model.burst($0) }?.count, 4)
    }

    func testRemovingAWholeOpenBurstMovesToTheNextBurst() async {
        let model = await analysed(bursts(3))
        let list = model.visibleBursts
        model.selectedBurstID = list[1].id
        model.removeItems(list[1].frameIDs)
        XCTAssertEqual(model.selectedBurstID, list[2].id)
        model.selectedBurstID = list[2].id
        model.removeItems(list[2].frameIDs)
        XCTAssertEqual(model.selectedBurstID, list[0].id, "the last burst gone: the one before it")
    }

    // MARK: Next and Previous under a filter

    /// Under Needs Review a burst you finished leaves the list; Next from it goes to the burst after it, not
    /// back to the first burst.
    func testNextFromABurstTheFilterNoLongerListsGoesToItsNeighbour() async {
        let model = await analysed(bursts(4))
        let list = model.visibleBursts
        XCTAssertEqual(list.count, 4)
        model.filter = .needsReview
        let done = list[2]
        model.setDecisions(Dictionary(uniqueKeysWithValues: done.frameIDs.map { ($0, CullDecision.keep) }))
        XCTAssertFalse(model.filteredBursts.contains { $0.id == done.id }, "set-up: no longer listed")
        XCTAssertEqual(model.adjacentBurst(to: done.id, offset: 1), list[3].id)
        XCTAssertEqual(model.adjacentBurst(to: done.id, offset: -1), list[1].id)
    }

    // MARK: Make Live Photo

    /// The confirmed key frame must still be in the burst: the burst can lose frames while the sheet is open,
    /// and Make read `items[keyIndex]` past the end.
    func testMakeLivePhotoNeedsTheKeyFrameInTheBurst() {
        var choice = LivePhotoPlan.KeyChoice(suggested: 8)
        choice.confirm()
        XCTAssertTrue(LivePhotoPlan.canMake(choice: choice, frameCount: 10, busy: false))
        XCTAssertFalse(LivePhotoPlan.canMake(choice: choice, frameCount: 6, busy: false))
        XCTAssertFalse(LivePhotoPlan.canMake(choice: choice, frameCount: 8, busy: false))
    }

    // MARK: The strip never traps

    func testPhotoStripSurvivesNonFiniteNumbers() {
        let geometry = PhotoStripGeometry(count: 5, narrowWidth: 20, wideWidth: 40, spacing: 2, currentGap: 4)
        XCTAssertEqual(geometry.index(atOffset: .nan), 0)
        XCTAssertEqual(geometry.index(atOffset: .infinity), 0)
        XCTAssertEqual(geometry.index(atOffset: -.infinity), 0)
        XCTAssertEqual(geometry.cells(atOffset: .nan, visibleWidth: 300), [])
        XCTAssertEqual(geometry.cells(atOffset: 0, visibleWidth: .infinity), [])
        XCTAssertFalse(geometry.cells(atOffset: 0, visibleWidth: 1e300).isEmpty, "a huge width lists every frame")
        XCTAssertFalse(geometry.cells(atOffset: 44, visibleWidth: 300).isEmpty)
    }

    // MARK: Fuzz: random actions and lifecycle events

    /// SplitMix64.
    private struct Rng {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9E3779B97F4A7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
            z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
            return z ^ (z >> 31)
        }
        mutating func int(_ upper: Int) -> Int { upper <= 0 ? 0 : Int(next() % UInt64(upper)) }
        mutating func chance(_ p: Double) -> Bool { Double(next() >> 11) / Double(1 << 53) < p }
    }

    /// Mixed shots: bursts of 1 to 12 frames, close pairs and singles.
    private func randomShots(_ rng: inout Rng, round: Int) -> [CullItem] {
        var list: [CullItem] = []
        var time = 1_700_000_000.0
        for b in 0..<(1 + rng.int(8)) {
            let frames = 1 + rng.int(12)
            for f in 0..<frames {
                list.append(CullTestSupport.item("R\(round)B\(b)F\(f)", time: time))
                time += 0.1
            }
            time += 600
        }
        return list
    }

    private func checkInvariants(_ model: CullSessionModel, step: String, file: StaticString = #filePath, line: UInt = #line) {
        let scoped = Set(model.scopedItems.map(\.id))
        var seen = Set<CullContentID>()
        for burst in model.bursts {
            XCTAssertFalse(burst.frameIDs.isEmpty, "\(step): an empty burst", file: file, line: line)
            XCTAssertEqual(burst.id, burst.frameIDs.first, "\(step): a burst is named by its first frame", file: file, line: line)
            for id in burst.frameIDs {
                XCTAssertTrue(seen.insert(id).inserted, "\(step): \(id.rawValue) in two bursts", file: file, line: line)
                XCTAssertTrue(scoped.contains(id), "\(step): \(id.rawValue) is not in the session", file: file, line: line)
            }
            XCTAssertTrue(burst.frameIDs.contains(burst.bestID), "\(step): the pick is outside its burst", file: file, line: line)
        }
        XCTAssertEqual(seen.count, scoped.count, "\(step): every photo in exactly one burst", file: file, line: line)
        if let selected = model.selectedBurstID {
            XCTAssertNotNil(model.burst(selected), "\(step): the open burst does not exist", file: file, line: line)
        }
        if let frame = model.openFrameToSave, let selected = model.selectedBurstID {
            XCTAssertTrue(model.burst(selected)?.frameIDs.contains(frame) ?? false, "\(step): the saved frame is not the open burst's",
                          file: file, line: line)
        }
        let filtered = Set(model.filteredBursts.map(\.id))
        for id in model.filteredBursts.map(\.id) + [model.selectedBurstID].compactMap({ $0 }) {
            for offset in [-1, 1] {
                if let next = model.adjacentBurst(to: id, offset: offset) {
                    XCTAssertTrue(filtered.contains(next), "\(step): Next/Previous goes to a burst not listed", file: file, line: line)
                }
            }
        }
        for burst in model.visibleBursts {
            let counts = model.counts(burst)
            XCTAssertLessThanOrEqual(counts.kept + counts.rejected, burst.count, "\(step): counts exceed the burst", file: file, line: line)
        }
    }

    func testRandomActionsAndLifecycleEventsKeepTheSessionConsistent() async {
        var rng = Rng(state: 0xB0A57)
        for round in 0..<12 {
            let scene = SceneBox()
            let center = NotificationCenter()
            let model = makeModel(scene: scene, center: center)
            var shots = randomShots(&rng, round: round)
            model.start(FakeCullSource(items: shots))
            for step in 0..<60 {
                if rng.chance(0.3) { await Task.yield() }
                let bursts = model.bursts
                let burst = bursts.isEmpty ? nil : bursts[rng.int(bursts.count)]
                let frame = burst.map { $0.frameIDs[rng.int($0.count)] }
                let action = rng.int(16)
                switch action {
                case 0: if let frame { model.setDecision(rng.chance(0.5) ? .keep : .reject, for: frame) }
                case 1: model.undo()
                case 2: model.redo()
                case 3: if let burst, let frame { model.split(burst, before: frame) }
                case 4: if let burst { model.mergeWithPrevious(burst) }
                case 5: if let burst { model.mergeWithNext(burst) }
                case 6:
                    if let frame, model.scopedItems.count > 1 {
                        model.removeItems([frame])
                        shots.removeAll { $0.id == frame }
                    }
                case 7: model.selectedBurstID = burst?.id
                case 8: model.selectedBurstID = model.adjacentBurst(to: model.selectedBurstID, offset: rng.chance(0.5) ? 1 : -1) ?? model.selectedBurstID
                case 9: model.filter = [CullFilter.all, .needsReview, .bursts, .singles][rng.int(4)]
                case 10:
                    scene.background = true
                    center.post(name: UIApplication.didEnterBackgroundNotification, object: nil)
                case 11:
                    scene.background = false
                    center.post(name: UIApplication.didBecomeActiveNotification, object: nil)
                case 12: model.cancelAnalysis()
                case 13: model.continueAnalysis()
                case 14: if let burst { model.rejectWholeBurst(burst) }
                default: model.rememberOpenFrame(frame)
                }
                checkInvariants(model, step: "round \(round) step \(step) action \(action)")
            }
            scene.background = false
            center.post(name: UIApplication.didBecomeActiveNotification, object: nil)
            model.continueAnalysis()
            await model.untilWorkEnds()
            checkInvariants(model, step: "round \(round) end")
            XCTAssertFalse(model.isRunning, "round \(round): the analysis ended")
            model.close()
        }
    }
}
