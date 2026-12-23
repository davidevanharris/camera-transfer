import XCTest
import UIKit
@testable import CameraTransfer

/// Button labels read at 4.5:1 or more on their fill (WCAG AA for text), in light and dark, on every
/// background a bottom bar or card can sit on.
final class DSButtonContrastTests: XCTestCase {
    private let backgrounds: [UIColor] = [.systemBackground, .secondarySystemBackground,
                                          .systemGroupedBackground, .secondarySystemGroupedBackground]

    func testTintedButtonLabelReadsOnItsFillInLightAndDark() throws {
        let accent = try XCTUnwrap(UIColor(named: "AccentColor", in: Bundle(for: AppModel.self), compatibleWith: nil))
        for style in [UIUserInterfaceStyle.light, .dark] {
            let traits = UITraitCollection(userInterfaceStyle: style)
            let label = UIColor.dsTintedLabel.resolvedColor(with: traits)
            for background in backgrounds {
                let fill = Self.blend(accent.resolvedColor(with: traits), over: background.resolvedColor(with: traits),
                                      alpha: DSButtonStyle.tintedFillOpacity)
                let ratio = Self.contrast(label, fill)
                XCTAssertGreaterThanOrEqual(ratio, 4.5, "Finish (tinted) in \(style == .dark ? "dark" : "light") on \(background): \(ratio)")
            }
        }
    }

    // MARK: WCAG 2 relative luminance

    static func components(_ color: UIColor) -> (r: CGFloat, g: CGFloat, b: CGFloat, a: CGFloat) {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        color.getRed(&r, green: &g, blue: &b, alpha: &a)
        return (r, g, b, a)
    }

    static func blend(_ top: UIColor, over bottom: UIColor, alpha: Double) -> UIColor {
        let t = components(top), u = components(bottom), k = CGFloat(alpha)
        return UIColor(red: t.r * k + u.r * (1 - k), green: t.g * k + u.g * (1 - k), blue: t.b * k + u.b * (1 - k), alpha: 1)
    }

    static func luminance(_ color: UIColor) -> Double {
        let c = components(color)
        func channel(_ v: CGFloat) -> Double {
            let v = Double(min(max(v, 0), 1))
            return v <= 0.03928 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * channel(c.r) + 0.7152 * channel(c.g) + 0.0722 * channel(c.b)
    }

    static func contrast(_ a: UIColor, _ b: UIColor) -> Double {
        let la = luminance(a), lb = luminance(b)
        return (max(la, lb) + 0.05) / (min(la, lb) + 0.05)
    }
}
