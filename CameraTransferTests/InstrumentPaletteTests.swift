import XCTest
import UIKit
@testable import CameraTransfer

/// The Instrument palette keeps WCAG contrast: 4.5:1 for text, 3:1 for large or bold text and symbols.
/// The app is dark only, so every pair is text on a dark surface.
final class InstrumentPaletteTests: XCTestCase {
    private typealias P = InstrumentPalette
    private let surfaces: [(String, UIColor)] = [("background", P.background), ("surface", P.surface),
                                                 ("inset", P.inset), ("fill", P.fill)]

    private func ratio(_ a: UIColor, _ b: UIColor) -> Double { DSButtonContrastTests.contrast(a, b) }

    func testBodyTextReadsOnEverySurface() {
        for (name, surface) in surfaces {
            XCTAssertGreaterThanOrEqual(ratio(P.label, surface), 4.5, "label on \(name)")
            XCTAssertGreaterThanOrEqual(ratio(P.secondaryLabel, surface), 4.5, "secondary label on \(name)")
        }
    }

    func testAccentReadsAsTextOnEverySurface() {
        for (name, surface) in surfaces {
            XCTAssertGreaterThanOrEqual(ratio(P.accent, surface), 4.5, "amber text on \(name)")
        }
    }

    func testStatusColoursReadOnEverySurface() {
        for (name, surface) in surfaces {
            XCTAssertGreaterThanOrEqual(ratio(P.success, surface), 4.5, "keep green on \(name)")
            XCTAssertGreaterThanOrEqual(ratio(P.warning, surface), 4.5, "warning on \(name)")
            XCTAssertGreaterThanOrEqual(ratio(P.danger, surface), 4.5, "reject red on \(name)")
        }
    }

    func testLabelOnAccentFill() {
        XCTAssertGreaterThanOrEqual(ratio(P.onAccent, P.accent), 4.5, "primary button label on amber")
    }

    func testSurfacesAreDistinguishableFromTheBlackBackground() {
        // Raised surfaces also carry a hairline edge; the fill alone only needs to be visibly lighter.
        XCTAssertGreaterThan(ratio(P.surface, P.background), 1.1)
        XCTAssertGreaterThan(ratio(P.fill, P.surface), 1.1)
    }

    func testTheAppIsDarkOnly() {
        XCTAssertEqual(InstrumentTheme.colorScheme, .dark)
    }
}
