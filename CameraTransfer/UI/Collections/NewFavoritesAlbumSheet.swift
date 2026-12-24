import SwiftUI

/// The option "Add new favorites to an album automatically" for Best Photos. Off by default. It lives in
/// the Best Photos screen's More menu because Best Photos has no settings page of its own.
struct NewFavoritesAlbumSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var settings = NewFavoritesAlbumSettings.load()
    @State private var name = NewFavoritesAlbumSettings.load().name

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Add new favorites to an album automatically", selection: $settings.mode) {
                        ForEach(NewFavoritesAlbumMode.allCases) { Text($0.label).tag($0) }
                    }
                    .pickerStyle(.inline)
                } footer: {
                    Text(settings.footer)
                }
                if settings.mode != .off {
                    Section {
                        TextField("Album name", text: $name)
                            .submitLabel(.done)
                            .onSubmit { commit() }
                    } header: {
                        Text("Album Name").sectionLabel()
                    } footer: {
                        Text("Albums need Full Access to Photos. If the album cannot be used, the hearts are kept and Best Photos says so.")
                    }
                }
            }
            .navigationTitle("New Favorites Album")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { commit(); dismiss() } }
            }
            .onChange(of: settings.mode) { commit() }
        }
        .presentationDetents([.large])
        .onDisappear { commit() }
    }

    /// Saves, with an empty name replaced by the default.
    private func commit() {
        settings.name = name
        settings.save()
        name = NewFavoritesAlbumSettings.cleanName(name)
        settings.name = name
    }
}
