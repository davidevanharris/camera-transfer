import Foundation

// Masks of local adjustments. A mask is a list of components combined in order (add, subtract,
// intersect); each component is a shape in normalised coordinates of the original photo (before
// crop and rotation), so masks stay on the same pixels when the crop changes. AI components keep
// only their kind: the mask is computed again on the device from the original when the edit opens.

struct PhotoEditBrushPoint: Codable, Hashable, Sendable {
    var x: Double
    var y: Double
    /// 0...1 (Apple Pencil pressure; 1 for touch).
    var pressure: Double

    init(x: Double, y: Double, pressure: Double = 1) {
        self.x = x
        self.y = y
        self.pressure = pressure
    }
}

struct PhotoEditBrushStroke: Codable, Hashable, Sendable {
    var points: [PhotoEditBrushPoint]
    /// Radius as a fraction of the photo's longer side.
    var radius: Double
    /// 0 (hard) ... 1 (soft edge).
    var feather: Double
    /// 0...1 strength of one stroke.
    var flow: Double
    /// Erases from the mask instead of painting.
    var erase: Bool
    /// Pressure changes the size (Apple Pencil).
    var pressureSize: Bool

    init(points: [PhotoEditBrushPoint] = [], radius: Double = 0.04, feather: Double = 0.5, flow: Double = 1,
         erase: Bool = false, pressureSize: Bool = true) {
        self.points = points
        self.radius = radius
        self.feather = feather
        self.flow = flow
        self.erase = erase
        self.pressureSize = pressureSize
    }
}

/// On-device AI masks (Vision). What each finds is an estimate; the UI says so.
enum PhotoEditAIMaskKind: String, Codable, CaseIterable, Sendable, Identifiable {
    /// Vision foreground instances (people, animals, objects in front).
    case subject
    /// Everything that is not the subject.
    case background
    /// Vision person segmentation.
    case people
    /// Not a Vision feature: bright, blue-or-grey areas in the upper part of the frame that are not
    /// the subject. A heuristic, labelled as an estimate.
    case sky

    var id: String { rawValue }

    var title: String {
        switch self {
        case .subject: return "Subject"
        case .background: return "Background"
        case .people: return "People"
        case .sky: return "Sky (Estimated)"
        }
    }

    var explanation: String {
        switch self {
        case .subject: return "What Vision on this device finds in the foreground: people, animals or objects."
        case .background: return "Everything Vision does not find as the foreground subject."
        case .people: return "Areas Vision on this device finds to be people."
        case .sky: return "An estimate: bright blue or grey areas near the top that are not the subject. Check the edges and paint corrections with the brush."
        }
    }
}

enum PhotoEditMaskShape: Codable, Hashable, Sendable {
    /// Full effect at `start`, none at `end`, smooth between.
    case linear(start: PhotoEditPoint, end: PhotoEditPoint)
    /// An ellipse: full effect inside, fading over `feather` (0...1 of the radius) outside.
    /// Radii are fractions of the photo's width and height; rotation in degrees.
    case radial(centre: PhotoEditPoint, radiusX: Double, radiusY: Double, rotation: Double, feather: Double)
    case brush(strokes: [PhotoEditBrushStroke])
    /// Tones between low and high (0...1 luminance), softened by feather (0...0.5).
    case luminance(low: Double, high: Double, feather: Double)
    /// Colours near `hue` (degrees) within `width` degrees, at least `minSaturation` (0...1) saturated.
    case color(hue: Double, width: Double, minSaturation: Double, feather: Double)
    case ai(PhotoEditAIMaskKind)

    var title: String {
        switch self {
        case .linear: return "Linear Gradient"
        case .radial: return "Radial Gradient"
        case .brush: return "Brush"
        case .luminance: return "Luminance Range"
        case .color: return "Color Range"
        case .ai(let kind): return kind.title
        }
    }

    var symbol: String {
        switch self {
        case .linear: return "rectangle.tophalf.inset.filled"
        case .radial: return "circle.dashed.inset.filled"
        case .brush: return "paintbrush.pointed"
        case .luminance: return "sun.lefthalf.filled"
        case .color: return "eyedropper"
        case .ai(let kind):
            switch kind {
            case .subject: return "person.crop.rectangle"
            case .background: return "rectangle.dashed"
            case .people: return "person.2"
            case .sky: return "cloud.sun"
            }
        }
    }

    var aiKind: PhotoEditAIMaskKind? {
        if case .ai(let kind) = self { return kind }
        return nil
    }
}

struct PhotoEditMaskComponent: Codable, Hashable, Sendable, Identifiable {
    enum Operation: String, Codable, CaseIterable, Sendable, Identifiable {
        case add, subtract, intersect
        var id: String { rawValue }
        var title: String {
            switch self {
            case .add: return "Add"
            case .subtract: return "Subtract"
            case .intersect: return "Intersect"
            }
        }
    }

    var id: UUID
    var operation: Operation
    var shape: PhotoEditMaskShape
    var inverted: Bool
    /// 0...1
    var opacity: Double

    init(id: UUID = UUID(), operation: Operation = .add, shape: PhotoEditMaskShape, inverted: Bool = false, opacity: Double = 1) {
        self.id = id
        self.operation = operation
        self.shape = shape
        self.inverted = inverted
        self.opacity = opacity
    }
}

/// The mask of a local adjustment group.
struct PhotoEditMask: Codable, Hashable, Sendable {
    var components: [PhotoEditMaskComponent]
    /// Inverts the combined mask.
    var inverted: Bool

    init(components: [PhotoEditMaskComponent] = [], inverted: Bool = false) {
        self.components = components
        self.inverted = inverted
    }

    /// The AI masks the components need.
    var aiKinds: Set<PhotoEditAIMaskKind> {
        var kinds = Set(components.compactMap { $0.shape.aiKind })
        if kinds.contains(.background) || kinds.contains(.sky) { kinds.insert(.subject) }
        return kinds
    }
}
