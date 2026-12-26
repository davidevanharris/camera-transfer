import Foundation

// The words behind the "i" buttons of the photo editor and its Save sheet: what a control is, when to
// use it and what to choose if unsure. All in one place (pure, for tests): every statement here must be
// true of what the editor and `PhotoEditExporter` actually do.

enum EditHelpTopic: String, CaseIterable, Identifiable, Sendable {
    // Save sheet
    case saveDestination
    case format
    case quality
    case tenBit
    case sixteenBit
    case colorSpace
    case size
    case metadata
    case favoriteNewPhoto
    case editedFile
    // Editor tool sections
    case rawDevelop
    case light
    case color
    case curve
    case hsl
    case grading
    case blackWhite
    case levels
    case detail
    case effects
    case optics
    case geometry
    case masks
    case retouch
    case layers

    var id: String { rawValue }

    /// The topic for a tool section's header.
    static func section(_ section: PhotoEditSection) -> EditHelpTopic {
        switch section {
        case .rawDevelop: return .rawDevelop
        case .light: return .light
        case .color: return .color
        case .curve: return .curve
        case .hsl: return .hsl
        case .grading: return .grading
        case .blackWhite: return .blackWhite
        case .levels: return .levels
        case .detail: return .detail
        case .effects: return .effects
        case .optics: return .optics
        case .geometry: return .geometry
        case .local: return .masks
        case .retouch: return .retouch
        case .layers: return .layers
        }
    }

    /// The topic for the bit-depth switch of a format ("10-bit" for HEIC, "16-bit" for PNG and TIFF).
    static func deepColor(_ format: PhotoEditExportOptions.Format) -> EditHelpTopic? {
        switch format {
        case .heic: return .tenBit
        case .png, .tiff: return .sixteenBit
        case .jpeg: return nil
        }
    }

    var title: String {
        switch self {
        case .saveDestination: return "New Photo or Original"
        case .format: return "File Format"
        case .quality: return "Quality"
        case .tenBit: return "10-bit"
        case .sixteenBit: return "16-bit"
        case .colorSpace: return "Color Space"
        case .size: return "Size"
        case .metadata: return "Metadata"
        case .favoriteNewPhoto: return "Favorite the New Photo"
        case .editedFile: return "RAW or JPEG"
        case .rawDevelop: return "RAW Develop"
        case .light: return "Light"
        case .color: return "Color"
        case .curve: return "Tone Curve"
        case .hsl: return "Hue, Saturation, Luminance"
        case .grading: return "Color Grading"
        case .blackWhite: return "Black & White"
        case .levels: return "Levels"
        case .detail: return "Detail"
        case .effects: return "Vignette and Grain"
        case .optics: return "Lens Corrections"
        case .geometry: return "Crop and Geometry"
        case .masks: return "Masks"
        case .retouch: return "Retouch"
        case .layers: return "Layers"
        }
    }

    var body: String {
        switch self {
        case .saveDestination:
            return "Save as New Photo adds a copy to Photos; the original is not touched. "
                + "Save to Original changes the photo itself, but Photos keeps the original: choose Revert in Photos to undo it. "
                + "Export to Files writes a file and changes nothing else. If unsure, save a new photo."
        case .format:
            return "HEIC is small and high quality; most Apple devices and recent apps open it. "
                + "JPEG opens everywhere and is best for sharing. "
                + "PNG and TIFF lose nothing and can keep a transparent background, but the files are much larger. "
                + "If unsure, use HEIC, or JPEG to share."
        case .quality:
            return "How much detail HEIC and JPEG keep when they compress the photo. "
                + "Lower numbers make smaller files with more visible artefacts in fine detail and smooth skies. "
                + "90 is hard to tell from 100 at a fraction of the size; use 100 only for prints."
        case .tenBit:
            return "8-bit stores 256 levels per colour; 10-bit stores 1,024. "
                + "That gives smoother skies and gradients (less banding) and more room to edit again later. "
                + "It helps most when the original has more than 8 bits, such as a RAW or a 10-bit HEIF; from a JPEG it adds little. "
                + "Files are a little larger, and some older apps and websites cannot open 10-bit HEIC. "
                + "Turn it on for RAW or HEIF photos you may edit again or print; leave it off to share."
        case .sixteenBit:
            return "8-bit stores 256 levels per colour; 16-bit stores 65,536. "
                + "It is for handing a TIFF or PNG to a desktop editor or a print lab, and helps most from a RAW original; from a JPEG it adds little. "
                + "The files are very large, about twice an 8-bit TIFF or PNG. "
                + "For everyday use, 10-bit HEIC is enough."
        case .colorSpace:
            return "The range of colours the file can hold. "
                + "Display P3 matches the screens of recent iPhones, iPads and Macs and keeps vivid reds and greens. "
                + "sRGB is the web standard: use it for websites and older or non-Apple devices. "
                + "Adobe RGB (1998) is for print shops that ask for it. If unsure, keep Display P3."
        case .size:
            return "The length of the photo's longer side in pixels. "
                + "Full Size keeps every pixel the edit has; smaller sizes make smaller files that are quicker to send. "
                + "A photo is never enlarged. 2048 px is plenty for screens and messages; keep Full Size for prints."
        case .metadata:
            return "The details stored inside the file: camera, lens, settings, date and, if the photo has one, where it was taken. "
                + "All Except Location removes the place but keeps the rest. None keeps only what is needed to show the photo. "
                + "Remove the location before sharing publicly."
        case .favoriteNewPhoto:
            return "Marks the copy as a Favorite as it is added to Photos, so it shows in Favorites. "
                + "The original's Favorite mark is not changed. The app remembers this choice for the next save."
        case .editedFile:
            return "A camera's RAW+JPEG pair is one item in Photos with two files. "
                + "The RAW holds more highlight, shadow and colour detail, so it has the most room to edit; the JPEG is the camera's finished look. "
                + "When an item has both, you can switch, and your choice is used for the next photos too. "
                + "Save to Original works only on the main file (usually the JPEG); from the RAW, save a new photo."
        case .rawDevelop:
            return "Settings of the RAW decoder, applied as the RAW file is turned into a picture. "
                + "Temperature and Tint set the white balance; RAW Exposure and the recovery slider use the extra highlight and shadow detail the RAW holds. "
                + "Start here for a RAW photo, then use the other tools."
        case .light:
            return "Exposure brightens or darkens everything. Highlights and Shadows change only the bright or dark areas; "
                + "Whites and Blacks set the brightest and darkest points. "
                + "Brilliance lifts shadows while holding highlights. Start with Exposure, then recover Highlights and lift Shadows."
        case .color:
            return "Temperature makes the photo cooler (blue) or warmer (yellow); Tint moves it between green and magenta. "
                + "Vibrance strengthens muted colours more than strong ones, so skin stays natural; Saturation strengthens all colours evenly. "
                + "Prefer Vibrance. Pick Neutral Color sets white balance from something grey or white."
        case .curve:
            return "A line from dark (left) to bright (right). Raise a point to brighten those tones, lower it to darken them. "
                + "A gentle S shape adds contrast. The Red, Green and Blue channels change one colour only; use them for colour casts."
        case .hsl:
            return "Changes one colour range at a time. Hue shifts the colour (for example, green leaves towards yellow), "
                + "Saturation makes it stronger or weaker, and Luminance makes it brighter or darker. "
                + "Useful for skies, foliage and skin; small moves look most natural."
        case .grading:
            return "Adds a colour tint to the shadows, midtones or highlights separately, for a mood or a film look "
                + "(for example, blue shadows and warm highlights). Blending sets how much the ranges overlap; "
                + "Balance moves the split between shadows and highlights. Keep saturation low."
        case .blackWhite:
            return "Turns the photo into black and white. Each colour slider sets how bright that colour becomes in grey, "
                + "so you can darken a blue sky or brighten skin. Try darkening Blue for dramatic skies."
        case .levels:
            return "Input Black and Input White set which tones become pure black and pure white; Midtones brightens or darkens the middle. "
                + "Output Black and White limit the darkest and brightest tones, which fades the photo. "
                + "Clipping shows areas that are pure white (red) or pure black (blue)."
        case .detail:
            return "Sharpening strengthens edges; Masking keeps it off smooth areas such as sky. "
                + "Clarity and Texture add contrast to mid-size and fine detail. Dehaze removes or adds haze. "
                + "Noise Reduction smooths grain from high ISO. Judge these at 100%: pinch in on the photo."
        case .effects:
            return "Vignette darkens (or lightens) the corners to draw the eye to the middle; Midpoint and Feather set how far in and how soft. "
                + "Grain adds film-like texture. Both apply to the whole frame; use them lightly."
        case .optics:
            return "Chromatic Aberration removes coloured fringes along high-contrast edges near the corners. "
                + "Distortion straightens lines that bow outwards (barrel) or inwards (pincushion); it is an approximate correction. "
                + "Use them when straight lines or edges look wrong."
        case .geometry:
            return "Crop, rotate, flip and straighten. Vertical and Horizontal fix converging lines, such as buildings that lean back; "
                + "Auto Straighten and Auto Perspective try it for you. "
                + "The crop is kept with the edit in this app, so you can change it later; a saved copy keeps the crop it had."
        case .masks:
            return "A mask limits adjustments to part of the photo: a gradient, an ellipse, a brush, a range of tones or colours, "
                + "or what Vision on this device finds (subject, background, people, an estimated sky). "
                + "Choose a mask, then move the sliders. Overlay shows where it applies."
        case .retouch:
            return "Heal copies texture from another spot and blends it in; Clone copies it exactly. "
                + "Spot Removal picks a nearby source for you, for dust and blemishes. Red Eye removes red from pupils. "
                + "Use small circles for the most natural result."
        case .layers:
            return "Text, shapes and pictures placed over the photo, such as a title, a watermark or an arrow. "
                + "Each layer can be moved, resized and blended with the photo. They are flattened into the saved photo; the original is not changed."
        }
    }
}
