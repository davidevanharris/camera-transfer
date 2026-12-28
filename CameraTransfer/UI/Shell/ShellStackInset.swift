import SwiftUI
import UIKit

// Why the Undo message and the activity pill sat over screens' own buttons (Import's Done, every bottom
// bar): the shell's row is a SwiftUI `safeAreaInset` around the tab, but each tab's screens live in a
// navigation stack (a UIKit navigation or split view controller). Those screens take their safe area
// from UIKit, which never hears of a SwiftUI inset outside the stack, so their bottom bars and lists
// stayed where they were and the row was drawn over them (seen in the simulator: Done did not move when
// the Undo message appeared). The fix reserves the row's space where UIKit does hear of it: the stack's
// `additionalSafeAreaInsets`. Every screen in the stack, pushed or not, at every size and orientation,
// then lays out its bar above the row. The amount is measured, never assumed, so if a future iOS passes
// the SwiftUI inset through itself nothing is added twice.

enum ShellStackInsetRule {
    /// The extra bottom inset a stack needs so nothing in it sits under the shell's row.
    /// - rowTop: the top of the row in window coordinates; nil when nothing that blocks is shown.
    /// - stackBottom: the bottom of the stack's view in window coordinates.
    /// - stackSafeBottom: the stack's current bottom safe-area inset, `currentAdditional` included.
    static func additionalBottom(rowTop: CGFloat?, stackBottom: CGFloat, stackSafeBottom: CGFloat,
                                 currentAdditional: CGFloat) -> CGFloat {
        guard let rowTop, rowTop.isFinite, stackBottom.isFinite else { return 0 }
        let needed = max(0, stackBottom - rowTop)
        let base = max(0, stackSafeBottom - currentAdditional)
        let extra = max(0, needed - base)
        return (extra * 2).rounded(.up) / 2
    }

    /// The stacks a tab's screens live in: the first navigation or split view controller on each branch
    /// under `root` (not inside one already, which the outer one covers), and only those on screen (a
    /// tab that is not shown keeps its own value until it is).
    @MainActor
    static func stacks(under root: UIViewController) -> [UIViewController] {
        var found: [UIViewController] = []
        var queue = root.children
        while !queue.isEmpty {
            let controller = queue.removeFirst()
            if controller is UINavigationController || controller is UISplitViewController {
                if controller.viewIfLoaded?.window != nil { found.append(controller) }
            } else {
                queue.append(contentsOf: controller.children)
            }
        }
        return found
    }
}

/// Placed behind the shell's row (`ShellBottomAccessory`, the Settings sheet's Undo message): it takes the
/// row's own frame, so it knows where the row is in the same window coordinates as the stacks, and gives
/// the stacks beside it the bottom inset the row needs.
struct ShellStackInset: UIViewControllerRepresentable {
    /// Whether the row draws something over the screen now (`ShellBottomAccessory.reserves`).
    let reserves: Bool

    func makeUIViewController(context: Context) -> Controller { Controller() }

    func updateUIViewController(_ controller: Controller, context: Context) {
        controller.reserves = reserves
        controller.apply()
        // Stacks made in this same update are not in the window yet; the row may still be moving in.
        DispatchQueue.main.async { controller.apply() }
    }

    static func dismantleUIViewController(_ controller: Controller, coordinator: ()) {
        controller.reserves = false
        controller.apply()
    }

    final class Controller: UIViewController {
        var reserves = false
        /// Tests: the row's top instead of this view's place.
        var rowTopOverride: CGFloat?

        /// The row's top in window coordinates; nil when nothing is drawn over the screen.
        var rowTop: CGFloat? {
            guard reserves else { return nil }
            if let rowTopOverride { return rowTopOverride }
            guard let view = viewIfLoaded, view.window != nil else { return nil }
            return view.convert(view.bounds, to: nil).minY
        }

        override func loadView() {
            let view = UIView()
            view.isUserInteractionEnabled = false
            view.backgroundColor = .clear
            self.view = view
        }

        override func viewDidLayoutSubviews() {
            super.viewDidLayoutSubviews()
            apply()
        }

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            apply()
        }

        override func willMove(toParent parent: UIViewController?) {
            if parent == nil {
                // Leaving: what it reserved goes with it.
                reserves = false
                apply()
            }
            super.willMove(toParent: parent)
        }

        func apply() {
            guard let root = parent else { return }
            let top = rowTop
            for stack in ShellStackInsetRule.stacks(under: root) {
                guard let view = stack.viewIfLoaded else { continue }
                let bottom = view.convert(view.bounds, to: nil).maxY
                let extra = ShellStackInsetRule.additionalBottom(rowTop: top, stackBottom: bottom,
                                                                 stackSafeBottom: view.safeAreaInsets.bottom,
                                                                 currentAdditional: stack.additionalSafeAreaInsets.bottom)
                if abs(stack.additionalSafeAreaInsets.bottom - extra) > 0.5 {
                    stack.additionalSafeAreaInsets.bottom = extra
                }
            }
        }
    }
}
