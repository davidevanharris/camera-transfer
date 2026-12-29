import XCTest
import CoreGraphics
import CoreML
import CoreVideo
@testable import CameraTransfer

// The subject detector switch (docs/DETECTOR-SWITCH.md): decoding with synthetic tensors (the animal model's label
// mapping, box conversion and threshold), NMS, tiles, the Core ML detector's resize and tensor input with a fake model,
// selection, warm-up and fallback with fake detectors, the cache key, the setting. Synthetic images only; one test
// loads the bundled model to check its input and outputs against the adapter.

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
        let found = decoder.decode(boxes: boxes, scores: scores, geometry: square, source: .animalModel)
        XCTAssertEqual(found.count, 2, "the third row is under the minimum score")
        XCTAssertEqual(found[0].kind, .animal)
        XCTAssertEqual(found[0].label, "bird")
        XCTAssertEqual(found[0].score, 0.9, accuracy: 1e-6)
        XCTAssertEqual(found[0].source, .animalModel)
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
                                   source: .animalModel)
        XCTAssertEqual(found.count, 1)
        XCTAssertEqual(found[0].score, 1 / (1 + exp(-2)), accuracy: 1e-6)
        assertBox(found[0].box, 0.4, 0.3, 0.2, 0.4)
    }

    func testNMSMergesSameKindButKeepsOtherKinds() {
        let decoder = BoxesScoresDecoder(boxFormat: .corners, units: .inputPixels, activation: .none,
                                         classKinds: [.animal, .person], minimumScore: 0.1, nmsIoU: 0.6, maxDetections: 10)
        let boxes = tensor([[100, 100, 300, 300], [105, 105, 305, 305], [100, 100, 300, 300], [400, 400, 500, 500]])
        let scores = tensor([[0.7, 0], [0.9, 0], [0, 0.6], [0.5, 0]])
        let found = decoder.decode(boxes: boxes, scores: scores, geometry: square, source: .animalModel)
        XCTAssertEqual(found.map(\.score), [0.9, 0.6, 0.5].map { Double(Float($0)) })
        XCTAssertEqual(found.map(\.kind), [.animal, .person, .animal])
    }

    func testMaxDetectionsKeepsTheSurest() {
        let decoder = BoxesScoresDecoder(boxFormat: .corners, units: .inputPixels, activation: .none,
                                         classKinds: [.animal], minimumScore: 0, nmsIoU: 0.5, maxDetections: 2)
        let boxes = tensor([[0, 0, 50, 50], [100, 100, 150, 150], [200, 200, 250, 250]])
        let found = decoder.decode(boxes: boxes, scores: tensor([[0.3], [0.9], [0.6]]), geometry: square, source: .animalModel)
        XCTAssertEqual(found.map(\.score), [0.9, 0.6].map { Double(Float($0)) })
    }

    func testInconsistentTensorsGiveNothing() {
        let decoder = BoxesScoresDecoder(boxFormat: .corners, units: .inputPixels, activation: .none,
                                         classKinds: [.animal, .animal, .animal, .animal, .animal, .person],
                                         minimumScore: 0.25, nmsIoU: 0.6, maxDetections: 100)
        let boxes = tensor([[0, 0, 100, 100]])
        XCTAssertTrue(decoder.decode(boxes: boxes, scores: tensor([[0.9, 0, 0, 0, 0, 0], [0.9, 0, 0, 0, 0, 0]]),
                                     geometry: square, source: .animalModel).isEmpty, "rows disagree")
        XCTAssertTrue(decoder.decode(boxes: DetectorTensor(shape: [1, 3], values: [0, 0, 1]), scores: tensor([[0.9]]),
                                     geometry: square, source: .animalModel).isEmpty, "boxes not 4 wide")
        XCTAssertTrue(decoder.decode(boxes: DetectorTensor(shape: [2, 4], values: [0, 0, 1, 1]), scores: tensor([[0.9]]),
                                     geometry: square, source: .animalModel).isEmpty, "shape does not match values")
        XCTAssertTrue(decoder.decode(boxes: tensor([[Float.nan, 0, 100, 100]]), scores: tensor([[0.9, 0, 0, 0, 0, 0]]),
                                     geometry: square, source: .animalModel).isEmpty, "not finite")
    }

    func testIntersectionOverUnion() {
        let a = NormRect(x: 0, y: 0, width: 0.5, height: 0.5)
        XCTAssertEqual(NonMaxSuppression.intersectionOverUnion(a, a), 1, accuracy: 1e-9)
        XCTAssertEqual(NonMaxSuppression.intersectionOverUnion(a, NormRect(x: 0.25, y: 0, width: 0.5, height: 0.5)), 1.0 / 3, accuracy: 1e-9)
        XCTAssertEqual(NonMaxSuppression.intersectionOverUnion(a, NormRect(x: 0.6, y: 0.6, width: 0.1, height: 0.1)), 0)
    }

    // MARK: Animal model adapter

    /// 300 query rows as the animal model answers: boxes (centre x, centre y, width, height, 0...1) and 7 logits.
    private func animalOutputs(_ rows: [(box: [Float], logits: [Float])]) -> [String: DetectorTensor] {
        var boxes: [[Float]] = Array(repeating: [0.5, 0.5, 0.1, 0.1], count: 300)
        var logits: [[Float]] = Array(repeating: Array(repeating: -8, count: 7), count: 300)
        for (index, row) in rows.enumerated() {
            boxes[index * 7] = row.box
            logits[index * 7] = row.logits
        }
        return ["boxes": DetectorTensor(shape: [1, 300, 4], values: boxes.flatMap { $0 }),
                "logits": DetectorTensor(shape: [1, 300, 7], values: logits.flatMap { $0 })]
    }

    /// The logit whose sigmoid is `p`.
    private func logit(_ p: Float) -> Float { log(p / (1 - p)) }

    func testAnimalModelAdapterContract() {
        let adapter = AnimalModelAdapter()
        XCTAssertTrue(adapter.isFinished)
        XCTAssertEqual(adapter.imageInput, "image")
        XCTAssertEqual(adapter.inputSide, 512)
        XCTAssertEqual(adapter.resize, .stretch)
        XCTAssertEqual(adapter.inputEncoding, .normalisedTensor(mean: [0.485, 0.456, 0.406], std: [0.229, 0.224, 0.225]))
        XCTAssertFalse(adapter.usesTiles, "full frame only: the chosen operating point")
        XCTAssertEqual(AnimalModelAdapter.minimumScore, 0.25)
        XCTAssertEqual(Set(adapter.requiredOutputs), ["boxes", "logits"])
    }

    func testAnimalModelLabelMapping() {
        // One confident query per class column; the seventh ("no object") column never makes a detection.
        let names = ["bird", "mammal", "reptile_amphibian", "fish", "insect_arachnid", "person"]
        var rows: [(box: [Float], logits: [Float])] = []
        for column in 0..<7 {
            var logits: [Float] = Array(repeating: -8, count: 7)
            logits[column] = logit(0.9 - Float(column) * 0.05)
            rows.append(([0.1 + Float(column) * 0.12, 0.5, 0.1, 0.1], logits))
        }
        let geometry = DetectorGeometry.stretch(side: 512, imageWidth: 800, imageHeight: 600)
        let found = AnimalModelAdapter().decode(animalOutputs(rows), geometry: geometry, source: .animalModel)
        XCTAssertEqual(found.count, 6, "the no-object column is ignored")
        XCTAssertEqual(found.map(\.label), names, "surest first, which here is column order")
        XCTAssertEqual(found.map(\.kind), [.animal, .animal, .animal, .animal, .animal, .person])
        XCTAssertTrue(found.allSatisfy { $0.source == .animalModel })
        XCTAssertEqual(found[0].score, 0.9, accuracy: 1e-5)
        // The subject chosen from them: the surest, a bird, with its noun.
        XCTAssertEqual(DetectorSubject.choose(found)?.creature?.noun, "bird")
    }

    func testAnimalModelBestClassPerQueryAndThreshold() {
        let rows: [(box: [Float], logits: [Float])] = [
            // Mammal 0.6 beats bird 0.4 in the same query: one detection, a mammal.
            ([0.3, 0.3, 0.2, 0.2], [logit(0.4), logit(0.6), -8, -8, -8, -8, -8]),
            // Just above and just below the 0.25 threshold.
            ([0.6, 0.6, 0.2, 0.2], [-8, -8, -8, logit(0.26), -8, -8, -8]),
            ([0.8, 0.8, 0.1, 0.1], [-8, -8, -8, -8, logit(0.24), -8, -8]),
            // A confident "no object" column does not count.
            ([0.5, 0.5, 0.4, 0.4], [-8, -8, -8, -8, -8, -8, logit(0.99)]),
        ]
        let found = AnimalModelAdapter().decode(animalOutputs(rows), geometry: DetectorGeometry.stretch(side: 512, imageWidth: 512, imageHeight: 512),
                                                source: .animalModel)
        XCTAssertEqual(found.map(\.label), ["mammal", "fish"])
        XCTAssertEqual(found[0].score, 0.6, accuracy: 1e-5)
        XCTAssertTrue(AnimalModelAdapter().decode(["boxes": tensor([[0.5, 0.5, 0.1, 0.1]])], geometry: square, source: .animalModel).isEmpty,
                      "a missing output decodes to nothing")
    }

    func testAnimalModelBoxesMapToTheImage() {
        // A 4000 × 2000 photo stretched to 512 × 512: x is squeezed 7.8×, y 3.9×; normalised boxes map straight
        // back, origin top-left. Centre (0.25, 0.75), size 0.2 × 0.1 -> x 0.15...0.35, y 0.70...0.80.
        let geometry = DetectorGeometry.stretch(side: 512, imageWidth: 4000, imageHeight: 2000)
        let found = AnimalModelAdapter().decode(animalOutputs([([0.25, 0.75, 0.2, 0.1], [logit(0.8), -8, -8, -8, -8, -8, -8])]),
                                                geometry: geometry, source: .animalModel)
        XCTAssertEqual(found.count, 1)
        assertBox(found.first?.box, 0.15, 0.70, 0.2, 0.1)
        // A box hanging off the right edge is clipped to the image.
        let edge = AnimalModelAdapter().decode(animalOutputs([([0.95, 0.5, 0.2, 0.2], [logit(0.8), -8, -8, -8, -8, -8, -8])]),
                                               geometry: geometry, source: .animalModel)
        assertBox(edge.first?.box, 0.85, 0.4, 0.15, 0.2)
        // Top-left origin, as `FrameAnalysis.subjectBox`; Vision's bottom-left rectangles are flipped by `normRect`.
        assertBox(BuiltInSubjectDetector.normRect(CGRect(x: 0.15, y: 0.2, width: 0.2, height: 0.1)), 0.15, 0.7, 0.2, 0.1)
    }

    // MARK: Tiles

    func testTilesAndMerge() {
        XCTAssertEqual(DetectorTiles.regions.count, 5)
        XCTAssertEqual(DetectorTiles.regions[0], NormRect(x: 0, y: 0, width: 1, height: 1))
        let tile = DetectorTiles.regions[4]
        XCTAssertEqual(tile.x, 0.4, accuracy: 1e-9)
        XCTAssertEqual(tile.y, 0.4, accuracy: 1e-9)
        assertBox(DetectorTiles.toImage(NormRect(x: 0.5, y: 0.5, width: 0.5, height: 0.5), tile: tile), 0.7, 0.7, 0.3, 0.3)
        let a = SubjectDetection(box: NormRect(x: 0.7, y: 0.7, width: 0.3, height: 0.3), kind: .animal, score: 0.5, source: .animalModel)
        var b = a
        b.score = 0.8
        b.box = NormRect(x: 0.71, y: 0.7, width: 0.29, height: 0.3)
        let merged = DetectorTiles.merge([[a], [b]])
        XCTAssertEqual(merged.count, 1)
        XCTAssertEqual(merged[0].score, 0.8)
    }

    // MARK: Subject

    func testDetectorSubjectPicksTheSurest() {
        let small = SubjectDetection(box: NormRect(x: 0, y: 0, width: 0.001, height: 0.001), kind: .animal, score: 0.99, source: .animalModel)
        let bird = SubjectDetection(box: NormRect(x: 0.2, y: 0.2, width: 0.1, height: 0.1), kind: .animal, score: 0.7,
                                    source: .animalModel, label: "bird")
        let person = SubjectDetection(box: NormRect(x: 0.5, y: 0.1, width: 0.3, height: 0.8), kind: .person, score: 0.6,
                                      source: .animalModel, label: "person")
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
    var inputNames: [String] = []
    var tensors: [MLMultiArray] = []
    var outputs: [String: DetectorTensor]
    var error: Error?

    init(outputs: [String: DetectorTensor], error: Error? = nil) {
        self.outputs = outputs
        self.error = error
    }

    func predict(input: String, value: MLFeatureValue) throws -> [String: DetectorTensor] {
        lock.lock()
        defer { lock.unlock() }
        calls += 1
        inputNames.append(input)
        if let tensor = value.multiArrayValue {
            tensors.append(tensor)
            if let error { throw error }
            return outputs
        }
        guard let pixels = value.imageBufferValue else { throw SubjectDetectorError.wrongShape }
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

/// A letterboxing image-input format (corners in input pixels, probabilities), to test the generic paths.
private struct NoTilesAdapter: DetectorOutputAdapter {
    var isFinished = true
    var usesTiles = false
    var inputSide = 64
    var imageInput: String { "image" }
    var inputEncoding: DetectorInputEncoding { .image }
    var resize: DetectorResize { .letterboxTopLeft }
    var padGrey: UInt8 { 114 }
    var requiredOutputs: [String] { ["boxes", "scores"] }
    static let decoder = BoxesScoresDecoder(boxFormat: .corners, units: .inputPixels, activation: .none,
                                            classKinds: [.animal, .animal, .animal, .animal, .animal, .person],
                                            minimumScore: 0.25, nmsIoU: 0.6, maxDetections: 100)
    func decode(_ outputs: [String: DetectorTensor], geometry: DetectorGeometry, source: SubjectDetectorChoice) -> [SubjectDetection] {
        guard let boxes = outputs["boxes"], let scores = outputs["scores"] else { return [] }
        return Self.decoder.decode(boxes: boxes, scores: scores, geometry: geometry, source: source)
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
        let detector = CoreMLSubjectDetector(slot: .animalModel, adapter: NoTilesAdapter(),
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
        let detector = CoreMLSubjectDetector(slot: .animalModel, adapter: NoTilesAdapter(usesTiles: true, inputSide: 640),
                                             locate: { [someLocation] in someLocation }, loader: { _, _ in runner })
        let found = try run { try detector.detect(CullTestSupport.cgImage(width: 200, height: 200)) }
        XCTAssertEqual(runner.calls, 5, "full frame plus four tiles")
        XCTAssertFalse(found.isEmpty)
        XCTAssertTrue(found.allSatisfy { $0.box.x >= 0 && $0.box.y >= 0 && $0.box.x + $0.box.width <= 1 + 1e-9 })
    }

    func testMissingFileOrUnfinishedAdapterIsUnavailable() throws {
        let noFile = CoreMLSubjectDetector(slot: .animalModel, adapter: AnimalModelAdapter(), locate: { nil },
                                           loader: { _, _ in XCTFail("never loads"); throw SubjectDetectorError.couldNotLoad })
        XCTAssertFalse(noFile.isAvailable)
        XCTAssertThrowsError(try run { try noFile.detect(CullTestSupport.cgImage()) }) {
            XCTAssertEqual($0 as? SubjectDetectorError, .notInBuild)
        }
        let unfinished = CoreMLSubjectDetector(slot: .animalModel, adapter: NoTilesAdapter(isFinished: false),
                                               locate: { [someLocation] in someLocation },
                                               loader: { _, _ in XCTFail("never loads"); throw SubjectDetectorError.couldNotLoad })
        XCTAssertFalse(unfinished.isAvailable, "a bundled file with an unfinished adapter stays unavailable")
        XCTAssertThrowsError(try run { try unfinished.detect(CullTestSupport.cgImage()) }) {
            XCTAssertEqual($0 as? SubjectDetectorError, .adapterNotFinished)
        }
    }

    func testMissingOutputIsAWrongShape() throws {
        let runner = FakeRunner(outputs: ["boxes": DetectorTensor(shape: [1, 4], values: [0, 0, 1, 1])])
        let detector = CoreMLSubjectDetector(slot: .animalModel, adapter: NoTilesAdapter(),
                                             locate: { [someLocation] in someLocation }, loader: { _, _ in runner })
        XCTAssertThrowsError(try run { try detector.detect(CullTestSupport.cgImage()) }) {
            XCTAssertEqual($0 as? SubjectDetectorError, .wrongShape)
        }
    }

    func testAnimalModelIsInTheBuild() {
        // The compiled model is in the app (a file lookup only: nothing is loaded).
        guard case .compiled(let url)? = SubjectDetectorSlot.animalModel.locate() else { return XCTFail("AnimalDetectorRFDETR.mlmodelc missing") }
        XCTAssertEqual(url.lastPathComponent, "AnimalDetectorRFDETR.mlmodelc")
        let center = SubjectDetectorCenter()
        XCTAssertEqual(center.availableModels, [.animalModel])
        XCTAssertTrue(center.isChoiceAvailable(.animalModel))
    }

    func testAnimalModelInputIsANormalisedTensorAndBoxesComeBack() throws {
        // 1000 × 500 photo, a box at centre (0.5, 0.25), 0.2 × 0.1 of the input -> the same fractions of the photo.
        var logits: [Float] = Array(repeating: -8, count: 300 * 7)
        logits[0] = 2  // bird, sigmoid 0.88
        var boxes: [Float] = Array(repeating: 0.5, count: 300 * 4)
        boxes[0] = 0.5; boxes[1] = 0.25; boxes[2] = 0.2; boxes[3] = 0.1
        let runner = FakeRunner(outputs: ["boxes": DetectorTensor(shape: [1, 300, 4], values: boxes),
                                          "logits": DetectorTensor(shape: [1, 300, 7], values: logits)])
        let detector = CoreMLSubjectDetector(slot: .animalModel, adapter: AnimalModelAdapter(),
                                             locate: { [someLocation] in someLocation }, loader: { _, _ in runner })
        let found = try run { try detector.detect(CullTestSupport.cgImage(width: 1000, height: 500)) }
        XCTAssertEqual(runner.calls, 1, "full frame only")
        XCTAssertEqual(runner.inputNames, ["image"])
        let tensor = try XCTUnwrap(runner.tensors.first)
        XCTAssertEqual(tensor.shape, [1, 3, 512, 512])
        XCTAssertEqual(tensor.dataType, .float32)
        XCTAssertEqual(found.count, 1)
        XCTAssertEqual(found[0].label, "bird")
        XCTAssertEqual(found[0].box.x, 0.4, accuracy: 1e-6)
        XCTAssertEqual(found[0].box.y, 0.2, accuracy: 1e-6)
        XCTAssertEqual(found[0].box.width, 0.2, accuracy: 1e-6)
        XCTAssertEqual(found[0].box.height, 0.1, accuracy: 1e-6)
    }

    func testNormalisedTensorValues() throws {
        // A solid colour (R 255, G 128, B 0) rendered and normalised with ImageNet's mean and std, RGB planes.
        let context = CGContext(data: nil, width: 40, height: 20, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(red: 1, green: 128.0 / 255, blue: 0, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 40, height: 20))
        let geometry = DetectorGeometry.stretch(side: 8, imageWidth: 40, imageHeight: 20)
        let pixels = try XCTUnwrap(DetectorInputRenderer.render(context.makeImage()!, geometry: geometry, padGrey: 0))
        guard case .normalisedTensor(let mean, let std) = DetectorInputEncoding.imageNet else { return XCTFail() }
        let tensor = try XCTUnwrap(DetectorInputRenderer.normalisedTensor(pixels, mean: mean, std: std))
        XCTAssertEqual(tensor.shape, [1, 3, 8, 8])
        let values = DetectorTensor(tensor).values
        let expected: [Float] = [(1 - 0.485) / 0.229, (128.0 / 255 - 0.456) / 0.224, (0 - 0.406) / 0.225]
        for channel in 0..<3 {
            for index in [0, 7, 63] {  // corners and the far end: the stretch fills every input pixel
                XCTAssertEqual(values[channel * 64 + index], expected[channel], accuracy: 0.02, "channel \(channel)")
            }
        }
        XCTAssertNil(DetectorInputRenderer.normalisedTensor(pixels, mean: [0.5], std: [0.5]), "three channels needed")
        XCTAssertNotNil(DetectorInputRenderer.featureValue(pixels, encoding: .image)?.imageBufferValue)
    }

    func testBundledModelMatchesTheAdapter() throws {
        // The one test that loads the real model (once): its input and outputs are what AnimalModelAdapter reads.
        guard let location = SubjectDetectorSlot.animalModel.locate() else { return XCTFail("model missing") }
        let runner = try CoreMLSubjectDetector.loadRunner(location, slot: .animalModel)
        let detector = CoreMLSubjectDetector(slot: .animalModel, adapter: AnimalModelAdapter(), locate: { location },
                                             loader: { _, _ in runner })
        let found = try run { try detector.detect(CullTestSupport.cgImage(width: 300, height: 200)) }
        XCTAssertTrue(found.allSatisfy { $0.score >= AnimalModelAdapter.minimumScore && $0.box.area > 0 })
        guard let coreML = runner as? CoreMLDetectorRunner else { return XCTFail("not a Core ML runner") }
        let description = coreML.model.modelDescription
        let input = try XCTUnwrap(description.inputDescriptionsByName["image"]?.multiArrayConstraint)
        XCTAssertEqual(input.shape, [1, 3, 512, 512])
        XCTAssertEqual(description.outputDescriptionsByName["boxes"]?.multiArrayConstraint?.shape, [1, 300, 4])
        XCTAssertEqual(description.outputDescriptionsByName["logits"]?.multiArrayConstraint?.shape, [1, 300, 7])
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
        let folder = SubjectDetectorModelStore.folder(slot: .animalModel, packID: String(repeating: "a", count: 64), os: "Version 27.2 (Build X)", base: base)
        XCTAssertEqual(folder.path, "/tmp/base/SubjectDetector/animalModel/\(String(repeating: "a", count: 24))-Version-27-2--Build-X-")
    }
}

// MARK: - Selection, fallback, cache key, setting

private struct FakeDetector: SubjectDetecting {
    var choice: SubjectDetectorChoice
    var result: Result<[SubjectDetection], SubjectDetectorError>
    var prepared: UnloadCounter? = nil
    var prepareError: SubjectDetectorError? = nil
    func detect(_ image: CGImage) throws -> [SubjectDetection] { try result.get() }
    func prepare() throws {
        prepared?.add()
        if let prepareError { throw prepareError }
    }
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
                                        source: .animalModel, label: "bird")

    private func makeCenter(_ detectors: [SubjectDetectorChoice: any SubjectDetecting], available: Set<SubjectDetectorChoice>,
                        memory: Double? = nil, species: Bool = false, unloads: UnloadCounter = UnloadCounter()) -> SubjectDetectorCenter {
        SubjectDetectorCenter(defaults: defaults, detectors: detectors, isAvailable: { available.contains($0) },
                              unload: { _ in unloads.add() }, availableMemoryMB: { memory }, speciesLoaded: { species })
    }

    func testDefaultIsTheAnimalModelExceptInUnitTests() {
        XCTAssertEqual(SubjectDetectorSetting.defaultChoice(runningUnitTests: false), .animalModel, "the app's default")
        XCTAssertEqual(SubjectDetectorSetting.defaultChoice(runningUnitTests: true), .builtIn, "the suite never loads the model by itself")
        XCTAssertEqual(SubjectDetectorSetting.defaultChoice, .builtIn)
        XCTAssertEqual(SubjectDetectorSetting.stored(defaults, default: .animalModel), .animalModel, "nothing stored: the default")
        SubjectDetectorSetting.store(.builtIn, defaults)
        XCTAssertEqual(SubjectDetectorSetting.stored(defaults, default: .animalModel), .builtIn, "the person's choice wins")
        XCTAssertEqual(SubjectDetectorSection.order, [.animalModel, .builtIn])
    }

    func testSettingPersists() {
        XCTAssertEqual(SubjectDetectorSetting.stored(defaults), .builtIn)
        SubjectDetectorSetting.store(.animalModel, defaults)
        XCTAssertEqual(SubjectDetectorSetting.stored(defaults), .animalModel)
        XCTAssertEqual(UserDefaults(suiteName: suite)?.string(forKey: SubjectDetectorSetting.key), "animalModel")
        defaults.set("somethingElse", forKey: SubjectDetectorSetting.key)
        XCTAssertEqual(SubjectDetectorSetting.stored(defaults), .builtIn, "an unknown value reads as the default (Built-in in tests)")
    }

    func testBuiltInNeverAsksAModel() {
        let detector = FakeDetector(choice: .animalModel, result: .success([bird]))
        let center = makeCenter([.animalModel: detector], available: [.animalModel])
        XCTAssertNil(center.modelDetections(in: CullTestSupport.cgImage()))
        XCTAssertEqual(center.effectiveChoice, .builtIn)
    }

    func testChosenModelAnswers() {
        SubjectDetectorSetting.store(.animalModel, defaults)
        let center = makeCenter([.animalModel: FakeDetector(choice: .animalModel, result: .success([bird]))], available: [.animalModel])
        center.beginPass()
        XCTAssertEqual(center.modelDetections(in: CullTestSupport.cgImage()), ModelDetections(choice: .animalModel, detections: [bird]))
        XCTAssertEqual(center.effectiveChoice, .animalModel)
        XCTAssertNil(center.endPass(), "no fallback, nothing to say")
        XCTAssertNil(center.lastRunNotice)
    }

    func testUnavailableChoiceFallsBackAndSaysSoOnce() {
        SubjectDetectorSetting.store(.animalModel, defaults)
        let center = makeCenter([:], available: [])
        center.beginPass()
        XCTAssertNil(center.modelDetections(in: CullTestSupport.cgImage()))
        XCTAssertNil(center.modelDetections(in: CullTestSupport.cgImage()))
        XCTAssertEqual(center.effectiveChoice, .builtIn)
        XCTAssertEqual(center.currentFallback, .notInBuild)
        XCTAssertEqual(center.endPass(), "The animal model is not in this build, so Built-in was used.")
        XCTAssertNotNil(center.lastRunNotice)
    }

    func testLoadFailureFallsBackForTheRunThenTriesAgain() {
        SubjectDetectorSetting.store(.animalModel, defaults)
        let unloads = UnloadCounter()
        let center = makeCenter([.animalModel: FakeDetector(choice: .animalModel, result: .failure(.couldNotLoad))],
                            available: [.animalModel], unloads: unloads)
        center.beginPass()
        XCTAssertNil(center.modelDetections(in: CullTestSupport.cgImage()))
        XCTAssertEqual(center.currentFallback, .couldNotLoad)
        XCTAssertGreaterThan(unloads.count, 0)
        XCTAssertEqual(center.endPass(), "The animal model couldn't be loaded, so Built-in was used for this run.")
        // A new run forgets the fallback and tries the model once more.
        center.beginPass()
        XCTAssertNil(center.currentFallback)
        _ = center.modelDetections(in: CullTestSupport.cgImage())
        XCTAssertEqual(center.currentFallback, .couldNotLoad)
        XCTAssertNotNil(center.endPass())
    }

    func testFallbackLineOnlyOnceWithOverlappingPasses() {
        SubjectDetectorSetting.store(.animalModel, defaults)
        let center = makeCenter([.animalModel: FakeDetector(choice: .animalModel, result: .failure(.couldNotLoad))], available: [.animalModel])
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

        SubjectDetectorSetting.store(.animalModel, defaults)
        let center = makeCenter([.animalModel: FakeDetector(choice: .animalModel, result: .success([bird]))], available: [.animalModel],
                            memory: 1500, species: true)
        center.beginPass()
        XCTAssertNil(center.modelDetections(in: CullTestSupport.cgImage()))
        XCTAssertEqual(center.endPass(), "Not enough free memory for the animal model, so Built-in was used for this run.")
    }

    func testRepeatedPredictionFailuresFallBack() {
        SubjectDetectorSetting.store(.animalModel, defaults)
        let center = makeCenter([.animalModel: FakeDetector(choice: .animalModel, result: .failure(.predictionFailed))], available: [.animalModel])
        center.beginPass()
        for _ in 0..<(SubjectDetectorCenter.failuresBeforeFallback - 1) {
            XCTAssertNil(center.modelDetections(in: CullTestSupport.cgImage()))
            XCTAssertNil(center.currentFallback, "one bad frame is not a fallback")
        }
        XCTAssertNil(center.modelDetections(in: CullTestSupport.cgImage()))
        XCTAssertEqual(center.currentFallback, .keptFailing)
        XCTAssertNotNil(center.endPass())
    }

    func testPassEndKeepsTheModelLoaded() {
        let unloads = UnloadCounter()
        let center = makeCenter([:], available: [], unloads: unloads)
        center.beginPass()
        center.beginPass()
        center.endPass()
        XCTAssertEqual(unloads.count, 0, "another run is still going")
        center.endPass()
        XCTAssertEqual(unloads.count, 0, "kept for the next run: loading it again each run was churn")
    }

    func testWarmUpLoadsOnlyTheChosenModel() {
        let prepared = UnloadCounter()
        let detector = FakeDetector(choice: .animalModel, result: .success([bird]), prepared: prepared)
        let center = makeCenter([.animalModel: detector], available: [.animalModel])
        center.warmUp()
        XCTAssertEqual(prepared.count, 0, "Built-in chosen: no model is touched")
        SubjectDetectorSetting.store(.animalModel, defaults)
        center.beginPass()
        center.warmUp()
        XCTAssertEqual(prepared.count, 1)
        XCTAssertNil(center.currentFallback)
        XCTAssertNil(center.endPass())
    }

    func testWarmUpThatCannotLoadFallsBackForTheRun() {
        SubjectDetectorSetting.store(.animalModel, defaults)
        let detector = FakeDetector(choice: .animalModel, result: .success([bird]), prepareError: .couldNotLoad)
        let center = makeCenter([.animalModel: detector], available: [.animalModel])
        center.beginPass()
        center.warmUp()
        XCTAssertEqual(center.currentFallback, .couldNotLoad)
        XCTAssertNil(center.modelDetections(in: CullTestSupport.cgImage()), "the rest of the run uses Built-in")
        XCTAssertEqual(center.endPass(), "The animal model couldn't be loaded, so Built-in was used for this run.")
    }

    func testMissingModelFileFallsBackToBuiltIn() throws {
        // The real detector type with no file: unavailable, so Built-in is used and the analysis is as before.
        SubjectDetectorSetting.store(.animalModel, defaults)
        let missing = CoreMLSubjectDetector(slot: .animalModel, adapter: AnimalModelAdapter(), locate: { nil },
                                            loader: { _, _ in XCTFail("never loads"); throw SubjectDetectorError.couldNotLoad })
        let center = SubjectDetectorCenter(defaults: defaults, detectors: [.animalModel: missing],
                                           isAvailable: { $0 == .animalModel && missing.isAvailable },
                                           availableMemoryMB: { nil }, speciesLoaded: { false })
        XCTAssertEqual(center.availableModels, [])
        XCTAssertEqual(center.effectiveChoice, .builtIn)
        center.beginPass()
        center.warmUp()
        XCTAssertEqual(center.currentFallback, .notInBuild)
        var analyzer = VisionFrameAnalyzer()
        analyzer.runModels = false
        analyzer.subjectDetection = center
        let analysis = try analyzer.analyze(CullLoadedImage(image: CullTestSupport.cgImage(width: 64, height: 48)), config: CullConfig())
        XCTAssertNotEqual(analysis.subjectMethod, .detector)
        XCTAssertNil(analysis.subjectDetector, "a Built-in result")
        XCTAssertEqual(center.endPass(), "The animal model is not in this build, so Built-in was used.")
    }

    func testEffectiveChoice() {
        XCTAssertEqual(SubjectDetectorSetting.effective(stored: .builtIn, available: []), .builtIn)
        XCTAssertEqual(SubjectDetectorSetting.effective(stored: .animalModel, available: []), .builtIn)
        XCTAssertEqual(SubjectDetectorSetting.effective(stored: .animalModel, available: [.animalModel]), .animalModel)
    }

    func testTuningNote() {
        XCTAssertNil(SubjectDetectorTuning.note(stored: "builtIn", isAvailable: { _ in false }))
        XCTAssertNil(SubjectDetectorTuning.note(stored: "animalModel", isAvailable: { _ in true }))
        XCTAssertEqual(SubjectDetectorTuning.note(stored: "animalModel", isAvailable: { $0 == .builtIn }),
                       "Animal model is not in this build, so Built-in is used.")
    }

    // MARK: Cache key

    func testCacheKeyChangesWithTheDetector() {
        XCTAssertEqual(CullAnalysisKey.scoped("P2|abc", detector: .builtIn), "P2|abc", "Built-in keeps every saved result")
        XCTAssertEqual(CullAnalysisKey.scoped("P2|abc", detector: .animalModel), "P2|abc|D=animalModel")

        SubjectDetectorSetting.store(.animalModel, defaults)
        XCTAssertEqual(makeCenter([:], available: [.animalModel]).cacheKey("k"), "k|D=animalModel")
        XCTAssertEqual(makeCenter([:], available: []).cacheKey("k"), "k", "an unavailable choice keys as Built-in")
    }

    func testItemKeysFollowTheDetector() {
        let id = CullContentID.photosAsset("asset-1")
        let builtIn = CullItem(id: id, analysisKey: "P2|asset-1", name: "a", captureDate: nil,
                               legacyAnalysisKeys: ["P|asset-1|-"], detectorForCacheKey: .builtIn)
        XCTAssertEqual(builtIn.analysisKey, "P2|asset-1")
        XCTAssertEqual(builtIn.legacyAnalysisKeys, ["P|asset-1|-"])
        let model = CullItem(id: id, analysisKey: "P2|asset-1", name: "a", captureDate: nil,
                             legacyAnalysisKeys: ["P|asset-1|-"], detectorForCacheKey: .animalModel)
        XCTAssertEqual(model.analysisKey, "P2|asset-1|D=animalModel")
        XCTAssertEqual(model.legacyAnalysisKeys, [], "older key formats hold Built-in results only")
        let file = CullItem(id: CullContentID(rawValue: "card/IMG_1.JPG"), name: "IMG_1", captureDate: nil, detectorForCacheKey: .animalModel)
        XCTAssertEqual(file.analysisKey, "card/IMG_1.JPG|D=animalModel")
    }

    func testOnlyResultsTheModelMadeAreSavedUnderItsKey() {
        var builtIn = FrameAnalysis()
        XCTAssertTrue(CullAnalysisKey.keeps(builtIn, forKey: "P2|a"))
        XCTAssertFalse(CullAnalysisKey.keeps(builtIn, forKey: "P2|a|D=animalModel"), "a fallback result is not saved under the model's key")
        builtIn.subjectDetector = .animalModel
        XCTAssertTrue(CullAnalysisKey.keeps(builtIn, forKey: "P2|a|D=animalModel"))
        XCTAssertFalse(CullAnalysisKey.keeps(builtIn, forKey: "P2|a|D=someOtherModel"))
    }

    func testCacheHoldsEachDetectorsResultApart() {
        let directory = CullTestSupport.temporaryDirectory()
        let cache = CullAnalysisCache(directory: directory)
        var builtIn = FrameAnalysis()
        builtIn.subjectMethod = .saliency
        var model = FrameAnalysis()
        model.subjectMethod = .detector
        model.subjectDetector = .animalModel
        cache.store(builtIn, forKey: CullAnalysisKey.scoped("P2|a", detector: .builtIn))
        cache.store(model, forKey: CullAnalysisKey.scoped("P2|a", detector: .animalModel))
        XCTAssertEqual(cache.analysis(forKey: "P2|a")?.subjectMethod, .saliency)
        XCTAssertEqual(cache.analysis(forKey: "P2|a|D=animalModel")?.subjectMethod, .detector)
        XCTAssertNil(cache.analysis(forKey: "P2|b|D=animalModel"), "another photo is not answered by this one")
        try? FileManager.default.removeItem(at: directory)
    }

    // MARK: Saved results when the default changed

    private func modelItem(_ name: String, reuses: Bool) -> CullItem {
        CullItem(id: CullContentID(rawValue: "card/\(name).JPG"), name: name, captureDate: nil,
                 detectorForCacheKey: .animalModel, reusesBuiltInResults: reuses)
    }

    func testItemKnowsWhereItsBuiltInResultIs() {
        let id = CullContentID.photosAsset("asset-1")
        let model = CullItem(id: id, analysisKey: "P2|asset-1", name: "a", captureDate: nil, legacyAnalysisKeys: ["P|asset-1|-"],
                             detectorForCacheKey: .animalModel, reusesBuiltInResults: true)
        XCTAssertEqual(model.builtInAnalysisKeys, ["P2|asset-1", "P|asset-1|-"])
        XCTAssertTrue(model.reusesBuiltInResults)
        let builtIn = CullItem(id: id, analysisKey: "P2|asset-1", name: "a", captureDate: nil, detectorForCacheKey: .builtIn,
                               reusesBuiltInResults: true)
        XCTAssertEqual(builtIn.builtInAnalysisKeys, [])
        XCTAssertFalse(builtIn.reusesBuiltInResults)
    }

    func testDefaultModelReusesSavedBuiltInResults() {
        // A cull analysed with Built-in, opened after the default became the model: shown as it was, not analysed again.
        let directory = CullTestSupport.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let cache = CullAnalysisCache(directory: directory)
        var builtIn = FrameAnalysis()
        builtIn.subjectMethod = .saliency
        cache.store(builtIn, forKey: "card/A.JPG")
        let item = modelItem("A", reuses: true)
        XCTAssertEqual(item.analysisKey, "card/A.JPG|D=animalModel")
        let opened = CullPipeline.partitionAll([item], cache: cache)
        XCTAssertEqual(opened.cached.first?.1.subjectMethod, .saliency, "the saved cull stays usable")
        XCTAssertTrue(opened.remaining.isEmpty, "nothing analysed again on open")
        // The overnight run does not reuse it: it gives the photo the model's result, Built-in shown meanwhile.
        let night = CullPipeline.partitionAll([item], cache: cache, reuseBuiltIn: false)
        XCTAssertEqual(night.remaining.map(\.id), [item.id])
        XCTAssertEqual(night.stale.first?.1.subjectMethod, .saliency)
        // Once the model has analysed it, its result is used.
        var model = FrameAnalysis()
        model.subjectMethod = .detector
        model.subjectDetector = .animalModel
        cache.store(model, forKey: item.analysisKey)
        XCTAssertEqual(CullPipeline.partitionAll([item], cache: cache).cached.first?.1.subjectMethod, .detector)
        XCTAssertEqual(cache.analysis(forKey: "card/A.JPG")?.subjectMethod, .saliency, "the Built-in result is kept for switching back")
    }

    func testChosenModelAnalysesAgainShowingBuiltInMeanwhile() {
        let directory = CullTestSupport.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let cache = CullAnalysisCache(directory: directory)
        var builtIn = FrameAnalysis()
        builtIn.subjectMethod = .saliency
        cache.store(builtIn, forKey: "card/B.JPG")
        let partition = CullPipeline.partitionAll([modelItem("B", reuses: false)], cache: cache)
        XCTAssertTrue(partition.cached.isEmpty)
        XCTAssertEqual(partition.remaining.count, 1, "the person chose the model: analysed again")
        XCTAssertEqual(partition.stale.first?.1.subjectMethod, .saliency, "the Built-in result is shown meanwhile")
    }

    func testResultsAreSavedUnderTheDetectorThatMadeThem() {
        XCTAssertEqual(CullAnalysisKey.storageKey(for: FrameAnalysis(), requested: "k|D=animalModel"), "k",
                       "a Built-in result (reused, or after a fallback) goes to Built-in's key")
        var model = FrameAnalysis()
        model.subjectDetector = .animalModel
        XCTAssertEqual(CullAnalysisKey.storageKey(for: model, requested: "k|D=animalModel"), "k|D=animalModel")
        XCTAssertEqual(CullAnalysisKey.storageKey(for: model, requested: "k"), "k", "Built-in keys are never redirected")
        // Through the cache: species added to a reused Built-in result stay with Built-in; the model's key stays empty.
        let directory = CullTestSupport.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let cache = CullAnalysisCache(directory: directory)
        var reused = FrameAnalysis()
        reused.subjectMethod = .saliency
        cache.store(reused, forKey: "card/C.JPG|D=animalModel")
        XCTAssertNil(cache.analysis(forKey: "card/C.JPG|D=animalModel"))
        XCTAssertEqual(cache.analysis(forKey: "card/C.JPG")?.subjectMethod, .saliency)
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
    var warmUps: UnloadCounter? = nil
    func modelDetections(in image: CGImage) -> ModelDetections? { answer }
    func warmUp() { warmUps?.add() }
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
        let bird = SubjectDetection(box: box, kind: .animal, score: 0.85, source: .animalModel, label: "bird")
        var analyzer = VisionFrameAnalyzer()
        analyzer.runModels = false
        analyzer.subjectDetection = FixedProvider(answer: ModelDetections(choice: .animalModel, detections: [bird]))
        let analysis = try analyzer.analyze(CullLoadedImage(image: image()), config: CullConfig())
        XCTAssertEqual(analysis.subjectMethod, .detector)
        XCTAssertEqual(analysis.subjectBox, box)
        XCTAssertEqual(analysis.subjectDetector, .animalModel)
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

    func testWarmUpPreparesTheInjectedDetector() {
        let warmUps = UnloadCounter()
        var analyzer = VisionFrameAnalyzer()
        analyzer.runModels = false
        analyzer.subjectDetection = FixedProvider(answer: nil, warmUps: warmUps)
        analyzer.warmUp()
        XCTAssertEqual(warmUps.count, 1, "a stub stands in for the model: nothing real is loaded")
        analyzer.subjectDetection = nil
        analyzer.warmUp()
        XCTAssertEqual(warmUps.count, 1)
    }

    func testModelThatFoundNothingFallsBackToTheUsualChoiceButIsRecorded() throws {
        var analyzer = VisionFrameAnalyzer()
        analyzer.runModels = false
        analyzer.subjectDetection = FixedProvider(answer: ModelDetections(choice: .animalModel, detections: []))
        let analysis = try analyzer.analyze(CullLoadedImage(image: image()), config: CullConfig())
        XCTAssertNotEqual(analysis.subjectMethod, .detector)
        XCTAssertEqual(analysis.subjectDetector, .animalModel, "the model ran: its (empty) answer is saved under its key")
    }
}
