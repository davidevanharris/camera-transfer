import SwiftUI

/// App-wide keyboard shortcuts (iPad with a keyboard), from the catalogue (`KeyShortcuts`). They are menu
/// commands, so they work on every screen and in every sheet, and holding ⌘ lists them (the shortcut
/// overlay, or the menu bar on iPadOS 26 and later).
enum ShellShortcut: CaseIterable {
    case homeTab, importTab, cullTab, onDeviceTab, learnTab, settings, history, shortcuts, undo

    var shortcut: KeyShortcut {
        switch self {
        case .homeTab: return KeyShortcuts.tabHome
        case .importTab: return KeyShortcuts.tabImport
        case .cullTab: return KeyShortcuts.tabCull
        case .onDeviceTab: return KeyShortcuts.tabOnDevice
        case .learnTab: return KeyShortcuts.tabLearn
        case .settings: return KeyShortcuts.settings
        case .history: return KeyShortcuts.history
        case .shortcuts: return KeyShortcuts.helpCommand
        case .undo: return KeyShortcuts.undoMessage
        }
    }

    var keys: String { shortcut.keyLabel }
    var title: String { shortcut.title }
}

struct ShellAppFocusKey: FocusedValueKey {
    typealias Value = AppModel
}

extension FocusedValues {
    var shellApp: AppModel? {
        get { self[ShellAppFocusKey.self] }
        set { self[ShellAppFocusKey.self] = newValue }
    }
}

/// The Go menu: the tabs, Settings, Import History, the quick actions, and Keyboard Shortcuts (? and ⌘/).
struct ShellCommands: Commands {
    @FocusedValue(\.shellApp) private var app
    private let center = ShortcutCenter.shared

    var body: some Commands {
        CommandMenu("Go") {
            Button(AppTab.home.title) { app?.selectedTab = .home }
                .appShortcut(KeyShortcuts.tabHome)
            Button("Import") { app?.selectedTab = .importer }
                .appShortcut(KeyShortcuts.tabImport)
            Button("Cull") { app?.selectedTab = .cull }
                .appShortcut(KeyShortcuts.tabCull)
            Button(AppTab.onDevice.title) { app?.selectedTab = .onDevice }
                .appShortcut(KeyShortcuts.tabOnDevice)
            Button(AppTab.learn.title) { app?.selectedTab = .learn }
                .appShortcut(KeyShortcuts.tabLearn)
            Divider()
            // The Home Screen quick actions, through the same path (`AppModel.perform`).
            Button(KeyShortcuts.importCard.title) { app?.perform(.importCard) }
                .appShortcut(KeyShortcuts.importCard)
            Button(KeyShortcuts.cullLatest.title) { app?.perform(.cullLatest) }
                .appShortcut(KeyShortcuts.cullLatest)
            Button(KeyShortcuts.bestOfToday.title) { app?.perform(.bestOfToday) }
                .appShortcut(KeyShortcuts.bestOfToday)
            Divider()
            Button("Settings") { app?.showSettings = true }
                .appShortcut(KeyShortcuts.settings)
            Button("Import History") { app?.showHistory = true }
                .appShortcut(KeyShortcuts.history)
            Button("Keyboard Shortcuts") { ShortcutHelpPresenter.toggle() }
                .appShortcut(KeyShortcuts.helpCommand)
            // "?" types a character: off while a text field has the cursor.
            Button("Keyboard Shortcuts (?)") { ShortcutHelpPresenter.toggle() }
                .appShortcut(KeyShortcuts.help)
                .disabled(!ShortcutHelp.isAllowed(KeyShortcuts.help, whileTyping: center.isTyping))
        }
    }
}

/// Every shortcut, from the catalogue: the screen in front first, then the ones that work everywhere,
/// then every other area. Searchable; Esc, Close or "?" again closes it.
struct KeyboardShortcutsSheet<Extra: View>: View {
    var current: [ShortcutContext]
    var onClose: (() -> Void)?
    var extra: Extra
    @State private var query = ""
    @Environment(\.dismiss) private var dismiss

    @MainActor
    init(current: [ShortcutContext]? = nil, onClose: (() -> Void)? = nil,
         @ViewBuilder extra: () -> Extra) {
        self.current = current ?? ShortcutCenter.shared.current
        self.onClose = onClose
        self.extra = extra()
    }

    var body: some View {
        NavigationStack {
            List {
                ForEach(ShortcutHelp.sections(current: current, query: query)) { section in
                    Section {
                        ForEach(section.rows) { row in
                            ShortcutHelpRowView(row: row)
                        }
                    } header: {
                        Text(section.title).sectionLabel()
                    }
                }
                if query.isEmpty {
                    extra
                    Section {
                        EmptyView()
                    } footer: {
                        Text("Hold ⌘ to see a screen's shortcuts while you work. Keys that type a letter are off while you type in a text field.")
                    }
                }
            }
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search shortcuts")
            .navigationTitle("Keyboard Shortcuts")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { CloseButton { close() } }
            }
        }
        .environment(\.colorScheme, .dark)
    }

    private func close() {
        if let onClose { onClose() } else { dismiss() }
    }
}

extension KeyboardShortcutsSheet where Extra == EmptyView {
    @MainActor
    init(current: [ShortcutContext]? = nil, onClose: (() -> Void)? = nil) {
        self.init(current: current, onClose: onClose) { EmptyView() }
    }
}

/// One action and its keys, drawn as small key caps.
struct ShortcutHelpRowView: View {
    let row: ShortcutHelpRow
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: Spacing.xs))
            : AnyLayout(HStackLayout(alignment: .center, spacing: Spacing.m))
        layout {
            VStack(alignment: .leading, spacing: 2) {
                Text(row.title)
                    .fixedSize(horizontal: false, vertical: true)
                Text(row.mirrors.map(\.rawValue).joined(separator: " · "))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            if !typeSize.isAccessibilitySize { Spacer(minLength: Spacing.s) }
            HStack(spacing: Spacing.xs) {
                ForEach(Array(row.keys.enumerated()), id: \.offset) { index, caps in
                    if index > 0 {
                        Text("or").font(.caption).foregroundStyle(.secondary)
                    }
                    HStack(spacing: 3) {
                        ForEach(Array(caps.enumerated()), id: \.offset) { _, cap in
                            KeyCap(text: cap)
                        }
                    }
                }
            }
            .fixedSize()
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(row.title)
        .accessibilityValue(row.keys.map { ShortcutSpeech.spoken($0) }.joined(separator: ", or "))
    }
}

/// A key drawn as a small rounded key.
struct KeyCap: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.system(.footnote, design: .monospaced).weight(.semibold))
            .lineLimit(1)
            .padding(.horizontal, text.count > 1 ? 7 : 0)
            .frame(minWidth: 26, minHeight: 26)
            .foregroundStyle(.white)
            .background(Color.white.opacity(0.12), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).stroke(Color.white.opacity(0.22), lineWidth: 0.5))
    }
}

/// VoiceOver reads "Command Shift Z", not the glyphs.
enum ShortcutSpeech {
    static func spoken(_ caps: [String]) -> String {
        caps.map { cap in
            switch cap {
            case "⌘": return "Command"
            case "⇧": return "Shift"
            case "⌥": return "Option"
            case "⌃": return "Control"
            case "←": return "Left Arrow"
            case "→": return "Right Arrow"
            case "↑": return "Up Arrow"
            case "↓": return "Down Arrow"
            case "?": return "Question Mark"
            case ".": return "Period"
            case ",": return "Comma"
            case "\\": return "Backslash"
            case "[": return "Left Bracket"
            case "]": return "Right Bracket"
            case "/": return "Slash"
            case "=": return "Equals"
            case "-": return "Minus"
            default: return cap
            }
        }.joined(separator: " ")
    }
}
