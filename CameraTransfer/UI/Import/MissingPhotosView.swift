import SwiftUI
import UIKit

/// The photos that exist only on a card: what they are, when they were taken and how big, so a person
/// can check a recovery against them. Reads only the journal (and thumbnails already saved on this
/// device); never the card. Presented from the screen's root with `ImporterModel.missingPhotosGate`.
struct MissingPhotosView: View {
    let model: ImporterModel
    let sourceID: String
    let onClose: () -> Void

    @State private var content: MissingPhotosContent?
    @State private var shareGate = SheetGate()
    @State private var shareURL: URL?
    @State private var justCopied = false

    var body: some View {
        NavigationStack {
            Group {
                if let content {
                    if content.photos.isEmpty {
                        ContentUnavailableView(MissingPhotosWording.emptyTitle, systemImage: "checkmark.circle",
                                               description: Text(MissingPhotosWording.emptyMessage))
                    } else {
                        list(content)
                    }
                } else {
                    ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .navigationTitle("Only on the Card")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { CloseButton(action: onClose) }
            }
        }
        .task {
            if content == nil { content = model.missingPhotosContent(forSource: sourceID) }
        }
        .sheet(item: shareGate.binding, onDismiss: removeSharedFile) { _ in
            if let shareURL { ShareSheet(items: [shareURL]) }
        }
        .background(PresentationProbe(box: shareGate.probe).frame(width: 0, height: 0).accessibilityHidden(true))
    }

    private func list(_ content: MissingPhotosContent) -> some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: Spacing.s) {
                    Text(MissingPhotosWording.header(count: content.summary.count, cardName: content.cardName))
                        .font(.title3.weight(.semibold))
                        .fixedSize(horizontal: false, vertical: true)
                    Text(MissingPhotosWording.explanation())
                        .font(.body)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.vertical, Spacing.xs)
                .accessibilityElement(children: .combine)
            }
            Section {
                if let taken = MissingPhotosWording.takenLine(content.summary) { Text(taken) }
                if let note = MissingPhotosWording.unknownTimeLine(content.summary) {
                    Text(note).foregroundStyle(.secondary)
                }
                Text(MissingPhotosWording.kindLine(content.summary))
                Text(MissingPhotosWording.sizeLine(content.summary))
            }
            Section {
                Text(MissingPhotosExport.matchingLine)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                // Plain buttons in the list, acting on the screen's root sheet gate (no menu in a row).
                Button { shareList(content) } label: { Label("Share List\u{2026}", systemImage: "square.and.arrow.up") }
                Button { copyList(content) } label: {
                    Label(justCopied ? "Copied" : "Copy", systemImage: justCopied ? "checkmark" : "doc.on.doc")
                }
            }
            ForEach(content.groups) { group in
                Section {
                    ForEach(group.photos) { photo in
                        MissingPhotoRow(model: model, photo: photo)
                    }
                } header: {
                    if let title = group.title { Text(title).sectionLabel() }
                }
            }
        }
    }

    private func copyList(_ content: MissingPhotosContent) {
        UIPasteboard.general.string = MissingPhotosExport.text(photos: content.photos, cardName: content.cardName)
        justCopied = true
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            justCopied = false
        }
    }

    /// Writes the list to a temporary file and opens the share sheet. The file stays on this device
    /// unless the person shares it; it is removed when the sheet closes.
    private func shareList(_ content: MissingPhotosContent) {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("missing-\(UUID().uuidString)", isDirectory: true)
        let url = folder.appendingPathComponent(MissingPhotosExport.fileName(cardName: content.cardName))
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try Data(MissingPhotosExport.text(photos: content.photos, cardName: content.cardName).utf8).write(to: url, options: .atomic)
        } catch {
            return
        }
        shareURL = url
        shareGate.open()
    }

    private func removeSharedFile() {
        if let shareURL { try? FileManager.default.removeItem(at: shareURL.deletingLastPathComponent()) }
        shareURL = nil
    }
}

/// One missing photo: its names, when it was taken and its size; a thumbnail when one was saved.
private struct MissingPhotoRow: View {
    let model: ImporterModel
    let photo: MissingPhoto
    @State private var image: UIImage?

    var body: some View {
        HStack(spacing: Spacing.m) {
            ZStack {
                RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Color(uiColor: .tertiarySystemFill))
                if let image {
                    Image(uiImage: image).resizable().scaledToFill()
                } else {
                    Image(systemName: "photo").foregroundStyle(.secondary)
                }
            }
            .frame(width: 44, height: 44)
            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(photo.displayName)
                    .font(.body)
                    .fixedSize(horizontal: false, vertical: true)
                Text(MissingPhotosFormat.rowDetail(photo))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .combine)
        .task(id: photo.id) {
            image = await model.savedThumbnail(for: photo)
        }
    }
}
