import SwiftUI
import AVKit

/// Colours and sizes of the Story screens.
enum StoryStyle {
    static let panel = Color(white: 0.11)
    static let raised = Color(white: 0.17)
    static let selected = Color(white: 0.23)
    static let cardRadius: CGFloat = 20
    static let buttonRadius: CGFloat = 18
    /// Label on the accent fill: near-black on the light dark-mode accent, white on the deep light-mode one.
    static let onAccent = Color(uiColor: UIColor { $0.userInterfaceStyle == .dark
        ? UIColor(red: 0, green: 0x17 / 255, blue: 0x2E / 255, alpha: 1) : .white })
    static let needsYou = Color(uiColor: UIColor { $0.userInterfaceStyle == .dark
        ? UIColor(red: 1, green: 0xB3 / 255, blue: 0x40 / 255, alpha: 1) : UIColor(red: 0x9A / 255, green: 0x5B / 255, blue: 0, alpha: 1) })
    static let done = Color(uiColor: UIColor { $0.userInterfaceStyle == .dark
        ? UIColor(red: 0x30 / 255, green: 0xD1 / 255, blue: 0x58 / 255, alpha: 1) : UIColor(red: 0x1D / 255, green: 0x7A / 255, blue: 0x34 / 255, alpha: 1) })
    static let failure = Color(uiColor: UIColor { $0.userInterfaceStyle == .dark
        ? UIColor(red: 1, green: 0x69 / 255, blue: 0x61 / 255, alpha: 1) : UIColor(red: 0xD7 / 255, green: 0, blue: 0x15 / 255, alpha: 1) })
}

/// Main buttons (56 pt; the primary one uses the accent).
struct StoryButtonStyle: ButtonStyle {
    var primary: Bool
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline)
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity, minHeight: 56)
            .padding(.horizontal, Spacing.s)
            .foregroundStyle(primary ? StoryStyle.onAccent : Color.primary)
            .background(primary ? Color.accentColor : Color.dsInset,
                        in: RoundedRectangle(cornerRadius: StoryStyle.buttonRadius, style: .continuous))
            .opacity(isEnabled ? (configuration.isPressed ? 0.8 : 1) : 0.45)
    }
}

/// Two bottom buttons side by side; stacked (primary on top) at accessibility sizes.
struct StoryButtonPair<Secondary: View, Primary: View>: View {
    @ViewBuilder var secondary: Secondary
    @ViewBuilder var primary: Primary
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        if typeSize >= .accessibility3 {
            VStack(spacing: Spacing.s) { primary; secondary }
        } else {
            HStack(spacing: Spacing.m) { secondary; primary }
        }
    }
}

// MARK: - 73–75 Story editor (dark workspace)

struct StoryEditorWorkspace: View {
    @Bindable var model: StoryEditorModel
    var onClose: () -> Void

    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.verticalSizeClass) private var verticalSize
    @State private var showRefine = false
    @State private var showVersions = false
    @State private var showClips = false
    @State private var showSave = false
    @State private var editorProject: StoryEditorProject?
    @State private var editorSize: CGSize = .zero

    /// The editor's keys are off under its sheets and the video editor (Space, Delete and ⌘Z there must not
    /// also play, remove a moment or undo in the story behind).
    private var keysOn: Bool {
        ShortcutCover.presenterKeysOn(covers: [showRefine, showVersions, showClips, showSave, editorProject != nil])
    }

    var body: some View {
        NavigationStack {
            Group {
                if CompactHeightLayout.storyEditorSideBySide(compactHeight: verticalSize == .compact,
                                                             width: Double(editorSize.width), height: Double(editorSize.height)) {
                    // Phone or iPad on its side: the player and its play row alone on the left, as large as the height
                    // allows; the timeline, its tools and the moments on the right. With the timeline and tools
                    // under it the player was left about a third of the short screen.
                    GeometryReader { geometry in
                        let playerWidth = CGFloat(CompactHeightLayout.storyPlayerColumnWidth(
                            containerWidth: Double(geometry.size.width), height: Double(geometry.size.height)))
                        HStack(alignment: .top, spacing: Spacing.l) {
                            VStack(spacing: Spacing.s) {
                                player
                                transport
                            }
                            .frame(width: playerWidth)
                            .frame(maxHeight: .infinity)
                            VStack(spacing: Spacing.s) {
                                if !model.listMode { StoryTimelineStrip(model: model); tools }
                                StoryMomentsList(model: model)
                                bottom
                            }
                            .frame(maxWidth: .infinity)
                        }
                    }
                    .padding(.horizontal, Spacing.l)
                } else {
                    VStack(spacing: Spacing.s) {
                        player
                        Group {
                            transport
                            if !model.listMode { StoryTimelineStrip(model: model); tools }
                            StoryMomentsList(model: model)
                            bottom
                        }
                        .padding(.horizontal, Spacing.l)
                    }
                }
            }
            .padding(.bottom, Spacing.s)
            .onGeometryChange(for: CGSize.self) { $0.size } action: { editorSize = $0 }
            .shortcutScreen([.storyEditor])
            .toolbar { toolbar }
            .navigationBarTitleDisplayMode(.inline)
            .cullWorkspace()
        }
        // Forms over the dark editor follow the system appearance on an opaque background (readable).
        .sheet(isPresented: $showRefine) { StoryRefineSheet(model: model).systemAppearanceSheet() }
        .sheet(isPresented: $showVersions) { StoryVersionsSheet(model: model).systemAppearanceSheet() }
        .sheet(isPresented: $showClips) { StoryClipsSheet(model: model) }
        .sheet(isPresented: $showSave) { StorySaveSheet(model: model).systemAppearanceSheet() }
        .fullScreenCover(item: $editorProject) { project in
            VideoEditorScreen(projectID: project.id)
        }
        .onAppear {
            if typeSize.isAccessibilitySize { model.listMode = true }
            model.editorAppeared()
        }
        .onDisappear { model.editorDisappeared() }
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItemGroup(placement: .topBarLeading) {
            Button { model.undo() } label: {
                Image(systemName: "arrow.uturn.backward").frame(width: HitTarget.minimum, height: HitTarget.minimum)
            }
            .disabled(!model.canUndo)
            .appShortcut(KeyShortcuts.storyUndo, on: keysOn)
            .accessibilityLabel("Undo")
            Menu {
                Button {
                    if let id = model.openInVideoEditor() { presentAfterMenu { editorProject = StoryEditorProject(id: id) } }
                } label: { Label("Open in Video Editor", systemImage: "timeline.selection") }
                Button { presentAfterMenu { showClips = true } } label: { Label("Clips in This Story\u{2026}", systemImage: "film.stack") }
                Toggle(isOn: $model.subtitlesOn) { Label("Subtitles", systemImage: "captions.bubble") }
                Picker(selection: Binding(get: { model.transition }, set: { model.setTransition($0) })) {
                    ForEach(StoryTransition.allCases) { Text($0.label).tag($0) }
                } label: {
                    Label("Transitions", systemImage: "rectangle.2.swap")
                }
                .pickerStyle(.menu)
                Button { model.share(file: false, cutList: true) } label: { Label("Share the Cut List as Text\u{2026}", systemImage: "list.bullet.rectangle") }
            } label: {
                Image(systemName: "ellipsis.circle").frame(width: HitTarget.minimum, height: HitTarget.minimum)
            }
            .accessibilityLabel("More")
        }
        ToolbarItem(placement: .principal) {
            VStack(spacing: 0) {
                Text("Story Edit").font(.headline)
                Text(subtitle).font(.caption).foregroundStyle(.secondary).monospaced()
            }
            .accessibilityElement(children: .combine)
        }
        ToolbarItemGroup(placement: .topBarTrailing) {
            Button { showVersions = true } label: {
                Label("Version \(model.current?.id ?? 1)", systemImage: "clock")
                    .labelStyle(.titleAndIcon)
                    .font(.subheadline.weight(.semibold).monospaced())
            }
            .accessibilityHint("Shows every version of this story")
            Button(action: onClose) {
                Image(systemName: "xmark").frame(width: HitTarget.minimum, height: HitTarget.minimum)
            }
            .accessibilityLabel("Close")
        }
    }

    private var subtitle: String {
        if model.listMode { return "List" }
        guard let index = model.selectedIndex, let count = model.plan?.items.count else { return model.title }
        return "Moment \(index + 1) of \(count) selected"
    }

    private var aspect: CGFloat {
        guard let size = model.composition?.renderSize, size.height > 0 else { return 16 / 9 }
        return max(9 / 16, min(16 / 9, size.width / size.height))
    }

    private var player: some View {
        ZStack(alignment: .bottom) {
            Color.black
            VideoPlayer(player: model.player)
                .aspectRatio(aspect, contentMode: .fit)
            if let subtitle = model.subtitle {
                Text("\u{201C}\(subtitle)\u{201D}")
                    .font(.subheadline.weight(.semibold))
                    .multilineTextAlignment(.center)
                    .shadow(color: .black, radius: 3)
                    .padding(.horizontal, Spacing.l)
                    .padding(.bottom, Spacing.m)
                    .allowsHitTesting(false)
            }
            if let number = model.makingVersion {
                ZStack {
                    Color.black.opacity(0.6)
                    VStack(spacing: Spacing.s) {
                        ProgressView()
                        Text("Making version \(number)\u{2026}").font(.headline)
                    }
                }
                .accessibilityElement(children: .combine)
            }
        }
        .aspectRatio(16 / 9, contentMode: .fit)
        .frame(maxWidth: .infinity)
    }

    /// Play, time and the list toggle on one row when they fit; at large text the toggle goes on its own
    /// row (its words are never broken).
    private var transport: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: Spacing.m) {
                playAndTime
                Spacer()
                transportTrailing
            }
            VStack(alignment: .leading, spacing: Spacing.s) {
                HStack(spacing: Spacing.m) { playAndTime }
                transportTrailing
            }
        }
    }

    @ViewBuilder
    private var playAndTime: some View {
        Button { model.togglePlay() } label: {
            Image(systemName: model.isPlaying ? "pause.fill" : "play.fill")
                .font(.title3)
                .frame(width: HitTarget.minimum, height: HitTarget.minimum)
                .background(StoryStyle.raised, in: Circle())
        }
        .appShortcut(KeyShortcuts.storyPlay, on: keysOn)
        .accessibilityLabel(model.isPlaying ? "Pause" : "Play")
        Text("\(StoryText.clock(model.currentTime)) / \(StoryText.clock(model.composition?.duration ?? 0))")
            .font(.headline.monospaced())
            .lineLimit(1)
            .minimumScaleFactor(0.7)
    }

    @ViewBuilder
    private var transportTrailing: some View {
        if model.listMode {
            Button { model.listMode = false } label: {
                Label("Show Timeline", systemImage: "film")
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                    .fixedSize()
                    .padding(.horizontal, Spacing.m)
                    .frame(minHeight: HitTarget.minimum)
                    .background(StoryStyle.raised, in: Capsule())
            }
            .buttonStyle(.plain)
        } else {
            Text("\(model.plan?.items.count ?? 0) moments").font(.subheadline).foregroundStyle(.secondary)
                .lineLimit(1)
        }
    }

    private var tools: some View {
        HStack(spacing: 0) {
            tool("Trim", "scissors", selected: true) { }
                .accessibilityHint("Drag the yellow handles on the selected moment, or use As List for exact steps")
            tool("Earlier", "chevron.backward") { if let id = model.selectedID { model.edit(.move(id: id, by: -1)) } }
                .appShortcut(KeyShortcuts.storyEarlier, on: keysOn)
            tool("Later", "chevron.forward") { if let id = model.selectedID { model.edit(.move(id: id, by: 1)) } }
                .appShortcut(KeyShortcuts.storyLater, on: keysOn)
            tool("Remove", "xmark") { if let id = model.selectedID { model.edit(.remove(id: id)) } }
                .appShortcut(KeyShortcuts.storyRemove, on: keysOn)
            tool("As List", "list.bullet") { model.listMode = true }
        }
        .disabled(model.makingVersion != nil)
    }

    private func tool(_ title: String, _ symbol: String, selected: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 2) {
                Image(systemName: symbol).font(.body.weight(.semibold))
                // One line, never "Re- / move" in the narrower landscape column at large text: the word shrinks.
                Text(title).font(.caption)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
            }
            .frame(maxWidth: .infinity, minHeight: 52)
            .foregroundStyle(selected ? Color.primary : Color.secondary)
            .background(selected ? StoryStyle.raised : Color.clear, in: RoundedRectangle(cornerRadius: Radius.field, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private var bottom: some View {
        if let toast = model.toast {
            HStack {
                Text(toast).font(.subheadline)
                Spacer()
                Button("Undo") {
                    model.toast = nil
                    model.undo()
                }
                .font(.subheadline.weight(.semibold))
                .frame(minHeight: HitTarget.minimum)
            }
            .padding(.horizontal, Spacing.l)
            .frame(minHeight: 56)
            .background(StoryStyle.raised, in: RoundedRectangle(cornerRadius: StoryStyle.buttonRadius, style: .continuous))
        } else {
            StoryButtonPair {
                Button("Refine Edit\u{2026}") { showRefine = true }
                    .buttonStyle(StoryButtonStyle(primary: false))
                    .disabled(model.makingVersion != nil)
            } primary: {
                Button("Save Video\u{2026}") { showSave = true }
                    .buttonStyle(StoryButtonStyle(primary: true))
                    .appShortcut(KeyShortcuts.storySave, on: keysOn)
                    .disabled(model.makingVersion != nil)
            }
        }
    }
}

/// The moments as text: tap to select and play; drag handles reorder; removed moments wait at the end
/// with Restore. In list mode the selected row opens to steppers and move buttons (75).
struct StoryMomentsList: View {
    @Bindable var model: StoryEditorModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ScrollViewReader { proxy in
            List {
                if let plan = model.plan {
                    ForEach(Array(plan.items.enumerated()), id: \.element.id) { index, item in
                        row(index: index, item: item)
                            .id(item.candidateID)
                    }
                    .onMove { from, to in
                        if let first = from.first { model.edit(.moveTo(from: first, to: to)) }
                    }
                    ForEach(plan.removed) { removed in
                        HStack(spacing: Spacing.m) {
                            Image(systemName: removed.item.kind == .speech ? "text.bubble" : "film")
                                .foregroundStyle(.secondary)
                                .accessibilityHidden(true)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Removed: " + label(removed.item)).foregroundStyle(.secondary).lineLimit(2)
                                Text("\(model.clipLabel(removed.item.videoID)) \u{00B7} \(StoryText.clock(removed.item.range.start)) \u{2013} \(StoryText.clock(removed.item.range.end))")
                                    .font(.footnote.monospaced()).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button("Restore") { model.edit(.restore(id: removed.id)) }
                                .font(.subheadline.weight(.semibold))
                                .padding(.horizontal, Spacing.m)
                                .frame(minHeight: HitTarget.minimum)
                                .background(StoryStyle.raised, in: Capsule())
                                .buttonStyle(.plain)
                        }
                        .listRowBackground(StoryStyle.panel)
                        .moveDisabled(true)
                    }
                }
                if let note = model.planNote {
                    Text(note).font(.footnote).foregroundStyle(.secondary)
                        .listRowBackground(StoryStyle.panel)
                        .moveDisabled(true)
                }
            }
            .listStyle(.plain)
            .environment(\.editMode, .constant(.active))
            .scrollContentBackground(.hidden)
            .background(StoryStyle.panel)
            .clipShape(RoundedRectangle(cornerRadius: StoryStyle.cardRadius, style: .continuous))
            .onChange(of: model.currentItemID) { _, id in
                guard let id, model.isPlaying else { return }
                withAnimation(reduceMotion ? nil : .default) { proxy.scrollTo(id, anchor: .center) }
            }
        }
    }

    private func label(_ item: StoryItem) -> String {
        item.text.isEmpty ? (model.descriptions[item.candidateID] ?? "Quiet moment") : "\u{201C}\(item.text)\u{201D}"
    }

    @ViewBuilder
    private func row(index: Int, item: StoryItem) -> some View {
        let selected = item.candidateID == model.selectedID
        let playing = item.candidateID == model.currentItemID
        VStack(alignment: .leading, spacing: Spacing.s) {
            HStack(alignment: .firstTextBaseline, spacing: Spacing.m) {
                Text("\(index + 1)").font(.subheadline.monospaced()).foregroundStyle(.secondary).frame(minWidth: 20)
                Image(systemName: item.kind == .speech ? "text.bubble" : "film")
                    .foregroundStyle(.secondary)
                    .accessibilityLabel(item.kind == .speech ? "Speech" : "No speech")
                VStack(alignment: .leading, spacing: 2) {
                    Text(label(item))
                        .font(.body.weight(playing || selected ? .semibold : .regular))
                        .foregroundStyle(item.text.isEmpty ? Color.secondary : Color.primary)
                    Text("\(model.clipLabel(item.videoID)) \u{00B7} \(StoryText.clock(item.range.start)) \u{2013} \(StoryText.clock(item.range.end))"
                         + (selected ? " \u{00B7} \(StoryText.length(item.duration))" : "")
                         + (item.kind == .action ? " \u{00B7} no speech" : ""))
                        .font(.footnote.monospaced())
                        .foregroundStyle(.secondary)
                }
            }
            if model.listMode && selected {
                StoryListControls(model: model, item: item)
            }
        }
        .padding(.vertical, 2)
        .contentShape(Rectangle())
        .onTapGesture {
            model.selectedID = item.candidateID
            model.seek(to: item.candidateID)
        }
        .listRowBackground(selected || playing ? StoryStyle.selected : StoryStyle.panel)
        .accessibilityElement(children: model.listMode && selected ? .contain : .combine)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityAction(named: "Play from Here") { model.seek(to: item.candidateID) }
        .accessibilityAction(named: "Move Up") { model.edit(.move(id: item.candidateID, by: -1)) }
        .accessibilityAction(named: "Move Down") { model.edit(.move(id: item.candidateID, by: 1)) }
        .accessibilityAction(named: "Remove") { model.edit(.remove(id: item.candidateID)) }
    }
}

/// List mode (75): exact start and end, and moving without dragging.
struct StoryListControls: View {
    @Bindable var model: StoryEditorModel
    let item: StoryItem
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        VStack(spacing: Spacing.s) {
            let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: Spacing.s)) : AnyLayout(HStackLayout(spacing: Spacing.m))
            layout {
                stepper("Start", item.range.start, start: true)
                stepper("End", item.range.end, start: false)
            }
            let buttons = typeSize >= .accessibility3 ? AnyLayout(VStackLayout(spacing: Spacing.s)) : AnyLayout(HStackLayout(spacing: Spacing.s))
            buttons {
                small("Move Up") { model.edit(.move(id: item.candidateID, by: -1)) }
                small("Move Down") { model.edit(.move(id: item.candidateID, by: 1)) }
                small("Remove") { model.edit(.remove(id: item.candidateID)) }
            }
        }
    }

    private func stepper(_ title: String, _ value: Double, start: Bool) -> some View {
        HStack(spacing: Spacing.s) {
            VStack(alignment: .leading, spacing: 0) {
                Text(title).font(.caption).foregroundStyle(.secondary)
                Text(StoryText.clock(value)).font(.headline.monospaced())
            }
            Spacer(minLength: 0)
            small("\u{2212}", label: "\(title) 1 second earlier") { model.nudge(start: start, by: -1) }
                .frame(width: 52)
            small("+", label: "\(title) 1 second later") { model.nudge(start: start, by: 1) }
                .frame(width: 52)
        }
        .accessibilityElement(children: .contain)
    }

    private func small(_ title: String, label: String? = nil, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.headline)
                .frame(maxWidth: .infinity, minHeight: HitTarget.minimum)
                .background(StoryStyle.raised, in: RoundedRectangle(cornerRadius: Radius.field, style: .continuous))
        }
        .buttonStyle(.borderless)
        .accessibilityLabel(label ?? title)
    }
}

/// One block per moment (width = length): spoken moments with a speech band, quiet ones hatched; tap
/// selects; the selected moment has yellow trim handles; drag elsewhere to scrub.
struct StoryTimelineStrip: View {
    @Bindable var model: StoryEditorModel
    @State private var dragging: (start: Bool, offset: CGFloat)?
    @State private var reordering: (id: Int, x: CGFloat)?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { proxy in
            let entries = model.composition?.entries ?? []
            let total = max(0.1, model.composition?.duration ?? 1)
            let items = model.plan?.items ?? []
            let scale = proxy.size.width / total
            ZStack(alignment: .topLeading) {
                Color.clear
                    .contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 0).onChanged { value in
                        model.seek(seconds: max(0, min(total, value.location.x / max(1, proxy.size.width) * total)))
                    })
                ForEach(entries) { entry in
                    let lifted = reordering?.id == entry.itemID
                    block(item: items.first { $0.candidateID == entry.itemID }, entry: entry,
                          width: max(4, entry.duration * scale - 2), height: proxy.size.height)
                        .scaleEffect(lifted && !reduceMotion ? 1.08 : 1)
                        .shadow(radius: lifted ? 6 : 0)
                        .offset(x: entry.start * scale + (lifted ? reordering?.x ?? 0 : 0))
                        .zIndex(lifted ? 1 : 0)
                        .onTapGesture {
                            model.selectedID = entry.itemID
                            model.seek(to: entry.itemID)
                        }
                        .gesture(LongPressGesture(minimumDuration: 0.3).sequenced(before: DragGesture(minimumDistance: 0))
                            .onChanged { value in
                                if case .second(true, let drag) = value {
                                    reordering = (entry.itemID, drag?.translation.width ?? 0)
                                }
                            }
                            .onEnded { value in
                                if case .second(true, let drag) = value, let drag {
                                    drop(entry, dx: drag.translation.width, entries: entries, scale: scale)
                                }
                                reordering = nil
                            })
                }
                if let entry = entries.first(where: { $0.itemID == model.selectedID }) {
                    handle(start: true, x: entry.start * scale, height: proxy.size.height, scale: scale)
                    handle(start: false, x: entry.end * scale - 2, height: proxy.size.height, scale: scale)
                }
                Rectangle()
                    .fill(.white)
                    .frame(width: 2, height: proxy.size.height + 6)
                    .offset(x: scale * min(total, model.currentTime) - 1, y: -3)
                    .allowsHitTesting(false)
            }
        }
        .frame(height: 56)
        .accessibilityElement()
        .accessibilityLabel("Timeline")
        .accessibilityValue("\(StoryText.clock(model.currentTime)) of \(StoryText.clock(model.composition?.duration ?? 0)), \(model.plan?.items.count ?? 0) moments")
        .accessibilityAdjustableAction { direction in
            let duration = model.composition?.duration ?? 0
            switch direction {
            case .increment: model.seek(seconds: min(duration, model.currentTime + 5))
            case .decrement: model.seek(seconds: max(0, model.currentTime - 5))
            @unknown default: break
            }
        }
    }

    /// Drag a block sideways (after a short hold) to move the moment.
    private func drop(_ entry: StoryTimelineEntry, dx: CGFloat, entries: [StoryTimelineEntry], scale: CGFloat) {
        guard let from = entries.firstIndex(where: { $0.itemID == entry.itemID }) else { return }
        let center = (entry.start + entry.duration / 2) * scale + dx
        let position = entries.filter { $0.itemID != entry.itemID && ($0.start + $0.duration / 2) * scale < center }.count
        guard position != from else { return }
        model.edit(.moveTo(from: from, to: position > from ? position + 1 : position))
    }

    private func handle(start: Bool, x: CGFloat, height: CGFloat, scale: CGFloat) -> some View {
        let offset = dragging?.start == start ? dragging?.offset ?? 0 : 0
        return RoundedRectangle(cornerRadius: 3)
            .fill(Color.yellow)
            .frame(width: 10, height: height + 8)
            .overlay(Capsule().fill(Color.black).frame(width: 2, height: 14))
            .frame(width: 44, height: height + 8)
            .contentShape(Rectangle())
            .offset(x: x + offset - (start ? 22 : 18), y: -4)
            .gesture(DragGesture(minimumDistance: 2)
                .onChanged { value in dragging = (start, value.translation.width) }
                .onEnded { value in
                    dragging = nil
                    let seconds = Double(value.translation.width / max(scale, 0.0001))
                    if abs(seconds) >= 0.1 { model.nudge(start: start, by: seconds) }
                })
            .accessibilityHidden(true)
    }

    private func block(item: StoryItem?, entry: StoryTimelineEntry, width: CGFloat, height: CGFloat) -> some View {
        let isSelected = entry.itemID == model.selectedID
        return ZStack(alignment: .bottom) {
            if let image = model.thumbnails[entry.itemID] {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                StoryStyle.raised
            }
            ZStack {
                if item?.kind == .speech {
                    Color.black.opacity(0.75)
                    Image(systemName: "text.bubble").font(.caption2)
                } else {
                    Color.black.opacity(0.6)
                    StoryHatch().fill(Color.white.opacity(0.45))
                }
            }
            .frame(height: height * 0.35)
        }
        .frame(width: width, height: height)
        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).stroke(isSelected ? Color.yellow : Color.clear, lineWidth: 3))
    }
}

/// Diagonal stripes for moments without speech (so the difference is not colour alone).
struct StoryHatch: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        var x = -rect.height
        while x < rect.width {
            path.move(to: CGPoint(x: x, y: rect.maxY))
            path.addLine(to: CGPoint(x: x + rect.height, y: rect.minY))
            path.addLine(to: CGPoint(x: x + rect.height + 1.5, y: rect.minY))
            path.addLine(to: CGPoint(x: x + 1.5, y: rect.maxY))
            path.closeSubpath()
            x += 6
        }
        return path
    }
}

// MARK: - 76 Refine Edit

struct StoryFeedbackChip: Identifiable, Hashable {
    var change: StoryChange
    var title: String
    var id: String { title }

    static let all: [StoryFeedbackChip] = [
        StoryFeedbackChip(change: .shorter, title: "Shorter"),
        StoryFeedbackChip(change: .longer, title: "Longer"),
        StoryFeedbackChip(change: .moreTalking, title: "More Speech"),
        StoryFeedbackChip(change: .moreAction, title: "More Action"),
        StoryFeedbackChip(change: .differentOpening, title: "Different Opening")
    ]
}

struct StoryRefineSheet: View {
    @Bindable var model: StoryEditorModel
    @Environment(\.dismiss) private var dismiss
    @State private var draft = StoryFeedbackDraft()
    @State private var messages: [String] = []
    @State private var task: Task<Void, Never>?
    @FocusState private var typing: Bool

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    StoryChipFlow(spacing: Spacing.s) {
                        ForEach(StoryFeedbackChip.all) { chip($0) }
                    }
                    .padding(.vertical, Spacing.xs)
                }
                Section {
                    TextField("For example: end on the part where the boat comes back", text: $draft.text, axis: .vertical)
                        .lineLimit(1...5)
                        .focused($typing)
                } header: {
                    Text("Or Say What to Change").sectionLabel()
                } footer: {
                    VStack(alignment: .leading, spacing: Spacing.s) {
                        // By position: two refused changes can give the same words, and repeated ids confuse the list.
                        ForEach(Array(messages.enumerated()), id: \.offset) { _, message in
                            Label(message, systemImage: "exclamationmark.triangle").foregroundStyle(StoryStyle.needsYou)
                        }
                        Text("Understood on this device; it may not get everything right. Makes Version \(model.nextVersionNumber). Version \(model.current?.id ?? 1)\((model.current?.handEdits ?? 0) > 0 ? ", with your hand edits," : "") stays in Versions.")
                    }
                }
            }
            .navigationTitle("Refine Edit")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        task?.cancel()
                        dismiss()
                    }
                }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
              BottomActionBar {
                Button {
                    typing = false
                    let request = draft
                    task = Task {
                        let result = await model.makeVersion(request)
                        if Task.isCancelled { return }
                        messages = result
                        task = nil
                        if result.isEmpty { dismiss() }
                    }
                } label: {
                    if task != nil {
                        HStack(spacing: Spacing.s) { ProgressView(); Text("Making Version \(model.nextVersionNumber)\u{2026}") }
                    } else {
                        Text("Make Version \(model.nextVersionNumber)")
                    }
                }
                .buttonStyle(StoryButtonStyle(primary: true))
                .disabled(draft.isEmpty || task != nil)
              }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func chip(_ chip: StoryFeedbackChip) -> some View {
        let on = draft.chips.contains(chip.change)
        return Button {
            draft.toggle(chip.change)
            messages = []
        } label: {
            ChipLabel(title: chip.title, symbol: on ? "checkmark" : "plus")
                .font(.subheadline.weight(.semibold))
                .padding(.horizontal, Spacing.m)
                .frame(minHeight: HitTarget.minimum)
                .foregroundStyle(on ? Color(uiColor: .systemBackground) : Color.primary)
                .background(on ? Color.primary : Color.dsInset, in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// Wrapping row of chips.
struct StoryChipFlow: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 360
        var x: CGFloat = 0, y: CGFloat = 0, row: CGFloat = 0
        for view in subviews {
            let size = Self.size(of: view, width: width)
            if x > 0, x + size.width > width { x = 0; y += row + spacing; row = 0 }
            x += size.width + spacing
            row = max(row, size.height)
        }
        return CGSize(width: width, height: y + row)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, row: CGFloat = 0
        for view in subviews {
            let size = Self.size(of: view, width: bounds.width)
            if x > bounds.minX, x + size.width > bounds.maxX { x = bounds.minX; y += row + spacing; row = 0 }
            view.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            row = max(row, size.height)
        }
    }

    /// A chip wider than the row is offered the row's width (it wraps its text instead of running off).
    private static func size(of view: LayoutSubview, width: CGFloat) -> CGSize {
        let size = view.sizeThatFits(.unspecified)
        return size.width > width ? view.sizeThatFits(ProposedViewSize(width: width, height: nil)) : size
    }
}

/// A chip's symbol and words for `StoryChipFlow`. Not a `Label`: in a Form row a Label takes the list's style,
/// which measured the words at no width when the flow asked for the chip's natural size, leaving tall pills
/// with only the symbol (Refine Edit, the video editor's Picture panel).
struct ChipLabel: View {
    let title: String
    let symbol: String

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: symbol)
                .accessibilityHidden(true)
            Text(title)
        }
        .accessibilityElement(children: .combine)
    }
}

// MARK: - 77 Versions

struct StoryVersionsSheet: View {
    @Bindable var model: StoryEditorModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(model.history.versions.reversed()) { version in
                        row(version)
                    }
                } footer: {
                    Text("Versions are kept with this story until you delete it or the app is closed. Saved videos stay in Photos.")
                }
            }
            .navigationTitle("Versions")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { CloseButton { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
    }

    private func row(_ version: StoryVersion) -> some View {
        let showing = version.id == model.current?.id
        return HStack(spacing: Spacing.m) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Version \(version.id)").font(.headline)
                Text(version.description).font(.subheadline).foregroundStyle(.secondary)
                Text("\(StoryText.clock(version.plan.duration)) \u{00B7} \(CountText.of(version.plan.items.count, "moment")) \u{00B7} \(version.created.formatted(date: .omitted, time: .shortened))")
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if showing {
                Label("Showing", systemImage: "checkmark").font(.footnote)
            } else {
                Button("Restore") {
                    model.restore(version)
                    dismiss()
                }
                .buttonStyle(.bordered)
                .accessibilityLabel("Restore Version \(version.id)")
            }
        }
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Clips in This Story

struct StoryClipsSheet: View {
    @Bindable var model: StoryEditorModel
    @Environment(\.dismiss) private var dismiss
    @State private var excluded: Set<String> = []
    @State private var messages: [String] = []

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(model.storyVideos) { video in row(video) }
                } header: {
                    Text("Clips \u{00B7} \(model.storyVideos.count - excluded.count) of \(model.storyVideos.count) used").sectionLabel()
                } footer: {
                    VStack(alignment: .leading, spacing: Spacing.s) {
                        ForEach(Array(messages.enumerated()), id: \.offset) { Text($0.element).foregroundStyle(StoryStyle.needsYou) }
                        Text("Leaving a clip out of this story does not change the video file.")
                    }
                }
            }
            .dsInlineTitle("Clips in This Story")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Make Version \(model.nextVersionNumber)") {
                        var draft = StoryFeedbackDraft()
                        draft.excludedVideos = excluded
                        Task {
                            messages = await model.makeVersion(draft)
                            if messages.isEmpty { dismiss() }
                        }
                    }
                    .disabled(model.makingVersion != nil || excluded == (model.current?.settings.excludedVideos ?? [])
                              || excluded.count == model.storyVideos.count)
                }
            }
        }
        .onAppear { excluded = model.current?.settings.excludedVideos ?? [] }
    }

    private func row(_ video: StoryVideo) -> some View {
        let out = excluded.contains(video.id)
        return Button {
            if out { excluded.remove(video.id) } else { excluded.insert(video.id) }
            messages = []
        } label: {
            HStack(spacing: Spacing.m) {
                StoryThumbnailView(item: video.item, side: 48)
                VStack(alignment: .leading, spacing: 2) {
                    Text(model.clipLabel(video.id))
                    Text(detail(video)).font(.footnote).foregroundStyle(.secondary)
                }
                Spacer()
                Image(systemName: out ? "circle" : "checkmark.circle.fill")
                    .font(.title3)
                    .foregroundStyle(out ? Color.secondary : Color.accentColor)
                    .accessibilityHidden(true)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityValue(out ? "Left out" : "Used")
    }

    private func detail(_ video: StoryVideo) -> String {
        var parts = [video.item.name, StoryText.clock(video.duration)]
        let subjects = (model.subjectsByVideo[video.id] ?? []).filter { ["people", "animals"].contains($0) }.sorted()
        if !subjects.isEmpty { parts.append("possible " + subjects.joined(separator: ", ")) }
        return parts.joined(separator: " \u{00B7} ")
    }
}

// MARK: - 78–81 Save Video

struct StorySaveSheet: View {
    @Bindable var model: StoryEditorModel
    @Environment(\.dismiss) private var dismiss
    @State private var choice: StorySaveOption?
    @State private var free = StorySaveEstimate.freeSpace()
    @State private var showCaption = false
    @State private var pendingCaption: String?

    var body: some View {
        NavigationStack {
            Group {
                switch model.saveState {
                case .idle: options
                case .saving(let fraction, let label, let started): saving(fraction, label, started)
                case .failed(let reason, let detail, let outOfSpace, let option): failed(reason, detail, outOfSpace, option)
                case .done(let info): done(info)
                }
            }
            .navigationTitle("Save Video")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    if case .idle = model.saveState { Button("Cancel") { dismiss() } }
                }
                ToolbarItem(placement: .confirmationAction) {
                    if case .done = model.saveState { CloseButton { model.saveState = .idle; dismiss() } }
                    else if case .failed = model.saveState { CloseButton { model.saveState = .idle; dismiss() } }
                }
            }
        }
        .interactiveDismissDisabled(isSaving)
        .onAppear {
            free = StorySaveEstimate.freeSpace()
            if choice == nil { choice = model.saveOptions.first { StorySaveEstimate.fits($0.bytes, free: free) } ?? model.saveOptions.first }
        }
    }

    private var isSaving: Bool { if case .saving = model.saveState { return true } else { return false } }

    private var options: some View {
        Form {
            Section(header: Text("Resolution").sectionLabel()) {
                ForEach(model.saveOptions) { option in
                    let fits = StorySaveEstimate.fits(option.bytes, free: free)
                    Button {
                        choice = option
                    } label: {
                        HStack {
                            Image(systemName: choice == option ? "checkmark.circle.fill" : "circle")
                                .foregroundStyle(choice == option ? Color.accentColor : Color.secondary)
                                .accessibilityHidden(true)
                            Text(option.label)
                            Spacer()
                            if fits {
                                Text(StorySaveEstimate.about(option.bytes)).foregroundStyle(.secondary)
                            } else {
                                Label("Not enough space for \(option.label)", systemImage: "exclamationmark.triangle")
                                    .font(.footnote)
                                    .foregroundStyle(StoryStyle.needsYou)
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(choice == option ? .isSelected : [])
                }
            }
            Section {
                LabeledContent("Duration", value: StoryText.clock(model.composition?.duration ?? 0))
                LabeledContent("Estimated size", value: choice.map { StorySaveEstimate.about($0.bytes) } ?? "\u{2013}")
                LabeledContent("Free on this \(DeviceWords.word)", value: free.map { ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) } ?? "Unknown")
                LabeledContent("Save to", value: "Photos, album \u{201C}\(StoryAlbum.title)\u{201D}")
            } footer: {
                Text("Saves Version \(model.current?.id ?? 1) as a new video. Your \(model.storyVideos.count) original video files are not changed.")
            }
            BottomActionInlineSection { saveButton }
        }
        .bottomActionBar { saveButton }
    }

    private var saveButton: some View {
        Button("Save Video") { if let choice { model.save(choice) } }
            .buttonStyle(StoryButtonStyle(primary: true))
            .disabled(choice.map { !StorySaveEstimate.fits($0.bytes, free: free) } ?? true)
    }

    private func saving(_ fraction: Double, _ label: String, _ started: Date) -> some View {
        let duration = model.composition?.duration ?? 0
        return VStack(alignment: .leading, spacing: Spacing.m) {
            Text("Saving video").font(.title2.bold())
            ProgressView(value: fraction)
            HStack {
                Text("\(StoryText.clock(fraction * duration)) of \(StoryText.clock(duration)) \u{00B7} \(label)")
                Spacer()
                if let left = StorySaveEstimate.remaining(fraction: fraction, elapsed: Date().timeIntervalSince(started)) { Text(left) }
            }
            .font(.footnote.monospaced())
            .foregroundStyle(.secondary)
            if let note = model.saveRestartNote {
                Text(note).font(.footnote)
            }
            Text("You can keep editing or leave this screen. Cancel discards the unfinished file; your edit and versions stay.")
                .font(.footnote)
                .foregroundStyle(.secondary)
            Spacer()
            Button("Cancel") { model.stopSaving() }
                .buttonStyle(StoryButtonStyle(primary: false))
        }
        .padding(Spacing.l)
    }

    private func failed(_ reason: String, _ detail: String, _ outOfSpace: Bool, _ option: StorySaveOption) -> some View {
        let smaller = model.saveOptions.first { $0.shortEdge < option.shortEdge }
        return VStack(alignment: .leading, spacing: Spacing.m) {
            Label("Couldn\u{2019}t Save", systemImage: "xmark").font(.title2.bold()).foregroundStyle(StoryStyle.failure)
            Text(reason).font(.headline)
            Text(detail)
            Text(StorySaveFailedWording.line(fileMade: model.savedFile != nil, versions: model.history.versions.count))
                .foregroundStyle(.secondary)
            Spacer()
            if model.savedFile != nil {
                // The video was made but Photos didn't keep it: Share (or Save to Files from there) keeps it.
                shareFileButton
                Button("Try Again") { model.save(option) }
                    .buttonStyle(StoryButtonStyle(primary: false))
            } else if outOfSpace, let smaller {
                Button("Save at \(smaller.label) (\(StorySaveEstimate.about(smaller.bytes)))") { model.save(smaller) }
                    .buttonStyle(StoryButtonStyle(primary: true))
                Button("Try Again at \(option.label)") { model.save(option) }
                    .buttonStyle(StoryButtonStyle(primary: false))
            } else {
                Button("Try Again") { model.save(option) }
                    .buttonStyle(StoryButtonStyle(primary: true))
            }
        }
        .padding(Spacing.l)
    }

    private func done(_ info: StoryEditorModel.SavedInfo) -> some View {
        List {
            Section {
                // What happened (saved, and where), then the file's details in a smaller line: "Done" alone did
                // not say what was done, and the details ran into the Photos sentence.
                VStack(alignment: .leading, spacing: Spacing.s) {
                    Label("Video Saved", systemImage: "checkmark").font(.title3.bold()).foregroundStyle(StoryStyle.done)
                    Text(info.line).fixedSize(horizontal: false, vertical: true)
                    SeparatedLine(parts: StorySavedWording.details(version: info.version, duration: StoryText.clock(info.duration),
                                                                   resolution: info.resolution, bytes: info.bytes))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, Spacing.xs)
            }
            Section {
                Button { model.showInPhotos() } label: { Label("Show in Photos", systemImage: "photo.on.rectangle") }
                Button { showCaption = true } label: { Label("Write a Caption\u{2026}", systemImage: "text.quote") }
                Button { model.share(file: false, cutList: true) } label: { Label("Share the Cut List as Text\u{2026}", systemImage: "list.bullet.rectangle") }
            } footer: {
                Text("Sharing uses Apple\u{2019}s share sheet; anything sent from there leaves this device.")
            }
            BottomActionInlineSection { shareFileButton }
        }
        .sheet(isPresented: $showCaption, onDismiss: {
            if let caption = pendingCaption {
                pendingCaption = nil
                model.share(caption: caption)
            }
        }) {
            CaptionDraftsView(facts: model.captionFacts(), thumbnails: Array(model.videos.prefix(4))) { caption in
                pendingCaption = caption
            }
        }
        .bottomActionBar { shareFileButton }
    }

    private var shareFileButton: some View {
        Button("Share\u{2026}") { model.share(file: true, cutList: false) }
            .buttonStyle(StoryButtonStyle(primary: true))
    }
}

/// A saved video editor project to open.
struct StoryEditorProject: Identifiable {
    let id: UUID
}

/// What a failed save says under its reason: nothing saved, or (when Photos didn't keep the finished video)
/// that the video is still here to share or save to Files until Story Edit closes.
enum StorySaveFailedWording {
    static func line(fileMade: Bool, versions: Int) -> String {
        let kept = "Your edit and its \(versions == 1 ? "version is" : "\(versions) versions are") still here."
        if fileMade {
            return "The video was made but isn\u{2019}t in Photos. Share it or save it to Files before you close Story Edit. \(kept)"
        }
        return "Nothing was saved and nothing was changed. \(kept)"
    }
}

/// The saved video's details under "Video Saved": "Version 2 · 0:27 · 1080p · 14.6 MB".
enum StorySavedWording {
    static func details(version: Int, duration: String, resolution: String, bytes: Int64) -> [String] {
        ["Version \(version)", duration, resolution, ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)]
    }
}
