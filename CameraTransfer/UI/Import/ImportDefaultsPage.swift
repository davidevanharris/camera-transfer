import SwiftUI

// Settings › Import Defaults: what a card or camera this app has not seen before starts with (what to
// copy, videos, where it goes). A card seen before keeps the options last used with it; the start
// sheet's Options change one import. Deleting originals is never a default.

/// The defaults for new cards (nil until the person sets them here: then a new card starts with the
/// options last in effect, as before).
struct ImportDefaults: Codable, Equatable {
    var options: ImportOptions
    var newOnly: Bool

    /// What is stored: never "delete from the card", never the Share Sheet (a one-off choice).
    func forStorage() -> ImportDefaults {
        var copy = self
        copy.options.deleteAfterImport = false
        copy.options.rememberDelete = false
        if copy.options.destination == .share { copy.options.destination = .photos }
        return copy
    }
}

final class ImportDefaultsStore {
    static let shared = ImportDefaultsStore()
    static let key = "importer.defaultsForNewCards"

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    func load() -> ImportDefaults? {
        guard let data = defaults.data(forKey: Self.key) else { return nil }
        return try? JSONDecoder().decode(ImportDefaults.self, from: data)
    }

    func save(_ value: ImportDefaults) {
        if let data = try? JSONEncoder().encode(value.forStorage()) { defaults.set(data, forKey: Self.key) }
    }

    /// What the page shows: the stored defaults, else the options in effect now.
    func current(fallback: ImportOptions = .load(), newOnly: Bool = true) -> ImportDefaults {
        load() ?? ImportDefaults(options: fallback, newOnly: newOnly).forStorage()
    }
}

struct ImportDefaultsPage: View {
    private let store = ImportDefaultsStore.shared
    @State private var value = ImportDefaultsStore.shared.current()

    var body: some View {
        Form {
            Section {
                Picker("Import", selection: binding(\.newOnly)) {
                    Text("New Photos Only").tag(true)
                    Text("All Photos").tag(false)
                }
            } footer: {
                Text("Used for a card or camera this app has not seen before. A card seen before starts with the options last used with it.")
            }
            Section {
                Picker("RAW + JPEG", selection: Binding(
                    get: { ImportRawChoice(value.options) },
                    set: { choice in update { ImportOptionsWording.apply(choice, to: &$0.options) } })) {
                    ForEach(ImportRawChoice.allCases) { Text($0.label).tag($0) }
                }
                Toggle("Include Videos", isOn: Binding(
                    get: { ImportOptionsWording.includesVideos(value.options) },
                    set: { on in update { ImportOptionsWording.setVideos(on, in: &$0.options) } }))
                    .disabled(ImportOptionsWording.videosFootnote(value.options) != nil)
            } header: {
                Text("What to Copy").sectionLabel()
            } footer: {
                if let note = ImportOptionsWording.videosFootnote(value.options) { Text(note) }
            }
            Section {
                Picker("Add To", selection: Binding(
                    get: { value.options.destination },
                    set: { destination in update { $0.options.destination = destination } })) {
                    Text("Photos").tag(ImportDestinationKind.photos)
                    Text("This App\u{2019}s Folder").tag(ImportDestinationKind.appFolder)
                }
            } header: {
                Text("Where It Goes").sectionLabel()
            } footer: {
                Text("Originals always stay on the card unless you choose to delete them for one import.")
            }
        }
        .navigationTitle("Import Defaults")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func binding(_ path: WritableKeyPath<ImportDefaults, Bool>) -> Binding<Bool> {
        Binding(get: { value[keyPath: path] }, set: { new in update { $0[keyPath: path] = new } })
    }

    private func update(_ change: (inout ImportDefaults) -> Void) {
        var next = value
        change(&next)
        value = next.forStorage()
        store.save(value)
    }
}
