import SwiftUI
import PhotosUI

/// The photo editor: a full-screen dark workspace. iPhone: the photo on top, the tool strip and one
/// slider area in thumb reach at the bottom. iPad (regular width): the photo beside an inspector
/// with every control of the chosen tool, histogram and history. Edits are recipes: closing keeps
/// them in this app; saving to Photos or Files is a separate, explicit step.
struct PhotoEditorView: View {
    let source: PhotoEditSource
    var onClose: () -> Void
    /// Screenshot mode only: puts the editor in a state to show (see `PhotoEditorSampleHost`).
    var sampleSetup: ((PhotoEditorModel) -> Void)? = nil
    /// The tool to open on (Crop from Cull and Best Photos); nil opens on Light.
    var startSection: PhotoEditSection? = nil

    @State private var model: PhotoEditorModel
    @State private var sheet: PhotoEditorSheet?
    @State private var compareHeld = false
    /// Close was asked for with changes not saved to Photos or Files.
    @State private var confirmClose = false
    /// "Save…" was chosen on closing: the editor closes once the save is done.
    @State private var closeAfterSave = false
    @State private var pickedLayerImage: PhotosPickerItem?
    /// The Photos item open is a Live Photo: "Change Key Photo…" is offered.
    @State private var liveAssetID: String?
    @State private var changingKeyPhoto = false
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.isCompactHeight) private var compactHeight
    @State private var workspaceWidth: CGFloat = 874
    @State private var workspaceHeight: CGFloat = 402
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(source: PhotoEditSource, startSection: PhotoEditSection? = nil,
         sampleSetup: ((PhotoEditorModel) -> Void)? = nil, onClose: @escaping () -> Void) {
        self.source = source
        self.startSection = startSection
        self.onClose = onClose
        self.sampleSetup = sampleSetup
        _model = State(initialValue: PhotoEditorModel(source: source))
    }

    var body: some View {
        Group {
            switch model.loadState {
            case .loading:
                VStack(spacing: Spacing.m) {
                    ProgressView().tint(.white)
                    Text("Opening\u{2026}").font(.subheadline).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            case .failed(let reason):
                failed(reason)
            case .ready:
                workspace
            }
        }
        .environment(\.colorScheme, .dark)
        .background(CullWorkspace.surface.ignoresSafeArea())
        .task {
            await model.open()
            if let startSection, model.toolSections.contains(startSection) { model.select(startSection) }
            sampleSetup?(model)
            if case .photosAsset(let id) = source, LivePhotoLibrary.isLivePhoto(id) { liveAssetID = id }
            switch PhotoEditorSampleHost.action {
            case "close": close()
            case "save": sheet = .save
            default: break
            }
        }
        .sheet(item: $sheet, onDismiss: {
            if closeAfterSave {
                closeAfterSave = false
                if !model.hasUnsavedChanges { onClose() }
            }
        }) { which in
            PhotoEditorSheetContent(model: model, sheet: which, close: { sheet = nil })
                .environment(\.colorScheme, .dark)
        }
        // On the editor's root, not a tool panel that re-renders with every change.
        .confirmationDialog(PhotoEditCloseWording.title, isPresented: $confirmClose, titleVisibility: .visible) {
            Button(PhotoEditCloseWording.save) {
                closeAfterSave = true
                sheet = .save
            }
            if model.canPersist {
                Button(PhotoEditCloseWording.keep) {
                    model.persistNow()
                    onClose()
                }
            }
            Button(PhotoEditCloseWording.discard, role: .destructive) {
                model.discardUnsavedChanges()
                onClose()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(PhotoEditCloseWording.message(canKeep: model.canPersist))
        }
        .alert("Rename Mask", isPresented: $model.renamingMask) {
            TextField("Name", text: $model.maskNameDraft)
            Button("Rename") { model.renameGroup(model.maskNameDraft) }
            Button("Cancel", role: .cancel) {}
        }
        .sheet(isPresented: $changingKeyPhoto) {
            if let liveAssetID {
                // The open copy is out of date once the key photo changed: the editor closes.
                LivePhotoKeyPhotoSheet(assetID: liveAssetID, onChanged: { onClose() })
            }
        }
        .photosPicker(isPresented: $model.pickingLayerImage, selection: $pickedLayerImage, matching: .images, photoLibrary: .shared())
        .onChange(of: pickedLayerImage) { _, item in
            guard let item else { return }
            Task {
                await model.addImageLayer(picked: item)
                pickedLayerImage = nil
            }
        }
        .background(shortcuts)
        .shortcutScreen(model.section == .geometry ? [.crop, .photoEditor] : [.photoEditor])
        .onDisappear {
            // Stops renders and decodes still running for this editor, and writes a pending save record.
            model.close()
            // A pair's other file was read into a temporary folder for this editor.
            if model.original?.openedAlternate == true { PhotoEditPairFiles.removeAll() }
        }
    }

    /// Single keys (no modifier) would fire while typing in a text field, an alert or a sheet.
    private var singleKeysOff: Bool {
        sheet != nil || confirmClose || model.renamingMask || model.isTypingText
    }

    private func failed(_ reason: String) -> some View {
        VStack(spacing: Spacing.l) {
            Image(systemName: "photo.badge.exclamationmark")
                .font(.largeTitle)
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            Text("Couldn't Open the Photo").font(.headline)
            Text(reason)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            Button("Close", action: onClose)
                .buttonStyle(.ds(.secondary, fullWidth: false))
        }
        .padding(Spacing.xl)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// iPad, and a phone on its side: the photo with the tools in a column beside it. In phone landscape the tools
    /// under the photo would leave it a strip about a third of the screen high.
    private var isWide: Bool { sizeClass == .regular || compactHeight }

    /// The tool column: as on iPad, and in phone landscape the shared rail width (`CompactHeightLayout`).
    private var inspectorWidth: CGFloat {
        if compactHeight && sizeClass != .regular {
            return CGFloat(CompactHeightLayout.railWidth(containerWidth: Double(workspaceWidth), sizeIndex: typeSize.layoutIndex))
        }
        return CGFloat(CompactHeightLayout.photoEditorInspectorWidth(workspaceWidth: Double(workspaceWidth),
                                                                    workspaceHeight: Double(workspaceHeight),
                                                                    accessibilitySize: typeSize.isAccessibilitySize))
    }

    @ViewBuilder
    private var workspace: some View {
        if isWide {
            VStack(spacing: 0) {
                topBar
                fileBar
                HStack(spacing: 0) {
                    VStack(spacing: 0) {
                        PhotoEditorCanvas(model: model, compareHeld: compareHeld)
                        messageBanner
                    }
                    Rectangle().fill(CullWorkspace.hairline).frame(width: 1)
                    PhotoEditorInspector(model: model, openSheet: { sheet = $0 })
                        .frame(width: inspectorWidth)
                        .background(CullWorkspace.panel)
                }
            }
            .onGeometryChange(for: CGSize.self) { $0.size } action: {
                workspaceWidth = $0.width
                workspaceHeight = $0.height
            }
        } else {
            VStack(spacing: 0) {
                topBar
                fileBar
                ZStack(alignment: .topLeading) {
                    PhotoEditorCanvas(model: model, compareHeld: compareHeld)
                    if model.showHistogram && !typeSize.isAccessibilitySize {
                        PhotoEditHistogramView(histogram: model.histogram)
                            .frame(width: 120, height: 56)
                            .clipShape(RoundedRectangle(cornerRadius: 6))
                            .padding(Spacing.s)
                            .allowsHitTesting(false)
                    }
                }
                messageBanner
                controlArea
            }
        }
    }

    // MARK: Top bar

    private var topBar: some View {
        HStack(spacing: Spacing.xs) {
            Button { close() } label: {
                Text("Close").font(.body)
            }
            .frame(minWidth: HitTarget.minimum, minHeight: HitTarget.minimum)
            .accessibilityHint("Closes the editor. With changes not saved to Photos or Files, asks first.")
            Spacer(minLength: Spacing.s)
            Button { model.undo() } label: {
                Image(systemName: "arrow.uturn.backward")
            }
            .disabled(!model.history.canUndo)
            .frame(width: HitTarget.minimum, height: HitTarget.minimum)
            .accessibilityLabel(model.history.undoLabel.map { "Undo \($0)" } ?? "Undo")
            .accessibilityShowsLargeContentViewer()
            Button { model.redo() } label: {
                Image(systemName: "arrow.uturn.forward")
            }
            .disabled(!model.history.canRedo)
            .frame(width: HitTarget.minimum, height: HitTarget.minimum)
            .accessibilityLabel(model.history.redoLabel.map { "Redo \($0)" } ?? "Redo")
            .accessibilityShowsLargeContentViewer()
            compareButton
            moreMenu
            Spacer(minLength: Spacing.s)
            Button {
                sheet = .save
            } label: {
                Text(model.isSaving ? "Saving\u{2026}" : "Save\u{2026}").fontWeight(.semibold)
            }
            .buttonStyle(.ds(.primary, fullWidth: false, compact: true))
            .disabled(model.isSaving || model.loadState != .ready)
        }
        .font(.title3)
        .lineLimit(1)
        .padding(.horizontal, Spacing.s)
        .frame(minHeight: 52)
        .background(CullWorkspace.surface)
        // A fixed bar: its words stop growing at the largest standard size so they never wrap
        // into the photo; the tool controls below keep scaling.
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }

    /// Which file is open ("Editing the RAW"), with the switch to the other file of a RAW+JPEG pair.
    @ViewBuilder
    private var fileBar: some View {
        if let original = model.original {
            HStack(spacing: Spacing.s) {
                Text(original.openedFileLine)
                    .font(.footnote)
                    .foregroundStyle(Color.dsSecondaryLabel)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("editor.openedFile")
                if original.pairChoiceOffered, let pair = original.pair, let open = original.openedPairFile {
                    let other: PhotoEditPairFile = open == .raw ? .processed : .raw
                    Button(PhotoEditOpenedFile.switchTitle(to: other, pair: pair)) {
                        Task { await model.switchPairFile(to: other) }
                    }
                    .font(.footnote.weight(.semibold))
                    .disabled(model.hasUnsavedChanges || model.isSaving || model.isDecodingFile)
                    .accessibilityHint(model.hasUnsavedChanges
                                       ? "Save or keep your changes first; the edit belongs to the file it was made on."
                                       : "Opens the other file of this pair and uses it for the next photos too.")
                    .accessibilityIdentifier("editor.switchPairFile")
                } else if original.pair != nil, !original.pairChoiceOffered {
                    Text(PhotoEditOpenedFile.noChoiceWithPhotosEdit)
                        .font(.caption)
                        .foregroundStyle(Color.dsSecondaryLabel)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                InfoButton(topic: .editedFile)
                    .padding(.vertical, -Spacing.s)
            }
            .padding(.horizontal, Spacing.l)
            .background(CullWorkspace.surface)
            .dynamicTypeSize(...DynamicTypeSize.accessibility2)
        }
    }

    /// Press and hold shows the original; VoiceOver users get a toggle.
    private var compareButton: some View {
        Image(systemName: compareHeld || model.showingOriginal ? "square.lefthalf.filled" : "square.split.2x1")
            .frame(width: HitTarget.minimum, height: HitTarget.minimum)
            .contentShape(Rectangle())
            .onLongPressGesture(minimumDuration: 0, maximumDistance: 40, perform: {}, onPressingChanged: { pressing in
                compareHeld = pressing
            })
            .accessibilityElement()
            .accessibilityLabel(model.showingOriginal ? "Show Edited" : "Show Original")
            .accessibilityShowsLargeContentViewer()
            .accessibilityHint("Press and hold to see the original.")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { model.showingOriginal.toggle() }
    }

    private var moreMenu: some View {
        Menu {
            Section {
                Button {
                    presentAfterMenu { sheet = .copy }
                } label: { Label("Copy Edits\u{2026}", systemImage: "doc.on.doc") }
                Button {
                    model.pasteEdits()
                } label: { Label("Paste Edits", systemImage: "doc.on.clipboard") }
                .disabled(!model.canPaste)
            }
            Section {
                Button { presentAfterMenu { sheet = .presets } } label: { Label("Presets\u{2026}", systemImage: "camera.filters") }
                Button { presentAfterMenu { sheet = .versions } } label: { Label("Versions\u{2026}", systemImage: "square.stack") }
                Button { presentAfterMenu { sheet = .history } } label: { Label("History\u{2026}", systemImage: "clock.arrow.circlepath") }
            }
            if liveAssetID != nil {
                Button {
                    presentAfterMenu { changingKeyPhoto = true }
                } label: { Label(LivePhotoPlan.changeKeyTitle + "\u{2026}", systemImage: "livephoto") }
                .disabled(model.hasUnsavedChanges)
            }
            Section {
                Toggle(isOn: $model.splitCompare) { Label("Before and After Split", systemImage: "rectangle.split.2x1") }
                Toggle(isOn: Binding(get: { model.showClipping }, set: { model.setShowClipping($0) })) {
                    Label("Show Clipping", systemImage: "exclamationmark.triangle")
                }
                if !isWide {
                    Toggle(isOn: $model.showHistogram) { Label("Show Histogram", systemImage: "chart.bar.xaxis") }
                }
            }
            Section {
                Button {
                    model.resetAll()
                } label: { Label("Reset All Edits", systemImage: "arrow.counterclockwise") }
                .disabled(!model.hasChanges)
            }
        } label: {
            Image(systemName: "ellipsis.circle")
                .frame(width: HitTarget.minimum, height: HitTarget.minimum)
        }
        .accessibilityLabel("More editing options")
    }

    private func close() {
        guard model.hasUnsavedChanges else {
            model.persistNow()
            onClose()
            return
        }
        confirmClose = true
    }

    @ViewBuilder
    private var messageBanner: some View {
        if let message = model.message {
            Banner(kind: model.messageIsError ? .error : (model.messageIsSaved ? .success : .info), message: message, onDismiss: { model.message = nil })
                .padding(.horizontal, Spacing.s)
                .padding(.vertical, Spacing.xs)
                .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
        }
    }

    // MARK: Phone controls

    private var controlArea: some View {
        VStack(spacing: 0) {
            Rectangle().fill(CullWorkspace.hairline).frame(height: 1)
            if typeSize.isAccessibilitySize {
                // Largest text: every control of the tool in a scrolling list, labels above values.
                ScrollView {
                    VStack(alignment: .leading, spacing: Spacing.m) {
                        sectionHeader
                        PhotoEditorSectionPanel(model: model, section: model.section, layout: .list)
                    }
                    .padding(Spacing.l)
                }
                .frame(maxHeight: 340)
            } else {
                sectionHeader
                    .padding(.horizontal, Spacing.l)
                    .padding(.top, Spacing.s)
                if [.local, .retouch, .layers].contains(model.section) {
                    // Masks list several controls: they scroll inside the control area.
                    ScrollView {
                        PhotoEditorSectionPanel(model: model, section: model.section, layout: .compact)
                            .padding(.vertical, Spacing.xs)
                    }
                    .frame(maxHeight: 280)
                } else {
                    PhotoEditorSectionPanel(model: model, section: model.section, layout: .compact)
                        .padding(.vertical, Spacing.xs)
                }
            }
            toolStrip
        }
        .background(CullWorkspace.panel.ignoresSafeArea(edges: .bottom))
    }

    private var sectionHeader: some View {
        HStack {
            Text(model.section.longTitle)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.secondary)
            InfoButton(topic: .section(model.section))
                .padding(.vertical, -Spacing.s)
            Spacer()
            if model.isEdited(model.section) && model.section != .geometry {
                Button("Reset") { model.resetSection(model.section) }
                    .font(.footnote)
                    .accessibilityLabel("Reset \(model.section.longTitle)")
            }
        }
    }

    private var toolStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: Spacing.xs) {
                ForEach(model.toolSections) { section in
                    toolButton(section)
                }
            }
            .padding(.horizontal, Spacing.s)
        }
        .padding(.vertical, Spacing.xs)
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }

    private func toolButton(_ section: PhotoEditSection) -> some View {
        let isOn = model.section == section
        let edited = model.isEdited(section)
        return Button {
            model.select(section)
        } label: {
            VStack(spacing: 2) {
                Image(systemName: section.symbol)
                    .font(.system(size: 20))
                    .frame(height: 24)
                Text(section.title)
                    .font(.caption2.weight(isOn ? .semibold : .regular))
                    .lineLimit(1)
                Circle()
                    .fill(edited ? Color.accentColor : Color.clear)
                    .frame(width: 4, height: 4)
            }
            .frame(minWidth: 56, minHeight: 52)
            .foregroundStyle(isOn ? Color.white : Color.white.opacity(0.6))
            .background(isOn ? Color.white.opacity(0.14) : Color.clear, in: RoundedRectangle(cornerRadius: 10))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(section.longTitle + (edited ? ", edited" : ""))
        .accessibilityShowsLargeContentViewer()
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    // MARK: Keyboard (iPad and hardware keyboards)

    /// The editor's keys, from the catalogue (`KeyShortcuts.photoEditor`; the crop tool's own keys while
    /// Crop is open): the same code as the editor's buttons and menu items.
    private var shortcuts: some View {
        let crop = model.section == .geometry
        let entries = KeyShortcuts.entries(in: .photoEditor) + (crop ? KeyShortcuts.entries(in: .crop) : [])
        return ShortcutKeyButtons(entries, isEnabled: canPerform, title: { entry in
            sectionIndex(entry.action).flatMap { index in model.toolSections.indices.contains(index) ? model.toolSections[index].title : nil }
                ?? entry.title
        }, perform: { perform($0.action) })
    }

    /// "section3" → 2 (⌘1…⌘9 in the order of the tool strip).
    private func sectionIndex(_ action: String) -> Int? {
        guard action.hasPrefix("section"), let n = Int(action.dropFirst("section".count)) else { return nil }
        return n - 1
    }

    private func canPerform(_ entry: KeyShortcut) -> Bool {
        // Keys that type a letter are off while a sheet, a dialog or text editing has the keyboard.
        if entry.isBareKey && entry.action != "close" && singleKeysOff { return false }
        guard model.allowsShortcut(entry.action) else { return false }
        if let index = sectionIndex(entry.action) { return model.toolSections.indices.contains(index) }
        switch entry.action {
        case "resetAll": return model.hasChanges
        case "sectionLight": return model.toolSections.contains(.light)
        case "sectionCrop": return model.toolSections.contains(.geometry)
        case "sectionMasks": return model.toolSections.contains(.local)
        case "sectionRetouch": return model.toolSections.contains(.retouch)
        case "presets", "versions", "historySheet": return sheet == nil
        case "cropStraighten": return !model.isAnalysing
        case "cropReset": return !(model.document.geometry.isIdentity && model.document.geometry.aspect == .free)
        default: return true
        }
    }

    private func perform(_ action: String) {
        if let index = sectionIndex(action) {
            if model.toolSections.indices.contains(index) { model.select(model.toolSections[index]) }
            return
        }
        switch action {
        case "close": close()
        case "undo": model.undo()
        case "redo": model.redo()
        case "save": sheet = .save
        case "copyEdits": sheet = .copy
        case "pasteEdits": model.pasteEdits()
        case "showOriginal": model.showingOriginal.toggle()
        case "beforeAfter": model.splitCompare.toggle()
        case "clipping": model.setShowClipping(!model.showClipping)
        case "resetAll": if model.hasChanges { model.resetAll() }
        case "rotateLeft": model.rotate(clockwise: false)
        case "rotateRight": model.rotate(clockwise: true)
        case "sectionLight": model.select(.light)
        case "sectionCrop": model.select(.geometry)
        case "sectionMasks": model.select(.local)
        case "sectionRetouch": model.select(.retouch)
        case "presets": sheet = .presets
        case "versions": sheet = .versions
        case "historySheet": sheet = .history
        case "cropFlipH": model.flip(horizontal: true)
        case "cropFlipV": model.flip(horizontal: false)
        case "cropStraighten": Task { await model.autoStraighten() }
        case "cropReset": model.resetGeometry()
        default: break
        }
    }
}

/// The iPad inspector: histogram or waveform, the tool sections, every control of the chosen one.
struct PhotoEditorInspector: View {
    @Bindable var model: PhotoEditorModel
    var openSheet: (PhotoEditorSheet) -> Void
    @State private var showWaveform = false
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.isCompactHeight) private var compactHeight

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Spacing.l) {
                VStack(alignment: .leading, spacing: Spacing.xs) {
                    Group {
                        if showWaveform {
                            PhotoEditWaveformView(histogram: model.histogram)
                        } else {
                            PhotoEditHistogramView(histogram: model.histogram)
                        }
                    }
                    .frame(height: CGFloat(CompactHeightLayout.inspectorHistogramHeight(compactHeight: compactHeight)))
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                    Picker("Display", selection: $showWaveform) {
                        Text("Histogram").tag(false)
                        Text("Waveform").tag(true)
                    }
                    .pickerStyle(.segmented)
                    Text(PhotoEditHistogram.clippingSentence(highlights: model.histogram.highlightClipped, shadows: model.histogram.shadowClipped))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                // At the largest text sizes the tiles become full-width rows (icon beside the whole name):
                // a fixed tile would cut every name to "Li…", "Co…".
                let rows = typeSize.isAccessibilitySize
                LazyVGrid(columns: rows ? [GridItem(.flexible())] : [GridItem(.adaptive(minimum: 72), spacing: Spacing.xs)],
                          spacing: Spacing.xs) {
                    ForEach(model.toolSections) { section in
                        let isOn = model.section == section
                        Button {
                            model.select(section)
                        } label: {
                            Group {
                                if rows {
                                    HStack(spacing: Spacing.s) {
                                        Image(systemName: section.symbol)
                                        Text(section.title).font(.body).fixedSize(horizontal: false, vertical: true)
                                        Spacer(minLength: 0)
                                    }
                                    .padding(.horizontal, Spacing.m)
                                    .padding(.vertical, Spacing.s)
                                } else {
                                    VStack(spacing: 2) {
                                        Image(systemName: section.symbol)
                                        Text(section.title).font(.caption2).lineLimit(1).minimumScaleFactor(0.8)
                                    }
                                }
                            }
                            .frame(maxWidth: .infinity, minHeight: 48)
                            .background(isOn ? Color.white.opacity(0.16) : Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 8))
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(section.longTitle)
                        .accessibilityAddTraits(isOn ? .isSelected : [])
                    }
                }
                // The long titles ("Masks and Local Adjustments") get the whole width at the largest sizes.
                let header = rows ? AnyLayout(VStackLayout(alignment: .leading, spacing: Spacing.xs)) : AnyLayout(HStackLayout())
                header {
                    HStack(spacing: 0) {
                        Text(model.section.longTitle).font(.headline)
                        InfoButton(topic: .section(model.section))
                    }
                    if !rows { Spacer() }
                    Button("Reset") { model.resetSection(model.section) }
                        .font(.footnote)
                        .disabled(!model.isEdited(model.section))
                }
                PhotoEditorSectionPanel(model: model, section: model.section, layout: .list)
                Divider()
                HStack {
                    Button("History\u{2026}") { openSheet(.history) }
                    Spacer()
                    Button("Versions\u{2026}") { openSheet(.versions) }
                    Spacer()
                    Button("Presets\u{2026}") { openSheet(.presets) }
                }
                .font(.footnote)
            }
            .padding(Spacing.l)
        }
    }
}
