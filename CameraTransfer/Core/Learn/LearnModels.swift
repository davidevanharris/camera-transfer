import Foundation

// Learn: the shared vocabulary. One photo's details as read for Learn (`LearnShot`), the camera that
// took it (`LearnCamera`), its sensor size, and what Cull already found in it (`LearnCullSignals`).
// Pure and Sendable. Shots live only in memory while photos are read: what is stored is the aggregate
// profile (`LearnProfile`), never a list of photos with their settings.

/// The kinds of camera Learn has specific advice for. Anything else gets the general rules only.
enum LearnCameraFamily: String, Codable, Sendable, CaseIterable {
    /// OM System and Olympus interchangeable-lens bodies (Micro Four Thirds).
    case omSystem
    /// Ricoh GR compacts (APS-C, fixed lens).
    case ricohGR
    /// DJI action cameras, pocket gimbals and drones (small sensors).
    case dji
    /// iPhone and iPad cameras.
    case iPhone
    case sony
    case other
}

/// The camera that took a photo, as written in its EXIF make and model.
struct LearnCamera: Codable, Hashable, Sendable, Identifiable {
    /// "MAKE|MODEL", upper-cased: one profile per camera model.
    var key: String
    /// For people: "OM System OM-1", "Ricoh GR IV", "iPhone 15 Pro".
    var name: String
    var family: LearnCameraFamily

    var id: String { key }

    static let unknown = LearnCamera(key: "|", name: "Unknown camera", family: .other)

    /// From EXIF Make and Model; nil when both are missing.
    static func identify(make: String?, model: String?, catalog: CameraCatalog? = CameraCatalog.shared) -> LearnCamera? {
        let cleanMake = clean(make)
        let cleanModel = clean(model)
        guard !(cleanMake.isEmpty && cleanModel.isEmpty) else { return nil }
        let key = "\(cleanMake.uppercased())|\(cleanModel.uppercased())"
        let family = family(make: cleanMake, model: cleanModel)
        return LearnCamera(key: key, name: displayName(make: cleanMake, model: cleanModel, family: family, catalog: catalog),
                           family: family)
    }

    static func family(make: String, model: String) -> LearnCameraFamily {
        let make = make.uppercased()
        let model = model.uppercased()
        if make.hasPrefix("OM DIGITAL") || make.hasPrefix("OLYMPUS") || make == "OM SYSTEM" { return .omSystem }
        if make.hasPrefix("RICOH") || make.hasPrefix("PENTAX RICOH") {
            return model.contains("GR") ? .ricohGR : .other
        }
        if make.hasPrefix("DJI") || model.hasPrefix("DJI") { return .dji }
        if make.hasPrefix("APPLE") { return .iPhone }
        if make.hasPrefix("SONY") { return .sony }
        return .other
    }

    static func displayName(make: String, model: String, family: LearnCameraFamily, catalog: CameraCatalog?) -> String {
        if let catalog, let match = catalog.match(make: make, model: model), let modelID = match.modelID,
           let found = catalog.model(id: modelID) {
            return "\(found.brand.name) \(found.model.name)"
        }
        switch family {
        case .iPhone:
            return model.isEmpty ? "iPhone" : model
        case .omSystem:
            let brand = make.uppercased().hasPrefix("OLYMPUS") ? "Olympus" : "OM System"
            return model.isEmpty ? brand : "\(brand) \(model)"
        case .ricohGR:
            return model.uppercased().hasPrefix("RICOH") ? "Ricoh" + model.dropFirst(5) : "Ricoh \(model)"
        case .dji:
            return model.uppercased().hasPrefix("DJI") ? model : "DJI \(model)"
        case .sony, .other:
            if model.isEmpty { return make }
            if make.isEmpty || model.uppercased().hasPrefix(make.uppercased().split(separator: " ").first.map(String.init) ?? "") {
                return model
            }
            let brand = make.split(separator: " ").first.map { $0.capitalized } ?? make
            return "\(brand) \(model)"
        }
    }

    static func clean(_ text: String?) -> String {
        let trimmed = (text ?? "").trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "\0")))
        return trimmed.split(whereSeparator: { $0 == " " || $0 == "\t" }).joined(separator: " ")
    }
}

/// Sensor size class, from the crop factor (35 mm equivalent focal length ÷ real focal length).
enum LearnSensorSize: String, Codable, Sendable {
    case fullFrame, apsc, microFourThirds, oneInch, small

    static func from(cropFactor: Double) -> LearnSensorSize {
        switch cropFactor {
        case ..<1.15: return .fullFrame
        case ..<1.75: return .apsc
        case ..<2.3: return .microFourThirds
        case ..<3.2: return .oneInch
        default: return .small
        }
    }

    /// A typical crop factor for a family when the photos do not say (no 35 mm focal length in EXIF).
    static func typicalCropFactor(_ family: LearnCameraFamily) -> Double? {
        switch family {
        case .omSystem: return 2.0
        case .ricohGR: return 1.53
        case .sony: return 1.0
        case .dji, .iPhone, .other: return nil
        }
    }

    /// From f-numbers at or above this, diffraction visibly softens fine detail at full resolution. A rule of
    /// thumb that scales with sensor size (the same look needs a smaller f-number on a smaller sensor);
    /// the exact point depends on pixel size and how large the photo is viewed.
    var diffractionFNumber: Double {
        switch self {
        case .fullFrame: return 22
        case .apsc: return 16
        case .microFourThirds: return 11
        case .oneInch: return 8
        case .small: return 5.6
        }
    }

    /// Apertures that give good depth of field before diffraction softens the photo.
    var sweetSpot: String {
        switch self {
        case .fullFrame: return "f/8–f/11"
        case .apsc: return "f/5.6–f/8"
        case .microFourThirds: return "f/4–f/5.6"
        case .oneInch: return "f/2.8–f/4"
        case .small: return "the widest aperture or one stop down"
        }
    }

    /// How many stops more noise a photo has at the same ISO than on a full-frame sensor, roughly
    /// (2 × log2 of the crop factor: the same framing gathers that much less light in total).
    static func noiseStops(cropFactor: Double) -> Double {
        max(0, 2 * log2(max(cropFactor, 1)))
    }

    var spoken: String {
        switch self {
        case .fullFrame: return "full-frame"
        case .apsc: return "APS-C"
        case .microFourThirds: return "Micro Four Thirds"
        case .oneInch: return "1-inch"
        case .small: return "small"
        }
    }
}

/// EXIF ExposureProgram, grouped as people know them.
enum LearnExposureProgram: String, Codable, Sendable, CaseIterable {
    case manual, program, aperturePriority, shutterPriority, auto, scene, unknown

    /// From the EXIF value (0 not defined, 1 manual, 2 normal program, 3 aperture priority, 4 shutter
    /// priority, 5 creative, 6 action, 7 portrait, 8 landscape).
    static func from(exif value: Int?) -> LearnExposureProgram {
        switch value {
        case 1?: return .manual
        case 2?: return .program
        case 3?: return .aperturePriority
        case 4?: return .shutterPriority
        case 5?, 6?, 7?, 8?: return .scene
        default: return .unknown
        }
    }

    var short: String {
        switch self {
        case .manual: return "M"
        case .program: return "P"
        case .aperturePriority: return "A"
        case .shutterPriority: return "S"
        case .auto: return "Auto"
        case .scene: return "Scene"
        case .unknown: return "Not recorded"
        }
    }
}

/// EXIF MeteringMode, grouped.
enum LearnMetering: String, Codable, Sendable, CaseIterable {
    case pattern, centerWeighted, spot, average, other, unknown

    /// EXIF: 0 unknown, 1 average, 2 center-weighted, 3 spot, 4 multi-spot, 5 pattern, 6 partial, 255 other.
    static func from(exif value: Int?) -> LearnMetering {
        switch value {
        case 1?: return .average
        case 2?: return .centerWeighted
        case 3?, 4?: return .spot
        case 5?: return .pattern
        case 6?, 255?: return .other
        default: return .unknown
        }
    }

    var spoken: String {
        switch self {
        case .pattern: return "Multi-zone"
        case .centerWeighted: return "Center-weighted"
        case .spot: return "Spot"
        case .average: return "Average"
        case .other: return "Other (such as highlight-weighted)"
        case .unknown: return "Not recorded"
        }
    }
}

/// What files a shot was saved as.
enum LearnFileFormat: String, Codable, Sendable {
    case jpeg, heif, raw, rawPlusJPEG, unknown

    var hasRAW: Bool { self == .raw || self == .rawPlusJPEG }

    /// From the file extensions of one shot (a RAW and its JPEG together).
    static func from(extensions: [String]) -> LearnFileFormat {
        let lower = Set(extensions.map { $0.lowercased() })
        let raw = !lower.isDisjoint(with: rawExtensions)
        let jpeg = !lower.isDisjoint(with: ["jpg", "jpeg"])
        let heif = !lower.isDisjoint(with: ["heic", "heif", "hif"])
        if raw && (jpeg || heif) { return .rawPlusJPEG }
        if raw { return .raw }
        if heif { return .heif }
        if jpeg { return .jpeg }
        return .unknown
    }

    static let rawExtensions: Set<String> = ["orf", "ori", "dng", "arw", "cr2", "cr3", "nef", "raf", "rw2", "pef", "srw", "3fr", "fff", "x3f", "iiq"]
}

/// Where a photo is, so a tip can show it as an example (a local thumbnail, never a download).
enum LearnPhotoRef: Codable, Hashable, Sendable {
    /// A Photos asset's local identifier.
    case photos(String)
    /// A file kept in this app, by its path below the app's Documents folder.
    case file(String)
}

/// What Cull's analysis already found in a photo (only when Cull analysed it).
struct LearnCullSignals: Codable, Hashable, Sendable {
    var blurred = false
    var missedFocus = false
    /// A subject was found (not just the centre of the frame).
    var subjectFound = false
    /// The subject covers less than `tinySubjectArea` of the frame.
    var tinySubject = false
    var subjectTouchesEdge = false
    var clippedHighlights = false
    var faces = 0
    /// People: the blink detector found both eyes closed.
    var eyesClosed = false
    /// An animal (birds included) was the subject.
    var animal = false

    /// Below this share of the frame a subject counts as small (2 %: a small bird across a tenth of the width).
    static let tinySubjectArea = 0.02
    /// Clipped share of the subject above which it counts as clipped (Cull's own tolerance).
    static let clippedTolerance = CullConfig().clippedTolerance
    /// Without the subject model, the gradient anisotropy above which a frame counts as motion-blurred.
    /// A first guess on the same measure Cull uses (Cull compares it with the rest of the burst instead).
    static let anisotropyBlur = 0.45

    /// From Cull's stored analysis of the photo.
    static func from(_ analysis: FrameAnalysis) -> LearnCullSignals {
        var signals = LearnCullSignals()
        if let model = SubjectQualityStage.scores(in: analysis) {
            signals.blurred = model.motionBlur >= 0.5
        } else {
            signals.blurred = analysis.motionAnisotropy >= anisotropyBlur
        }
        signals.missedFocus = MissedFocus.isMissed(analysis.subjectFocus)
        signals.subjectFound = analysis.subjectMethod != .centre
        signals.tinySubject = signals.subjectFound && analysis.subjectArea > 0 && analysis.subjectArea < tinySubjectArea
        signals.subjectTouchesEdge = signals.subjectFound && analysis.subjectTouchesEdge
        signals.clippedHighlights = analysis.clippedHighlights > clippedTolerance
        signals.faces = max(analysis.faceCount, analysis.faces?.count ?? 0)
        signals.eyesClosed = signals.faces > 0 && analysis.eye?.blinkBothClosed == true
        signals.animal = analysis.kind?.kind == .animal || analysis.species != nil
        return signals
    }
}

/// One photo's details as Learn reads them. Kept in memory only while a batch is added to the profile.
struct LearnShot: Sendable {
    var ref: LearnPhotoRef?
    var camera: LearnCamera
    /// The capture instant (for bursts).
    var date: Date?
    /// Hour of the day on the camera's clock (0...23).
    var localHour: Int?
    var exposureTime: Double?
    var fNumber: Double?
    /// The lens's widest aperture as an f-number (EXIF MaxApertureValue), when written.
    var maxAperture: Double?
    var iso: Int?
    var focalLength: Double?
    var focalLength35: Double?
    var program: LearnExposureProgram = .unknown
    var metering: LearnMetering = .unknown
    var exposureBias: Double?
    var flashFired: Bool?
    var whiteBalanceManual: Bool?
    /// EXIF ExposureMode 2 (auto bracket).
    var bracketed = false
    var digitalZoom: Double?
    var lens: String?
    var format: LearnFileFormat = .unknown
    var cull: LearnCullSignals?
    var decision: CullDecision = .undecided
    /// The photo was taken with the camera held upright (EXIF Orientation 5–8), when written.
    var vertical: Bool?
    /// What the maker notes say (OM System and Sony only, only the fields that read cleanly).
    var maker: LearnMakerSettings?

    init(ref: LearnPhotoRef? = nil, camera: LearnCamera) {
        self.ref = ref
        self.camera = camera
    }

    /// Crop factor from this photo's own focal lengths, when both are written.
    var cropFactor: Double? {
        guard let focalLength, let focalLength35, focalLength > 0.5, focalLength35 > 0.5 else { return nil }
        let crop = focalLength35 / focalLength
        return crop.isFinite && crop >= 0.9 && crop <= 12 ? crop : nil
    }

    /// The 35 mm equivalent focal length, from EXIF or from the family's typical crop factor.
    var equivalentFocal: Double? {
        if let focalLength35, focalLength35 > 0.5 { return focalLength35 }
        if let focalLength, focalLength > 0.5, let crop = LearnSensorSize.typicalCropFactor(camera.family) {
            return focalLength * crop
        }
        return nil
    }

    /// This photo's crop factor, else the family's typical one.
    var anyCropFactor: Double? { cropFactor ?? LearnSensorSize.typicalCropFactor(camera.family) }

    /// The ISO a full-frame camera would need for the same noise (ISO × crop²), when the sensor is known.
    var fullFrameEquivalentISO: Double? {
        guard let iso, let crop = anyCropFactor else { return nil }
        return Double(iso) * crop * crop
    }
}

// MARK: - Maker notes

/// Autofocus mode as the maker notes give it.
enum LearnAFMode: String, Codable, Sendable {
    /// S-AF (OM System), AF-S (Sony): focus locks once.
    case single
    /// C-AF / C-AF+TR (OM System), AF-C (Sony): focus follows.
    case continuous
    /// AF-A (Sony): the camera chooses.
    case automatic
    case manual
}

/// Drive mode as the maker notes give it.
enum LearnDrive: String, Codable, Sendable {
    case single, sequential, proCapture, bracketing, focusBracketing, highRes, selfTimer
}

/// A picture the camera made from several frames (OM System "StackedImage").
enum LearnStacked: String, Codable, Sendable {
    case liveND, liveGND, highResTripod, highResHandheld, focusStacked, liveComposite, liveTime, hdr
}

/// What the subject detection was set to (OM System AI subject detection).
enum LearnDetection: String, Codable, Sendable {
    case off, birds, animals, people, vehicles
}

/// The settings read from a photo's maker notes. Every field is nil unless it was read cleanly.
struct LearnMakerSettings: Hashable, Sendable {
    var afMode: LearnAFMode?
    /// Sony: AF area set to Wide (the whole frame).
    var afAreaWide: Bool?
    var detection: LearnDetection?
    /// The detection found its subject in this frame (OM System), when it was on.
    var detectionFound: Bool?
    var drive: LearnDrive?
    var stabilisation: Bool?
    var stacked: LearnStacked?
    /// The stacked-image field was there (so `stacked == nil` means a normal single photo).
    var stackedRead = false

    var isEmpty: Bool { self == LearnMakerSettings() }
}
