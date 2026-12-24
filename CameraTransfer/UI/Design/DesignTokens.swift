import SwiftUI
import UIKit

// The app's design tokens: spacing, radii, colour roles and type ("Instrument" look: black and graphite
// surfaces, monospaced readouts, small tracked section labels, one amber accent). Type is built from
// Dynamic Type text styles, so every size scales.
// Use these instead of literal numbers and colours in screens.

/// Spacing on a 4-point scale.
enum Spacing {
    static let xxs: CGFloat = 2
    static let xs: CGFloat = 4
    static let s: CGFloat = 8
    static let m: CGFloat = 12
    static let l: CGFloat = 16
    static let xl: CGFloat = 24
    static let xxl: CGFloat = 32
    /// Horizontal margin of scrolling screens built from cards.
    static let screen: CGFloat = 16
    /// Widest readable column on iPad (cards and forms are centred inside it).
    static let readableWidth: CGFloat = 720
}

/// Corner radii. The Instrument look uses slightly tighter corners than stock iOS: cards are 14 with
/// 16 inner padding, so an element inside a card that hugs its edge uses `Radius.inner` and stays close
/// to concentric.
enum Radius {
    static let card: CGFloat = 14
    static let inner: CGFloat = 4
    static let tile: CGFloat = 8
    static let field: CGFloat = 10
    static let thumbnail: CGFloat = 4
    /// Buttons: a rounded rectangle, not a capsule (instrument controls).
    static let button: CGFloat = 12
}

/// Minimum hit target (HIG).
enum HitTarget {
    static let minimum: CGFloat = 44
}

/// The Instrument palette: true black screens, graphite raised surfaces, hairline dividers and one warm
/// amber accent for primary actions and selection. The app is dark only (`InstrumentTheme.colorScheme`);
/// every value is fixed sRGB so `InstrumentPaletteTests` can check contrast without a trait collection.
enum InstrumentPalette {
    /// Screen background: true black.
    static let background = UIColor(red: 0, green: 0, blue: 0, alpha: 1)
    /// Raised surface (cards, grouped rows): cool graphite.
    static let surface = UIColor(red: 0x17 / 255, green: 0x18 / 255, blue: 0x1B / 255, alpha: 1)
    /// A surface inside a card (fields, wells).
    static let inset = UIColor(red: 0x22 / 255, green: 0x24 / 255, blue: 0x28 / 255, alpha: 1)
    /// Fill of secondary buttons and chips.
    static let fill = UIColor(red: 0x2A / 255, green: 0x2C / 255, blue: 0x31 / 255, alpha: 1)
    /// Hairline dividers.
    static let hairline = UIColor(white: 1, alpha: 0.14)
    /// The one accent: warm amber.
    static let accent = UIColor(red: 0xFF / 255, green: 0xB2 / 255, blue: 0x24 / 255, alpha: 1)
    /// Text and symbols on an accent fill (white on amber reads at about 1.9:1, so labels are near-black).
    static let onAccent = UIColor(red: 0x1A / 255, green: 0x12 / 255, blue: 0x00 / 255, alpha: 1)
    /// Primary text.
    static let label = UIColor(red: 0xF2 / 255, green: 0xF3 / 255, blue: 0xF5 / 255, alpha: 1)
    /// Secondary text (readout captions, subtitles): 4.5:1 or more on every surface above.
    static let secondaryLabel = UIColor(red: 0xA3 / 255, green: 0xA7 / 255, blue: 0xAE / 255, alpha: 1)
    /// Keep.
    static let success = UIColor(red: 0x30 / 255, green: 0xD1 / 255, blue: 0x58 / 255, alpha: 1)
    /// Warning: orange, redder than the amber accent so the two do not read alike (always with a symbol).
    static let warning = UIColor(red: 0xFF / 255, green: 0x8A / 255, blue: 0x3D / 255, alpha: 1)
    /// Reject / delete.
    static let danger = UIColor(red: 0xFF / 255, green: 0x5A / 255, blue: 0x4F / 255, alpha: 1)
}

/// The app's appearance: dark only. Applied at the root of every window and in sheets.
enum InstrumentTheme {
    static let colorScheme: ColorScheme = .dark
    /// The Appearance choice in Settings is hidden while the app is dark only (the stored value is kept).
    static let offersAppearanceChoice = false

    /// Navigation titles in SF Mono (the instrument-panel type), scaled with Dynamic Type. Called once at launch.
    @MainActor static func applyUIKitAppearance() {
        let large = UIFontMetrics(forTextStyle: .largeTitle)
            .scaledFont(for: UIFont.monospacedSystemFont(ofSize: 32, weight: .bold))
        let inline = UIFontMetrics(forTextStyle: .headline)
            .scaledFont(for: UIFont.monospacedSystemFont(ofSize: 17, weight: .semibold))
        let bar = UINavigationBar.appearance()
        bar.largeTitleTextAttributes = [.font: large]
        bar.titleTextAttributes = [.font: inline]
    }
}

/// Colour roles. One restrained accent (amber) means "primary" or "selected" only;
/// status colours always come with a symbol or a word, never alone.
extension Color {
    /// Screen background behind cards and grouped lists.
    static let dsBackground = Color(uiColor: InstrumentPalette.background)
    /// Card surface on `dsBackground`.
    static let dsSurface = Color(uiColor: InstrumentPalette.surface)
    /// A surface inside a card (fields, wells).
    static let dsInset = Color(uiColor: InstrumentPalette.inset)
    /// Fill of secondary buttons and chips.
    static let dsFill = Color(uiColor: InstrumentPalette.fill)
    static let dsSeparator = Color(uiColor: InstrumentPalette.hairline)
    static let dsSuccess = Color(uiColor: InstrumentPalette.success)
    static let dsWarning = Color(uiColor: InstrumentPalette.warning)
    static let dsDanger = Color(uiColor: InstrumentPalette.danger)
    /// The amber accent (same as the AccentColor asset).
    static let dsAccent = Color(uiColor: InstrumentPalette.accent)
    /// Text and symbols on an accent fill.
    static let dsOnAccent = Color(uiColor: InstrumentPalette.onAccent)
    /// Secondary text with guaranteed contrast on every Instrument surface.
    static let dsSecondaryLabel = Color(uiColor: InstrumentPalette.secondaryLabel)
    /// Neutral backdrop of photo grids and viewers (photos are the most colourful thing on screen).
    static let dsPhotoBackdrop = Color(uiColor: InstrumentPalette.background)
    /// The label of a tinted button (accent on a faint accent fill): the accent itself, which reads at
    /// well over 4.5:1 on the dark fill.
    static let dsTintedLabel = Color(uiColor: .dsTintedLabel)
}

extension UIColor {
    static let dsTintedLabel = InstrumentPalette.accent
}

/// What a status means. Each tone has a colour and a default symbol, so state is never shown by
/// colour alone.
enum StatusTone: Equatable {
    case neutral
    case active
    case success
    case warning
    case danger

    var color: Color {
        switch self {
        case .neutral: return .secondary
        case .active: return .accentColor
        case .success: return .dsSuccess
        case .warning: return .dsWarning
        case .danger: return .dsDanger
        }
    }

    var symbol: String {
        switch self {
        case .neutral: return "circle"
        case .active: return "circle.dotted.circle"
        case .success: return "checkmark.circle.fill"
        case .warning: return "exclamationmark.triangle.fill"
        case .danger: return "xmark.octagon.fill"
        }
    }
}

/// Type roles on top of Dynamic Type text styles (never below 11 pt, no light weights).
extension Font {
    /// A card's title.
    static let dsCardTitle = Font.headline
    /// Body text inside cards.
    static let dsBody = Font.body
    /// Secondary lines (subtitles, explanations).
    static let dsSecondary = Font.subheadline
    /// Small print (footnotes, timestamps).
    static let dsFootnote = Font.footnote
    /// A large figure such as a battery level: a monospaced readout.
    static let dsFigure = Font.system(.title2, design: .monospaced).weight(.semibold)
    /// Technical values (addresses, passwords, file names).
    static let dsCode = Font.body.monospaced()
}

// MARK: - Instrument type

/// Readout sizes: monospaced figures that scale with Dynamic Type.
enum ReadoutSize {
    /// Inline figures in rows and captions.
    case caption
    /// Figures in body text and list rows.
    case body
    /// A card's headline figure.
    case figure
    /// A hero figure (a big count on a tile).
    case hero

    var textStyle: Font.TextStyle {
        switch self {
        case .caption: return .caption
        case .body: return .subheadline
        case .figure: return .title3
        case .hero: return .largeTitle
        }
    }

    var weight: Font.Weight {
        switch self {
        case .caption, .body: return .medium
        case .figure, .hero: return .semibold
        }
    }
}

extension Font {
    /// A monospaced readout (counts, percentages, shutter speeds, times, frame numbers, file names).
    static func dsReadout(_ size: ReadoutSize = .body) -> Font {
        .system(size.textStyle, design: .monospaced).weight(size.weight)
    }
    /// Small uppercase tracked section label.
    static let dsSectionLabel = Font.caption.weight(.semibold)
}

extension View {
    /// Shows text as an instrument readout: SF Mono at a Dynamic Type size.
    func readout(_ size: ReadoutSize = .body) -> some View {
        font(.dsReadout(size))
    }

    /// Small uppercase tracked label above a group (Instrument section label).
    func sectionLabel() -> some View {
        modifier(SectionLabelStyle())
    }

    /// A hairline divider under the view.
    func hairlineBelow() -> some View {
        overlay(alignment: .bottom) { Rectangle().fill(Color.dsSeparator).frame(height: 0.5) }
    }
}

struct SectionLabelStyle: ViewModifier {
    func body(content: Content) -> some View {
        content
            .font(.dsSectionLabel)
            .textCase(.uppercase)
            .tracking(1.1)
            .foregroundStyle(Color.dsSecondaryLabel)
            .accessibilityAddTraits(.isHeader)
    }
}
