import Foundation

/// Choices the owner has not made yet (design spec v2 "OPEN"), each behind one constant so it can be
/// switched in one place. Everything is built with option A as drawn.
enum ShellOptions {
    /// Tab names: Import · Cull · In This App (what is kept in this app, not in Photos) · Learn. The same
    /// on iPhone and iPad: "On iPhone" read like the photo library.
    static let importTabTitle = "Import"
    static let cullTabTitle = "Cull"
    static func onDeviceTabTitle(device: String) -> String { "In This App" }
    static let learnTabTitle = "Learn"

    /// Settings depth, option A: Settings sits in the root More menu (with History, What's New, Help).
    /// false: a gear button on each tab root, as before.
    static let settingsInMoreMenu = true

    /// Accent, option A: light #0066D6; dark text #4DA3FF / fill #0A84FF. One asset holds one dark value:
    /// it is #0A84FF, because white button labels on #4DA3FF are 2.6:1. The values live in
    /// Assets.xcassets/AccentColor.colorset (an asset, so every `.accentColor` follows it); change them there.
    static let accentOption = "A"
}
