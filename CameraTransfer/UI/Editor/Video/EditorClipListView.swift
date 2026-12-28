import SwiftUI

// Video editor: the list editor, the accessible alternative to the timeline (shown automatically at
// accessibility text sizes, and from More at any size). Every timeline action has a button here: move
// earlier or later, trim either end by a second or a frame, split at the playhead, delete.

struct EditorClipListView: View {
    @Bindable var model: VideoEditorModel
    var openInspector: (EditorInspectorFocus) -> Void

    var body: some View {
        List {
            Section {
                if model.project.clips.isEmpty {
                    Text("No clips yet. Use Add to bring in videos or photos.").foregroundStyle(.secondary)
                }
                ForEach(Array(model.project.clips.enumerated()), id: \.element.id) { index, clip in
                    clipRow(index: index, clip: clip)
                }
                .onMove { source, destination in
                    guard let from = source.first else { return }
                    model.moveClip(model.project.clips[from].id, to: destination)
                }
            } header: {
                Text("Storyline · \(CountText.of(model.project.clips.count, "clip")) · \(EditorTimeText.duration(model.duration))").sectionLabel()
            }
            if !model.project.connected.isEmpty {
                Section(header: Text("Above the Storyline").sectionLabel()) {
                    ForEach(model.project.connected) { item in
                        itemRow(title: item.clip.displayName, symbol: item.clip.kind.symbol,
                                range: model.project.range(ofConnected: item, in: model.layout), selected: model.selection == .connected(item.id)) {
                            model.select(.connected(item.id))
                        }
                    }
                }
            }
            if !model.project.audio.isEmpty {
                Section(header: Text("Sound").sectionLabel()) {
                    ForEach(model.project.audio) { item in
                        itemRow(title: "\(item.role.label): \(item.displayName)", symbol: item.role.symbol,
                                range: model.project.range(ofAudio: item, in: model.layout), selected: model.selection == .audio(item.id)) {
                            model.select(.audio(item.id))
                        }
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(CullWorkspace.panel)
        .environment(\.editMode, .constant(.inactive))
    }

    private func clipRow(index: Int, clip: EditorClip) -> some View {
        let range = model.layout.range(at: index)
        let selected = model.selection == .clip(clip.id)
        let second = EditorTime(seconds: 1)
        return VStack(alignment: .leading, spacing: Spacing.s) {
            Button {
                model.select(.clip(clip.id))
                model.seek(to: range.start)
            } label: {
                HStack(alignment: .top, spacing: Spacing.m) {
                    EditorThumbnailImage(resolver: model.resolver, media: clip.media, time: clip.sourceTime(atLocal: .zero), height: 44)
                        .frame(width: 64, height: 44)
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(index + 1). \(clip.displayName)")
                            .font(.body.weight(selected ? .semibold : .regular))
                        Text("\(clip.kind.label) · \(EditorTimeText.duration(range.duration)) · at \(EditorTimeText.clock(range.start))")
                            .font(.subheadline.monospaced())
                            .foregroundStyle(.secondary)
                        if !clip.note.isEmpty {
                            Text("“\(clip.note)”").font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                    Spacer(minLength: 0)
                    if selected {
                        Image(systemName: "checkmark").foregroundStyle(Color.accentColor).accessibilityHidden(true)
                    }
                }
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(selected ? .isSelected : [])
            if selected {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: Spacing.s) { rowButtons(clip, second: second) }
                    VStack(alignment: .leading, spacing: Spacing.s) { rowButtons(clip, second: second) }
                }
                .buttonStyle(.bordered)
                .font(.subheadline)
            }
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .contain)
        .accessibilityAction(named: "Move Earlier") { model.moveEarlier(clip.id) }
        .accessibilityAction(named: "Move Later") { model.moveLater(clip.id) }
        .accessibilityAction(named: "Trim Start by 1 Second") { model.nudgeTrim(clip.id, start: true, by: second) }
        .accessibilityAction(named: "Trim End by 1 Second") { model.nudgeTrim(clip.id, start: false, by: -second) }
        .accessibilityAction(named: "Delete") {
            model.selection = .clip(clip.id)
            model.deleteSelection()
        }
    }

    @ViewBuilder
    private func rowButtons(_ clip: EditorClip, second: EditorTime) -> some View {
        Button("Earlier") { model.moveEarlier(clip.id) }
            .accessibilityLabel("Move Earlier")
        Button("Later") { model.moveLater(clip.id) }
            .accessibilityLabel("Move Later")
        Button("Trim…") { openInspector(.trim) }
            .accessibilityLabel("Precise Trim")
        Button("Split") { model.blade() }
            .accessibilityLabel("Split at Playhead")
        Button("Edit…") { openInspector(.all) }
        Button("Delete", role: .destructive) {
            model.selection = .clip(clip.id)
            model.deleteSelection()
        }
    }

    private func itemRow(title: String, symbol: String, range: EditorTimeRange, selected: Bool, action: @escaping () -> Void) -> some View {
        Button {
            action()
            model.seek(to: range.start)
        } label: {
            HStack {
                Label(title, systemImage: symbol)
                Spacer()
                Text("\(EditorTimeText.clock(range.start)) · \(EditorTimeText.duration(range.duration))")
                    .font(.subheadline.monospaced())
                    .foregroundStyle(.secondary)
            }
        }
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
