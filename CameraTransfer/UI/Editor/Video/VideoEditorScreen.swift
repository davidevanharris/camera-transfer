import SwiftUI
import AVFoundation

// Video editor: the screen. A dark media workspace (always dark, like the other video screens).
// iPhone: viewer on top, transport, timeline (or the list editor), one contextual tool row in thumb reach.
// iPad (regular width): media browser | viewer | inspector over a full-width timeline; keyboard shortcuts.
// Close keeps everything: the project is saved as you go.

struct VideoEditorScreen: View {
    enum Start: Equatable {
        case project(UUID)
        case file(URL)
    }

    let start: Start
    /// Screenshots: open with the first clip selected (handles and inspector showing).
    var selectFirstClip = false
    @Environment(\.dismiss) private var dismiss
    @State private var model: VideoEditorModel?
    @State private var failure: String?

    init(projectID: UUID, selectFirstClip: Bool = false) {
        start = .project(projectID)
        self.selectFirstClip = selectFirstClip
    }
    /// A new project with one video or photo from this app's On iPhone files.
    init(newProjectFrom url: URL) { start = .file(url) }

    var body: some View {
        Group {
            if let model {
                VideoEditorWorkspace(model: model, close: {
                    // Not closed while the latest changes could not be saved (asked again, it closes).
                    guard model.saveBeforeClosing() else { return }
                    model.close()
                    dismiss()
                }, openProject: { id in switchTo(id) })
            } else if let failure {
                VStack(spacing: Spacing.l) {
                    Label(failure, systemImage: "xmark.octagon.fill")
                        .foregroundStyle(.white)
                        .multilineTextAlignment(.center)
                    Button("Close") { dismiss() }
                        .buttonStyle(.bordered)
                }
                .padding()
            } else {
                ProgressView("Opening the editor…")
                    .foregroundStyle(.white)
            }
        }
        .cullWorkspace()
        .task { await open() }
    }

    private func open() async {
        guard model == nil else { return }
        switch start {
        case .project(let id):
            do {
                let project = try EditorProjectStore.shared.load(id)
                let created = VideoEditorModel(project: project)
                if selectFirstClip, let first = project.clips.first {
                    created.selection = .clip(first.id)
                    created.playhead = EditorTime(seconds: 1)
                }
                model = created
                created.start()
            } catch {
                failure = error.localizedDescription
            }
        case .file(let url):
            let resolver = EditorMediaResolver()
            let ref = EditorProjectImport.mediaRef(photosIdentifier: nil, fileURL: url, documents: resolver.documents)
            var project = EditorProject(title: url.deletingPathExtension().lastPathComponent)
            project.settings.matchFirstClip = true
            do {
                if resolver.isStill(ref) {
                    project.clips = [.photo(ref, duration: EditorTime(seconds: 4), name: url.lastPathComponent)]
                } else {
                    let asset = try await resolver.asset(for: ref)
                    let info = try await EditorMediaProbe.info(asset)
                    project.analysis.media[ref.cacheKey] = info
                    project.clips = [.video(ref, range: EditorTimeRange(start: .zero, duration: info.duration), mediaDuration: info.duration,
                                            name: url.deletingPathExtension().lastPathComponent, hasAudio: info.hasAudio)]
                }
                project.origin = EditorProjectOrigin(source: AppTab.onDevice.title, detail: url.lastPathComponent)
                try EditorProjectStore.shared.save(project)
                let created = VideoEditorModel(project: project)
                model = created
                created.start()
            } catch {
                failure = "This video could not be opened: \(error.localizedDescription)"
            }
        }
    }

    private func switchTo(_ id: UUID) {
        guard id != model?.project.id else { return }
        do {
            // Loaded first: a project that can't be opened leaves the open one as it was (not half-closed).
            let project = try EditorProjectStore.shared.load(id)
            model?.close()
            let created = VideoEditorModel(project: project)
            model = created
            created.start()
        } catch {
            model?.show(error.localizedDescription, error: true)
        }
    }
}

struct VideoEditorWorkspace: View {
    @Bindable var model: VideoEditorModel
    let close: () -> Void
    let openProject: (UUID) -> Void

    @Environment(\.horizontalSizeClass) private var horizontalSize
    @Environment(\.verticalSizeClass) private var verticalSize
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var sheet: EditorInspectorFocus?
    @State private var showBrowser = false
    @State private var showExport = false
    @State private var showProjects = false
    @State private var showShortcuts = false
    @State private var renaming = false
    @State private var newTitle = ""
    @State private var timelineWidth: CGFloat = 400
    @FocusState private var keyFocus: Bool

    private var useList: Bool { model.preferList ?? typeSize.isAccessibilitySize }
    private var isWide: Bool { horizontalSize == .regular && verticalSize == .regular }

    var body: some View {
        Group {
            if isWide {
                padLayout
            } else if verticalSize == .compact {
                landscapePhoneLayout
            } else {
                phoneLayout
            }
        }
        .overlay(alignment: .top) { toastView }
        .focusable()
        .focusEffectDisabled()
        .focused($keyFocus)
        .onKeyPress(phases: .down) { press in handleKey(press) }
        .shortcutScreen([.videoEditor])
        .onAppear { keyFocus = true }
        .task {
            // Screenshot mode only: open an inspector page or Export (`-SampleScreen video-editor-…`).
            guard SampleMode.isActive, SampleMode.videoEditorInspector != nil || SampleMode.videoEditorOpensExport else { return }
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            if let focus = SampleMode.videoEditorInspector {
                // As the More menu does: the project pages show with nothing selected (with the first clip
                // still selected, the Project sheet was empty).
                if focus == .project || focus == .captions || focus == .markers { model.selection = .none }
                sheet = focus
            }
            if SampleMode.videoEditorOpensExport { showExport = true }
        }
        .sheet(item: $sheet) { focus in
            NavigationStack {
                EditorInspector(model: model, focus: focus)
                    .navigationTitle(sheetTitle(focus))
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar { ToolbarItem(placement: .confirmationAction) { CloseButton { sheet = nil } } }
            }
            .presentationDetents([.medium, .large])
            .presentationBackgroundInteraction(.enabled(upThrough: .medium))
            .environment(\.colorScheme, .dark)
        }
        .sheet(isPresented: $showBrowser) {
            NavigationStack {
                EditorMediaBrowser(model: model, dismissAfterAdding: { showBrowser = false })
                    .navigationTitle("Add")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar { ToolbarItem(placement: .confirmationAction) { CloseButton { showBrowser = false } } }
            }
            .presentationDetents([.medium, .large])
            .environment(\.colorScheme, .dark)
        }
        .sheet(isPresented: $showExport) {
            EditorExportView(model: model)
                .presentationDetents([.large])
        }
        .sheet(isPresented: $showProjects) {
            EditorProjectsView(currentID: model.project.id, open: openProject, renameCurrent: { model.renameAndSave($0) },
                               duplicateCurrent: { try model.duplicateProject(title: $0) })
        }
        .sheet(isPresented: $showShortcuts) { EditorShortcutsView() }
        .alert("Rename Project", isPresented: $renaming) {
            TextField("Name", text: $newTitle)
            Button("Rename") { model.rename(newTitle) }
            Button("Cancel", role: .cancel) {}
        }
        .persistentSystemOverlays(.hidden)
        .statusBarHidden(verticalSize == .compact)
    }

    private func sheetTitle(_ focus: EditorInspectorFocus) -> String {
        switch model.selection {
        case .none: return focus == .all ? "Project" : focus.title
        default: return focus.title
        }
    }

    // MARK: Layouts

    private var phoneLayout: some View {
        VStack(spacing: 0) {
            topBar
            EditorViewer(model: model)
                .frame(maxHeight: typeSize.isAccessibilitySize ? 220 : 300)
            warningLine
            EditorTransport(model: model)
                .padding(.vertical, Spacing.xs)
            editingArea
                .frame(maxHeight: .infinity)
            if model.recorder.isRecording {
                recordingBar
            } else {
                toolRow
            }
        }
    }

    private var landscapePhoneLayout: some View {
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                EditorViewer(model: model)
                EditorTransport(model: model)
            }
            .frame(maxWidth: .infinity)
            VStack(spacing: 0) {
                topBar
                warningLine
                editingArea
                if model.recorder.isRecording { recordingBar } else { toolRow }
            }
            .frame(maxWidth: .infinity)
        }
    }

    private var padLayout: some View {
        VStack(spacing: 0) {
            topBar
            HStack(spacing: 0) {
                EditorMediaBrowser(model: model)
                    .frame(width: 300)
                    .scrollContentBackground(.hidden)
                    .background(CullWorkspace.panel)
                Divider().overlay(CullWorkspace.hairline)
                VStack(spacing: 0) {
                    EditorViewer(model: model)
                    warningLine
                    EditorTransport(model: model).padding(.vertical, Spacing.xs)
                }
                Divider().overlay(CullWorkspace.hairline)
                EditorInspector(model: model)
                    .frame(width: 340)
            }
            Divider().overlay(CullWorkspace.hairline)
            editingArea
                .frame(height: typeSize.isAccessibilitySize ? 380 : 300)
            if model.recorder.isRecording { recordingBar } else { toolRow }
        }
    }

    @ViewBuilder
    private var editingArea: some View {
        if useList {
            EditorClipListView(model: model) { focus in sheet = focus }
        } else {
            GeometryReader { proxy in
                EditorTimelineView(model: model)
                    .onAppear { timelineWidth = proxy.size.width }
                    .onChange(of: proxy.size.width) { _, width in timelineWidth = width }
            }
        }
    }

    @ViewBuilder
    private var warningLine: some View {
        if let warning = model.warnings.first {
            Label(model.warnings.count > 1 ? "\(warning) (+\(model.warnings.count - 1) more)" : warning, systemImage: "exclamationmark.triangle.fill")
                .font(.caption)
                .foregroundStyle(Color.dsWarning)
                .lineLimit(3)
                .padding(.horizontal, Spacing.m)
                .padding(.vertical, Spacing.xs)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    // MARK: Bars

    /// One row when the title fits beside the buttons; otherwise the buttons on top and the title on
    /// its own row below (small iPhones, large text, the landscape half): the title is never cut to a
    /// few letters and Export never wraps.
    private var topBar: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: Spacing.xs) {
                closeButton
                titleButton(lines: 1)
                Spacer(minLength: Spacing.s)
                barButtons
            }
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: Spacing.xs) {
                    closeButton
                    Spacer(minLength: Spacing.s)
                    barButtons
                }
                titleButton(lines: 2)
                    .padding(.horizontal, Spacing.s)
                    .padding(.bottom, Spacing.xs)
            }
        }
        .padding(.horizontal, Spacing.s)
        .foregroundStyle(.white)
    }

    private var closeButton: some View {
        Button(action: close) {
            Image(systemName: "xmark").frame(width: 44, height: 44)
        }
        .accessibilityLabel("Close")
        .accessibilityHint("The project is saved as you go.")
        // Closing mid-take would end the recording without adding it: stop the voice-over first.
        .disabled(model.recorder.isRecording)
    }

    private func titleButton(lines: Int) -> some View {
        Button {
            newTitle = model.project.title
            renaming = true
        } label: {
            VStack(alignment: .leading, spacing: 0) {
                Text(model.project.title).font(.headline).lineLimit(lines)
                Text("\(EditorTimeText.duration(model.duration)) · \(model.project.settings.renderWidth)×\(model.project.settings.renderHeight) · \(model.project.settings.frameRate.label)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(lines)
            }
            .fixedSize(horizontal: lines == 1, vertical: false)
            .frame(maxWidth: lines == 1 ? nil : .infinity, alignment: .leading)
        }
        .buttonStyle(.plain)
        .accessibilityHint("Rename the project")
    }

    @ViewBuilder
    private var barButtons: some View {
        Button { model.undo() } label: {
            Image(systemName: "arrow.uturn.backward").frame(width: 44, height: 44)
        }
        .disabled(!model.history.canUndo)
        .accessibilityLabel(model.history.undoName.map { "Undo \($0)" } ?? "Undo")
        .accessibilityShowsLargeContentViewer()
        Button { model.redo() } label: {
            Image(systemName: "arrow.uturn.forward").frame(width: 44, height: 44)
        }
        .disabled(!model.history.canRedo)
        .accessibilityLabel(model.history.redoName.map { "Redo \($0)" } ?? "Redo")
        .accessibilityShowsLargeContentViewer()
        moreMenu
        Button {
            model.pause()
            showExport = true
        } label: {
            Text("Export")
                .font(.headline)
                .lineLimit(1)
                .fixedSize()
                .padding(.horizontal, Spacing.m)
                .frame(minHeight: 36)
        }
        .buttonStyle(.borderedProminent)
        .foregroundStyle(Color.dsOnAccent)
        .disabled(model.project.clips.isEmpty)
        // Like the system's bar buttons: the word stays on one line at every text size.
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }

    private var moreMenu: some View {
        Menu {
            Button { presentAfterMenu { showProjects = true } } label: { Label("Projects…", systemImage: "square.stack") }
                .disabled(model.recorder.isRecording)
            Button { model.selection = .none; presentAfterMenu { sheet = .project } } label: { Label("Project Settings and Versions…", systemImage: "gearshape") }
            Button { model.selection = .none; presentAfterMenu { sheet = .captions } } label: { Label("Captions…", systemImage: "captions.bubble") }
            Button { model.selection = .none; presentAfterMenu { sheet = .markers } } label: { Label("Markers…", systemImage: "bookmark") }
            Menu {
                Button("Start Range at Playhead") { model.setRangeStart() }
                Button("End Range at Playhead") { model.setRangeEnd() }
                Button("Select the Clip Under the Playhead") { model.selectClipRange() }
                if model.range != nil {
                    Button("Delete Range (Close Gap)", role: .destructive) {
                        model.selection = .none
                        model.deleteSelection()
                    }
                    Button("Clear Range") { model.range = nil }
                }
            } label: {
                Label("Range", systemImage: "arrow.left.and.right.square")
            }
            Divider()
            Button {
                model.preferList = !useList
            } label: {
                Label(useList ? "Show Timeline" : "Show List Editor", systemImage: useList ? "timeline.selection" : "list.bullet")
            }
            Toggle(isOn: $model.snapping) { Label("Snapping", systemImage: "arrow.right.and.line.vertical.and.arrow.left") }
            Button { model.zoomToFit(width: Double(timelineWidth)) } label: { Label("Zoom to Fit", systemImage: "arrow.left.and.right") }
            if HardwareKeyboard.shared.isConnected {
                Button { presentAfterMenu { showShortcuts = true } } label: { Label("Keyboard Shortcuts", systemImage: "keyboard") }
            }
        } label: {
            Image(systemName: "ellipsis.circle").frame(width: 44, height: 44)
        }
        .accessibilityLabel("More")
        .accessibilityShowsLargeContentViewer()
    }

    /// One contextual row of tools in thumb reach: spread across the width when they fit, otherwise a
    /// scrolling row (labels capped like a tab bar's, so a tool is never cut to one letter).
    private var toolRow: some View {
        ViewThatFits(in: .horizontal) {
            toolButtons
                .frame(maxWidth: .infinity)
            ScrollView(.horizontal, showsIndicators: false) {
                toolButtons
            }
        }
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        .background(CullWorkspace.surface)
    }

    private var toolButtons: some View {
            HStack(spacing: Spacing.xs) {
                switch model.selection {
                case .clip(let id):
                    let clip = model.project.clips.first { $0.id == id }
                    tool("Split", "scissors") { model.blade() }
                    tool("Trim", "timeline.selection") { sheet = .trim }
                    if clip?.kind == .title {
                        tool("Title", "textformat") { sheet = .title }
                    }
                    if clip?.kind == .video {
                        tool("Speed", "speedometer") { sheet = .speed }
                        tool("Sound", "speaker.wave.2") { sheet = .sound }
                    }
                    if clip?.kind != .gap && clip?.kind != .title {
                        tool("Picture", "crop.rotate") { sheet = .picture }
                        tool("Color", "camera.filters") { sheet = .color }
                    }
                    tool("Transition", "rectangle.portrait.lefthalf.inset.filled") { sheet = .transition }
                    tool("More", "ellipsis") { sheet = .all }
                case .connected(let id):
                    let item = model.project.connected.first { $0.id == id }
                    tool("Split", "scissors") { model.blade() }
                    if item?.clip.kind == .title {
                        tool("Title", "textformat") { sheet = .title }
                    }
                    tool("Layer", "square.on.square") { sheet = .compositing }
                    tool("Picture", "crop.rotate") { sheet = .picture }
                    if item?.clip.kind == .video {
                        tool("Sound", "speaker.wave.2") { sheet = .sound }
                    }
                    if item?.clip.kind != .title {
                        tool("Color", "camera.filters") { sheet = .color }
                    }
                    tool("More", "ellipsis") { sheet = .all }
                case .audio:
                    tool("Sound", "speaker.wave.2") { sheet = .all }
                    tool("Delete", "trash") { model.deleteSelection() }
                case .transition, .marker, .caption:
                    tool("Edit", "slider.horizontal.3") { sheet = .all }
                    tool("Delete", "trash") { model.deleteSelection() }
                case .none:
                    tool("Add", "plus") { showBrowser = true }
                    tool("Split", "scissors") { model.blade() }
                    tool("Marker", "bookmark") { model.addMarker() }
                    tool("Voice-Over", "mic") { Task { await model.startVoiceOver() } }
                    tool("Captions", "captions.bubble") { sheet = .captions }
                    tool("Project", "gearshape") { sheet = .project }
                }
            }
            .padding(.horizontal, Spacing.s)
            .padding(.vertical, Spacing.xs)
    }

    private func tool(_ title: String, _ symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 2) {
                Image(systemName: symbol).font(.title3)
                Text(title).font(.caption2).lineLimit(1).fixedSize()
            }
            .frame(minWidth: 56, minHeight: 48)
            .padding(.horizontal, 2)
        }
        .foregroundStyle(.white)
        .accessibilityLabel(title)
    }

    private var recordingBar: some View {
        HStack(spacing: Spacing.m) {
            Image(systemName: "record.circle").foregroundStyle(Color.dsDanger).font(.title2)
            VStack(alignment: .leading) {
                Text("Recording \(EditorTimeText.clock(EditorTime(seconds: model.recorder.elapsed)))").font(.headline.monospaced())
                ProgressView(value: model.recorder.level).tint(.green).frame(maxWidth: 160)
                    .accessibilityLabel("Input level")
            }
            Spacer()
            Button {
                Task { await model.stopVoiceOver() }
            } label: {
                Text("Stop").font(.headline).frame(minWidth: 80, minHeight: 44)
            }
            .buttonStyle(.borderedProminent)
            .foregroundStyle(Color.dsOnAccent)
        }
        .foregroundStyle(.white)
        .padding(Spacing.m)
        .background(CullWorkspace.surface)
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder
    private var toastView: some View {
        if let toast = model.toast {
            HStack(spacing: Spacing.m) {
                Image(systemName: toast.isError ? "exclamationmark.triangle.fill" : "info.circle")
                    .foregroundStyle(toast.isError ? Color.dsWarning : Color.white)
                Text(toast.message).font(.subheadline).lineLimit(4)
                Spacer(minLength: 0)
                if toast.canUndo {
                    Button("Undo") {
                        model.undo()
                        model.toast = nil
                    }
                    .font(.subheadline.weight(.semibold))
                    .frame(minHeight: 44)
                }
                Button {
                    model.toast = nil
                } label: {
                    Image(systemName: "xmark").frame(width: 44, height: 44)
                }
                .accessibilityLabel("Dismiss")
            }
            .foregroundStyle(.white)
            .padding(.horizontal, Spacing.m)
            .overPhotoBackground(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .padding(.horizontal, Spacing.m)
            .padding(.top, 52)
            .transition(reduceMotion ? .opacity : .move(edge: .top).combined(with: .opacity))
            .task(id: toast.id) {
                guard !UIAccessibility.isVoiceOverRunning else { return }
                try? await Task.sleep(nanoseconds: toast.canUndo || toast.isError ? 6_000_000_000 : 3_500_000_000)
                if model.toast?.id == toast.id { model.toast = nil }
            }
        }
    }

    // MARK: Keys

    private func handleKey(_ press: KeyPress) -> KeyPress.Result {
        let key: EditorKey
        switch press.key {
        case .space: key = .space
        case .leftArrow: key = .left
        case .rightArrow: key = .right
        case .upArrow: key = .up
        case .downArrow: key = .down
        case .delete, .deleteForward: key = .delete
        case .escape: key = .escape
        case .home: key = .home
        case .end: key = .end
        case .return: key = .returnKey
        default:
            guard let character = press.characters.first else { return .ignored }
            key = .character(character)
        }
        var modifiers: EditorKeyModifiers = []
        if press.modifiers.contains(.command) { modifiers.insert(.command) }
        if press.modifiers.contains(.shift) { modifiers.insert(.shift) }
        if press.modifiers.contains(.option) { modifiers.insert(.option) }
        guard let action = EditorKeyMap.action(for: key, modifiers: modifiers) else { return .ignored }
        perform(action)
        return .handled
    }

    private func perform(_ action: EditorKeyAction) {
        switch action {
        case .playPause: model.togglePlay()
        case .playBackward: model.shuttle(-1)
        case .stop: model.shuttle(0)
        case .playForward: model.shuttle(1)
        case .previousFrame: model.step(frames: -1)
        case .nextFrame: model.step(frames: 1)
        case .previousEdit: model.jumpEdit(forward: false)
        case .nextEdit: model.jumpEdit(forward: true)
        case .goToStart: model.goToStart()
        case .goToEnd: model.goToEnd()
        case .trimStart: model.trimStartToPlayhead()
        case .trimEnd: model.trimEndToPlayhead()
        case .rangeStart: model.setRangeStart()
        case .rangeEnd: model.setRangeEnd()
        case .selectClipRange: model.selectClipRange()
        case .clearRange: model.range = nil
        case .blade: model.blade()
        case .addMarker: model.addMarker()
        case .toggleSnapping:
            model.snapping.toggle()
            model.show(model.snapping ? "Snapping on" : "Snapping off")
        case .delete: model.deleteSelection()
        case .replaceWithGap: model.deleteSelection(ripple: false)
        case .duplicate: model.duplicateSelection()
        case .undo: model.undo()
        case .redo: model.redo()
        case .copyAttributes: model.copyAttributes()
        case .pasteAttributes: model.pasteAttributes()
        case .zoomIn: model.zoom.zoom(by: 1.5)
        case .zoomOut: model.zoom.zoom(by: 1 / 1.5)
        case .zoomToFit: model.zoomToFit(width: Double(timelineWidth))
        case .save: model.saveNow()
        case .export:
            model.pause()
            showExport = true
        case .deselect:
            if sheet != nil { sheet = nil } else { model.selection = .none }
        case .showShortcuts: showShortcuts = true
        }
    }
}

/// The video editor's shortcuts: the app's sheet with the video editor first (`KeyShortcuts.videoEditor`).
struct EditorShortcutsView: View {
    var body: some View {
        KeyboardShortcutsSheet(current: [.videoEditor])
    }
}
