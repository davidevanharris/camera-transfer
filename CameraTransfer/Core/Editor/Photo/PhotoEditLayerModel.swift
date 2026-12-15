import Foundation

// Retouching operations and overlay layers of the recipe. Both are descriptions (positions,
// sizes, text), never pixels: an image layer refers to a copy of its image kept with the edits in
// Application Support (`PhotoEditStore.layerImageURL`).

/// One retouching step, applied to the original pixels before the adjustments.
struct PhotoEditRetouchOperation: Codable, Hashable, Sendable, Identifiable {
    enum Kind: String, Codable, CaseIterable, Sendable, Identifiable {
        /// Copies texture from `source`, keeping the target's own colour and brightness.
        case heal
        /// Copies `source` exactly.
        case clone
        /// Heal with a source the app chooses nearby.
        case spot
        /// Removes red from pupils inside the circle.
        case redEye
        var id: String { rawValue }

        var title: String {
            switch self {
            case .heal: return "Heal"
            case .clone: return "Clone"
            case .spot: return "Spot Removal"
            case .redEye: return "Red Eye"
            }
        }

        var symbol: String {
            switch self {
            case .heal: return "bandage"
            case .clone: return "square.on.square.dashed"
            case .spot: return "smallcircle.filled.circle"
            case .redEye: return "eye"
            }
        }
    }

    var id: UUID
    var kind: Kind
    /// Centre of the area repaired (normalised, original photo).
    var target: PhotoEditPoint
    /// Centre of the area copied from (heal, clone, spot).
    var source: PhotoEditPoint?
    /// Radius as a fraction of the photo's longer side.
    var radius: Double
    /// 0...1 soft edge.
    var feather: Double
    /// 0...1
    var opacity: Double

    init(id: UUID = UUID(), kind: Kind, target: PhotoEditPoint, source: PhotoEditPoint? = nil,
         radius: Double = 0.02, feather: Double = 0.5, opacity: Double = 1) {
        self.id = id
        self.kind = kind
        self.target = target
        self.source = source
        self.radius = radius
        self.feather = feather
        self.opacity = opacity
    }
}

/// Blend modes of layers (Core Image compositing filters).
enum PhotoEditBlendMode: String, Codable, CaseIterable, Sendable, Identifiable {
    case normal, multiply, screen, overlay, softLight, hardLight, darken, lighten, colorDodge, colorBurn
    case difference, exclusion, hue, saturation, color, luminosity, linearDodge, linearBurn

    var id: String { rawValue }

    var title: String {
        switch self {
        case .normal: return "Normal"
        case .multiply: return "Multiply"
        case .screen: return "Screen"
        case .overlay: return "Overlay"
        case .softLight: return "Soft Light"
        case .hardLight: return "Hard Light"
        case .darken: return "Darken"
        case .lighten: return "Lighten"
        case .colorDodge: return "Color Dodge"
        case .colorBurn: return "Color Burn"
        case .difference: return "Difference"
        case .exclusion: return "Exclusion"
        case .hue: return "Hue"
        case .saturation: return "Saturation"
        case .color: return "Color"
        case .luminosity: return "Luminosity"
        case .linearDodge: return "Linear Dodge (Add)"
        case .linearBurn: return "Linear Burn"
        }
    }

    /// The Core Image filter (inputImage over inputBackgroundImage).
    var filterName: String {
        switch self {
        case .normal: return "CISourceOverCompositing"
        case .multiply: return "CIMultiplyBlendMode"
        case .screen: return "CIScreenBlendMode"
        case .overlay: return "CIOverlayBlendMode"
        case .softLight: return "CISoftLightBlendMode"
        case .hardLight: return "CIHardLightBlendMode"
        case .darken: return "CIDarkenBlendMode"
        case .lighten: return "CILightenBlendMode"
        case .colorDodge: return "CIColorDodgeBlendMode"
        case .colorBurn: return "CIColorBurnBlendMode"
        case .difference: return "CIDifferenceBlendMode"
        case .exclusion: return "CIExclusionBlendMode"
        case .hue: return "CIHueBlendMode"
        case .saturation: return "CISaturationBlendMode"
        case .color: return "CIColorBlendMode"
        case .luminosity: return "CILuminosityBlendMode"
        case .linearDodge: return "CIAdditionCompositing"
        case .linearBurn: return "CILinearBurnBlendMode"
        }
    }
}

/// An RGBA colour (0...1, sRGB).
struct PhotoEditColor: Codable, Hashable, Sendable {
    var red: Double
    var green: Double
    var blue: Double
    var alpha: Double

    init(red: Double, green: Double, blue: Double, alpha: Double = 1) {
        self.red = red
        self.green = green
        self.blue = blue
        self.alpha = alpha
    }

    static let white = PhotoEditColor(red: 1, green: 1, blue: 1)
    static let black = PhotoEditColor(red: 0, green: 0, blue: 0)
}

struct PhotoEditTextContent: Codable, Hashable, Sendable {
    enum Alignment: String, Codable, CaseIterable, Sendable { case leading, centre, trailing }
    var text: String
    /// A font name, or "system" for the system font.
    var fontName: String
    var bold: Bool
    var italic: Bool
    /// Text size as a fraction of the photo's shorter side.
    var size: Double
    var color: PhotoEditColor
    var alignment: Alignment
    var shadow: Bool

    init(text: String = "Text", fontName: String = "system", bold: Bool = true, italic: Bool = false, size: Double = 0.06,
         color: PhotoEditColor = .white, alignment: Alignment = .centre, shadow: Bool = true) {
        self.text = text
        self.fontName = fontName
        self.bold = bold
        self.italic = italic
        self.size = size
        self.color = color
        self.alignment = alignment
        self.shadow = shadow
    }
}

struct PhotoEditShapeContent: Codable, Hashable, Sendable {
    enum Kind: String, Codable, CaseIterable, Sendable, Identifiable {
        case rectangle, ellipse, line, arrow
        var id: String { rawValue }
        var title: String { rawValue.capitalized }
    }
    var kind: Kind
    var stroke: PhotoEditColor
    var fill: PhotoEditColor?
    /// Line width as a fraction of the photo's shorter side.
    var lineWidth: Double

    init(kind: Kind = .rectangle, stroke: PhotoEditColor = .white, fill: PhotoEditColor? = nil, lineWidth: Double = 0.006) {
        self.kind = kind
        self.stroke = stroke
        self.fill = fill
        self.lineWidth = lineWidth
    }
}

struct PhotoEditImageContent: Codable, Hashable, Sendable {
    /// File name inside the edit store's layer image folder.
    var fileName: String
    /// Remove the background (Vision foreground mask) of the layer image.
    var removeBackground: Bool

    init(fileName: String, removeBackground: Bool = false) {
        self.fileName = fileName
        self.removeBackground = removeBackground
    }
}

enum PhotoEditLayerContent: Codable, Hashable, Sendable {
    case text(PhotoEditTextContent)
    case shape(PhotoEditShapeContent)
    case image(PhotoEditImageContent)

    var symbol: String {
        switch self {
        case .text: return "textformat"
        case .shape: return "square.on.circle"
        case .image: return "photo"
        }
    }
}

/// A layer placed on the photo: centre, size (fractions of the photo's width and height) and
/// rotation in the original photo's coordinates.
struct PhotoEditLayer: Codable, Hashable, Sendable, Identifiable {
    var id: UUID
    var name: String
    var isVisible: Bool
    var opacity: Double
    var blendMode: PhotoEditBlendMode
    var content: PhotoEditLayerContent
    var centre: PhotoEditPoint
    var width: Double
    var height: Double
    var rotation: Double

    init(id: UUID = UUID(), name: String, isVisible: Bool = true, opacity: Double = 1, blendMode: PhotoEditBlendMode = .normal,
         content: PhotoEditLayerContent, centre: PhotoEditPoint = .centre, width: Double = 0.5, height: Double = 0.2, rotation: Double = 0) {
        self.id = id
        self.name = name
        self.isVisible = isVisible
        self.opacity = opacity
        self.blendMode = blendMode
        self.content = content
        self.centre = centre
        self.width = width
        self.height = height
        self.rotation = rotation
    }
}
