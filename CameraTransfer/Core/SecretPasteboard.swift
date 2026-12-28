import UIKit
import UniformTypeIdentifiers

/// Copies text that holds a secret (a camera's Wi-Fi password): this device only (no Universal Clipboard to
/// the person's other devices) and gone from the pasteboard after two minutes.
enum SecretPasteboard {
    static let lifetime: TimeInterval = 120

    static func options(now: Date = Date()) -> [UIPasteboard.OptionsKey: Any] {
        [.localOnly: true, .expirationDate: now.addingTimeInterval(lifetime)]
    }

    static func copy(_ text: String, to pasteboard: UIPasteboard = .general, now: Date = Date()) {
        pasteboard.setItems([[UTType.plainText.identifier: text]], options: options(now: now))
    }
}
