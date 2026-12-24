import SwiftUI

/// "Rename…" for a card: a name kept in this app (shown in the Import list), with suggestions, and,
/// when the card allows it and you confirm, the card's own label too. Says plainly which happened.
struct CardRenameView: View {
    @Bindable var model: ImporterModel
    let sourceID: String
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var renameCardItself = false
    @State private var confirmWrite = false
    @State private var result: CardRenameResult?

    private var info: CardVolumeInfo? { model.cardVolumeInfo(for: sourceID) }
    private var canRenameCard: Bool {
        model.sources.first { $0.id == sourceID }?.source is FolderImportSource && info?.supportsRenaming == true
    }
    private var cardLabel: String? {
        guard let info else { return nil }
        return VolumeLabelRules.normalized(name, fileSystem: info.fileSystem)
    }

    var body: some View {
        Form {
            Section {
                TextField("Card name", text: $name)
                    .textInputAutocapitalization(.words)
                    .submitLabel(.done)
            } footer: {
                if let info {
                    Text("The card is called \u{201C}\(info.volumeName)\u{201D}. This name is kept in this app on this \(AppIdentity.deviceWord) and shown in the Import list.")
                }
            }
            let suggestions = model.cardNameSuggestions(for: sourceID)
            if !suggestions.isEmpty {
                Section(header: Text("Suggestions").sectionLabel()) {
                    ForEach(suggestions, id: \.nickname) { suggestion in
                        Button {
                            name = suggestion.nickname
                        } label: {
                            HStack {
                                Text(suggestion.nickname)
                                    .foregroundStyle(.primary)
                                    .fixedSize(horizontal: false, vertical: true)
                                Spacer(minLength: Spacing.s)
                                if name == suggestion.nickname {
                                    Image(systemName: "checkmark").foregroundStyle(Color.accentColor)
                                        .accessibilityLabel("Chosen")
                                }
                            }
                        }
                    }
                }
            }
            Section {
                Toggle("Also Rename the Card", isOn: $renameCardItself)
                    .disabled(!canRenameCard)
            } footer: {
                if !canRenameCard {
                    Text("This card can only be renamed in this app. To change the card\u{2019}s own label, open it with Browse Files; some cards can\u{2019}t be renamed from an \(AppIdentity.deviceWord) at all.")
                } else if let cardLabel, cardLabel != name.trimmingCharacters(in: .whitespaces) {
                    Text("On the card it becomes \u{201C}\(cardLabel)\u{201D} (card labels are short and have fewer allowed characters).")
                } else {
                    Text("Writes the new label to the card. Photos on it are not changed.")
                }
            }
            if let result {
                Section {
                    Label {
                        Text(message(result)).fixedSize(horizontal: false, vertical: true)
                    } icon: {
                        Image(systemName: icon(result)).foregroundStyle(tone(result).color)
                    }
                }
            }
        }
        .navigationTitle("Rename Card")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Save") {
                    if renameCardItself && canRenameCard { confirmWrite = true } else { save(renameVolume: false) }
                }
                .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .confirmationDialog("Rename the card itself?", isPresented: $confirmWrite, titleVisibility: .visible) {
            Button("Rename Card") { save(renameVolume: true) }
            Button("Only Rename in This App") { save(renameVolume: false) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Writes the label \u{201C}\(cardLabel ?? name)\u{201D} to the card. Photos and other files on it are not changed.")
        }
        .onAppear {
            if name.isEmpty { name = model.cardNames[sourceID] ?? "" }
        }
    }

    private func save(renameVolume: Bool) {
        result = model.renameCard(sourceID: sourceID, nickname: name, renameVolume: renameVolume)
    }

    private func message(_ result: CardRenameResult) -> String {
        switch result {
        case .volumeRenamed(let label): return "Saved. The card itself is now called \u{201C}\(label)\u{201D}."
        case .nicknameOnly(let reason): return reason
        case .invalid: return "Enter a name."
        }
    }

    private func icon(_ result: CardRenameResult) -> String {
        switch result {
        case .volumeRenamed: return "checkmark.circle.fill"
        case .nicknameOnly: return "info.circle.fill"
        case .invalid: return "exclamationmark.triangle.fill"
        }
    }

    private func tone(_ result: CardRenameResult) -> StatusTone {
        switch result {
        case .volumeRenamed: return .success
        case .nicknameOnly: return .neutral
        case .invalid: return .warning
        }
    }
}
