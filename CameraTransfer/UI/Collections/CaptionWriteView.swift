import SwiftUI

/// Write your own caption for a share. It is sent as text next to the photos; it is not written into them.
struct CaptionWriteView: View {
    var initial: String
    var onUse: (String?) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var text = ""

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextEditor(text: $text)
                        .frame(minHeight: 140)
                        .accessibilityLabel("Caption")
                } header: {
                    Text("Your Caption").sectionLabel()
                } footer: {
                    VStack(alignment: .leading, spacing: Spacing.xs) {
                        Text(ShareCaption.counter(text))
                        Text(ShareCaption.footer)
                    }
                }
                Section {
                    Button("Copy Caption") { UIPasteboard.general.string = ShareCaption.clean(text) }
                        .disabled(ShareCaption.clean(text) == nil)
                    Button("No Caption") {
                        onUse(nil)
                        dismiss()
                    }
                }
            }
            .navigationTitle("Caption")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Use Caption") {
                        onUse(ShareCaption.clean(text))
                        dismiss()
                    }
                    .disabled(ShareCaption.clean(text) == nil)
                }
            }
            .onAppear { text = ShareCaption.limited(initial) }
            .onChange(of: text) {
                if text.count > ShareCaption.maxLength { text = ShareCaption.limited(text) }
            }
        }
    }
}

/// Asks for the name of a new album in Photos. An empty name cannot be created.
struct NewAlbumNameView: View {
    var initial: String
    var onCreate: (String) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var name = ""

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField(NewAlbumName.placeholder, text: $name)
                        .autocorrectionDisabled()
                } footer: {
                    Text("If an album with exactly this name exists, the photos are added to it.")
                }
            }
            .navigationTitle("New Album")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Create") {
                        if let clean = NewAlbumName.clean(name) { onCreate(clean) }
                    }
                    .disabled(!NewAlbumName.canCreate(name))
                }
            }
            .onAppear { name = String(initial.prefix(NewAlbumName.maxLength)) }
            .onChange(of: name) {
                if name.count > NewAlbumName.maxLength { name = String(name.prefix(NewAlbumName.maxLength)) }
            }
        }
    }
}
