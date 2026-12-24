import SwiftUI

/// App-wide keyboard shortcuts (iPad with a keyboard). They are menu commands, so holding ⌘ lists them
/// (the shortcut overlay, or the menu bar on iPadOS 26 and later). Cull's own keys are unchanged and
/// listed in the same sheet.
enum ShellShortcut: CaseIterable {
    case importTab, cullTab, onDeviceTab, learnTab, settings, history, shortcuts, undo

    var keys: String {
        switch self {
        case .importTab: return "⌘1"
        case .cullTab: return "⌘2"
        case .onDeviceTab: return "⌘3"
        case .learnTab: return "⌘4"
        case .settings: return "⌘,"
        case .history: return "⌘Y"
        case .shortcuts: return "⌘/"
        case .undo: return "⌘Z"
        }
    }

    var title: String {
        switch self {
        case .importTab: return "Go to Import"
        case .cullTab: return "Go to Cull"
        case .onDeviceTab: return "Go to \(AppTab.onDevice.title)"
        case .learnTab: return "Go to \(AppTab.learn.title)"
        case .settings: return "Settings"
        case .history: return "Import History"
        case .shortcuts: return "Keyboard Shortcuts"
        case .undo: return "Undo (while the Undo banner shows, outside Cull)"
        }
    }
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

/// The Go menu (⌘1–⌘4, ⌘, and ⌘/).
struct ShellCommands: Commands {
    @FocusedValue(\.shellApp) private var app

    var body: some Commands {
        CommandMenu("Go") {
            Button("Import") { app?.selectedTab = .importer }
                .keyboardShortcut("1", modifiers: .command)
            Button("Cull") { app?.selectedTab = .cull }
                .keyboardShortcut("2", modifiers: .command)
            Button(AppTab.onDevice.title) { app?.selectedTab = .onDevice }
                .keyboardShortcut("3", modifiers: .command)
            Button(AppTab.learn.title) { app?.selectedTab = .learn }
                .keyboardShortcut("4", modifiers: .command)
            Divider()
            Button("Settings") { app?.showSettings = true }
                .keyboardShortcut(",", modifiers: .command)
            Button("Import History") { app?.showHistory = true }
                .keyboardShortcut("y", modifiers: .command)
            Button("Keyboard Shortcuts") { app?.showShortcuts = true }
                .keyboardShortcut("/", modifiers: .command)
        }
    }
}

/// Every shortcut that exists: the app's and Cull's (from `CullKeyMap`, unchanged).
struct KeyboardShortcutsSheet: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(ShellShortcut.allCases, id: \.keys) { shortcut in
                        row(keys: shortcut.keys, title: shortcut.title)
                    }
                } header: {
                    Text("Everywhere").sectionLabel()
                } footer: {
                    Text("Hold ⌘ to see these while you work.")
                }
                Section {
                    ForEach(CullKeyMap.help, id: \.keys) { entry in
                        row(keys: entry.keys, title: entry.action.title)
                    }
                } header: {
                    Text("Cull review").sectionLabel()
                }
            }
            .navigationTitle("Keyboard Shortcuts")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { CloseButton { dismiss() } }
            }
        }
    }

    private func row(keys: String, title: String) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack {
                Text(keys).font(.body.monospaced()).frame(minWidth: 110, alignment: .leading)
                Text(title)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(keys).font(.body.monospaced())
                Text(title).foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }
}
