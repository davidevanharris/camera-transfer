import SwiftUI
import UIKit
import Observation

// SwiftUI side of the shortcut catalogue (`KeyShortcuts`): key equivalents, the hidden buttons a screen
// uses for its keys, which screen is in front, whether a text field has the cursor, and the "?" sheet.

extension KeyShortcut {
    var keyEquivalent: KeyEquivalent {
        switch key {
        case .character(let c): return KeyEquivalent(c)
        case .left: return .leftArrow
        case .right: return .rightArrow
        case .up: return .upArrow
        case .down: return .downArrow
        case .space: return .space
        case .returnKey: return .return
        case .escape: return .escape
        case .delete: return .delete
        case .tab: return .tab
        case .home: return .home
        case .end: return .end
        }
    }

    var eventModifiers: EventModifiers {
        var out: EventModifiers = []
        if modifiers.contains(.command) { out.insert(.command) }
        if modifiers.contains(.shift) { out.insert(.shift) }
        if modifiers.contains(.option) { out.insert(.option) }
        if modifiers.contains(.control) { out.insert(.control) }
        return out
    }

    var keyboardShortcut: KeyboardShortcut { KeyboardShortcut(keyEquivalent, modifiers: eventModifiers) }
}

extension View {
    /// The catalogue's key on a real button, so its disabled state and code path are the button's own. A key
    /// that types a character is off while a text field has the cursor (as on the hidden key buttons), and
    /// `on: false` turns it off while something the screen presented covers it.
    func appShortcut(_ shortcut: KeyShortcut, on: Bool = true) -> some View {
        modifier(AppShortcutModifier(shortcut: shortcut, on: on))
    }

    /// Tells the "?" sheet which screen is in front while this view is on screen.
    func shortcutScreen(_ contexts: [ShortcutContext]) -> some View {
        modifier(ShortcutScreenModifier(contexts: contexts))
    }
}

private struct AppShortcutModifier: ViewModifier {
    let shortcut: KeyShortcut
    let on: Bool

    func body(content: Content) -> some View {
        let typing = ShortcutCenter.shared.isTyping
        content.keyboardShortcut(ShortcutHelp.isActive(shortcut, presenterKeysOn: on, whileTyping: typing) ? shortcut.keyboardShortcut : nil)
    }
}

/// Which screen is in front, and whether a text field has the cursor (keys that type are off then).
@MainActor
@Observable
final class ShortcutCenter {
    static let shared = ShortcutCenter()

    /// A text field or text view is being edited.
    private(set) var isTyping = false
    /// The tab's screen (Import, Cull, In This App, Learn), under every pushed screen.
    var base: [ShortcutContext] = []
    private var stack: [(id: UUID, contexts: [ShortcutContext])] = []
    @ObservationIgnored private var observers: [NSObjectProtocol] = []

    /// The screen the sheet lists first.
    var current: [ShortcutContext] { stack.last?.contexts ?? base }

    private init() {
        let center = NotificationCenter.default
        let begin: [Notification.Name] = [UITextField.textDidBeginEditingNotification, UITextView.textDidBeginEditingNotification]
        let end: [Notification.Name] = [UITextField.textDidEndEditingNotification, UITextView.textDidEndEditingNotification]
        for name in begin {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.isTyping = true }
            })
        }
        for name in end {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.isTyping = false }
            })
        }
    }

    func push(_ id: UUID, contexts: [ShortcutContext]) {
        stack.removeAll { $0.id == id }
        stack.append((id, contexts))
    }

    func pop(_ id: UUID) {
        stack.removeAll { $0.id == id }
    }
}

private struct ShortcutScreenModifier: ViewModifier {
    let contexts: [ShortcutContext]
    @State private var id = UUID()

    func body(content: Content) -> some View {
        content
            .onAppear { ShortcutCenter.shared.push(id, contexts: contexts) }
            .onChange(of: contexts) { _, value in ShortcutCenter.shared.push(id, contexts: value) }
            .onDisappear { ShortcutCenter.shared.pop(id) }
    }
}

/// A screen's keys as hidden buttons: they work without first tapping into anything, iPadOS lists their
/// titles while ⌘ is held, and keys that type a character are off while a text field has the cursor.
struct ShortcutKeyButtons: View {
    let entries: [KeyShortcut]
    var isEnabled: (KeyShortcut) -> Bool = { _ in true }
    /// The title iPadOS lists while ⌘ is held (default: the catalogue's).
    var title: (KeyShortcut) -> String = { $0.title }
    let perform: (KeyShortcut) -> Void
    private let center = ShortcutCenter.shared

    init(_ entries: [KeyShortcut], isEnabled: @escaping (KeyShortcut) -> Bool = { _ in true },
         title: @escaping (KeyShortcut) -> String = { $0.title },
         perform: @escaping (KeyShortcut) -> Void) {
        self.entries = entries
        self.isEnabled = isEnabled
        self.title = title
        self.perform = perform
    }

    var body: some View {
        let typing = center.isTyping
        ZStack {
            ForEach(entries) { entry in
                Button(title(entry)) { perform(entry) }
                    .keyboardShortcut(entry.keyboardShortcut)
                    .disabled(!ShortcutHelp.isAllowed(entry, whileTyping: typing) || !isEnabled(entry))
            }
        }
        .frame(width: 0, height: 0)
        .opacity(0)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// "?" (and ⌘/) from any screen: the sheet over whatever is in front; pressed again, it closes.
@MainActor
enum ShortcutHelpPresenter {
    static func toggle() {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let scene = scenes.first { $0.activationState == .foregroundActive } ?? scenes.first
        guard let root = scene?.keyWindow?.rootViewController ?? scene?.windows.first?.rootViewController else { return }
        var top = root
        while let next = top.presentedViewController, !next.isBeingDismissed { top = next }
        if top is ShortcutHelpController {
            top.dismiss(animated: true)
            return
        }
        let controller = ShortcutHelpController(current: ShortcutCenter.shared.current)
        top.present(controller, animated: true)
    }
}

final class ShortcutHelpController: UIHostingController<KeyboardShortcutsSheet<EmptyView>> {
    init(current: [ShortcutContext]) {
        super.init(rootView: KeyboardShortcutsSheet(current: current))
        rootView = KeyboardShortcutsSheet(current: current) { [weak self] in self?.dismiss(animated: true) }
        modalPresentationStyle = .formSheet
        overrideUserInterfaceStyle = .dark
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }
}
