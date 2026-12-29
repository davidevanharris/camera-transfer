import XCTest
import CoreML
import UIKit
@testable import CameraTransfer

/// Where each Core ML model runs, loading once, and at most one model on the Neural Engine (ModelCompute.swift).
final class ModelComputeTests: XCTestCase {

    // MARK: The rule

    func testInTheBackgroundEveryModelRunsOnTheCPUOnly() {
        for model in ModelCompute.Model.allCases {
            XCTAssertEqual(ModelCompute.units(for: model, background: true), .cpuOnly, model.rawValue)
        }
        XCTAssertEqual(ModelCompute.units(background: true, needsNeuralEngine: true), .cpuOnly)
        XCTAssertEqual(ModelCompute.units(background: true, needsNeuralEngine: false), .cpuOnly)
    }

    func testInFrontOnlyTheSpeciesModelUsesTheNeuralEngine() {
        XCTAssertEqual(ModelCompute.units(for: .species, background: false), .cpuAndNeuralEngine)
        XCTAssertEqual(ModelCompute.units(for: .nima, background: false), .cpuOnly)
        XCTAssertEqual(ModelCompute.units(for: .subjectDetector, background: false), .cpuOnly)
        XCTAssertEqual(ModelCompute.units(for: .subjectQuality, background: false), .cpuOnly)
        XCTAssertEqual(ModelCompute.units(background: false, needsNeuralEngine: false), .cpuOnly)
    }

    func testNoModelEverAsksForTheGPU() {
        for model in ModelCompute.Model.allCases {
            for background in [false, true] {
                let units = ModelCompute.units(for: model, background: background)
                XCTAssertNotEqual(units, .all, model.rawValue)
                XCTAssertNotEqual(units, .cpuAndGPU, model.rawValue)
            }
        }
        XCTAssertEqual(CoreMLSubjectQualityScorer.configuration().computeUnits, .cpuOnly)
    }

    func testLoadNamesCarryTheComputeUnits() {
        XCTAssertEqual(ModelCompute.loadName("species", units: .cpuAndNeuralEngine), "species/ane")
        XCTAssertEqual(ModelCompute.loadName("NIMAAesthetic", units: .cpuOnly), "NIMAAesthetic/cpu")
        XCTAssertTrue(ModelCompute.usesNeuralEngine(.cpuAndNeuralEngine))
        XCTAssertTrue(ModelCompute.usesNeuralEngine(.all))
        XCTAssertFalse(ModelCompute.usesNeuralEngine(.cpuOnly))
    }

    // MARK: Load once

    func testSameUnitsLoadOnce() {
        let counter = CoreMLLoadCounter()
        let lines = Lines()
        var slot = ModelSlot<NSObject>(name: "test", counter: counter, registry: NeuralEngineModels(), log: { lines.add($0) })
        let makes = Tally()
        let first = slot.load(units: .cpuOnly) { makes.add(); return NSObject() }
        let second = slot.load(units: .cpuOnly) { makes.add(); return NSObject() }
        XCTAssertTrue(first === second, "the same model is reused")
        XCTAssertEqual(makes.count, 1)
        XCTAssertEqual(counter.count, 1)
        XCTAssertEqual(counter.count(of: "test/cpu"), 1)
        XCTAssertEqual(lines.all.count, 1, "one log line per load")
        XCTAssertTrue(lines.all[0].hasPrefix("Model loaded: test/cpu (CPU only), "), lines.all[0])
    }

    func testOtherUnitsLoadAgainAndLetTheOldOneGo() {
        let counter = CoreMLLoadCounter()
        let registry = NeuralEngineModels()
        var slot = ModelSlot<NSObject>(name: "test", counter: counter, registry: registry, log: { _ in })
        _ = slot.load(units: .cpuOnly) { NSObject() }
        _ = slot.load(units: .cpuAndNeuralEngine) { NSObject() }
        XCTAssertEqual(counter.count, 2)
        XCTAssertEqual(counter.count(of: "test/cpu"), 1)
        XCTAssertEqual(counter.count(of: "test/ane"), 1)
        XCTAssertEqual(slot.units, .cpuAndNeuralEngine)
        XCTAssertEqual(registry.loadedNames, ["test"])
        _ = slot.load(units: .cpuOnly) { NSObject() }
        XCTAssertEqual(registry.loadedNames, [], "the Neural Engine copy was let go")
        slot.release()
        XCTAssertNil(slot.model)
        _ = slot.load(units: .cpuOnly) { NSObject() }
        XCTAssertEqual(counter.count(of: "test/cpu"), 3, "after a release the next use loads again")
    }

    func testAFailedLoadIsNotCounted() {
        let counter = CoreMLLoadCounter()
        var slot = ModelSlot<NSObject>(name: "test", counter: counter, registry: NeuralEngineModels(), log: { _ in })
        XCTAssertThrowsError(try slot.load(units: .cpuOnly) { throw SubjectDetectorError.couldNotLoad })
        XCTAssertEqual(counter.count, 0)
        XCTAssertNil(slot.model)
    }

    func testTheNIMAModelLoadsOnceOnTheCPU() throws {
        let counter = CoreMLLoadCounter()
        let model = AssessmentModel(info: .nimaAesthetic, counter: counter)
        try XCTSkipUnless(model.isAvailable, "NIMAAesthetic.mlmodelc not in this build")
        let grey = try XCTUnwrap(AssessmentModels.greyImage())
        XCTAssertNotNil(model.score(grey))
        XCTAssertNotNil(model.score(grey))
        XCTAssertEqual(counter.count, 1)
        XCTAssertEqual(counter.count(of: "NIMAAesthetic/cpu"), 1)
        XCTAssertEqual(model.computeUnits, "CPU only")
    }

    func testTheDetectorLoadsOnceAndOnlyAgainAfterAnUnload() throws {
        let counter = CoreMLLoadCounter()
        let loads = Tally()
        let detector = CoreMLSubjectDetector(slot: .animalModel, adapter: AnimalModelAdapter(),
                                             locate: { .compiled(URL(fileURLWithPath: "/nonexistent/Model.mlmodelc")) },
                                             loader: { _, _ in loads.add(); return NoRunner() }, counter: counter)
        try detector.load()
        try detector.load()
        XCTAssertTrue(detector.isLoaded)
        XCTAssertEqual(loads.count, 1)
        XCTAssertEqual(counter.count(of: "animalModel/cpu"), 1)
        detector.unload()
        XCTAssertFalse(detector.isLoaded)
        try detector.load()
        XCTAssertEqual(counter.count(of: "animalModel/cpu"), 2)
    }

    // MARK: At most one model on the Neural Engine

    func testASecondNeuralEngineLoadReleasesTheFirst() {
        let registry = NeuralEngineModels()
        let releasedA = Tally(), releasedB = Tally()
        registry.register("a") { releasedA.add() }
        registry.register("b") { releasedB.add() }
        var a = ModelSlot<NSObject>(name: "a", counter: CoreMLLoadCounter(), registry: registry, log: { _ in })
        var b = ModelSlot<NSObject>(name: "b", counter: CoreMLLoadCounter(), registry: registry, log: { _ in })
        _ = a.load(units: .cpuAndNeuralEngine) { NSObject() }
        XCTAssertEqual(registry.loadedNames, ["a"])
        _ = b.load(units: .cpuAndNeuralEngine) { NSObject() }
        XCTAssertEqual(releasedA.count, 1, "a was let go before b loaded")
        XCTAssertEqual(releasedB.count, 0)
        XCTAssertEqual(registry.loadedNames, ["b"])
        // Loading b again (already loaded) releases nothing.
        _ = b.load(units: .cpuAndNeuralEngine) { NSObject() }
        XCTAssertEqual(releasedA.count, 1)
        XCTAssertEqual(releasedB.count, 0)
    }

    func testCPUOnlyModelsAreNotTouchedByTheRegistry() {
        let registry = NeuralEngineModels()
        let releasedCPU = Tally()
        registry.register("cpu") { releasedCPU.add() }
        var cpu = ModelSlot<NSObject>(name: "cpu", counter: CoreMLLoadCounter(), registry: registry, log: { _ in })
        var ane = ModelSlot<NSObject>(name: "ane", counter: CoreMLLoadCounter(), registry: registry, log: { _ in })
        _ = cpu.load(units: .cpuOnly) { NSObject() }
        XCTAssertEqual(registry.loadedNames, [], "a CPU-only model holds no Neural Engine space")
        _ = ane.load(units: .cpuAndNeuralEngine) { NSObject() }
        registry.releaseAll()
        XCTAssertEqual(releasedCPU.count, 0)
        XCTAssertNotNil(cpu.model)
    }

    func testGoingToTheBackgroundReleasesEveryNeuralEngineModel() {
        let name = Notification.Name("ModelComputeTests.background")
        let registry = NeuralEngineModels(releaseOn: name)
        let released = Tally()
        registry.register("species") { released.add() }
        var slot = ModelSlot<NSObject>(name: "species", counter: CoreMLLoadCounter(), registry: registry, log: { _ in })
        _ = slot.load(units: .cpuAndNeuralEngine) { NSObject() }
        NotificationCenter.default.post(name: name, object: nil)
        XCTAssertEqual(released.count, 1)
        XCTAssertEqual(registry.loadedNames, [])
        NotificationCenter.default.post(name: name, object: nil)
        XCTAssertEqual(released.count, 1, "nothing left to let go")
    }

    // MARK: Species: never loaded in the background

    func testSpeciesModelIsNotLoadedInTheBackground() async {
        let loads = Tally()
        let identifier = SpeciesIdentifier(loadOverride: { _ in loads.add(); return nil }, isBackground: { true })
        let line = await identifier.prepareInBackground()
        XCTAssertEqual(line, "cancelled", "the pass waits for the app to be in front")
        XCTAssertEqual(loads.count, 0)
    }

    func testSpeciesModelLoadsInFront() async {
        let loads = Tally()
        let identifier = SpeciesIdentifier(loadOverride: { _ in loads.add(); return nil }, isBackground: { false })
        let line = await identifier.prepareInBackground()
        XCTAssertNil(line)
        XCTAssertEqual(loads.count, 1)
    }

    // MARK: No unload churn in the detector center

    func testDetectorCenterKeepsTheModelAtPassEndAndUnloadsOnAMemoryWarning() {
        let unloads = Tally()
        let center = SubjectDetectorCenter(defaults: UserDefaults(suiteName: "ModelComputeTests.\(UUID().uuidString)")!,
                                           detectors: [:], isAvailable: { _ in false },
                                           unload: { _ in unloads.add() }, availableMemoryMB: { nil }, speciesLoaded: { false })
        center.observeSystemEvents()
        center.beginPass()
        center.endPass()
        XCTAssertEqual(unloads.count, 0, "kept for the next run")
        NotificationCenter.default.post(name: UIApplication.didReceiveMemoryWarningNotification, object: nil)
        XCTAssertEqual(unloads.count, 1, "a memory warning still lets it go")
    }
}

private final class Tally: @unchecked Sendable {
    private let lock = NSLock()
    private var value = 0
    func add() { lock.withLock { value += 1 } }
    var count: Int { lock.withLock { value } }
}

private final class Lines: @unchecked Sendable {
    private let lock = NSLock()
    private var values: [String] = []
    func add(_ line: String) { lock.withLock { values.append(line) } }
    var all: [String] { lock.withLock { values } }
}

private final class NoRunner: DetectorModelRunning, @unchecked Sendable {
    func predict(input: String, value: MLFeatureValue) throws -> [String: DetectorTensor] { [:] }
}
