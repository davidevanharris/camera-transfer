import Foundation
import GameController
import Observation

/// Whether a hardware keyboard is attached, so key letters ("Keep (P)") appear on buttons only when
/// they can be used. Touch-only devices never see them; the shortcuts sheet lists them always.
@MainActor
@Observable
final class HardwareKeyboard {
    static let shared = HardwareKeyboard()

    private(set) var isConnected = GCKeyboard.coalesced != nil
    @ObservationIgnored private var observers: [NSObjectProtocol] = []

    private init() {
        let center = NotificationCenter.default
        for name in [Notification.Name.GCKeyboardDidConnect, .GCKeyboardDidDisconnect] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.isConnected = GCKeyboard.coalesced != nil
                }
            })
        }
    }

    /// Pure, for tests: "Keep (P)" with a keyboard, "Keep" without.
    nonisolated static func title(_ title: String, shortcut: String, keyboard: Bool) -> String {
        keyboard ? "\(title) (\(shortcut))" : title
    }
}
