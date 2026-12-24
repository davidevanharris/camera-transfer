import Foundation

// Turning a detector model's output tensors into `SubjectDetection`s. Pure and unit-tested with synthetic
// tensors (SubjectDetectorDecodingTests). One adapter per output format:
// - `InHouseDetectorAdapter`: the in-house export (ml/animal-model/scripts/export_coreml.py, `detector`).
// - `PretrainedStartAdapter`: the pretrained-start model; its decoding is filled in when its export is known.
// Both can use `BoxesScoresDecoder`, the generic "boxes tensor + scores tensor, then NMS" decoder.

/// One output tensor as plain floats, row-major, with its shape (leading 1s allowed: [1, N, 4] or [N, 4]).
struct DetectorTensor: Equatable, Sendable {
    var shape: [Int]
    var values: [Float]

    init(shape: [Int], values: [Float]) {
        self.shape = shape
        self.values = values
    }

    /// Size of the last dimension (4 for boxes, the class count for scores); 0 when empty.
    var lastDimension: Int { shape.last ?? 0 }

    /// Rows: everything before the last dimension multiplied out.
    var rows: Int {
        let last = lastDimension
        return last > 0 ? values.count / last : 0
    }

    var isConsistent: Bool {
        !shape.isEmpty && shape.allSatisfy { $0 >= 0 } && shape.reduce(1, *) == values.count
    }
}

/// How the model's input was made from the image, to map boxes back. The model sees `side` × `side` pixels;
/// an image pixel (x, y) is at (x × scaleX, y × scaleY) in the input (letterbox: one scale, image at the top
/// left, the rest filled; stretch: a scale per axis).
struct DetectorGeometry: Equatable, Sendable {
    var side: Int
    var imageWidth: Int
    var imageHeight: Int
    var scaleX: Double
    var scaleY: Double

    /// Letterboxed at the top left, as the in-house training does (`letterbox` in det_data.py).
    static func letterbox(side: Int, imageWidth: Int, imageHeight: Int) -> DetectorGeometry {
        let scale = Double(side) / Double(max(1, max(imageWidth, imageHeight)))
        return DetectorGeometry(side: side, imageWidth: imageWidth, imageHeight: imageHeight, scaleX: scale, scaleY: scale)
    }

    static func stretch(side: Int, imageWidth: Int, imageHeight: Int) -> DetectorGeometry {
        DetectorGeometry(side: side, imageWidth: imageWidth, imageHeight: imageHeight,
                         scaleX: Double(side) / Double(max(1, imageWidth)), scaleY: Double(side) / Double(max(1, imageHeight)))
    }

    /// Size in input pixels of the scaled image (the rest of a letterboxed input is padding).
    var scaledWidth: Int { Int((Double(imageWidth) * scaleX).rounded()) }
    var scaledHeight: Int { Int((Double(imageHeight) * scaleY).rounded()) }

    /// A box in input pixels (x0, y0, x1, y1) as a normalised image box, clipped to the image; nil when nothing
    /// of it is inside the image.
    func normalised(x0: Double, y0: Double, x1: Double, y1: Double) -> NormRect? {
        guard imageWidth > 0, imageHeight > 0, scaleX > 0, scaleY > 0 else { return nil }
        let left = max(0, min(1, x0 / scaleX / Double(imageWidth)))
        let right = max(0, min(1, x1 / scaleX / Double(imageWidth)))
        let top = max(0, min(1, y0 / scaleY / Double(imageHeight)))
        let bottom = max(0, min(1, y1 / scaleY / Double(imageHeight)))
        guard right > left, bottom > top else { return nil }
        return NormRect(x: left, y: top, width: right - left, height: bottom - top)
    }
}

/// How the image is fitted into the model's square input.
enum DetectorResize: String, Sendable {
    /// Scaled to fit, placed at the top left, the rest filled with `padGrey`.
    case letterboxTopLeft
    /// Scaled to fill, each axis on its own (aspect ratio not kept).
    case stretch
}

/// Reads one output format. `isFinished` false keeps its slot unavailable ("Not in this build").
protocol DetectorOutputAdapter: Sendable {
    var isFinished: Bool { get }
    /// Name of the model's image input.
    var imageInput: String { get }
    /// Side of the model's square input, in pixels.
    var inputSide: Int { get }
    var resize: DetectorResize { get }
    /// Fill of the letterbox padding, 0...255 (all three channels).
    var padGrey: UInt8 { get }
    /// Also run four overlapping 60 % tiles and merge them with the full frame (small, distant subjects).
    var usesTiles: Bool { get }
    /// Output names the model must have.
    var requiredOutputs: [String] { get }
    func decode(_ outputs: [String: DetectorTensor], geometry: DetectorGeometry, source: SubjectDetectorChoice) -> [SubjectDetection]
}

// MARK: - Generic decoder

/// The generic "boxes tensor + scores tensor, then non-maximum suppression" decoder.
struct BoxesScoresDecoder: Equatable, Sendable {
    enum BoxFormat: String, Sendable {
        /// x0, y0, x1, y1.
        case corners
        /// centre x, centre y, width, height.
        case centreSize
    }

    enum Units: String, Sendable {
        /// Pixels of the model input.
        case inputPixels
        /// 0...1 of the model input.
        case normalisedInput
    }

    enum Activation: String, Sendable {
        /// Scores are already probabilities.
        case none
        /// Scores are logits: a sigmoid per class.
        case sigmoid
    }

    var boxFormat: BoxFormat
    var units: Units
    var activation: Activation
    /// What each score column means: `.animal`, `.person`, or nil to ignore the column. Columns past the end
    /// are ignored.
    var classKinds: [SubjectKind?]
    /// Optional class names, by column (for `SubjectDetection.label`).
    var classNames: [String] = []
    var minimumScore: Double
    /// Boxes of the same kind overlapping more than this (IoU) are merged into the surer one; nil: no NMS (models
    /// that answer each object once, such as DETR-style ones).
    var nmsIoU: Double?
    var maxDetections: Int

    /// Decodes `boxes` (rows × 4) and `scores` (rows × classes). Rows must agree; anything inconsistent gives [].
    func decode(boxes: DetectorTensor, scores: DetectorTensor, geometry: DetectorGeometry,
                source: SubjectDetectorChoice) -> [SubjectDetection] {
        guard boxes.isConsistent, scores.isConsistent, boxes.lastDimension == 4,
              scores.lastDimension > 0, boxes.rows == scores.rows, boxes.rows > 0 else { return [] }
        let classes = scores.lastDimension
        let side = Double(geometry.side)
        var found: [SubjectDetection] = []
        for row in 0..<boxes.rows {
            var bestScore = -Double.infinity
            var bestClass = -1
            for column in 0..<min(classes, classKinds.count) where classKinds[column] != nil {
                var value = Double(scores.values[row * classes + column])
                if activation == .sigmoid { value = 1 / (1 + exp(-value)) }
                if value > bestScore {
                    bestScore = value
                    bestClass = column
                }
            }
            guard bestClass >= 0, bestScore.isFinite, bestScore >= minimumScore, let kind = classKinds[bestClass] else { continue }
            var a = Double(boxes.values[row * 4]), b = Double(boxes.values[row * 4 + 1])
            var c = Double(boxes.values[row * 4 + 2]), d = Double(boxes.values[row * 4 + 3])
            guard a.isFinite, b.isFinite, c.isFinite, d.isFinite else { continue }
            if units == .normalisedInput {
                a *= side; b *= side; c *= side; d *= side
            }
            let (x0, y0, x1, y1): (Double, Double, Double, Double)
            switch boxFormat {
            case .corners: (x0, y0, x1, y1) = (a, b, c, d)
            case .centreSize: (x0, y0, x1, y1) = (a - c / 2, b - d / 2, a + c / 2, b + d / 2)
            }
            guard let box = geometry.normalised(x0: x0, y0: y0, x1: x1, y1: y1) else { continue }
            let label = bestClass < classNames.count ? classNames[bestClass] : nil
            found.append(SubjectDetection(box: box, kind: kind, score: bestScore, source: source, label: label))
        }
        let kept = nmsIoU.map { NonMaxSuppression.apply(found, iou: $0) } ?? found.sorted { $0.score > $1.score }
        return Array(kept.prefix(max(0, maxDetections)))
    }
}

enum NonMaxSuppression {
    /// Greedy NMS per kind: surest first; a box overlapping a kept box of the same kind by more than `iou` is
    /// dropped. Returns surest first.
    static func apply(_ detections: [SubjectDetection], iou: Double) -> [SubjectDetection] {
        let sorted = detections.sorted { $0.score != $1.score ? $0.score > $1.score : $0.box.area > $1.box.area }
        var kept: [SubjectDetection] = []
        for candidate in sorted where !kept.contains(where: { $0.kind == candidate.kind && intersectionOverUnion($0.box, candidate.box) > iou }) {
            kept.append(candidate)
        }
        return kept
    }

    static func intersectionOverUnion(_ a: NormRect, _ b: NormRect) -> Double {
        let w = min(a.x + a.width, b.x + b.width) - max(a.x, b.x)
        let h = min(a.y + a.height, b.y + b.height) - max(a.y, b.y)
        guard w > 0, h > 0 else { return 0 }
        let inter = w * h
        let union = a.width * a.height + b.width * b.height - inter
        return union > 0 ? inter / union : 0
    }
}

// MARK: - In-house

/// The in-house detector's export contract (ml/animal-model: scripts/export_coreml.py `detector`,
/// animalmodel/detector.py `DetectorExport`, MODEL_CARD.md):
/// - input `image`: 640 × 640 RGB image, 0...255 (the model divides by 255 itself), letterboxed at the top
///   left with grey 114 padding (det_data.py `letterbox`);
/// - output `boxes`: N × 4, x0 y0 x1 y1 in input pixels, one row per grid cell (strides 8, 16, 32: N = 8400
///   at 640);
/// - output `scores`: N × 6, objectness × class probability (already 0...1), classes in this order:
///   bird, mammal, reptile_amphibian, fish, insect_arachnid, person;
/// - no NMS inside the model: it is done here (IoU 0.6, as the evaluation script), keeping scores of at least
///   0.25 (its default `--conf`); small subjects: the full frame plus four overlapping 60 % tiles, merged.
struct InHouseDetectorAdapter: DetectorOutputAdapter {
    static let classNames = ["bird", "mammal", "reptile_amphibian", "fish", "insect_arachnid", "person"]

    var isFinished: Bool { true }
    var imageInput: String { "image" }
    var inputSide: Int { 640 }
    var resize: DetectorResize { .letterboxTopLeft }
    var padGrey: UInt8 { 114 }
    var usesTiles: Bool { true }
    var requiredOutputs: [String] { ["boxes", "scores"] }

    var decoder = BoxesScoresDecoder(boxFormat: .corners, units: .inputPixels, activation: .none,
                                     classKinds: [.animal, .animal, .animal, .animal, .animal, .person],
                                     classNames: InHouseDetectorAdapter.classNames,
                                     minimumScore: 0.25, nmsIoU: 0.6, maxDetections: 100)

    func decode(_ outputs: [String: DetectorTensor], geometry: DetectorGeometry, source: SubjectDetectorChoice) -> [SubjectDetection] {
        guard let boxes = outputs["boxes"], let scores = outputs["scores"] else { return [] }
        return decoder.decode(boxes: boxes, scores: scores, geometry: geometry, source: source)
    }
}

// MARK: - Pretrained start

/// The pretrained-start detector's output format: NOT KNOWN YET (another helper is preparing the model).
/// Until `isFinished` is true the slot stays unavailable even when a model file is bundled, so an unknown
/// format is never guessed at.
///
/// To finish it when the export is known: set the input side and resize, list the outputs, and decode. For a
/// DETR-style model (one answer per query, no NMS) that is usually `BoxesScoresDecoder(boxFormat: .centreSize,
/// units: .normalisedInput, activation: .sigmoid, classKinds: <its class list mapped to .animal / .person / nil>,
/// minimumScore: <from its evaluation>, nmsIoU: nil, maxDetections: 100)` on its box and logit outputs. Add a
/// test with a synthetic tensor in that layout (see SubjectDetectorDecodingTests) before setting `isFinished`.
struct PretrainedStartAdapter: DetectorOutputAdapter {
    var isFinished: Bool { false }
    var imageInput: String { "image" }
    var inputSide: Int { 640 }
    var resize: DetectorResize { .stretch }
    var padGrey: UInt8 { 114 }
    var usesTiles: Bool { false }
    var requiredOutputs: [String] { [] }

    func decode(_ outputs: [String: DetectorTensor], geometry: DetectorGeometry, source: SubjectDetectorChoice) -> [SubjectDetection] {
        []
    }
}

// MARK: - Tiles

enum DetectorTiles {
    /// The full frame plus four overlapping tiles of 60 % of each side at the corners (normalised regions), as
    /// the in-house evaluation (`detect_tiled` in eval_detector.py).
    static let regions: [NormRect] = {
        let s = 0.6
        return [NormRect(x: 0, y: 0, width: 1, height: 1)]
            + [(0.0, 0.0), (0.0, 1 - s), (1 - s, 0.0), (1 - s, 1 - s)].map { NormRect(x: $0.0, y: $0.1, width: s, height: s) }
    }()

    /// A box found inside `tile` (normalised to the tile) in whole-image coordinates.
    static func toImage(_ box: NormRect, tile: NormRect) -> NormRect {
        NormRect(x: tile.x + box.x * tile.width, y: tile.y + box.y * tile.height,
                 width: box.width * tile.width, height: box.height * tile.height)
    }

    /// Detections of every tile (already in image coordinates) merged: NMS at `iou`, at most `max`.
    static func merge(_ perTile: [[SubjectDetection]], iou: Double = 0.6, max: Int = 100) -> [SubjectDetection] {
        Array(NonMaxSuppression.apply(perTile.flatMap { $0 }, iou: iou).prefix(max))
    }
}
