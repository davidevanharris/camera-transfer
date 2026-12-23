import SwiftUI

/// Controls that must not vanish while the person is using them.
///
/// Two ways a SwiftUI menu or dialog disappears a moment after it opens:
/// 1. The view that owns it is rebuilt (a progress value changed several times a second) and the open
///    menu goes with the old copy. `StableMenu` is rebuilt only when its `key` changes.
/// 2. Something is presented while the menu that was tapped is still closing, and SwiftUI drops it.
///    `presentAfterMenu` waits until the menu has gone.

/// How long a menu needs to close before something can be presented from one of its buttons.
enum MenuTiming {
    static let closeDelayNanoseconds: UInt64 = 300_000_000
}

/// Runs `present` once the menu that was tapped has closed. Use it for a sheet, dialog, alert or popover
/// that a menu button asks for; plain state changes that do not present anything do not need it.
@MainActor
@discardableResult
func presentAfterMenu(_ present: @escaping @MainActor () -> Void) -> Task<Void, Never> {
    Task { @MainActor in
        try? await Task.sleep(nanoseconds: MenuTiming.closeDelayNanoseconds)
        present()
    }
}

/// How long a sheet needs to leave before another can be presented in its place.
enum SheetTiming {
    static let leaveDelayNanoseconds: UInt64 = 600_000_000
}

/// Runs `present` once the sheet that was showing has gone. A second sheet requested in the same moment as
/// the first one closing is dropped by SwiftUI.
@MainActor
func presentAfterSheet(_ present: @escaping @MainActor () -> Void) {
    Task { @MainActor in
        try? await Task.sleep(nanoseconds: SheetTiming.leaveDelayNanoseconds)
        present()
    }
}

/// A `Menu` that is rebuilt only when `key` changes. Put everything the menu's items and label show into
/// the key (as an `Equatable` value); the parent can then re-render for unrelated, fast-changing values
/// (progress, timers) without closing the menu that is open. Always add `.equatable()`:
///
///     StableMenu(key: state) { ...items... } label: { ...label... }
///         .equatable()
struct StableMenu<Key: Equatable, Content: View, Label: View>: View, Equatable {
    let key: Key
    let content: Content
    let label: Label

    init(key: Key, @ViewBuilder content: () -> Content, @ViewBuilder label: () -> Label) {
        self.key = key
        self.content = content()
        self.label = label()
    }

    var body: some View {
        Menu {
            content
        } label: {
            label
        }
    }

    static func == (lhs: StableMenu, rhs: StableMenu) -> Bool {
        lhs.key == rhs.key
    }
}
