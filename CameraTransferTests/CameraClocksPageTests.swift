import SwiftUI
import UIKit
import XCTest
@testable import CameraTransfer

/// Settings › Camera Clocks was a blank page: its model was made in `onAppear` on a Group that was
/// empty until the model existed, so `onAppear` never ran.
@MainActor
final class CameraClocksPageTests: XCTestCase {
    func testThePageShowsItsListAfterAppearing() throws {
        let host = UIHostingController(rootView: NavigationStack { CameraClocksPage() })
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = host
        window.isHidden = false
        defer { window.isHidden = true }

        // The form is a collection view once the page has made its model.
        let deadline = Date().addingTimeInterval(5)
        var found = false
        while !found, Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
            host.view.layoutIfNeeded()
            found = Self.hasList(host.view)
        }
        XCTAssertTrue(found, "Camera Clocks stayed blank: no list appeared")
    }

    private static func hasList(_ view: UIView) -> Bool {
        if view is UICollectionView || view is UITableView { return true }
        return view.subviews.contains(where: hasList)
    }
}
