import SwiftUI
import UIKit
import XCTest
@testable import CameraTransfer

/// Cull's bottom bar (Review and Finish…) must never be wider than the space it is given, at any text size
/// and after it has been wider (landscape, an iPad column). A bar wider than the screen pushed the whole burst
/// list wider too, cut off on both sides.
@MainActor
final class CullBottomBarWidthTests: XCTestCase {
    /// An iPad column at its narrowest, a narrow window, the smallest iPhone's width and standard ones.
    private let widths: [CGFloat] = [300, 320, 343, 375, 393]
    private let sizes: [DynamicTypeSize] = [.xSmall, .large, .xxxLarge, .accessibility1, .accessibility3, .accessibility5]

    private func pair() -> CullBottomActionPair {
        CullBottomActionPair(primary: BottomPairAction(title: "Review", symbol: "play.fill") {},
                             secondary: BottomPairAction(title: CullFinishWording.buttonTitle) {})
    }

    /// The bar as the burst list shows it: under content, in a bottom inset.
    private func screen(_ size: DynamicTypeSize) -> some View {
        Color.clear
            .frame(height: 300)
            .safeAreaInset(edge: .bottom, spacing: 0) {
                BottomActionBar { self.pair() }
            }
            .environment(\.dynamicTypeSize, size)
    }

    private func fittingWidth<V: View>(_ view: V, in width: CGFloat) -> CGFloat {
        UIHostingController(rootView: view).sizeThatFits(in: CGSize(width: width, height: 2000)).width
    }

    func testThePairNeverAsksForMoreThanItsWidth() {
        for size in sizes {
            for width in widths {
                let fitted = fittingWidth(pair().environment(\.dynamicTypeSize, size), in: width)
                XCTAssertLessThanOrEqual(fitted, width + 0.5, "pair at \(size) in \(width)")
            }
        }
    }

    func testTheScreenWithItsBarNeverGrowsWiderThanItsWidth() {
        for size in sizes {
            for width in widths {
                let fitted = fittingWidth(screen(size), in: width)
                XCTAssertLessThanOrEqual(fitted, width + 0.5, "screen at \(size) in \(width)")
            }
        }
    }

    /// Wide first (landscape or an iPad column), then narrow: the buttons follow the narrow width.
    func testNarrowAfterWide() {
        for size in [DynamicTypeSize.large, .xxxLarge] {
            let host = UIHostingController(rootView: screen(size))
            let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 800, height: 400))
            window.rootViewController = host
            window.isHidden = false
            host.view.layoutIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.2))
            for width in [CGFloat(375), 320] {
                window.frame = CGRect(x: 0, y: 0, width: width, height: 700)
                host.view.frame = window.bounds
                host.view.setNeedsLayout()
                host.view.layoutIfNeeded()
                RunLoop.main.run(until: Date().addingTimeInterval(0.2))
                host.view.layoutIfNeeded()
                XCTAssertLessThanOrEqual(host.sizeThatFits(in: CGSize(width: width, height: 2000)).width, width + 0.5,
                                         "\(size) at \(width) after 800")
            }
            window.isHidden = true
        }
    }

    func testWidthForAnOffer() {
        XCTAssertEqual(BottomActionPairRow.width(for: 320), 320)
        XCTAssertEqual(BottomActionPairRow.width(for: 900), CGFloat(BottomActionPairLayout.maxWidth))
        XCTAssertEqual(BottomActionPairRow.width(for: .infinity), CGFloat(BottomActionPairLayout.maxWidth))
        XCTAssertEqual(BottomActionPairRow.width(for: nil), BottomActionPairRow.fallbackWidth)
    }
}
