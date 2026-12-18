import SwiftUI
import UIKit
import Observation

/// A sheet that always opens when asked.
///
/// With a plain `@State` flag, a request that SwiftUI drops (asked for while the previous sheet was
/// still leaving, or while the screen behind was being rebuilt) leaves the flag true with no sheet on
/// screen, and every later tap sets a flag that is already true: nothing ever opens again.
///
/// The gate presents by a token that is new for every request, so every tap is a change SwiftUI must
/// act on. A little later it asks UIKit whether anything is really presented, and asks again (twice at
/// most) when nothing is. It does not rely on the sheet content's appear and disappear callbacks.
@MainActor
@Observable
final class SheetGate {
    struct Token: Identifiable, Equatable {
        let id = UUID()
    }

    var token: Token?
    @ObservationIgnored let probe = PresentationProbe.Box()
    /// UIKit's answer: something is presented over the screen that owns the gate. Replaced in tests.
    @ObservationIgnored lazy var isPresentingNow: () -> Bool = { [probe] in probe.isPresenting }
    /// Runs the check a little later; replaced in tests.
    @ObservationIgnored var later: (@escaping @MainActor () -> Void) -> Void = { work in
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 900_000_000)
            work()
        }
    }

    var isPresented: Bool { token != nil }

    var binding: Binding<Token?> {
        Binding(get: { self.token }, set: { self.token = $0 })
    }

    func open() {
        present(retries: 2)
    }

    func close() {
        token = nil
    }

    private func present(retries: Int) {
        let asked = Token()
        token = asked
        later { [weak self] in
            // Closed or asked again meanwhile: that request has its own check.
            guard let self, self.token == asked, retries > 0, !self.isPresentingNow() else { return }
            self.present(retries: retries - 1)
        }
    }
}

/// Lets `SheetGate` ask UIKit whether a sheet is on screen. Put it in the background of the view that
/// owns the sheet: `.background(PresentationProbe(box: gate.probe))`.
struct PresentationProbe: UIViewControllerRepresentable {
    @MainActor
    final class Box {
        weak var controller: UIViewController?

        /// True when unknown (no controller yet): the gate must not ask twice for a sheet that is showing.
        var isPresenting: Bool {
            guard let controller else { return true }
            return controller.presentedViewController != nil
        }
    }

    let box: Box

    func makeUIViewController(context: Context) -> UIViewController {
        let controller = UIViewController()
        controller.view.isUserInteractionEnabled = false
        controller.view.isAccessibilityElement = false
        controller.view.backgroundColor = .clear
        box.controller = controller
        return controller
    }

    func updateUIViewController(_ controller: UIViewController, context: Context) {
        box.controller = controller
    }
}
