import Foundation

/// The "Library Tools" entry in the On iPhone tab's More menu. It opens the same screen as
/// Settings › Photos (Similar Photos, Library Check, Subject Albums, Favorites Not in an Album); that screen shows the explanation
/// that names "Full library (offline)" when access is add-only, so the entry is always there.
enum LibraryToolsEntry {
    static let title = "Library Tools"
    static let symbol = "wrench.and.screwdriver"

    /// What VoiceOver says after the title.
    static func accessibilityHint(hasFullLibrary: Bool) -> String {
        hasFullLibrary
            ? "Opens Similar Photos, Library Check, Subject Albums and Favorites Not in an Album."
            : "Opens Library Tools. They need \u{201C}\(PhotoAccessMode.fullLibrary.label)\u{201D}; the screen explains how to turn it on."
    }
}
