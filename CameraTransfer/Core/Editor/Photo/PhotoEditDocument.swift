import Foundation
import CoreGraphics

// The edit recipe. An edit is never baked pixels: it is this Codable, versioned description, and
// rendering is a pure function of (recipe, original) -> image (`PhotoEditRenderer`). Every type here
// decodes tolerantly: a missing field takes its default, so recipes written by earlier versions
// open unchanged; a recipe written by a newer schema is refused rather than half-read and
// overwritten (`PhotoEditDocument.decode`).

/// A point in normalised image coordinates: (0, 0) top left, (1, 1) bottom right.
struct PhotoEditPoint: Codable, Hashable, Sendable {
    var x: Double
    var y: Double

    init(x: Double, y: Double) {
        self.x = x
        self.y = y
    }

    init(_ x: Double, _ y: Double) {
        self.x = x
        self.y = y
    }

    static let centre = PhotoEditPoint(x: 0.5, y: 0.5)

    func distance(to other: PhotoEditPoint) -> Double {
        ((x - other.x) * (x - other.x) + (y - other.y) * (y - other.y)).squareRoot()
    }
}

/// A rectangle in normalised coordinates (origin top left).
struct PhotoEditRect: Codable, Hashable, Sendable {
    var x: Double
    var y: Double
    var width: Double
    var height: Double

    static let full = PhotoEditRect(x: 0, y: 0, width: 1, height: 1)

    var isFull: Bool {
        abs(x) < 1e-6 && abs(y) < 1e-6 && abs(width - 1) < 1e-6 && abs(height - 1) < 1e-6
    }

    var maxX: Double { x + width }
    var maxY: Double { y + height }
    var centre: PhotoEditPoint { PhotoEditPoint(x: x + width / 2, y: y + height / 2) }

    /// Kept inside the unit square with a minimum size.
    func clampedToUnit(minimum: Double = 0.02) -> PhotoEditRect {
        var r = self
        r.width = min(max(r.width, minimum), 1)
        r.height = min(max(r.height, minimum), 1)
        r.x = min(max(r.x, 0), 1 - r.width)
        r.y = min(max(r.y, 0), 1 - r.height)
        return r
    }
}

// MARK: - Curves

struct PhotoEditCurvePoint: Codable, Hashable, Sendable {
    var x: Double
    var y: Double

    init(_ x: Double, _ y: Double) {
        self.x = x
        self.y = y
    }
}

/// A tone curve through control points (x and y in 0...1), interpolated with a monotone cubic.
struct PhotoEditCurve: Codable, Hashable, Sendable {
    var points: [PhotoEditCurvePoint]

    static let identity = PhotoEditCurve(points: [PhotoEditCurvePoint(0, 0), PhotoEditCurvePoint(1, 1)])

    var isIdentity: Bool {
        points.allSatisfy { abs($0.x - $0.y) < 1e-6 }
    }

    /// Sorted by x, clamped to 0...1, endpoints present, points closer than 1% merged.
    func normalised() -> PhotoEditCurve {
        // NaN passes min and max unchanged: such a point is dropped, never kept or saved.
        var sorted = points.filter { $0.x.isFinite && $0.y.isFinite }
            .map { PhotoEditCurvePoint(min(max($0.x, 0), 1), min(max($0.y, 0), 1)) }
            .sorted { $0.x < $1.x }
        var merged: [PhotoEditCurvePoint] = []
        for p in sorted {
            if let last = merged.last, p.x - last.x < 0.01 {
                merged[merged.count - 1] = p
            } else {
                merged.append(p)
            }
        }
        sorted = merged
        if sorted.isEmpty { return .identity }
        if sorted.count == 1 {
            // One point: a curve through it and the default ends.
            let p = sorted[0]
            var list = [p]
            if p.x > 0.01 { list.insert(PhotoEditCurvePoint(0, 0), at: 0) }
            if p.x < 0.99 { list.append(PhotoEditCurvePoint(1, 1)) }
            return PhotoEditCurve(points: list)
        }
        return PhotoEditCurve(points: sorted)
    }
}

/// The RGB curve and one per channel.
struct PhotoEditCurves: Codable, Hashable, Sendable {
    enum Channel: String, CaseIterable, Codable, Sendable, Identifiable {
        case rgb, red, green, blue
        var id: String { rawValue }
        var title: String {
            switch self {
            case .rgb: return "RGB"
            case .red: return "Red"
            case .green: return "Green"
            case .blue: return "Blue"
            }
        }
    }

    var rgb: PhotoEditCurve = .identity
    var red: PhotoEditCurve = .identity
    var green: PhotoEditCurve = .identity
    var blue: PhotoEditCurve = .identity

    init() {}

    var isIdentity: Bool { rgb.isIdentity && red.isIdentity && green.isIdentity && blue.isIdentity }

    subscript(channel: Channel) -> PhotoEditCurve {
        get {
            switch channel {
            case .rgb: return rgb
            case .red: return red
            case .green: return green
            case .blue: return blue
            }
        }
        set {
            switch channel {
            case .rgb: rgb = newValue
            case .red: red = newValue
            case .green: green = newValue
            case .blue: blue = newValue
            }
        }
    }

    enum CodingKeys: String, CodingKey { case rgb, red, green, blue }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        rgb = try c.decodeIfPresent(PhotoEditCurve.self, forKey: .rgb) ?? .identity
        red = try c.decodeIfPresent(PhotoEditCurve.self, forKey: .red) ?? .identity
        green = try c.decodeIfPresent(PhotoEditCurve.self, forKey: .green) ?? .identity
        blue = try c.decodeIfPresent(PhotoEditCurve.self, forKey: .blue) ?? .identity
    }
}

// MARK: - Adjustment groups

/// One entry of the adjustment stack: values (only those away from their default), curves, and
/// optionally a mask that limits where it applies. The first group of a document is the global
/// one and never has a mask.
struct PhotoEditAdjustmentGroup: Codable, Hashable, Sendable, Identifiable {
    var id: UUID
    var name: String
    var isEnabled: Bool
    /// 0...1: how much of the group's change is used.
    var opacity: Double
    /// Parameter id -> value. Keys equal to their default are removed.
    var values: [String: Double]
    var curves: PhotoEditCurves
    /// Where the group applies; nil means everywhere.
    var mask: PhotoEditMask?

    /// The global group's fixed identity (it is always first; a fixed id keeps two unedited
    /// recipes equal).
    static let globalID = UUID(uuidString: "00000000-0000-4000-8000-0000000000A1")!

    static func makeGlobal() -> PhotoEditAdjustmentGroup {
        PhotoEditAdjustmentGroup(id: globalID, name: "Global")
    }

    init(id: UUID = UUID(), name: String = "Global", isEnabled: Bool = true, opacity: Double = 1,
         values: [String: Double] = [:], curves: PhotoEditCurves = PhotoEditCurves(), mask: PhotoEditMask? = nil) {
        self.id = id
        self.name = name
        self.isEnabled = isEnabled
        self.opacity = opacity
        self.values = values
        self.curves = curves
        self.mask = mask
    }

    enum CodingKeys: String, CodingKey { case id, name, isEnabled, opacity, values, curves, mask }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? "Adjustment"
        isEnabled = try c.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? true
        opacity = try c.decodeIfPresent(Double.self, forKey: .opacity) ?? 1
        values = try c.decodeIfPresent([String: Double].self, forKey: .values) ?? [:]
        curves = try c.decodeIfPresent(PhotoEditCurves.self, forKey: .curves) ?? PhotoEditCurves()
        mask = try c.decodeIfPresent(PhotoEditMask.self, forKey: .mask)
    }

    subscript(param: PhotoEditParam) -> Double {
        get { values[param.rawValue] ?? PhotoEditParams.defaultValue(param) }
        set {
            let spec = param.spec
            let value = spec?.clamp(newValue) ?? newValue
            let def = spec?.defaultValue ?? 0
            if abs(value - def) < 1e-9 {
                values.removeValue(forKey: param.rawValue)
            } else {
                values[param.rawValue] = value
            }
        }
    }

    /// No value away from its default and identity curves.
    var isIdentity: Bool {
        values.allSatisfy { key, value in abs(value - PhotoEditParams.defaultValue(PhotoEditParam(key))) < 1e-9 } && curves.isIdentity
    }

    /// The group changes nothing in `section`.
    func isIdentity(in section: PhotoEditSection) -> Bool {
        if section == .curve { return curves.isIdentity }
        return values.allSatisfy { key, value in
            PhotoEditParam(key).section != section || abs(value - PhotoEditParams.defaultValue(PhotoEditParam(key))) < 1e-9
        }
    }

    /// Resets one section to defaults.
    mutating func reset(_ section: PhotoEditSection) {
        if section == .curve {
            curves = PhotoEditCurves()
        } else {
            values = values.filter { PhotoEditParam($0.key).section != section }
        }
    }

    /// The group's values and curves for the sections in `sections` copied from `other`.
    mutating func copy(_ sections: Set<PhotoEditSection>, from other: PhotoEditAdjustmentGroup) {
        for section in sections where PhotoEditSection.valueSections.contains(section) {
            reset(section)
            if section == .curve {
                curves = other.curves
            } else {
                for (key, value) in other.values where PhotoEditParam(key).section == section {
                    values[key] = value
                }
            }
        }
    }
}

// MARK: - RAW develop

/// Settings of the RAW decode (`CIRAWFilter`). Used only when the original is a RAW file the
/// system can decode; ignored otherwise.
struct PhotoEditRAWDevelop: Codable, Hashable, Sendable {
    /// Kelvin; nil = as shot.
    var temperature: Double?
    /// -150...150; nil = as shot.
    var tint: Double?
    /// 0...1 strength of the camera-style tone curve (1 = Apple's default look, 0 = linear).
    var boost: Double = 1
    /// 0...1 lifts shadows during decode.
    var boostShadows: Double = 0
    /// 0...1, nil = Apple's default for the camera.
    var luminanceNoiseReduction: Double?
    var colorNoiseReduction: Double?
    /// Lens correction from the file's lens profile, where the system supports it for the camera.
    var lensCorrection: Bool = true
    /// 0...1 local tone mapping (highlight and shadow recovery during decode), where supported.
    var localToneMap: Double?
    /// -2...2 stops applied before the tone curve (keeps highlights the file holds above white).
    var exposure: Double = 0

    init() {}

    var isDefault: Bool { self == PhotoEditRAWDevelop() }

    enum CodingKeys: String, CodingKey {
        case temperature, tint, boost, boostShadows, luminanceNoiseReduction, colorNoiseReduction, lensCorrection, localToneMap, exposure
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        temperature = try c.decodeIfPresent(Double.self, forKey: .temperature)
        tint = try c.decodeIfPresent(Double.self, forKey: .tint)
        boost = try c.decodeIfPresent(Double.self, forKey: .boost) ?? 1
        boostShadows = try c.decodeIfPresent(Double.self, forKey: .boostShadows) ?? 0
        luminanceNoiseReduction = try c.decodeIfPresent(Double.self, forKey: .luminanceNoiseReduction)
        colorNoiseReduction = try c.decodeIfPresent(Double.self, forKey: .colorNoiseReduction)
        lensCorrection = try c.decodeIfPresent(Bool.self, forKey: .lensCorrection) ?? true
        localToneMap = try c.decodeIfPresent(Double.self, forKey: .localToneMap)
        exposure = try c.decodeIfPresent(Double.self, forKey: .exposure) ?? 0
    }
}

// MARK: - Geometry

/// Crop aspect ratios offered by the crop tool.
enum PhotoEditAspect: String, Codable, CaseIterable, Sendable, Identifiable {
    case free, original, square, r4x5, r5x7, r3x4, r2x3, r9x16, r16x9, r3x2, r4x3, r65x24
    var id: String { rawValue }

    var title: String {
        switch self {
        case .free: return "Freeform"
        case .original: return "Original"
        case .square: return "Square"
        case .r4x5: return "4:5"
        case .r5x7: return "5:7"
        case .r3x4: return "3:4"
        case .r2x3: return "2:3"
        case .r9x16: return "9:16"
        case .r16x9: return "16:9"
        case .r3x2: return "3:2"
        case .r4x3: return "4:3"
        case .r65x24: return "65:24 (XPan)"
        }
    }

    /// The ratio after a quarter turn (4:3 becomes 3:4). Ratios with no turned partner in the
    /// list become freeform, so the crop is not snapped back on the next drag.
    var turned: PhotoEditAspect {
        switch self {
        case .free, .original, .square: return self
        case .r3x2: return .r2x3
        case .r2x3: return .r3x2
        case .r4x3: return .r3x4
        case .r3x4: return .r4x3
        case .r16x9: return .r9x16
        case .r9x16: return .r16x9
        case .r4x5, .r5x7, .r65x24: return .free
        }
    }

    /// Width / height, or nil for freeform. `original` uses the frame's own ratio.
    func ratio(frame: CGSize) -> Double? {
        switch self {
        case .free: return nil
        case .original: return frame.height > 0 ? Double(frame.width / frame.height) : nil
        case .square: return 1
        case .r4x5: return 4.0 / 5
        case .r5x7: return 5.0 / 7
        case .r3x4: return 3.0 / 4
        case .r2x3: return 2.0 / 3
        case .r9x16: return 9.0 / 16
        case .r16x9: return 16.0 / 9
        case .r3x2: return 3.0 / 2
        case .r4x3: return 4.0 / 3
        case .r65x24: return 65.0 / 24
        }
    }
}

/// Crop, rotation, straightening, flips and perspective. Applied after all tone and colour work,
/// so masks and retouching stay attached to the original pixels when the crop changes.
struct PhotoEditGeometry: Codable, Hashable, Sendable {
    /// Clockwise quarter turns, 0...3.
    var quarterTurns: Int = 0
    var flipHorizontal = false
    var flipVertical = false
    /// -100...100 keystone correction of converging verticals (positive widens the top).
    var perspectiveVertical: Double = 0
    /// -100...100 keystone correction of converging horizontals (positive widens the right side).
    var perspectiveHorizontal: Double = 0
    /// -45...45 degrees; the image is scaled so the frame stays filled.
    var straighten: Double = 0
    /// In the frame after turns, perspective and straightening.
    var crop: PhotoEditRect = .full
    /// The ratio the crop tool keeps (remembered for the next session).
    var aspect: PhotoEditAspect = .free

    init() {}

    var isIdentity: Bool {
        quarterTurns % 4 == 0 && !flipHorizontal && !flipVertical && abs(perspectiveVertical) < 1e-9
            && abs(perspectiveHorizontal) < 1e-9 && abs(straighten) < 1e-9 && crop.isFull
    }

    enum CodingKeys: String, CodingKey {
        case quarterTurns, flipHorizontal, flipVertical, perspectiveVertical, perspectiveHorizontal, straighten, crop, aspect
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        quarterTurns = ((try c.decodeIfPresent(Int.self, forKey: .quarterTurns) ?? 0) % 4 + 4) % 4
        flipHorizontal = try c.decodeIfPresent(Bool.self, forKey: .flipHorizontal) ?? false
        flipVertical = try c.decodeIfPresent(Bool.self, forKey: .flipVertical) ?? false
        perspectiveVertical = try c.decodeIfPresent(Double.self, forKey: .perspectiveVertical) ?? 0
        perspectiveHorizontal = try c.decodeIfPresent(Double.self, forKey: .perspectiveHorizontal) ?? 0
        straighten = try c.decodeIfPresent(Double.self, forKey: .straighten) ?? 0
        crop = try c.decodeIfPresent(PhotoEditRect.self, forKey: .crop) ?? .full
        aspect = (try? c.decodeIfPresent(PhotoEditAspect.self, forKey: .aspect)) ?? .free
    }
}

// MARK: - Document

enum PhotoEditDocumentError: LocalizedError, Equatable {
    case newerVersion(Int)
    case unreadable(String)

    var errorDescription: String? {
        switch self {
        case .newerVersion(let version):
            return "This edit was saved by a newer version of the app (format \(version)). Update the app to open it; the edit is left as it is."
        case .unreadable(let reason):
            return "The saved edit could not be read (\(reason))."
        }
    }
}

/// The whole edit of one photo.
struct PhotoEditDocument: Codable, Hashable, Sendable {
    /// Format of the recipe. Raise it only for a change older versions cannot read safely, and add
    /// the migration from the previous format to `PhotoEditDocument.migrate`.
    static let currentSchema = 1

    var schema: Int
    var develop: PhotoEditRAWDevelop
    /// The ordered adjustment stack. `groups[0]` is global; later groups are usually masked.
    var groups: [PhotoEditAdjustmentGroup]
    var geometry: PhotoEditGeometry
    /// Heal, clone, spot removal and red-eye, in order.
    var retouch: [PhotoEditRetouchOperation]
    /// Overlay layers above the adjusted photo, bottom first.
    var layers: [PhotoEditLayer]
    var modified: Date

    init(schema: Int = PhotoEditDocument.currentSchema, develop: PhotoEditRAWDevelop = PhotoEditRAWDevelop(),
         groups: [PhotoEditAdjustmentGroup] = [PhotoEditAdjustmentGroup.makeGlobal()], geometry: PhotoEditGeometry = PhotoEditGeometry(),
         retouch: [PhotoEditRetouchOperation] = [], layers: [PhotoEditLayer] = [], modified: Date = Date(timeIntervalSince1970: 0)) {
        self.schema = schema
        self.develop = develop
        var stack = groups.isEmpty ? [PhotoEditAdjustmentGroup.makeGlobal()] : groups
        stack[0].id = PhotoEditAdjustmentGroup.globalID
        self.groups = stack
        self.geometry = geometry
        self.retouch = retouch
        self.layers = layers
        self.modified = modified
    }

    enum CodingKeys: String, CodingKey { case schema, develop, groups, geometry, retouch, layers, modified }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let schema = try c.decodeIfPresent(Int.self, forKey: .schema) ?? 1
        if schema > PhotoEditDocument.currentSchema {
            throw PhotoEditDocumentError.newerVersion(schema)
        }
        self.schema = schema
        develop = try c.decodeIfPresent(PhotoEditRAWDevelop.self, forKey: .develop) ?? PhotoEditRAWDevelop()
        let groups = try c.decodeIfPresent([PhotoEditAdjustmentGroup].self, forKey: .groups) ?? []
        self.groups = groups.isEmpty ? [PhotoEditAdjustmentGroup.makeGlobal()] : groups
        geometry = try c.decodeIfPresent(PhotoEditGeometry.self, forKey: .geometry) ?? PhotoEditGeometry()
        retouch = try c.decodeIfPresent([PhotoEditRetouchOperation].self, forKey: .retouch) ?? []
        layers = try c.decodeIfPresent([PhotoEditLayer].self, forKey: .layers) ?? []
        modified = try c.decodeIfPresent(Date.self, forKey: .modified) ?? Date(timeIntervalSince1970: 0)
        PhotoEditDocument.migrate(&self)
    }

    /// Brings an older recipe up to `currentSchema`. Schema 1 is the first; nothing to do yet.
    static func migrate(_ document: inout PhotoEditDocument) {
        if document.schema < 1 { document.schema = 1 }
        // The global group never carries a mask and always has the global identity.
        if document.groups[0].mask != nil { document.groups[0].mask = nil }
        document.groups[0].id = PhotoEditAdjustmentGroup.globalID
        document.schema = currentSchema
    }

    /// The global adjustment group.
    var global: PhotoEditAdjustmentGroup {
        get { groups[0] }
        set { groups[0] = newValue }
    }

    /// Masked groups (everything after the global one).
    var localGroups: ArraySlice<PhotoEditAdjustmentGroup> { groups.dropFirst() }

    /// Nothing would change the photo.
    var isIdentity: Bool {
        develop.isDefault && groups.allSatisfy { $0.isIdentity || !$0.isEnabled } && geometry.isIdentity
            && retouch.isEmpty && layers.allSatisfy { !$0.isVisible }
    }

    /// The same edit with timestamps ignored (for "has anything changed").
    /// Roughly how much there is to store: brush points dominate (one each), everything else is 1.
    var storageWeight: Int {
        var points = 0
        for group in groups {
            for component in group.mask?.components ?? [] {
                if case .brush(let strokes) = component.shape {
                    points += strokes.reduce(0) { $0 + $1.points.count }
                }
            }
        }
        return 1 + points
    }

    func sameEdit(as other: PhotoEditDocument) -> Bool {
        var a = self
        var b = other
        a.modified = .distantPast
        b.modified = .distantPast
        return a == b
    }

    // MARK: Coding

    static func encoder() -> JSONEncoder {
        let e = JSONEncoder()
        e.outputFormatting = [.sortedKeys]
        return e
    }

    static func decoder() -> JSONDecoder {
        JSONDecoder()
    }

    func encoded() throws -> Data {
        try PhotoEditDocument.encoder().encode(self)
    }

    /// Decodes a recipe; a newer format throws `.newerVersion`, damage throws `.unreadable`.
    static func decode(_ data: Data) throws -> PhotoEditDocument {
        do {
            return try decoder().decode(PhotoEditDocument.self, from: data)
        } catch let error as PhotoEditDocumentError {
            throw error
        } catch {
            throw PhotoEditDocumentError.unreadable(String(describing: error).prefix(120).description)
        }
    }
}
