import Foundation
import CoreGraphics

// Burst culling: shared value types and the input protocol (`CullSource`). Everything here is pure
// Foundation so the engine can be unit-tested without files, Vision or PhotoKit.

/// Identity of a photo for culling, used for decisions and (for files) the analysis cache.
/// Files: filename + capture date + byte size, so the same shot is recognised on the card, in the app's
/// Library or after a copy. Photos: the asset's local identifier.
struct CullContentID: Hashable, Codable, Sendable, Comparable, CustomStringConvertible {
    let rawValue: String

    init(rawValue: String) {
        self.rawValue = rawValue
    }

    /// `captureDate` as read by `CullMetadataReader` (millisecond precision is kept). Without a
    /// capture date, name and size alone would let a decision made on one card apply to a different
    /// file on another, so the modification time is part of the key then (finding 17).
    static func file(filename: String, captureDate: Date?, size: Int64, modified: Date? = nil) -> CullContentID {
        let name = (filename as NSString).lastPathComponent.uppercased()
        if let captureDate {
            return CullContentID(rawValue: "F|\(name)|\(Int64((captureDate.timeIntervalSince1970 * 1000).rounded()))|\(size)")
        }
        let suffix = modified.map { "|m\(Int64($0.timeIntervalSince1970.rounded(.down)))" } ?? ""
        return CullContentID(rawValue: "F|\(name)|-|\(size)" + suffix)
    }

    static func photosAsset(_ localIdentifier: String) -> CullContentID {
        CullContentID(rawValue: "P|\(localIdentifier)")
    }

    var isPhotosAsset: Bool { rawValue.hasPrefix("P|") }

    var description: String { rawValue }

    static func < (lhs: CullContentID, rhs: CullContentID) -> Bool {
        lhs.rawValue < rhs.rawValue
    }
}

/// Role of a file inside a shot.
enum CullFileRole: String, Codable, Sendable {
    case jpeg   // JPEG / HEIF: the camera's rendering, preferred for analysis and display
    case raw
}

/// One file of a shot on a card, in a folder or in the app's Library.
struct CullFileRef: Hashable, Sendable {
    let url: URL
    /// Path below the source root ("DCIM/100OMSYS/P1010001.JPG"); the file name for Library files.
    let relativePath: String
    let role: CullFileRole
    let size: Int64
    let modified: Date
    let id: CullContentID

    var filename: String { url.lastPathComponent }
}

/// One shot to cull. A RAW+JPEG pair (incl. OM System ORF+ORI) is one item; a Photos asset is one item.
struct CullItem: Identifiable, Hashable, Sendable {
    /// Decision key (the primary file's identity, or the Photos asset).
    let id: CullContentID
    /// Analysis cache key: the identity for files; for Photos see `CullAnalysisKey.photos`.
    let analysisKey: String
    /// Older formats of the key, looked up when `analysisKey` finds nothing (a hit is stored under `analysisKey`).
    let legacyAnalysisKeys: [String]
    /// With a model detector: where this photo's Built-in result is saved (the key without "|D=…" and the older
    /// formats). Empty for Built-in. See `CullPipeline.partitionAll`.
    let builtInAnalysisKeys: [String]
    /// With a model detector that is only the default (the person never chose it): a saved Built-in result is used
    /// as it is when the model has none, so saved culls stay usable after the default changed; the model's result
    /// comes from the next overnight run (which does not reuse) or a fresh photo. False when the person chose
    /// the model: then the photo is analysed again on open, the Built-in result shown meanwhile.
    let reusesBuiltInResults: Bool
    /// Display name ("P1010001" for a RAW+JPEG pair).
    let name: String
    /// Files, primary (analysed and shown) first. Empty for Photos assets.
    let files: [CullFileRef]
    /// Photos local identifier, for Photos assets.
    let assetIdentifier: String?
    /// Capture time (camera clock; UTC when the file records its offset).
    let captureDate: Date?
    /// Whether `captureDate` has sub-second precision.
    let hasSubsecond: Bool
    /// Frames are grouped into bursts per camera.
    let cameraKey: String
    /// Frame counter from the file name (last up to 4 digits), for continuity checks.
    let frameNumber: Int?
    let totalSize: Int64
    /// Photos: further assets of the same shot (a RAW and a JPEG imported as two separate assets).
    let pairedAssetIdentifiers: [String]
    /// Photos: the shot has a RAW and a JPEG (one asset with both, or two paired assets).
    let photosHasRAWAndJPEG: Bool
    /// Exposure, focus distance and size from EXIF (files only), for focus-stack detection.
    let shot: CullShotInfo?
    /// Camera as shown to the user and used by the camera filter ("OM-3", "Sony ILCE-7CR"); nil when unknown.
    let cameraName: String?
    /// Photos assets: file extensions of the shot's resources ("JPG", "ORF"), for the format badge. Files
    /// use `files` instead.
    let photosExtensions: [String]

    var primaryFile: CullFileRef? { files.first }

    /// Every identity a decision is stored under (each file of a pair, so a lookup by either file works;
    /// each Photos asset of a shot).
    var memberIDs: [CullContentID] {
        files.isEmpty ? [id] + pairedAssetIdentifiers.map(CullContentID.photosAsset) : files.map(\.id)
    }

    /// Every Photos asset of this shot (the primary first).
    var allAssetIdentifiers: [String] {
        (assetIdentifier.map { [$0] } ?? []) + pairedAssetIdentifiers
    }

    /// A RAW and a JPEG (or HEIF) of the same shot, handled together.
    var isRAWPlusJPEG: Bool {
        if files.isEmpty { return photosHasRAWAndJPEG }
        return files.contains { $0.role == .raw } && files.contains { $0.role == .jpeg }
    }

    var fileNames: [String] { files.map(\.filename) }

    init(id: CullContentID,
         analysisKey: String? = nil,
         name: String,
         files: [CullFileRef] = [],
         assetIdentifier: String? = nil,
         captureDate: Date?,
         hasSubsecond: Bool = true,
         cameraKey: String = "camera",
         frameNumber: Int? = nil,
         totalSize: Int64 = 0,
         pairedAssetIdentifiers: [String] = [],
         photosHasRAWAndJPEG: Bool = false,
         shot: CullShotInfo? = nil,
         cameraName: String? = nil,
         photosExtensions: [String] = [],
         legacyAnalysisKeys: [String] = [],
         detectorForCacheKey: SubjectDetectorChoice? = nil,
         reusesBuiltInResults: Bool? = nil) {
        self.id = id
        // Cull Settings › Subject detector: results of a model detector are kept under their own key (Built-in keeps
        // the key as it was, and the older key formats are only looked up for Built-in).
        let detector = detectorForCacheKey ?? SubjectDetectorCenter.shared.effectiveChoice
        self.legacyAnalysisKeys = detector == .builtIn ? legacyAnalysisKeys : []
        self.analysisKey = CullAnalysisKey.scoped(analysisKey ?? id.rawValue, detector: detector)
        self.builtInAnalysisKeys = detector == .builtIn ? [] : [analysisKey ?? id.rawValue] + legacyAnalysisKeys
        self.reusesBuiltInResults = detector != .builtIn
            && (reusesBuiltInResults ?? SubjectDetectorCenter.shared.choiceIsTheDefault)
        self.name = name
        self.files = files
        self.assetIdentifier = assetIdentifier
        self.captureDate = captureDate
        self.hasSubsecond = hasSubsecond
        self.cameraKey = cameraKey
        self.frameNumber = frameNumber
        self.totalSize = totalSize
        self.pairedAssetIdentifiers = pairedAssetIdentifiers
        self.photosHasRAWAndJPEG = photosHasRAWAndJPEG
        self.shot = shot
        self.cameraName = cameraName
        self.photosExtensions = photosExtensions
    }

    /// What the shot is made of (RAW, JPEG, both), for badges and the info area.
    var format: CullFormat { CullFormat.of(self) }
}

enum CullSourceKind: String, Codable, Sendable {
    case folder     // a card, USB drive or folder from the Files picker
    case library    // the app's own Documents folders
    case photos     // Apple Photos
}

enum CullImagePurpose: Sendable {
    /// ~2048 px working image for analysis; RAW files use their embedded preview.
    case analysis
    /// Large image for review (zoom to detail).
    case display
    /// Small filmstrip / list thumbnail.
    case thumbnail
}

/// A decoded image plus how much it can be trusted for a focus judgement.
struct CullLoadedImage: @unchecked Sendable {
    let image: CGImage
    /// A smaller rendition than asked for (RAW preview, or a Photos item whose original is not on the device).
    var lowConfidence: Bool = false
    var note: String?
    /// The camera's own subject and eye boxes (OM SYSTEM files read for analysis), when it wrote them. Not used
    /// by the analyzer yet: see docs/CAMERA-SUBJECT-BOX.md.
    var cameraSubject: CameraSubjectBox?

    var longEdge: Int { max(image.width, image.height) }
}

enum CullImageError: LocalizedError, Equatable {
    case unreadable(String)
    case notOnDevice(String)
    case gone(String)

    var errorDescription: String? {
        switch self {
        case .unreadable(let name): return "\(name) could not be read."
        case .notOnDevice(let name): return "\(name) is not on this device (iCloud) and downloading is off."
        case .gone(let name): return "\(name) is no longer available."
        }
    }
}

struct CullDeleteOutcome: Equatable, Sendable {
    var deletedItems = 0
    var deletedFiles = 0
    var freedBytes: Int64 = 0
    var failures: [String] = []
    var deletedIDs: [CullContentID] = []
}

/// Where the shots come from. Sources available now: a folder/card, the app's Library, Apple Photos.
/// The importer can plug its own device sources in by conforming to this protocol.
protocol CullSource: AnyObject, Sendable {
    var kind: CullSourceKind { get }
    var title: String { get }
    /// Lists the shots with capture dates and RAW/JPEG siblings. `progress` reports items seen.
    func loadItems(progress: @escaping @Sendable (Int) -> Void) async throws -> [CullItem]
    /// Decodes an image of `item` no larger than `maxPixelSize` on its long edge.
    func image(for item: CullItem, maxPixelSize: Int, purpose: CullImagePurpose) async throws -> CullLoadedImage
    var canDelete: Bool { get }
    /// Deletes these shots (all their files). Only ever called with items the user rejected and confirmed.
    func delete(_ items: [CullItem]) async -> CullDeleteOutcome
    /// Releases security-scoped access etc.
    func close()
}

// MARK: - Analysis result

/// Rectangle in normalised image coordinates, origin top-left, 0...1.
struct NormRect: Codable, Hashable, Sendable {
    var x: Double
    var y: Double
    var width: Double
    var height: Double

    static let centre = NormRect(x: 0.2, y: 0.2, width: 0.6, height: 0.6)

    var midX: Double { x + width / 2 }
    var midY: Double { y + height / 2 }
    var area: Double { width * height }

    /// Whether it touches the frame edge (within `margin`).
    func touchesEdge(margin: Double = 0.006) -> Bool {
        x <= margin || y <= margin || x + width >= 1 - margin || y + height >= 1 - margin
    }

    /// Grown by `fraction` of its size on each side and clamped to the frame.
    func padded(by fraction: Double) -> NormRect {
        let dx = width * fraction
        let dy = height * fraction
        let minX = max(0, x - dx)
        let minY = max(0, y - dy)
        let maxX = min(1, x + width + dx)
        let maxY = min(1, y + height + dy)
        return NormRect(x: minX, y: minY, width: max(0, maxX - minX), height: max(0, maxY - minY))
    }
}

enum SubjectMethod: String, Codable, Sendable {
    /// Vision foreground instance mask (iOS 17).
    case foregroundMask
    /// Vision animal body pose joints (cats and dogs only), when there is no foreground mask.
    case animalPose
    /// Vision objectness saliency rectangle.
    case saliency
    /// The chosen model detector's box (Cull Settings › Subject detector).
    case detector
    /// Found on a second look across the burst (a small moving subject: motion, a closer look, or carried over
    /// from neighbouring frames; see SmallSubjectSearch.swift).
    case burstTrack
    /// Nothing found: centre-weighted region.
    case centre

    var label: String {
        switch self {
        case .foregroundMask: return "subject mask"
        case .animalPose: return "animal pose (cat/dog)"
        case .saliency: return "salient region"
        case .detector: return "subject detector"
        case .burstTrack: return "second look across the burst"
        case .centre: return "centre (no subject found)"
        }
    }
}

/// What the analyser measured for one frame. Cached on disk.
struct FrameAnalysis: Codable, Hashable, Sendable {
    /// 2: texture-normalised subject sharpness, eye observation, animal-pose subject; 3: head / rest /
    /// background regions (deliberate blur); 4: subject kind, sharpest-area regions, scene measures and
    /// learned assessment scores; 5: the subject is a classified creature region when there is one (a small
    /// bird in front of sharp roots), and `subjectFocus` (subject vs the sharpest area elsewhere); 6: a subject
    /// with too little structure to judge (smooth white feathers, smooth skin) gets no focus verdict; 7: the
    /// subject and its head are measured on the subject's own pixels (a foreground outline when one matches a
    /// box-shaped subject, a few pixels in from the edge), never on the background inside the box.
    ///
    /// Changing this number makes `CullAnalysisCache` drop every saved result, so every card and every Photos
    /// scope is analysed again from nothing. Bump it only when the measures really changed, and say so in
    /// What's New. A test pins the value (`CullKeepAnalysisTests.testAnalysisVersionIsPinned`).
    static let currentVersion = 7

    var version: Int = FrameAnalysis.currentVersion
    var subjectBox: NormRect = .centre
    var subjectMethod: SubjectMethod = .centre
    /// Mask area (or box area) as a fraction of the frame.
    var subjectArea: Double = 0
    var subjectTouchesEdge: Bool = false
    /// Texture-normalised focus measure inside the subject (`FocusMeasures.detail`; higher = sharper).
    /// Used for ranking: insensitive to how much sky or water the subject region includes.
    var subjectSharpness: Double = 0
    /// The plain multi-scale gradient measure inside the subject (`FocusMeasures.sharpness`), for details.
    var subjectMeanSharpness: Double = 0
    /// Coarse structure in the subject region (`FocusMeasures.structure`).
    var subjectStructure: Double = 0
    /// Eye evidence (nil when nothing was looked for, e.g. no subject).
    var eye: EyeObservation?
    /// Detail (gradient energy) in a 3×3 grid over the frame, row-major: where the frame is sharp
    /// (focus-stack detection).
    var focusGrid: [Double]?
    /// Head / eye region vs the rest of the subject vs the background (nil when not measured).
    var regions: CullRegionSharpness?
    /// The same with the sharpest 3×3 cell of the subject in place of a head (always a `.sharpestPatch`
    /// region): used when the subject kind has no head (plants, scenes, objects).
    var areaRegions: CullRegionSharpness?
    /// What the photo shows (person, animal, plant...), decided before any head / eye logic. nil only for
    /// hand-made analyses (tests); the analyser always sets it.
    var kind: SubjectKindEvidence?
    /// Whole-frame measures for landscapes and architecture (horizon, verticals, clipped sky, contrast).
    var scene: SceneMeasures?
    /// Scores of image-based assessors (learned models), by signal name; a missing key means the model
    /// did not run (never a zero).
    var modelScores: [String: Double]?
    /// Milliseconds each image-based assessor took on this frame, by assessor name.
    var assessorMillis: [String: Double]?
    /// People: every face found (empty / nil for wildlife).
    var faces: [CullFace]?
    /// People: bodies found by Vision's human rectangles (nil when not measured, e.g. older cached results).
    var humanBodies: [CullBody]?
    /// Same measure over the whole frame (at a lower resolution).
    var frameSharpness: Double = 0
    /// Subject vs background, both at the frame resolution (nil without a subject region).
    var subjectAtFrameScale: Double?
    var backgroundSharpness: Double?
    /// Subject detail vs the sharpest area elsewhere, and how the subject was chosen (see SubjectFocus.swift).
    /// nil in hand-made analyses (tests) and when the frame image was too small to measure.
    var subjectFocus: SubjectFocusMeasure?
    /// Gradient anisotropy in the subject, 0 (isotropic) ... 1 (all edges one way: motion blur suspect).
    var motionAnisotropy: Double = 0
    /// Estimated noise standard deviation (0...1 luma units).
    var noiseSigma: Double = 0
    var clippedHighlights: Double = 0
    var clippedShadows: Double = 0
    var meanLuma: Double = 0.5
    var faceCount: Int = 0
    /// Vision face capture quality (0...1) of the best face.
    var faceQuality: Double?
    /// Vision image aesthetics overall score (-1...1), iOS 18+.
    var aesthetics: Double?
    var isUtility: Bool?
    /// Quantised, unit-length Vision feature print (Int8 per element).
    var featurePrint: Data?
    var workingLongEdge: Int = 0
    var lowConfidence: Bool = false
    /// Species identification of this frame (animals and plants), when the person turned it on and the model is in
    /// the build. Optional and written later than the rest of the analysis, so `currentVersion` does not change and
    /// results saved without it stay valid.
    var species: SpeciesEvidence?
    /// Hand and body poses of animal-looking frames (see `PersonGuard`). Optional like `species`: nil in results saved
    /// before it existed, which stay valid; `HumanRefresh` fills it in.
    var human: HumanEvidence?
    /// The model detector whose detections chose the subject (Cull Settings › Subject detector); nil for Built-in.
    /// Optional like `species`: results saved without it stay valid.
    var subjectDetector: SubjectDetectorChoice?
    /// The burst's second look for a small moving subject (SmallSubjectSearch.swift); nil: not searched. Optional
    /// like `species`: results saved without it stay valid.
    var secondLook: SecondLook?

    /// Subject sharpness divided by background sharpness at the same scale (low = background in focus, subject soft).
    var subjectToBackground: Double? {
        guard let subject = subjectAtFrameScale, let background = backgroundSharpness, background > 0 else { return nil }
        return subject / background
    }
}

/// The user's decision for a shot.
enum CullDecision: String, Codable, Sendable, CaseIterable {
    case undecided
    case keep
    case reject
}

extension CullDecision {
    /// The state as VoiceOver reads it ("Kept", not the verb "keep").
    var spoken: String {
        switch self {
        case .keep: return "Kept"
        case .reject: return "Rejected"
        case .undecided: return "Not decided"
        }
    }

    /// A frame's VoiceOver label: the state first, then what matters, then the long file name. Empty parts are
    /// left out (no ", ," when a frame has no rank or eye state).
    static func frameLabel(decision: CullDecision, favorite: Bool, suggestion: String?, eye: String?,
                           name: String?, format: String?) -> String {
        [decision.spoken, favorite ? "Favorite" : nil, suggestion, eye, name, format]
            .compactMap { $0 }
            .filter { !$0.isEmpty }
            .joined(separator: ", ")
    }
}

/// The app's suggestion for a frame within its burst.
enum CullSuggestion: String, Codable, Sendable {
    case best
    case keep
    case nearDuplicate
    /// A focus-stack source frame beyond the stacked result and the best source ("keep result + best").
    case stackExtra
    case soft
    case unusable
    case pending
    case failed

    var label: String {
        switch self {
        case .best: return "Best pick"
        case .keep: return "Keep candidate"
        case .nearDuplicate: return "Near-duplicate"
        case .stackExtra: return "Other stack frame"
        case .soft: return "Soft"
        case .unusable: return "Unusable"
        case .pending: return "Analyzing"
        case .failed: return "Not analyzed"
        }
    }

    /// What "Accept suggestions" turns this into.
    var suggestedDecision: CullDecision {
        switch self {
        case .best, .keep: return .keep
        case .nearDuplicate, .stackExtra, .soft, .unusable: return .reject
        case .pending, .failed: return .undecided
        }
    }
}

// MARK: - Feature print maths

enum FeaturePrintMath {
    /// Unit-normalises and quantises to Int8 (−127...127). 768 floats become 768 bytes.
    static func quantize(_ values: [Float]) -> Data {
        var norm: Float = 0
        for value in values { norm += value * value }
        norm = norm.squareRoot()
        guard norm > 0 else { return Data(count: values.count) }
        var bytes = [Int8](repeating: 0, count: values.count)
        for (index, value) in values.enumerated() {
            let scaled = (value / norm * 127).rounded()
            bytes[index] = Int8(max(-127, min(127, scaled)))
        }
        return bytes.withUnsafeBufferPointer { Data(buffer: $0) }
    }

    /// Euclidean distance between the unit vectors: 0 (identical) ... 2 (opposite).
    static func distance(_ lhs: Data, _ rhs: Data) -> Double? {
        guard lhs.count == rhs.count, !lhs.isEmpty else { return nil }
        var dot = 0
        var normL = 0
        var normR = 0
        lhs.withUnsafeBytes { (left: UnsafeRawBufferPointer) in
            rhs.withUnsafeBytes { (right: UnsafeRawBufferPointer) in
                let a = left.bindMemory(to: Int8.self)
                let b = right.bindMemory(to: Int8.self)
                for index in 0..<a.count {
                    let x = Int(a[index])
                    let y = Int(b[index])
                    dot += x * y
                    normL += x * x
                    normR += y * y
                }
            }
        }
        guard normL > 0, normR > 0 else { return nil }
        let cosine = Double(dot) / (Double(normL).squareRoot() * Double(normR).squareRoot())
        return max(0, 2 - 2 * min(1, cosine)).squareRoot()
    }
}
