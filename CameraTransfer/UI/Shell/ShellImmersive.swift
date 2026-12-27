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

    /// Declares that this screen has its own main button at the bottom (Connect, Import) while `on`:
    /// the shell's activity pill then shrinks to a ring (STATUS-LANGUAGE "Bottom stack": the screen's
    /// main button comes before the pill). Works from screens pushed in a navigation stack or shown in
    /// a split view's detail column, which preferences do not always leave.
    func shellHasMainButton(_ on: Bool = true) -> some View {
        modifier(ShellMainButtonDeclaration(on: on))
    }
}

/// The screens of one tab that have declared a main button at the bottom (by identity, so a screen
/// pushed over another, or leaving, never clears another's declaration).
@MainActor
@Observable
final class ShellMainButtonScreens {
    private(set) var screens: Set<UUID> = []

    var any: Bool { !screens.isEmpty }

    func set(_ id: UUID, on: Bool) {
        if on {
            screens.insert(id)
        } else {
            screens.remove(id)
        }
    }
}

private struct ShellMainButtonScreensKey: EnvironmentKey {
    static let defaultValue: ShellMainButtonScreens? = nil
}

extension EnvironmentValues {
    /// Set by the tab's slot row (`ShellAccessoryModifier`); nil outside a tab.
    var shellMainButtonScreens: ShellMainButtonScreens? {
        get { self[ShellMainButtonScreensKey.self] }
        set { self[ShellMainButtonScreensKey.self] = newValue }
    }
}

private struct ShellMainButtonDeclaration: ViewModifier {
    let on: Bool
    @Environment(\.shellMainButtonScreens) private var screens
    @State private var id = UUID()

    func body(content: Content) -> some View {
        content
            .onAppear { screens?.set(id, on: on) }
            .onChange(of: on) { _, value in screens?.set(id, on: value) }
            .onDisappear { screens?.set(id, on: false) }
    }
}

/// The slot row above the tab bar, left out while the tab's screen is immersive.
struct ShellAccessoryModifier: ViewModifier {
    let app: AppModel
    let tab: AppTab
    /// A tab that knows by itself (On iPhone while selecting).
    var forcedImmersive = false
    @State private var immersive = false
    @State private var mainButtons = ShellMainButtonScreens()
    @Environment(\.isCompactHeight) private var compactHeight

    func body(content: Content) -> some View {
        let floats = ShellAccessoryPolicy.floats(compactHeight: compactHeight)
        content
            .environment(\.shellMainButtonScreens, mainButtons)
            .onPreferenceChange(ShellImmersiveKey.self) { immersive = $0 }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if !(immersive || forcedImmersive) && !floats {
                    ShellBottomAccessory(app: app, tab: tab, screenHasMainButton: mainButtons.any)
                }
            }
            // Phone landscape: over the bottom corner, so the short screen keeps the row for the content.
            .overlay(alignment: .bottom) {
                if !(immersive || forcedImmersive) && floats {
                    ShellBottomAccessory(app: app, tab: tab, screenHasMainButton: mainButtons.any, compactHeight: true)
                }
            }
    }
}
