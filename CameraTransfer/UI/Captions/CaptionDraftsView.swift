import SwiftUI

/// Caption Drafts (52): three drafts written on this device, each editable; pick one or none.
struct CaptionDraftsView: View {
    let facts: CaptionFacts
    var thumbnails: [BestVideoItem] = []
    var onUse: (String?) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var drafts: [CaptionDraft] = []
    @State private var chosen: CaptionStyle = .warm
    @State private var editing: CaptionStyle?
    @State private var attempt = 0
    @State private var loading = false
    @State private var modelOff = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack(spacing: Spacing.s) {
                        ForEach(thumbnails.prefix(4)) { StoryThumbnailView(item: $0, side: 56) }
                        VStack(alignment: .leading, spacing: 2) {
                            Text(facts.itemsText).font(.headline)
                            Text(facts.countsText).font(.subheadline).foregroundStyle(.secondary)
                        }
                    }
                    .accessibilityElement(children: .combine)
                }
                .listRowBackground(Color.clear)
                Section {
                    if loading {
                        HStack(spacing: Spacing.s) { ProgressView(); Text("Writing drafts on this device\u{2026}").foregroundStyle(.secondary) }
                    }
                    ForEach($drafts) { $draft in
                        row($draft)
                    }
                } footer: {
                    if modelOff {
                        Text("Caption drafts need Apple Intelligence, which is off on this iPhone. A plain line is offered instead. Read before you share.")
                    } else {
                        Text("Drafts are written on this device and may be wrong. Nobody is named. Read before you share.")
                    }
                }
            }
            .navigationTitle("Caption Drafts")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Back") { dismiss() } }
                if !modelOff {
                    ToolbarItem(placement: .primaryAction) {
                        Button { attempt += 1; Task { await load() } } label: { Label("New", systemImage: "arrow.clockwise") }
                            .labelStyle(.titleAndIcon)
                            .disabled(loading)
                    }
                }
            }
            .safeAreaInset(edge: .bottom) {
                VStack(spacing: Spacing.s) {
                    Button(drafts.count > 1 ? "Use \u{201C}\(chosen.label)\u{201D} Caption" : "Use This Caption") {
                        onUse(drafts.first { $0.style == chosen }?.text)
                        dismiss()
                    }
                    .buttonStyle(StoryButtonStyle(primary: true))
                    .disabled(drafts.isEmpty)
                    Button("No Caption") {
                        onUse(nil)
                        dismiss()
                    }
                    .frame(minHeight: 44)
                }
                .padding(Spacing.l)
            }
            .task { await load() }
        }
    }

    private func load() async {
        loading = true
        defer { loading = false }
        guard CaptionModel.isAvailable else {
            modelOff = true
            drafts = [CaptionDraft(style: .details, text: CaptionWriter.plain(facts))]
            chosen = .details
            return
        }
        if let made = try? await CaptionModel.drafts(facts, attempt: attempt) {
            drafts = made
        } else {
            drafts = CaptionWriter.templates(facts)
        }
        if !drafts.contains(where: { $0.style == chosen }) { chosen = drafts.first?.style ?? .warm }
    }

    private func row(_ draft: Binding<CaptionDraft>) -> some View {
        let style = draft.wrappedValue.style
        let selected = chosen == style
        return HStack(alignment: .top, spacing: Spacing.m) {
            Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                .font(.title2)
                .foregroundStyle(selected ? Color.accentColor : Color.secondary)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Spacing.xs) {
                Text(style.label).font(.subheadline.weight(.semibold)).foregroundStyle(selected ? Color.primary : Color.secondary)
                if editing == style {
                    TextField(style.label, text: draft.text, axis: .vertical)
                        .lineLimit(1...6)
                        .onSubmit { editing = nil }
                } else {
                    Text(draft.wrappedValue.text)
                }
            }
            Spacer(minLength: 0)
            Button {
                editing = editing == style ? nil : style
                chosen = style
            } label: {
                Image(systemName: editing == style ? "checkmark" : "pencil").frame(width: 44, height: 44)
            }
            .buttonStyle(.borderless)
            .accessibilityLabel(editing == style ? "Done Editing" : "Edit \(style.label)")
        }
        .contentShape(Rectangle())
        .onTapGesture { chosen = style }
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
