import SwiftUI
import UIKit

// The app's design tokens: spacing, radii, colour roles and type. Everything is built from system
// fonts (Dynamic Type) and semantic system colours, so light, dark and Increase Contrast work.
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

/// Corner radii. Cards are 20 with 16 inner padding, so an element inside a card that hugs its
/// edge uses `Radius.inner` (20 - 16) and stays concentric.
enum Radius {
    static let card: CGFloat = 20
    static let inner: CGFloat = 4
    static let tile: CGFloat = 10
    static let field: CGFloat = 12
    static let thumbnail: CGFloat = 4
}

/// Minimum hit target (HIG).
enum HitTarget {
    static let minimum: CGFloat = 44
}

/// Colour roles. One restrained accent (the AccentColor asset) means "primary" or "active" only;
/// status colours always come with a symbol or a word, never alone.
extension Color {
    /// Screen background behind cards and grouped lists.
    static let dsBackground = Color(uiColor: .systemGroupedBackground)
    /// Card surface on `dsBackground`.
    static let dsSurface = Color(uiColor: .secondarySystemGroupedBackground)
    /// A surface inside a card (fields, wells).
    static let dsInset = Color(uiColor: .tertiarySystemFill)
    /// Fill of secondary buttons and chips.
    static let dsFill = Color(uiColor: .secondarySystemFill)
    static let dsSeparator = Color(uiColor: .separator)
    static let dsSuccess = Color(uiColor: .systemGreen)
    static let dsWarning = Color(uiColor: .systemOrange)
    static let dsDanger = Color(uiColor: .systemRed)
    /// Neutral backdrop of photo grids and viewers (photos are the most colourful thing on screen).
    static let dsPhotoBackdrop = Color(uiColor: .secondarySystemBackground)
    /// The label of a tinted button (accent on a light accent fill): the accent, a shade darker in light mode
    /// and lighter in dark mode, so the text reads at 4.5:1 or more on the fill (the accent itself was 4.07:1).
    static let dsTintedLabel = Color(uiColor: .dsTintedLabel)
}

extension UIColor {
    static let dsTintedLabel = UIColor { traits in
        traits.userInterfaceStyle == .dark ? UIColor(red: 0x5A / 255, green: 0xAA / 255, blue: 1, alpha: 1)
                                           : UIColor(red: 0, green: 0x58 / 255, blue: 0xB8 / 255, alpha: 1)
    }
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
    /// A large figure such as a battery level.
    static let dsFigure = Font.title2.weight(.semibold).monospacedDigit()
    /// Technical values (addresses, passwords, file names).
    static let dsCode = Font.body.monospaced()
}
