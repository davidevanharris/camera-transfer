import XCTest
@testable import CameraTransfer

/// The Cull list must say what it leaves out (cameras, a filter, an analysis that ended early), must always
/// regroup when an analysis ends, and must never lose bursts because of the species pass.
/// All data is synthetic.
@MainActor
final class CullScreenHonestyTests: XCTestCase {
    private var folder: URL!
    private let base = 1_700_000_000.0

    override func setUp() {
        super.setUp()
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("cull-honesty-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        GentleScroll.shared.reset()
    }

    /// Every session a test starts, closed at the end so nothing keeps running into the next test.
    private var started: [CullSessionModel] = []

    override func tearDown() {
        for model in started { model.close() }
        started = []
        GentleScroll.shared.reset()
        try? FileManager.default.removeItem(at: folder)
        super.tearDown()
    }

    // MARK: Helpers

    private struct Rig {
        let model: CullSessionModel
        let cameraStore: CullCameraFilterStore
        let editStore: CullBurstEditStore
    }

    private func makeRig(cache: CullAnalysisCache? = nil, species: SpeciesIdentifying? = nil) -> Rig {
        let defaults = UserDefaults(suiteName: "cull-honesty-\(UUID().uuidString)")!
        let cameraStore = CullCameraFilterStore(defaults: defaults)
        let editStore = CullBurstEditStore(directory: folder)
        let model = CullSessionModel(analyzer: FakeAnalyzer(),
                                     cache: cache ?? CullAnalysisCache(directory: folder),
                                     decisionStore: CullDecisionStore(directory: folder),
                                     burstEditStore: editStore,
                                     cameraFilterStore: cameraStore,
                                     favoriteStore: CullFavoriteStore(directory: folder))
        model.makeBackgroundWork = { nil }
        started.append(model)
        model.speciesEnabled = { species != nil }
        if let species { model.speciesIdentifier = species }
        return Rig(model: model, cameraStore: cameraStore, editStore: editStore)
    }

    private func shot(_ name: String, at time: Double, camera: String) -> CullItem {
        let date = Date(timeIntervalSince1970: time)
        return CullItem(id: .file(filename: name + ".JPG", captureDate: date, size: 100), name: name, captureDate: date,
                        cameraKey: camera, cameraName: camera)
    }

    /// `bursts` bursts of `frames` frames (0.1 s apart, 10 minutes between bursts), then `singles` single photos.
    private func shots(camera: String, prefix: String, bursts: Int, frames: Int, singles: Int, from start: Double) -> [CullItem] {
        var list: [CullItem] = []
        for b in 0..<bursts {
            for f in 0..<frames {
                list.append(shot("\(prefix)B\(b)F\(f)", at: start + Double(b) * 600 + Double(f) * 0.1, camera: camera))
            }
        }
        for s in 0..<singles {
            list.append(shot("\(prefix)S\(s)", at: start + 1_000_000 + Double(s) * 600, camera: camera))
        }
        return list
    }

    /// Until the session's reading and analysis have ended (the real work, not the clock).
    private func untilDone(_ model: CullSessionModel) async {
        await model.untilWorkEnds()
    }

    private func isConsistent(_ model: CullSessionModel) -> Bool {
        model.bursts.allSatisfy { burst in
            burst.isReady == burst.frameIDs.allSatisfy { model.analyses[$0] != nil || model.failures[$0] != nil }
        }
    }

    /// Marks every burst of the given items as an animal ("Treat as"), so the species pass has work to do.
    private func markAllAnimals(_ rig: Rig, items: [CullItem], frames: Int) {
        var edits = BurstEdits()
        for (index, item) in items.enumerated() where index % frames == 0 { edits.subjectKinds[item.id] = .animal }
        rig.editStore.save(edits)
    }

    // MARK: The reported screen: 2,000 photos, one camera chosen, one burst

    func testRememberedCameraChoiceLeavesOneBurstAndTheScreenSaysSo() async {
        let rig = makeRig()
        let model = rig.model
        let phone = shots(camera: "Phone", prefix: "P", bursts: 60, frames: 5, singles: 1_687, from: base)
        let om = shots(camera: "OM-3", prefix: "O", bursts: 1, frames: 13, singles: 0, from: base + 5_000_000)
        let all = phone + om
        XCTAssertEqual(all.count, 2_000)
        rig.cameraStore.save(CullCameraSelection(cameras: ["OM-3"]), for: "folder|Fake")

        model.start(FakeCullSource(items: all))
        await untilDone(model)
        XCTAssertEqual(model.phase, .finished)

        // What the owner saw: 2,000 listed, one burst of 13, "13 not reviewed".
        XCTAssertEqual(model.items.count, 2_000)
        XCTAssertEqual(model.scopedItems.count, 13)
        XCTAssertEqual(model.visibleBursts.count, 1)
        XCTAssertEqual(model.visibleBursts.first?.count, 13)
        XCTAssertEqual(model.totals.undecided, 13)
        // The cause is the camera choice, and the screen now says so with counts.
        XCTAssertEqual(model.photosHiddenByCameras, 1_987)
        let note = CullScreenWording.cameraNote(shown: model.scopedItems.count, total: model.items.count,
                                                cameras: model.cameraSelection.label(available: model.cameraCounts.map(\.name)))
        XCTAssertEqual(note, "Showing 13 of \(2_000.formatted()) photos from OM-3.")

        // "Show all cameras" brings every burst back.
        model.showAllCameras()
        XCTAssertEqual(model.photosHiddenByCameras, 0)
        XCTAssertEqual(model.visibleBursts.count, 61)
        await untilDone(model)
        XCTAssertEqual(model.phase, .finished)
        XCTAssertTrue(isConsistent(model))
        XCTAssertEqual(model.visibleBursts.count, 61)
        XCTAssertTrue(model.visibleBursts.allSatisfy(\.isReady))
        model.close()
    }

    func testNoCameraNoteWhenEveryCameraIsIn() {
        XCTAssertNil(CullScreenWording.cameraNote(shown: 2_000, total: 2_000, cameras: "All cameras"))
        XCTAssertEqual(CullScreenWording.cameraNote(shown: 0, total: 1, cameras: "OM-3"), "Showing 0 of 1 photo from OM-3.")
    }

    // MARK: Filters

    func testFilterStartsOnAllAndAFilterNoLongerOfferedCountsAsAll() async {
        let rig = makeRig()
        let model = rig.model
        XCTAssertEqual(model.filter, .all)
        XCTAssertEqual(model.effectiveFilter, .all)
        model.filter = .wildlifeAndPlants
        let items = shots(camera: "OM-3", prefix: "A", bursts: 5, frames: 4, singles: 0, from: base)
        model.start(FakeCullSource(items: items))
        XCTAssertEqual(model.filter, .all, "a new source starts with everything shown")
        await untilDone(model)
        XCTAssertEqual(model.phase, .finished)

        model.filter = .wildlifeAndPlants     // species are off: this filter is not offered
        XCTAssertEqual(model.effectiveFilter, .all)
        XCTAssertEqual(model.filteredBursts.count, 5)
        XCTAssertEqual(model.burstsHiddenByFilter, 0)
        model.close()
    }

    func testAFilterThatHidesBurstsIsCountedAndCanBeUndone() async {
        let rig = makeRig()
        let model = rig.model
        let items = shots(camera: "OM-3", prefix: "A", bursts: 10, frames: 4, singles: 0, from: base)
        model.start(FakeCullSource(items: items))
        await untilDone(model)
        XCTAssertEqual(model.phase, .finished)
        XCTAssertTrue(model.bursts.allSatisfy(\.isReady))
        let first = model.visibleBursts[0]
        model.setDecisions(Dictionary(uniqueKeysWithValues: first.frameIDs.map { ($0, CullDecision.keep) }))

        model.filter = .needsReview
        XCTAssertEqual(model.filteredBursts.count, 9)
        XCTAssertEqual(model.burstsHiddenByFilter, 1)
        XCTAssertEqual(CullScreenWording.filterNote(shown: 9, of: 10, filter: model.effectiveFilter.rawValue),
                       "Showing 9 of 10 bursts (Needs review).")
        model.showAllBursts()
        XCTAssertEqual(model.filteredBursts.count, 10)
        XCTAssertEqual(model.burstsHiddenByFilter, 0)
        XCTAssertNil(CullScreenWording.filterNote(shown: 10, of: 10, filter: "All"))
        model.close()
    }

    func testSinglesFooterCountsWhatIsHidden() async {
        let rig = makeRig()
        let model = rig.model
        let items = shots(camera: "OM-3", prefix: "A", bursts: 2, frames: 4, singles: 7, from: base)
        model.start(FakeCullSource(items: items))
        await untilDone(model)
        XCTAssertEqual(model.phase, .finished)
        XCTAssertEqual(model.hiddenSinglesCount, 7)
        XCTAssertEqual(CullScreenWording.singlesFooter(count: 7), "7 single photos are not shown. To review them too, turn them on in Cull Settings.")
        XCTAssertEqual(CullScreenWording.singlesFooter(count: 1), "1 single photo is not shown. To review them too, turn them on in Cull Settings.")
        model.close()
    }

    // MARK: A final regroup always happens

    func testRegroupHappensAtTheEndEvenWhileTheListIsBeingScrolled() async {
        let rig = makeRig()
        let model = rig.model
        GentleScroll.shared.scrollChanged(active: true)         // a flag that never ends (for 20 seconds)
        let items = shots(camera: "OM-3", prefix: "A", bursts: 12, frames: 5, singles: 0, from: base)
        model.start(FakeCullSource(items: items))
        await untilDone(model)
        XCTAssertEqual(model.phase, .finished)
        XCTAssertEqual(model.visibleBursts.count, 12)
        XCTAssertTrue(model.visibleBursts.allSatisfy(\.isReady), "the end of the analysis regroups at once, scrolling or not")
        model.close()
    }

    func testAStuckScrollFlagCannotHoldRegroupsBackForever() {
        var state = GentleScrollState()
        let t0 = Date(timeIntervalSince1970: 50_000)
        state.scrollChanged(active: true, now: t0)
        XCTAssertTrue(state.isGentle(now: t0.addingTimeInterval(19)))
        XCTAssertFalse(state.isGentle(now: t0.addingTimeInterval(GentleScrollState.longestScroll + 1)))
    }

    func testPauseRegroupsWhatArrived() async {
        let rig = makeRig()
        let model = rig.model
        let items = shots(camera: "OM-3", prefix: "A", bursts: 30, frames: 6, singles: 0, from: base)
        model.start(FakeCullSource(items: items))
        // The first results are in (or, on a fast run, the analysis already ended).
        await CullTestWaiting.until(model) { !model.analyses.isEmpty }
        model.pauseAnalysis()
        XCTAssertTrue(isConsistent(model), "after Pause the list matches what was analyzed")
        XCTAssertEqual(model.visibleBursts.count, 30)
        model.close()
    }

    func testStopRegroupsWhatArrivedAndSaysTheListIsIncomplete() async {
        let rig = makeRig()
        let model = rig.model
        let items = shots(camera: "OM-3", prefix: "A", bursts: 30, frames: 6, singles: 0, from: base)
        model.start(FakeCullSource(items: items))
        await CullTestWaiting.until(model) { !model.analyses.isEmpty }
        let wasRunning = model.isRunning
        model.cancelAnalysis()
        XCTAssertTrue(isConsistent(model), "after Stop the list matches what was analyzed")
        if wasRunning && model.progressDone < model.progressTotal {
            XCTAssertTrue(model.analysisIsIncomplete)
            XCTAssertEqual(CullScreenWording.stopped(done: 5, total: 480),
                           "Analysis stopped: 5 of 480 photos analyzed. The list may be incomplete.")
        }
        model.continueAnalysis()
        await untilDone(model)
        XCTAssertEqual(model.phase, .finished)
        XCTAssertFalse(model.analysisIsIncomplete)
        XCTAssertTrue(model.visibleBursts.allSatisfy(\.isReady))
        model.close()
    }

    func testSavedResultsAreShownAtOnceWhenTheSourceIsOpenedAgain() async {
        let cache = CullAnalysisCache(directory: folder)
        let items = shots(camera: "OM-3", prefix: "A", bursts: 12, frames: 5, singles: 0, from: base)
        let first = makeRig(cache: cache).model
        first.start(FakeCullSource(items: items))
        await untilDone(first)
        XCTAssertEqual(first.phase, .finished)
        first.close()
        cache.flush()

        GentleScroll.shared.scrollChanged(active: true)
        let second = makeRig(cache: cache).model
        second.start(FakeCullSource(items: items))
        // As soon as the saved results are matched (not when the analysis ends).
        await CullTestWaiting.until(second) { !second.checkingSavedAnalysis && second.phase != .loading && second.phase != .idle }
        XCTAssertEqual(second.visibleBursts.count, 12)
        XCTAssertTrue(second.visibleBursts.allSatisfy(\.isReady), "saved results are grouped as soon as they are matched")
        second.close()
    }

    // MARK: The species pass never holds back or shrinks the list

    func testSpeciesFailureLeavesTheBurstListWhole() async {
        let items = shots(camera: "OM-3", prefix: "A", bursts: 10, frames: 6, singles: 0, from: base)
        let fake = FakeSpecies(mode: .fails)
        let rig = makeRig(species: fake)
        markAllAnimals(rig, items: items, frames: 6)
        let model = rig.model
        model.start(FakeCullSource(items: items))
        await untilDone(model)
        XCTAssertEqual(model.phase, .finished)
        XCTAssertGreaterThan(fake.calls, 0, "the species pass did run")
        XCTAssertEqual(model.visibleBursts.count, 10)
        XCTAssertTrue(model.visibleBursts.allSatisfy { $0.count == 6 && $0.isReady })
        XCTAssertEqual(model.speciesTotal, 0)
        XCTAssertNil(model.speciesLine(for: model.visibleBursts[0]))
        model.close()
    }

    func testASlowSpeciesModelDoesNotHoldBackTheBurstsAndSaysItIsWorking() async {
        let items = shots(camera: "OM-3", prefix: "A", bursts: 10, frames: 6, singles: 0, from: base)
        let fake = FakeSpecies(mode: .hangs)
        let rig = makeRig(species: fake)
        markAllAnimals(rig, items: items, frames: 6)
        let model = rig.model
        model.start(FakeCullSource(items: items))
        await CullTestWaiting.until(model) { model.speciesTotal > 0 }
        XCTAssertGreaterThan(model.speciesTotal, 0, "the screen is told the species pass is running")
        XCTAssertEqual(model.phase, .analysing)
        XCTAssertEqual(model.visibleBursts.count, 10, "every burst is listed while the species pass waits")
        XCTAssertTrue(model.visibleBursts.allSatisfy(\.isReady), "and measured")
        model.pauseAnalysis()
        XCTAssertEqual(model.speciesTotal, 0)
        XCTAssertEqual(model.visibleBursts.count, 10)
        model.close()
    }

    func testSpeciesLinesAppearWhenTheModelWorks() async {
        let items = shots(camera: "OM-3", prefix: "A", bursts: 4, frames: 6, singles: 0, from: base)
        let rig = makeRig(species: FakeSpecies(mode: .works))
        markAllAnimals(rig, items: items, frames: 6)
        let model = rig.model
        model.start(FakeCullSource(items: items))
        await untilDone(model)
        XCTAssertEqual(model.phase, .finished)
        XCTAssertEqual(model.visibleBursts.count, 4)
        XCTAssertEqual(model.speciesLine(for: model.visibleBursts[0]), "Probably a test animal")
        model.close()
    }

    func testAHeldSpeciesPassDoesNotRunOrLoopAndRunsWhenAskedAgain() async {
        let items = shots(camera: "OM-3", prefix: "A", bursts: 3, frames: 6, singles: 0, from: base)
        let fake = FakeSpecies(mode: .works)
        let rig = makeRig(species: fake)
        markAllAnimals(rig, items: items, frames: 6)
        let model = rig.model
        var hold = SpeciesRunGate.Hold.importRunning
        model.speciesHold = { hold }
        model.secondsSinceMemoryWarning = { nil }
        model.start(FakeCullSource(items: items))
        await CullTestWaiting.until(model) { model.phase == .finished }
        await model.untilWorkEnds()
        XCTAssertEqual(fake.calls, 0, "nothing is identified while an import runs")
        XCTAssertEqual(model.speciesHeld, .importRunning)
        XCTAssertFalse(model.isRunning, "a held pass is not restarted again and again")
        hold = .none
        model.identifyRemainingSpecies()
        await model.untilWorkEnds()
        XCTAssertGreaterThan(fake.calls, 0)
        XCTAssertEqual(model.speciesHeld, .none)
        XCTAssertEqual(model.speciesLine(for: model.visibleBursts[0]), "Probably a test animal")
        model.close()
    }

    func testAMemoryWarningStopsTheSpeciesPassAndLetsTheModelGo() async {
        let items = shots(camera: "OM-3", prefix: "A", bursts: 4, frames: 6, singles: 0, from: base)
        let fake = FakeSpecies(mode: .works)
        let rig = makeRig(species: fake)
        markAllAnimals(rig, items: items, frames: 6)
        let model = rig.model
        var warned: Date?
        // iOS warns as soon as the first photo was identified.
        model.secondsSinceMemoryWarning = {
            if warned == nil, fake.calls >= 1 { warned = Date() }
            return warned.map { Date().timeIntervalSince($0) }
        }
        model.start(FakeCullSource(items: items))
        await CullTestWaiting.until(model) { model.phase == .finished }
        await model.untilWorkEnds()
        XCTAssertEqual(fake.calls, 1, "the pass stopped at the next photo")
        XCTAssertEqual(model.speciesHeld, .memory)
        XCTAssertGreaterThanOrEqual(fake.unloads, 1, "the model was let go")
        XCTAssertFalse(model.isRunning, "it does not start again by itself right after the warning")
        // Try Again: the warning is older than the new pass, so it runs to the end.
        model.identifyRemainingSpecies(afterMemoryWarning: true)
        await model.untilWorkEnds()
        XCTAssertGreaterThan(fake.calls, 1)
        XCTAssertEqual(model.speciesHeld, .none)
        model.close()
    }

    func testNothingIsIdentifiedInTheBackground() async {
        let items = shots(camera: "OM-3", prefix: "A", bursts: 3, frames: 6, singles: 0, from: base)
        let fake = FakeSpecies(mode: .works)
        let rig = makeRig(species: fake)
        markAllAnimals(rig, items: items, frames: 6)
        let model = rig.model
        model.appInBackground = { true }
        model.start(FakeCullSource(items: items))
        await CullTestWaiting.until(model) { model.phase == .finished }
        await model.untilWorkEnds()
        XCTAssertEqual(fake.calls, 0)
        XCTAssertEqual(fake.prepares, 0, "not even the model is prepared")
        model.close()
    }

    func testAFailedIdentificationIsTriedAgainInALaterPassButNotInALoop() async {
        let items = shots(camera: "OM-3", prefix: "A", bursts: 2, frames: 6, singles: 0, from: base)
        let fake = FakeSpecies(mode: .fails)
        let rig = makeRig(species: fake)
        markAllAnimals(rig, items: items, frames: 6)
        let model = rig.model
        model.secondsSinceMemoryWarning = { nil }
        model.start(FakeCullSource(items: items))
        await CullTestWaiting.until(model) { model.phase == .finished }
        await model.untilWorkEnds()
        let first = fake.calls
        XCTAssertEqual(first, 4, "two frames of each of two bursts, once")
        XCTAssertFalse(model.isRunning)
        model.identifyRemainingSpecies()
        await model.untilWorkEnds()
        XCTAssertEqual(fake.calls, first * 2, "tried again in the next pass")
        XCTAssertEqual(fake.passes, 2)
        XCTAssertEqual(fake.ended, 2, "every pass ends (and lets the model go)")
        model.close()
    }

    func testHeatStopsThePassAndAModelThatCannotBePreparedSaysWhy() async {
        let items = shots(camera: "OM-3", prefix: "A", bursts: 2, frames: 6, singles: 0, from: base)
        let fake = FakeSpecies(mode: .works)
        let rig = makeRig(species: fake)
        markAllAnimals(rig, items: items, frames: 6)
        let model = rig.model
        model.secondsSinceMemoryWarning = { nil }
        model.thermalState = { .serious }
        model.start(FakeCullSource(items: items))
        await CullTestWaiting.until(model) { model.phase == .finished }
        await model.untilWorkEnds()
        XCTAssertEqual(fake.calls, 0)
        XCTAssertEqual(model.speciesHeld, .heat)
        model.thermalState = { .nominal }
        fake.prepareResult = "Not enough space"
        model.identifyRemainingSpecies()
        await model.untilWorkEnds()
        XCTAssertEqual(fake.calls, 0)
        XCTAssertEqual(model.speciesHeld, .unavailable("Not enough space"))
        XCTAssertFalse(model.speciesPreparing)
        model.close()
    }

    func testWithSpeciesOffNothingAboutSpeciesChangesTheList() async {
        let items = shots(camera: "OM-3", prefix: "A", bursts: 4, frames: 6, singles: 0, from: base)
        let rig = makeRig()
        markAllAnimals(rig, items: items, frames: 6)
        let model = rig.model
        model.start(FakeCullSource(items: items))
        await CullTestWaiting.until(model) { model.phase == .finished }
        XCTAssertTrue(model.loneSpeciesBursts.isEmpty)
        for burst in model.visibleBursts {
            XCTAssertNil(model.rareSightingNote(for: burst))
            XCTAssertNil(model.speciesKey(of: burst))
            let plain = CullBulkDecisions.acceptSuggestions(frameIDs: burst.frameIDs, suggestions: burst.ranks.mapValues(\.suggestion),
                                                            decisions: model.decisions)
            let counts = model.acceptSuggestionsCounts(burst)
            XCTAssertEqual(counts.keep, plain.values.filter { $0 == .keep }.count)
            XCTAssertEqual(counts.reject, plain.values.filter { $0 == .reject }.count)
        }
        model.wildlifeNarrow = .kind(.bird)
        XCTAssertEqual(model.filteredBursts.count, 4, "the narrowing does nothing while its filter is not offered")
        XCTAssertEqual(model.rejectedLoneSpeciesBursts, 0)
        model.close()
    }

    func testOneSpeciesInEveryBurstIsNotRare() async {
        let items = shots(camera: "OM-3", prefix: "A", bursts: 3, frames: 6, singles: 0, from: base)
        let rig = makeRig(species: FakeSpecies(mode: .works))
        markAllAnimals(rig, items: items, frames: 6)
        let model = rig.model
        model.start(FakeCullSource(items: items))
        await CullTestWaiting.until(model) { model.phase == .finished }
        await model.untilWorkEnds()
        XCTAssertEqual(model.visibleBursts.compactMap { model.speciesKey(of: $0) }.count, 3)
        XCTAssertTrue(model.loneSpeciesBursts.isEmpty, "the same species in three bursts")
        model.close()
    }

    // MARK: Group by species

    /// Stores a species result on the first frame of the bursts whose first photo is named in `names`, then regroups.
    private func storeSpecies(_ model: CullSessionModel, _ names: [String: (latin: String, common: String)]) {
        for burst in model.bursts {
            guard let first = burst.frameIDs.first, let photo = model.item(first)?.name, let name = names[photo] else { continue }
            model.analyses[first]?.species = SpeciesEvidence(embedding: Data(), rank: .species, name: name.latin, probability: 0.9,
                                                             speciesProbability: 0.9, model: SpeciesEvidence.currentModelTag,
                                                             text: "Probably a \(name.common) (\(name.latin))", matrix: .animals,
                                                             common: name.common)
        }
        model.regroup()
    }

    private func firstNames(_ model: CullSessionModel, _ list: [CullBurstState]) -> [String] {
        list.compactMap { $0.frameIDs.first.flatMap { model.item($0)?.name } }
    }

    private let heron = (latin: "Ardea herodias", common: "great blue heron")
    private let raven = (latin: "Corvus corax", common: "common raven")

    func testGroupBySpeciesLeavesTheListAsItWasWithSpeciesOffOrNoNames() async {
        let items = shots(camera: "OM-3", prefix: "A", bursts: 4, frames: 4, singles: 0, from: base)
        // Species off: stored results are ignored, nothing is offered, the order is unchanged.
        let off = makeRig()
        markAllAnimals(off, items: items, frames: 4)
        off.model.start(FakeCullSource(items: items))
        await off.model.untilWorkEnds()
        let before = firstNames(off.model, off.model.filteredBursts)
        storeSpecies(off.model, ["AB0F0": heron, "AB1F0": raven])
        off.model.groupBySpecies = true
        XCTAssertFalse(off.model.speciesOrderOffered)
        XCTAssertNil(off.model.speciesSections)
        XCTAssertEqual(firstNames(off.model, off.model.filteredBursts), before)
        off.model.close()

        // Species on but no names (or only one): not offered, the order is unchanged.
        let on = makeRig(species: FakeSpecies(mode: .fails))
        markAllAnimals(on, items: items, frames: 4)
        on.model.start(FakeCullSource(items: items))
        await on.model.untilWorkEnds()
        on.model.groupBySpecies = true
        XCTAssertFalse(on.model.speciesOrderOffered)
        XCTAssertEqual(firstNames(on.model, on.model.filteredBursts), before)
        storeSpecies(on.model, ["AB2F0": heron])
        XCTAssertFalse(on.model.speciesOrderOffered, "one name: nothing to group")
        XCTAssertNil(on.model.speciesSections)
        XCTAssertEqual(firstNames(on.model, on.model.filteredBursts), before)
        on.model.close()
    }

    func testGroupBySpeciesOrdersByNameThenTimeWithHeadersOnlyWhenChosen() async {
        let items = shots(camera: "OM-3", prefix: "A", bursts: 5, frames: 4, singles: 0, from: base)
        let rig = makeRig(species: FakeSpecies(mode: .fails))
        markAllAnimals(rig, items: items, frames: 4)
        let model = rig.model
        model.start(FakeCullSource(items: items))
        await model.untilWorkEnds()
        storeSpecies(model, ["AB0F0": heron, "AB1F0": raven, "AB3F0": heron])
        XCTAssertTrue(model.speciesOrderOffered)
        XCTAssertNil(model.speciesSections, "not chosen: no headers")
        XCTAssertEqual(firstNames(model, model.filteredBursts), ["AB0F0", "AB1F0", "AB2F0", "AB3F0", "AB4F0"])

        model.groupBySpecies = true
        XCTAssertEqual(firstNames(model, model.filteredBursts), ["AB1F0", "AB0F0", "AB3F0", "AB2F0", "AB4F0"],
                       "raven, then the herons by time, then the bursts with no name in their order")
        let sections = model.speciesSections ?? []
        XCTAssertEqual(sections.map(\.title), ["Common raven", "Great blue heron", CullSpeciesOrder.unnamedTitle])
        XCTAssertEqual(sections.map { firstNames(model, $0.bursts) }, [["AB1F0"], ["AB0F0", "AB3F0"], ["AB2F0", "AB4F0"]])
        XCTAssertEqual(firstNames(model, model.filteredBursts), firstNames(model, model.filteredBursts), "stable")

        model.groupBySpecies = false
        XCTAssertNil(model.speciesSections)
        XCTAssertEqual(firstNames(model, model.filteredBursts), ["AB0F0", "AB1F0", "AB2F0", "AB3F0", "AB4F0"])
        model.close()
    }

    func testIdentifyingWording() {
        XCTAssertEqual(CullScreenWording.identifying(done: 3, total: 40), "Identifying animals and plants\u{2026} 3 of 40")
    }
}

/// A species identifier that fails, never answers, or answers at once.
private final class FakeSpecies: SpeciesIdentifying, @unchecked Sendable {
    enum Mode { case fails, hangs, works }
    private let mode: Mode
    private let lock = NSLock()
    private var count = 0

    init(mode: Mode) { self.mode = mode }

    var calls: Int { lock.withLock { count } }
    var isAvailable: Bool { true }
    private var unloadCount = 0
    private var prepareCount = 0
    private var passCount = 0
    private var endCount = 0
    private var prepareLine: String?
    var unloads: Int { lock.withLock { unloadCount } }
    var prepares: Int { lock.withLock { prepareCount } }
    var passes: Int { lock.withLock { passCount } }
    var ended: Int { lock.withLock { endCount } }
    var prepareResult: String? {
        get { lock.withLock { prepareLine } }
        set { lock.withLock { prepareLine = newValue } }
    }
    func unloadInBackground() { lock.withLock { unloadCount += 1 } }
    func prepareInBackground() async -> String? { lock.withLock { prepareCount += 1; return prepareLine } }
    func beginPass() { lock.withLock { passCount += 1 } }
    func endPass() { lock.withLock { endCount += 1 } }

    func evidenceInBackground(_ image: CGImage, subject: NormRect?, kind: SubjectKind?) async -> SpeciesEvidence? {
        lock.withLock { count += 1 }
        switch mode {
        case .fails:
            return nil
        case .hangs:
            // Never answers: waits until the run is cancelled (Pause, or the test's tearDown closing the session).
            let hang = Hang()
            await withTaskCancellationHandler {
                await withCheckedContinuation { hang.set($0) }
            } onCancel: {
                hang.release()
            }
            return nil
        case .works:
            return SpeciesEvidence(embedding: Data(), rank: .species, name: "Test", probability: 0.9, speciesProbability: 0.9,
                                   model: SpeciesEvidence.currentModelTag, text: "Probably a test animal", matrix: .animals)
        }
    }
}

/// A wait that ends only when released (the run was cancelled), however the two arrive.
private final class Hang: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Void, Never>?
    private var released = false

    func set(_ continuation: CheckedContinuation<Void, Never>) {
        lock.lock()
        if released {
            lock.unlock()
            continuation.resume()
        } else {
            self.continuation = continuation
            lock.unlock()
        }
    }

    func release() {
        lock.lock()
        released = true
        let pending = continuation
        continuation = nil
        lock.unlock()
        pending?.resume()
    }
}

// MARK: Pause is the person's (reliability pass)

extension CullScreenHonestyTests {
    func testASettingsChangeNeverRestartsAnAnalysisYouPaused() async throws {
        let rig = makeRig()
        let model = rig.model
        let items = shots(camera: "OM-3", prefix: "A", bursts: 40, frames: 6, singles: 0, from: base)
        model.start(FakeCullSource(items: items))
        await CullTestWaiting.until(model) { !model.analyses.isEmpty }
        model.pauseAnalysis()
        try XCTSkipUnless(model.pausedByYou, "the analysis ended before Pause on this run")
        model.applyTuning()
        model.showSinglesForThisSource()
        XCTAssertFalse(model.isRunning, "a settings change waits for Resume")
        XCTAssertTrue(model.pausedByYou, "still paused by you")
        model.close()
    }

    func testResumeWithNothingLeftDoesNotLeaveAnalysisPausedOnHome() async throws {
        let items = shots(camera: "OM-3", prefix: "A", bursts: 6, frames: 6, singles: 0, from: base)
        let rig = makeRig(species: FakeSpecies(mode: .hangs))
        markAllAnimals(rig, items: items, frames: 6)
        let model = rig.model
        model.start(FakeCullSource(items: items))
        // Every frame measured; the species pass is under way.
        await CullTestWaiting.until(model) { model.speciesTotal > 0 }
        model.pauseAnalysis()
        try XCTSkipUnless(model.pausedByYou, "the analysis ended before Pause on this run")
        XCTAssertTrue(ActivityCenter.shared.reports.values.contains { $0.kind == .cullAnalysis && $0.status == .paused })
        // The species pass is turned off meanwhile: Resume has nothing to start.
        model.speciesEnabled = { false }
        model.resumeAnalysis()
        XCTAssertFalse(model.isRunning)
        XCTAssertFalse(ActivityCenter.shared.reports.values.contains { $0.kind == .cullAnalysis && $0.status == .paused },
                       "no \"Analysis paused\" left for work that will not go on")
        model.close()
    }
}

// MARK: A paused job that ends with nothing left (night bug hunt)

extension CullScreenHonestyTests {
    /// Left the app during the species pass; back in front the pass is off, so nothing is left to do. The job
    /// ends done: before, the Lock Screen went from "Analysis paused" to "Analysis stopped".
    func testResumeAfterLeavingWithNothingLeftEndsTheJobDoneNotStopped() async throws {
        let items = shots(camera: "OM-3", prefix: "A", bursts: 6, frames: 6, singles: 0, from: base)
        let rig = makeRig(species: FakeSpecies(mode: .hangs))
        markAllAnimals(rig, items: items, frames: 6)
        let model = rig.model
        var background = false
        model.appInBackground = { background }
        model.windDown = AnalysisWindDown(grace: BackgroundGracePeriod(begin: { _, _ in .invalid }, end: { _ in }))
        model.releaseImagesInBackground = {}
        let work = BackgroundWork(kind: .cullingAnalysis, scheduler: nil)
        model.makeBackgroundWork = { work }
        model.start(FakeCullSource(items: items))
        await CullTestWaiting.until(model) { model.speciesTotal > 0 }
        background = true
        model.appEnteredBackground()
        try XCTSkipUnless(model.pausedInBackground, "the analysis ended before the app left on this run")
        // Every photo is analysed already (only the species pass is left), so the job may read finished at once.
        XCTAssertTrue([.paused, .finished].contains(work.job.state), "\(work.job.state)")
        model.speciesEnabled = { false }
        background = false
        model.resumeIfPaused()
        XCTAssertFalse(model.isRunning)
        XCTAssertEqual(work.job.state, .finished, "done, not \"Analysis stopped\"")
        model.close()
    }
}
