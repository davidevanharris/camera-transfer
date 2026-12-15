import SwiftUI

/// A full-screen workspace inside a tab (Cull's review and burst list on a phone, Cull with a source
/// open on iPad) declares itself immersive: the shell's slot row (activity pill, Undo message) then
/// steps aside so it never covers the workspace's own bottom controls. Such a workspace shows the
/// Undo message itself (`UndoBanner`) where it fits its layout.
struct ShellImmersiveKey: PreferenceKey {
    static let defaultValue = false
    static func reduce(value: inout Bool, nextValue: () -> Bool) {
        value = value || nextValue()
    }
}

extension View {
    /// Declares this screen immersive while `on` (the shell's slot row hides).
    func shellImmersive(_ on: Bool = true) -> some View {
        preference(key: ShellImmersiveKey.self, value: on)
    }
}

/// The slot row above the tab bar, left out while the tab's screen is immersive.
struct ShellAccessoryModifier: ViewModifier {
    let app: AppModel
    let tab: AppTab
    /// A tab that knows by itself (On iPhone while selecting).
    var forcedImmersive = false
    @State private var immersive = false

    func body(content: Content) -> some View {
        content
            .onPreferenceChange(ShellImmersiveKey.self) { immersive = $0 }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if !(immersive || forcedImmersive) {
                    ShellBottomAccessory(app: app, tab: tab)
                }
            }
    }
}
