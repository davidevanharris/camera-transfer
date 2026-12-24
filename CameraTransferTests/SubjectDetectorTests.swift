import XCTest
import CoreGraphics
import CoreML
import CoreVideo
@testable import CameraTransfer

// The subject detector switch (docs/DETECTOR-SWITCH.md): decoding with synthetic tensors, NMS, tiles, the Core ML
// detector's letterbox with a fake model, selection and fallback with fake detectors, the cache key, the setting.

final class SubjectDetectorDecodingTests: XCTestCase {
    private func tensor(_ rows: [[Float]]) -> DetectorTensor {
        DetectorTensor(shape: [1, rows.count, rows.first?.count ?? 0], values: rows.flatMap { $0 })
    }

    private let square = DetectorGeometry.letterbox(side: 640, imageWidth: 640, imageHeight: 640)

    private func assertBox(_ box: NormRect?, _ x: Double, _ y: Double, _ w: Double, _ h: Double,
                           file: StaticString = #filePath, line: UInt = #line) {
        guard let box else { return XCTFail("no box", file: file, line: line) }
        XCTAssertEqual(box.x, x, accuracy: 1e-6, file: file, line: line)
        XCTAssertEqual(box.y, y, accuracy: 1e-6, file: file, line: line)
        XCTAssertEqual(box.width, w, accuracy: 1e-6, file: file, line: line)
        XCTAssertEqual(box.height, h, accuracy: 1e-6, file: file, line: line)
    }

    // MARK: Geometry

    func testLetterboxGeometryMapsInputPixelsBackToTheImage() {
        // A 1280 × 640 image letterboxed into 640: scale 0.5, image in the top 320 rows.
        let geometry = DetectorGeometry.letterbox(side: 640, imageWidth: 1280, imageHeight: 640)
        XCTAssertEqual(geometry.scaleX, 0.5)
        XCTAssertEqual(geometry.scaledWidth, 640)
        XCTAssertEqual(geometry.scaledHeight, 320)
        assertBox(geometry.normalised(x0: 0, y0: 0, x1: 320, y1: 160), 0, 0, 0.5, 0.5)
        // A box reaching into the padding is clipped to the image.
        assertBox(geometry.normalised(x0: 320, y0: 160, x1: 700, y1: 500), 0.5, 0.5, 0.5, 0.5)
        // Wholly in the padding: nothing.
        XCTAssertNil(geometry.normalised(x0: 10, y0: 400, x1: 100, y1: 600))
    }

    func testStretchGeometryUsesOneScalePerAxis() {
        let geometry = DetectorGeometry.stretch(side: 100, imageWidth: 400, imageHeight: 200)
        assertBox(geometry.normalised(x0: 25, y0: 50, x1: 75, y1: 100), 0.25, 0.5, 0.5, 0.5)
    }

    // MARK: Generic decoder

    func testCornersInPixelsWithProbabilities() {
        let decoder = BoxesScoresDecoder(boxFormat: .corners, units: .inputPixels, activation: .none,
                                         classKinds: [.animal, .person], classNames: ["bird", "person"],
                                         minimumScore: 0.3, nmsIoU: 0.5, maxDetections: 10)
        let boxes = tensor([[64, 64, 320, 320], [320, 0, 640, 640], [0, 0, 10, 10]])
        let scores = tensor([[0.9, 0.1], [0.2, 0.8], [0.1, 0.1]])
        let found = decoder.decode(boxes: boxes, scores: scores, geometry: square, source: .inHouse)
        XCTAssertEqual(found.count, 2, "the third row is under the minimum score")
        XCTAssertEqual(found[0].kind, .animal)
        XCTAssertEqual(found[0].label, "bird")
        XCTAssertEqual(found[0].score, 0.9, accuracy: 1e-6)
        XCTAssertEqual(found[0].source, .inHouse)
        assertBox(found[0].box, 0.1, 0.1, 0.4, 0.4)
        XCTAssertEqual(found[1].kind, .person)
        assertBox(found[1].box, 0.5, 0, 0.5, 1)
    }

    func testCentreSizeNormalisedWithLogits() {
        let decoder = BoxesScoresDecoder(boxFormat: .centreSize, units: .normalisedInput, activation: .sigmoid,
                                         classKinds: [nil, .animal], minimumScore: 0.5, nmsIoU: nil, maxDetections: 10)
        // Logit 2 -> 0.881; column 0 is ignored even though its logit is higher.
        let found = decoder.decode(boxes: tensor([[0.5, 0.5, 0.2, 0.4]]), scores: tensor([[9, 2]]),
                                   geometry: DetectorGeometry.stretch(side: 320, imageWidth: 800, imageHeight: 600),
                                   source: .pretrainedStart)
        XCTAssertEqual(found.count, 1)
        XCTAssertEqual(found[0].score, 1 / (1 + exp(-2)), accuracy: 1e-6)
        assertBox(found[0].box, 0.4, 0.3, 0.2, 0.4)
    }

    func testNMSMergesSameKindButKeepsOtherKinds() {
        let decoder = BoxesScoresDecoder(boxFormat: .corners, units: .inputPixels, activation: .none,
                                         classKinds: [.animal, .person], minimumScore: 0.1, nmsIoU: 0.6, maxDetections: 10)
        let boxes = tensor([[100, 100, 300, 300], [105, 105, 305, 305], [100, 100, 300, 300], [400, 400, 500, 500]])
        let scores = tensor([[0.7, 0], [0.9, 0], [0, 0.6], [0.5, 0]])
        let found = decoder.decode(boxes: boxes, scores: scores, geometry: square, source: .inHouse)
        XCTAssertEqual(found.map(\.score), [0.9, 0.6, 0.5].map { Double(Float($0)) })
        XCTAssertEqual(found.map(\.kind), [.animal, .person, .animal])
    }

    func testMaxDetectionsKeepsTheSurest() {
        let decoder = BoxesScoresDecoder(boxFormat: .corners, units: .inputPixels, activation: .none,
                                         classKinds: [.animal], minimumScore: 0, nmsIoU: 0.5, maxDetections: 2)
        let boxes = tensor([[0, 0, 50, 50], [100, 100, 150, 150], [200, 200, 250, 250]])
        let found = decoder.decode(boxes: boxes, scores: tensor([[0.3], [0.9], [0.6]]), geometry: square, source: .inHouse)
        XCTAssertEqual(found.map(\.score), [0.9, 0.6].map { Double(Float($0)) })
    }

    func testInconsistentTensorsGiveNothing() {
        let decoder = InHouseDetectorAdapter().decoder
        let boxes = tensor([[0, 0, 100, 100]])
        XCTAssertTrue(decoder.decode(boxes: boxes, scores: tensor([[0.9, 0, 0, 0, 0, 0], [0.9, 0, 0, 0, 0, 0]]),
                                     geometry: square, source: .inHouse).isEmpty, "rows disagree")
        XCTAssertTrue(decoder.decode(boxes: DetectorTensor(shape: [1, 3], values: [0, 0, 1]), scores: tensor([[0.9]]),
                                     geometry: square, source: .inHouse).isEmpty, "boxes not 4 wide")
        XCTAssertTrue(decoder.decode(boxes: DetectorTensor(shape: [2, 4], values: [0, 0, 1, 1]), scores: tensor([[0.9]]),
                                     geometry: square, source: .inHouse).isEmpty, "shape does not match values")
        XCTAssertTrue(decoder.decode(boxes: tensor([[Float.nan, 0, 100, 100]]), scores: tensor([[0.9, 0, 0, 0, 0, 0]]),
                                     geometry: square, source: .inHouse).isEmpty, "not finite")
    }

    func testIntersectionOverUnion() {
        let a = NormRect(x: 0, y: 0, width: 0.5, height: 0.5)
        XCTAssertEqual(NonMaxSuppression.intersectionOverUnion(a, a), 1, accuracy: 1e-9)
        XCTAssertEqual(NonMaxSuppression.intersectionOverUnion(a, NormRect(x: 0.25, y: 0, width: 0.5, height: 0.5)), 1.0 / 3, accuracy: 1e-9)
        XCTAssertEqual(NonMaxSuppression.intersectionOverUnion(a, NormRect(x: 0.6, y: 0.6, width: 0.1, height: 0.1)), 0)
    }

    // MARK: Adapters

    func testInHouseAdapterReadsTheExportContract() {
        let adapter = InHouseDetectorAdapter()
        XCTAssertTrue(adapter.isFinished)
        XCTAssertEqual(adapter.imageInput, "image")
        XCTAssertEqual(adapter.inputSide, 640)
        XCTAssertEqual(adapter.resize, .letterboxTopLeft)
        XCTAssertEqual(adapter.padGrey, 114)
        XCTAssertEqual(Set(adapter.requiredOutputs), ["boxes", "scores"])
        // 4000 × 3000 photo: scale 0.16, image in the top 480 rows of the input.
        let geometry = DetectorGeometry.letterbox(side: 640, imageWidth: 4000, imageHeight: 3000)
        var boxRows: [[Float]] = Array(repeating: [0, 0, 1, 1], count: 8400)
        var scoreRows: [[Float]] = Array(repeating: [0.01, 0.01, 0.01, 0.01, 0.01, 0.01], count: 8400)
        boxRows[10] = [64, 48, 192, 144]          // a bird
        scoreRows[10] = [0.8, 0.05, 0, 0, 0, 0]
        boxRows[11] = [66, 50, 194, 146]          // the same bird from the next cell (merged by NMS)
        scoreRows[11] = [0.7, 0, 0, 0, 0, 0]
        boxRows[5000] = [320, 0, 640, 480]        // a person
        scoreRows[5000] = [0, 0, 0, 0, 0.1, 0.6]
        boxRows[6000] = [0, 0, 640, 480]          // under 0.25
        scoreRows[6000] = [0, 0.2, 0, 0, 0, 0]
        let found = adapter.decode(["boxes": DetectorTensor(shape: [8400, 4], values: boxRows.flatMap { $0 }),
                                    "scores": DetectorTensor(shape: [8400, 6], values: scoreRows.flatMap { $0 })],
                                   geometry: geometry, source: .inHouse)
        XCTAssertEqual(found.count, 2)
        XCTAssertEqual(found[0].label, "bird")
        XCTAssertEqual(found[0].kind, .animal)
        assertBox(found[0].box, 0.1, 0.1, 0.2, 0.2)
        XCTAssertEqual(found[1].label, "person")
        XCTAssertEqual(found[1].kind, .person)
        assertBox(found[1].box, 0.5, 0, 0.5, 1)
        XCTAssertTrue(adapter.decode(["boxes": tensor([[0, 0, 1, 1]])], geometry: geometry, source: .inHouse).isEmpty,
                      "a missing output decodes to nothing")
    }

    func testPretrainedStartAdapterIsNotFinishedYet() {
        let adapter = PretrainedStartAdapter()
        XCTAssertFalse(adapter.isFinished)
        XCTAssertTrue(adapter.decode([:], geometry: square, source: .pretrainedStart).isEmpty)
    }

    // MARK: Tiles

    func testTilesAndMerge() {
        XCTAssertEqual(DetectorTiles.regions.count, 5)
        XCTAssertEqual(DetectorTiles.regions[0], NormRect(x: 0, y: 0, width: 1, height: 1))
        let tile = DetectorTiles.regions[4]
        XCTAssertEqual(tile.x, 0.4, accuracy: 1e-9)
        XCTAssertEqual(tile.y, 0.4, accuracy: 1e-9)
        assertBox(DetectorTiles.toImage(NormRect(x: 0.5, y: 0.5, width: 0.5, height: 0.5), tile: tile), 0.7, 0.7, 0.3, 0.3)
        let a = SubjectDetection(box: NormRect(x: 0.7, y: 0.7, width: 0.3, height: 0.3), kind: .animal, score: 0.5, source: .inHouse)
        var b = a
        b.score = 0.8
        b.box = NormRect(x: 0.71, y: 0.7, width: 0.29, height: 0.3)
        let merged = DetectorTiles.merge([[a], [b]])
        XCTAssertEqual(merged.count, 1)
        XCTAssertEqual(merged[0].score, 0.8)
    }

    // MARK: Subject

    func testDetectorSubjectPicksTheSurest() {
        let small = SubjectDetection(box: NormRect(x: 0, y: 0, width: 0.001, height: 0.001), kind: .animal, score: 0.99, source: .inHouse)
        let bird = SubjectDetection(box: NormRect(x: 0.2, y: 0.2, width: 0.1, height: 0.1), kind: .animal, score: 0.7,
                                    source: .inHouse, label: "bird")
        let person = SubjectDetection(box: NormRect(x: 0.5, y: 0.1, width: 0.3, height: 0.8), kind: .person, score: 0.6,
                                      source: .inHouse, label: "person")
        let chosen = DetectorSubject.choose([small, person, bird])
        XCTAssertEqual(chosen?.box, bird.box, "tiny detections are ignored; the surest of the rest wins")
        XCTAssertEqual(chosen?.source, .detector)
        XCTAssertEqual(chosen?.creature?.noun, "bird")
        XCTAssertEqual(chosen?.creature?.kind, .animal)
        XCTAssertEqual(chosen?.creature?.confidence ?? 0, 0.7, accuracy: 1e-9)
        XCTAssertNil(DetectorSubject.choose([]))
        XCTAssertNil(DetectorSubject.choose([small]))
    }
}

// MARK: - Core ML detector with a fake model

private final class FakeRunner: DetectorModelRunning, @unchecked Sendable {
    let lock = NSLock()
    var calls = 0
    var inputSizes: [(Int, Int)] = []
    var cornerPixel: [UInt8] = []
    var outputs: [String: DetectorTensor]
    var error: Error?

    init(outputs: [String: DetectorTensor], error: Error? = nil) {
        self.outputs = outputs
        self.error = error
    }

    func predict(input: String, pixels: CVPixelBuffer) throws -> [String: DetectorTensor] {
        lock.lock()
        defer { lock.unlock() }
        calls += 1
        inputSizes.append((CVPixelBufferGetWidth(pixels), CVPixelBufferGetHeight(pixels)))
        CVPixelBufferLockBaseAddress(pixels, .readOnly)
        if let base = CVPixelBufferGetBaseAddress(pixels) {
            // Bottom-right pixel (BGRA).
            let row = CVPixelBufferGetHeight(pixels) - 1, column = CVPixelBufferGetWidth(pixels) - 1
            let pointer = base.advanced(by: row * CVPixelBufferGetBytesPerRow(pixels) + column * 4).assumingMemoryBound(to: UInt8.self)
            cornerPixel = [pointer[0], pointer[1], pointer[2], pointer[3]]
        }
        CVPixelBufferUnlockBaseAddress(pixels, .readOnly)
        if let error { throw error }
        return outputs
    }
}

private struct NoTilesAdapter: DetectorOutputAdapter {
    var isFinished: Bool { true }
    var imageInput: String { "image" }
    var inputSide: Int { 64 }
    var resize: DetectorResize { .letterboxTopLeft }
    var padGrey: UInt8 { 114 }
    var usesTiles: Bool { false }
    var requiredOutputs: [String] { ["boxes", "scores"] }
    func decode(_ outputs: [String: DetectorTensor], geometry: DetectorGeometry, source: SubjectDetectorChoice) -> [SubjectDetection] {
        InHouseDetectorAdapter().decoder.decode(boxes: outputs["boxes"]!, scores: outputs["scores"]!, geometry: geometry, source: source)
    }
}

final class CoreMLSubjectDetectorTests: XCTestCase {
    private let someLocation = SubjectDetectorSlot.Location.compiled(URL(fileURLWithPath: "/nonexistent/Model.mlmodelc"))

    private func run<T>(_ body: @escaping () throws -> T) throws -> T {
        // `detect` refuses the main thread.
        var result: Result<T, Error>!
        let done = expectation(description: "off main")
        DispatchQueue.global().async {
            result = Result { try body() }
            done.fulfill()
        }
        wait(for: [done], timeout: 20)
        return try result.get()
    }

    func testLetterboxedInputAndMappedBoxes() throws {
        // 128 × 64 image into a 64 input: scale 0.5, the image fills the top 32 rows; the bottom right is padding.
        let runner = FakeRunner(outputs: ["boxes": DetectorTensor(shape: [1, 4], values: [16, 8, 48, 24]),
                                          "scores": DetectorTensor(shape: [1, 6], values: [0.9, 0, 0, 0, 0, 0])])
        let detector = CoreMLSubjectDetector(slot: .inHouse, adapter: NoTilesAdapter(),
                                             locate: { [someLocation] in someLocation }, loader: { _, _ in runner })
        XCTAssertTrue(detector.isAvailable)
        XCTAssertFalse(detector.isLoaded)
        let found = try run { try detector.detect(CullTestSupport.cgImage(width: 128, height: 64)) }
        XCTAssertTrue(detector.isLoaded, "loaded lazily on first use")
        XCTAssertEqual(runner.calls, 1)
        XCTAssertEqual(runner.inputSizes.first?.0, 64)
        XCTAssertEqual(runner.inputSizes.first?.1, 64)
        XCTAssertEqual(runner.cornerPixel.prefix(3).map { Int($0) }, [114, 114, 114], "padding grey 114")
        XCTAssertEqual(found.count, 1)
        XCTAssertEqual(found[0].box.x, 0.25, accuracy: 1e-6)
        XCTAssertEqual(found[0].box.y, 0.25, accuracy: 1e-6)
        XCTAssertEqual(found[0].box.width, 0.5, accuracy: 1e-6)
        XCTAssertEqual(found[0].box.height, 0.5, accuracy: 1e-6)
        detector.unload()
        XCTAssertFalse(detector.isLoaded)
    }

    func testTilesRunFivePredictions() throws {
        let runner = FakeRunner(outputs: ["boxes": DetectorTensor(shape: [1, 4], values: [0, 0, 320, 320]),
                                          "scores": DetectorTensor(shape: [1, 6], values: [0.9, 0, 0, 0, 0, 0])])
        let detector = CoreMLSubjectDetector(slot: .inHouse, adapter: InHouseDetectorAdapter(),
                                             locate: { [someLocation] in someLocation }, loader: { _, _ in runner })
        let found = try run { try detector.detect(CullTestSupport.cgImage(width: 200, height: 200)) }
        XCTAssertEqual(runner.calls, 5, "full frame plus four tiles")
        XCTAssertFalse(found.isEmpty)
        XCTAssertTrue(found.allSatisfy { $0.box.x >= 0 && $0.box.y >= 0 && $0.box.x + $0.box.width <= 1 + 1e-9 })
    }

    func testMissingFileOrUnfinishedAdapterIsUnavailable() throws {
        let noFile = CoreMLSubjectDetector(slot: .inHouse, adapter: InHouseDetectorAdapter(), locate: { nil },
                                           loader: { _, _ in XCTFail("never loads"); throw SubjectDetectorError.couldNotLoad })
        XCTAssertFalse(noFile.isAvailable)
        XCTAssertThrowsError(try run { try noFile.detect(CullTestSupport.cgImage()) }) {
            XCTAssertEqual($0 as? SubjectDetectorError, .notInBuild)
        }
        let unfinished = CoreMLSubjectDetector(slot: .pretrainedStart, adapter: PretrainedStartAdapter(),
                                               locate: { [someLocation] in someLocation },
                                               loader: { _, _ in XCTFail("never loads"); throw SubjectDetectorError.couldNotLoad })
        XCTAssertFalse(unfinished.isAvailable, "a bundled file with an unfinished adapter stays unavailable")
        XCTAssertThrowsError(try run { try unfinished.detect(CullTestSupport.cgImage()) }) {
            XCTAssertEqual($0 as? SubjectDetectorError, .adapterNotFinished)
        }
    }

    func testMissingOutputIsAWrongShape() throws {
        let runner = FakeRunner(outputs: ["boxes": DetectorTensor(shape: [1, 4], values: [0, 0, 1, 1])])
        let detector = CoreMLSubjectDetector(slot: .inHouse, adapter: NoTilesAdapter(),
                                             locate: { [someLocation] in someLocation }, loader: { _, _ in runner })
        XCTAssertThrowsError(try run { try detector.detect(CullTestSupport.cgImage()) }) {
            XCTAssertEqual($0 as? SubjectDetectorError, .wrongShape)
        }
    }

    func testNoModelFileInThisBuild() {
        // No model file is added to the repo: both real slots are unavailable in the test bundle.
        XCTAssertNil(SubjectDetectorSlot.inHouse.locate())
        XCTAssertNil(SubjectDetectorSlot.pretrainedStart.locate())
        XCTAssertEqual(SubjectDetectorCenter().availableModels, [])
    }

    func testTensorFromMultiArray() throws {
        let floats = try MLMultiArray(shape: [1, 2, 3], dataType: .float32)
        for index in 0..<6 { floats[index] = NSNumber(value: Float(index) + 0.5) }
        XCTAssertEqual(DetectorTensor(floats), DetectorTensor(shape: [1, 2, 3], values: [0.5, 1.5, 2.5, 3.5, 4.5, 5.5]))
        let doubles = try MLMultiArray(shape: [2, 2], dataType: .double)
        for index in 0..<4 { doubles[index] = NSNumber(value: Double(index)) }
        XCTAssertEqual(DetectorTensor(doubles), DetectorTensor(shape: [2, 2], values: [0, 1, 2, 3]))
        let halves = try MLMultiArray(shape: [3], dataType: .float16)
        for index in 0..<3 { halves[index] = NSNumber(value: Float(index) * 0.25) }
        XCTAssertEqual(DetectorTensor(halves), DetectorTensor(shape: [3], values: [0, 0.25, 0.5]))
    }

    func testPackedModelStoreFolderIsPerSlotAndOS() {
        let base = URL(fileURLWithPath: "/tmp/base")
        let folder = SubjectDetectorModelStore.folder(slot: .inHouse, packID: String(repeating: "a", count: 64), os: "Version 27.2 (Build X)", base: base)
        XCTAssertEqual(folder.path, "/tmp/base/SubjectDetector/inHouse/\(String(repeating: "a", count: 24))-Version-27-2--Build-X-")
    }
}

// MARK: - Selection, fallback, cache key, setting

private struct FakeDetector: SubjectDetecting {
    var choice: SubjectDetectorChoice
    var result: Result<[SubjectDetection], SubjectDetectorError>
    func detect(_ image: CGImage) throws -> [SubjectDetection] { try result.get() }
}

private final class UnloadCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var value = 0
    func add() { lock.withLock { value += 1 } }
    var count: Int { lock.withLock { value } }
}

final class SubjectDetectorSelectionTests: XCTestCase {
    private var defaults: UserDefaults!
    private var suite: String!

    override func setUp() {
        super.setUp()
        suite = "SubjectDetectorTests-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suite)
        super.tearDown()
    }

    private let bird = SubjectDetection(box: NormRect(x: 0.2, y: 0.2, width: 0.3, height: 0.3), kind: .animal, score: 0.9,
                                        source: .inHouse, label: "bird")

    private func makeCenter(_ detectors: [SubjectDetectorChoice: any SubjectDetecting], available: Set<SubjectDetectorChoice>,
                        memory: Double? = nil, species: Bool = false, unloads: UnloadCounter = UnloadCounter()) -> SubjectDetectorCenter {
        SubjectDetectorCenter(defaults: defaults, detectors: detectors, isAvailable: { available.contains($0) },
                              unload: { _ in unloads.add() }, availableMemoryMB: { memory }, speciesLoaded: { species })
    }

    func testSettingDefaultsToBuiltInAndPersists() {
        XCTAssertEqual(SubjectDetectorSetting.stored(defaults), .builtIn)
        SubjectDetectorSetting.store(.inHouse, defaults)
        XCTAssertEqual(SubjectDetectorSetting.stored(defaults), .inHouse)
        XCTAssertEqual(UserDefaults(suiteName: suite)?.string(forKey: SubjectDetectorSetting.key), "inHouse")
        defaults.set("somethingElse", forKey: SubjectDetectorSetting.key)
        XCTAssertEqual(SubjectDetectorSetting.stored(defaults), .builtIn, "an unknown value reads as Built-in")
    }

    func testBuiltInNeverAsksAModel() {
        let detector = FakeDetector(choice: .inHouse, result: .success([bird]))
        let center = makeCenter([.inHouse: detector], available: [.inHouse])
        XCTAssertNil(center.modelDetections(in: CullTestSupport.cgImage()))
        XCTAssertEqual(center.effectiveChoice, .builtIn)
    }

    func testChosenModelAnswers() {
        SubjectDetectorSetting.store(.inHouse, defaults)
        let center = makeCenter([.inHouse: FakeDetector(choice: .inHouse, result: .success([bird]))], available: [.inHouse])
        center.beginPass()
        XCTAssertEqual(center.modelDetections(in: CullTestSupport.cgImage()), ModelDetections(choice: .inHouse, detections: [bird]))
        XCTAssertEqual(center.effectiveChoice, .inHouse)
        XCTAssertNil(center.endPass(), "no fallback, nothing to say")
        XCTAssertNil(center.lastRunNotice)
    }

    func testUnavailableChoiceFallsBackAndSaysSoOnce() {
        SubjectDetectorSetting.store(.pretrainedStart, defaults)
        let center = makeCenter([:], available: [])
        center.beginPass()
        XCTAssertNil(center.modelDetections(in: CullTestSupport.cgImage()))
        XCTAssertNil(center.modelDetections(in: CullTestSupport.cgImage()))
        XCTAssertEqual(center.effectiveChoice, .builtIn)
        XCTAssertEqual(center.currentFallback, .notInBuild)
        XCTAssertEqual(center.endPass(), "The Pretrained start detector is not in this build, so Built-in was used.")
        XCTAssertNotNil(center.lastRunNotice)
    }

    func testLoadFailureFallsBackForTheRunThenTriesAgain() {
        SubjectDetectorSetting.store(.inHouse, defaults)
        let unloads = UnloadCounter()
        let center = makeCenter([.inHouse: FakeDetector(choice: .inHouse, result: .failure(.couldNotLoad))],
                            available: [.inHouse], unloads: unloads)
        center.beginPass()
        XCTAssertNil(center.modelDetections(in: CullTestSupport.cgImage()))
        XCTAssertEqual(center.currentFallback, .couldNotLoad)
        XCTAssertGreaterThan(unloads.count, 0)
        XCTAssertEqual(center.endPass(), "The In-house detector couldn't be loaded, so Built-in was used for this run.")
        // A new run forgets the fallback and tries the model once more.
        center.beginPass()
        XCTAssertNil(center.currentFallback)
        _ = center.modelDetections(in: CullTestSupport.cgImage())
        XCTAssertEqual(center.currentFallback, .couldNotLoad)
        XCTAssertNotNil(center.endPass())
    }

    func testFallbackLineOnlyOnceWithOverlappingPasses() {
        SubjectDetectorSetting.store(.inHouse, defaults)
        let center = makeCenter([.inHouse: FakeDetector(choice: .inHouse, result: .failure(.couldNotLoad))], available: [.inHouse])
        center.beginPass()
        center.beginPass()
        _ = center.modelDetections(in: CullTestSupport.cgImage())
        XCTAssertNotNil(center.endPass())
        XCTAssertNil(center.endPass(), "said once")
    }

    func testShortOfMemoryHoldsTheLoad() {
        XCTAssertFalse(SubjectDetectorCenter.shouldHoldLoad(availableMB: nil, speciesLoaded: true), "unknown memory counts as room")
        XCTAssertTrue(SubjectDetectorCenter.shouldHoldLoad(availableMB: 800, speciesLoaded: false))
        XCTAssertFalse(SubjectDetectorCenter.shouldHoldLoad(availableMB: 1500, speciesLoaded: false))
        XCTAssertTrue(SubjectDetectorCenter.shouldHoldLoad(availableMB: 1500, speciesLoaded: true), "not with the species model in memory")
        XCTAssertFalse(SubjectDetectorCenter.shouldHoldLoad(availableMB: 3000, speciesLoaded: true))

        SubjectDetectorSetting.store(.inHouse, defaults)
        let center = makeCenter([.inHouse: FakeDetector(choice: .inHouse, result: .success([bird]))], available: [.inHouse],
                            memory: 1500, species: true)
        center.beginPass()
        XCTAssertNil(center.modelDetections(in: CullTestSupport.cgImage()))
        XCTAssertEqual(center.endPass(), "Not enough free memory for the In-house detector, so Built-in was used for this run.")
    }

    func testRepeatedPredictionFailuresFallBack() {
        SubjectDetectorSetting.store(.inHouse, defaults)
        let center = makeCenter([.inHouse: FakeDetector(choice: .inHouse, result: .failure(.predictionFailed))], available: [.inHouse])
        center.beginPass()
        for _ in 0..<(SubjectDetectorCenter.failuresBeforeFallback - 1) {
            XCTAssertNil(center.modelDetections(in: CullTestSupport.cgImage()))
            XCTAssertNil(center.currentFallback, "one bad frame is not a fallback")
        }
        XCTAssertNil(center.modelDetections(in: CullTestSupport.cgImage()))
        XCTAssertEqual(center.currentFallback, .keptFailing)
        XCTAssertNotNil(center.endPass())
    }

    func testPassEndUnloadsWhenIdle() {
        let unloads = UnloadCounter()
        let center = makeCenter([:], available: [], unloads: unloads)
        center.beginPass()
        center.beginPass()
        center.endPass()
        XCTAssertEqual(unloads.count, 0, "another run is still going")
        center.endPass()
        XCTAssertEqual(unloads.count, 2, "both model slots let go")
    }

    func testEffectiveChoice() {
        XCTAssertEqual(SubjectDetectorSetting.effective(stored: .builtIn, available: []), .builtIn)
        XCTAssertEqual(SubjectDetectorSetting.effective(stored: .inHouse, available: []), .builtIn)
        XCTAssertEqual(SubjectDetectorSetting.effective(stored: .inHouse, available: [.inHouse]), .inHouse)
        XCTAssertEqual(SubjectDetectorSetting.effective(stored: .pretrainedStart, available: [.inHouse]), .builtIn)
    }

    func testTuningNote() {
        XCTAssertNil(SubjectDetectorTuning.note(stored: "builtIn", isAvailable: { _ in false }))
        XCTAssertNil(SubjectDetectorTuning.note(stored: "inHouse", isAvailable: { _ in true }))
        XCTAssertEqual(SubjectDetectorTuning.note(stored: "inHouse", isAvailable: { $0 == .builtIn }),
                       "In-house is not in this build, so Built-in is used.")
    }

    // MARK: Cache key

    func testCacheKeyChangesWithTheDetector() {
        XCTAssertEqual(CullAnalysisKey.scoped("P2|abc", detector: .builtIn), "P2|abc", "Built-in keeps every saved result")
        XCTAssertEqual(CullAnalysisKey.scoped("P2|abc", detector: .inHouse), "P2|abc|D=inHouse")
        XCTAssertEqual(CullAnalysisKey.scoped("P2|abc", detector: .pretrainedStart), "P2|abc|D=pretrainedStart")
        XCTAssertNotEqual(CullAnalysisKey.scoped("P2|abc", detector: .inHouse), CullAnalysisKey.scoped("P2|abc", detector: .pretrainedStart))

        SubjectDetectorSetting.store(.inHouse, defaults)
        XCTAssertEqual(makeCenter([:], available: [.inHouse]).cacheKey("k"), "k|D=inHouse")
        XCTAssertEqual(makeCenter([:], available: []).cacheKey("k"), "k", "an unavailable choice keys as Built-in")
    }

    func testItemKeysFollowTheDetector() {
        let id = CullContentID.photosAsset("asset-1")
        let builtIn = CullItem(id: id, analysisKey: "P2|asset-1", name: "a", captureDate: nil,
                               legacyAnalysisKeys: ["P|asset-1|-"], detectorForCacheKey: .builtIn)
        XCTAssertEqual(builtIn.analysisKey, "P2|asset-1")
        XCTAssertEqual(builtIn.legacyAnalysisKeys, ["P|asset-1|-"])
        let model = CullItem(id: id, analysisKey: "P2|asset-1", name: "a", captureDate: nil,
                             legacyAnalysisKeys: ["P|asset-1|-"], detectorForCacheKey: .inHouse)
        XCTAssertEqual(model.analysisKey, "P2|asset-1|D=inHouse")
        XCTAssertEqual(model.legacyAnalysisKeys, [], "older key formats hold Built-in results only")
        let file = CullItem(id: CullContentID(rawValue: "card/IMG_1.JPG"), name: "IMG_1", captureDate: nil, detectorForCacheKey: .pretrainedStart)
        XCTAssertEqual(file.analysisKey, "card/IMG_1.JPG|D=pretrainedStart")
    }

    func testOnlyResultsTheModelMadeAreSavedUnderItsKey() {
        var builtIn = FrameAnalysis()
        XCTAssertTrue(CullAnalysisKey.keeps(builtIn, forKey: "P2|a"))
        XCTAssertFalse(CullAnalysisKey.keeps(builtIn, forKey: "P2|a|D=inHouse"), "a fallback result is not saved under the model's key")
        builtIn.subjectDetector = .inHouse
        XCTAssertTrue(CullAnalysisKey.keeps(builtIn, forKey: "P2|a|D=inHouse"))
        XCTAssertFalse(CullAnalysisKey.keeps(builtIn, forKey: "P2|a|D=pretrainedStart"))
    }

    func testCacheHoldsEachDetectorsResultApart() {
        let directory = CullTestSupport.temporaryDirectory()
        let cache = CullAnalysisCache(directory: directory)
        var builtIn = FrameAnalysis()
        builtIn.subjectMethod = .saliency
        var model = FrameAnalysis()
        model.subjectMethod = .detector
        model.subjectDetector = .inHouse
        cache.store(builtIn, forKey: CullAnalysisKey.scoped("P2|a", detector: .builtIn))
        cache.store(model, forKey: CullAnalysisKey.scoped("P2|a", detector: .inHouse))
        XCTAssertEqual(cache.analysis(forKey: "P2|a")?.subjectMethod, .saliency)
        XCTAssertEqual(cache.analysis(forKey: "P2|a|D=inHouse")?.subjectMethod, .detector)
        XCTAssertNil(cache.analysis(forKey: "P2|a|D=pretrainedStart"), "switching to another detector analyses again")
        try? FileManager.default.removeItem(at: directory)
    }

    func testOldSavedResultsStillDecode() throws {
        // A result saved before `subjectDetector` existed reads back with it nil (Built-in).
        var analysis = FrameAnalysis()
        analysis.subjectMethod = .saliency
        let data = try JSONEncoder().encode(analysis)
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertNil(object["subjectDetector"])
        object.removeValue(forKey: "subjectDetector")
        let decoded = try JSONDecoder().decode(FrameAnalysis.self, from: JSONSerialization.data(withJSONObject: object))
        XCTAssertNil(decoded.subjectDetector)
        XCTAssertEqual(decoded.subjectMethod, .saliency)
    }
}

// MARK: - Analyser

private struct FixedProvider: SubjectDetectionProviding {
    var answer: ModelDetections?
    func modelDetections(in image: CGImage) -> ModelDetections? { answer }
}

final class SubjectDetectorAnalyzerTests: XCTestCase {
    private func image() -> CGImage {
        let context = CGContext(data: nil, width: 400, height: 300, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(red: 0.3, green: 0.5, blue: 0.4, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 400, height: 300))
        for index in 0..<20 {
            context.setFillColor(red: index % 2 == 0 ? 0.9 : 0.1, green: 0.2, blue: 0.2, alpha: 1)
            context.fill(CGRect(x: 120 + index * 6, y: 100, width: 3, height: 90))
        }
        return context.makeImage()!
    }

    func testModelDetectionChoosesTheSubject() throws {
        let box = NormRect(x: 0.3, y: 0.3, width: 0.3, height: 0.3)
        let bird = SubjectDetection(box: box, kind: .animal, score: 0.85, source: .inHouse, label: "bird")
        var analyzer = VisionFrameAnalyzer()
        analyzer.runModels = false
        analyzer.subjectDetection = FixedProvider(answer: ModelDetections(choice: .inHouse, detections: [bird]))
        let analysis = try analyzer.analyze(CullLoadedImage(image: image()), config: CullConfig())
        XCTAssertEqual(analysis.subjectMethod, .detector)
        XCTAssertEqual(analysis.subjectBox, box)
        XCTAssertEqual(analysis.subjectDetector, .inHouse)
        XCTAssertEqual(analysis.subjectFocus?.creature?.noun, "bird")
    }

    func testNoModelAnswerLeavesTheAnalysisAsBefore() throws {
        var builtIn = VisionFrameAnalyzer()
        builtIn.runModels = false
        builtIn.subjectDetection = nil
        var declined = builtIn
        declined.subjectDetection = FixedProvider(answer: nil)
        let picture = image()
        var a = try builtIn.analyze(CullLoadedImage(image: picture), config: CullConfig())
        var b = try declined.analyze(CullLoadedImage(image: picture), config: CullConfig())
        a.assessorMillis = nil
        b.assessorMillis = nil
        XCTAssertEqual(a, b)
        XCTAssertNil(b.subjectDetector)
    }

    func testModelThatFoundNothingFallsBackToTheUsualChoiceButIsRecorded() throws {
        var analyzer = VisionFrameAnalyzer()
        analyzer.runModels = false
        analyzer.subjectDetection = FixedProvider(answer: ModelDetections(choice: .inHouse, detections: []))
        let analysis = try analyzer.analyze(CullLoadedImage(image: image()), config: CullConfig())
        XCTAssertNotEqual(analysis.subjectMethod, .detector)
        XCTAssertEqual(analysis.subjectDetector, .inHouse, "the model ran: its (empty) answer is saved under its key")
    }
}
