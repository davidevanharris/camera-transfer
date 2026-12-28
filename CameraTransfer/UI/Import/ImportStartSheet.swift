import SwiftUI
import Photos

/// The start sheet (Import spec v2, 2.2 to 2.4): shown when a connected card has been checked and
/// has new photos. One tap imports them with the choices last used with this card; Options shows
/// those choices; Select Photos… opens the grid. While the card is still being checked, it says so.
struct ImportStartSheet: View {
    @Bindable var model: ImporterModel
    let sourceID: String
    /// Opens the card's grid with Select on.
    var onSelectPhotos: () -> Void
    /// The import started: show the card's screen.
    var onStarted: () -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    /// Compact on iPhone in landscape: the sheet is short, so its buttons share one row.
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @State private var optionsOpen = false
    @State private var showAlbum = false
    // Read so the album row follows album and access changes.
    @AppStorage(SettingsKey.importAlbumEnabled) private var albumEnabled = true
    @AppStorage(SettingsKey.importAlbumTitle) private var albumTitle = ""
    @AppStorage(SettingsKey.photoAccessMode) private var accessMode = PhotoAccessMode.addOnly.rawValue

    private var isChecking: Bool { model.currentSourceID != sourceID || model.isScanning }
    private var cardName: String { model.displayName(for: sourceID) ?? "Card" }
    private var units: [ImportUnit] { model.plannedUnits }

    private var facts: ImportStartFacts {
        let units = self.units
        let estimate = ImportSpace.estimate(units: units, available: ImportSpace.availableBytes(),
                                            destination: model.options.destination, keepCopy: model.options.alsoKeepCopy)
        return ImportStartFacts.make(unitSizes: units.map { ($0.totalSize, $0.isVideo) },
                                     needed: estimate.needed, available: estimate.available)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Spacing.m) {
                    header
                    ImportAutoImportHeldNote(model: model, sourceID: sourceID)
                    if typeSize >= .accessibility3 {
                        // From AX3 the button comes directly under the header (spec 2.18).
                        slot
                    }
                    if isChecking {
                        checking
                    } else {
                        ImportStartStrip(model: model, units: units)
                        choices
                        figures
                    }
                }
                .padding(.bottom, Spacing.l)
            }
            .background(Color.dsBackground)
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if typeSize < .accessibility3 {
                    slot
                        .padding(.top, 6)
                        .background(Color.dsBackground.ignoresSafeArea(edges: .bottom))
                }
            }
            .navigationDestination(isPresented: $showAlbum) {
                ImportAlbumChoiceScreen(model: model)
            }
            .toolbar(.hidden, for: .navigationBar)
            .task {
                // Screenshot mode only: the scenes that show the options ("Import Rejected Too", import-options) open them.
                if SampleMode.screen == .importStartRejected || SampleMode.screen == .importOptions { optionsOpen = true }
            }
        }
        .presentationDetents(optionsOpen ? Set<PresentationDetent>([.large]) : Set<PresentationDetent>([.medium, .large]))
        .presentationDragIndicator(.visible)
        .accessibilityLabel(isChecking ? "\(cardName), checking" : "\(cardName), \(subtitle)")
    }

    // MARK: Parts

    private var header: some View {
        HStack(alignment: .top, spacing: Spacing.m) {
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                Text(cardName)
                    .font(.title2.weight(.bold))
                    .fixedSize(horizontal: false, vertical: true)
                if !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .monospaced()
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: Spacing.s)
            Button {
                close()
            } label: {
                Image(systemName: "xmark")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(.primary)
                    .frame(width: HitTarget.minimum, height: HitTarget.minimum)
                    .background(Color.dsFill, in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Close")
        }
        .padding(.horizontal, Spacing.screen)
        .padding(.top, isShort ? Spacing.s : Spacing.l)
    }

    private var isShort: Bool { verticalSizeClass == .compact }

    private var subtitle: String {
        let camera = model.currentSourceID == sourceID ? model.currentCameraModel : nil
        // While checking, the line under the counts says so (once).
        guard !isChecking else { return camera ?? "" }
        // "732 new photos", "732 new photos and 12 videos".
        let new = facts.photos == 0
            ? "\(facts.videos.formatted()) new " + (facts.videos == 1 ? "video" : "videos")
            : "\(facts.photos.formatted()) new " + (facts.photos == 1 ? "photo" : "photos")
                + (facts.videos > 0 ? " and \(ImportCountWording.videos(facts.videos))" : "")
        return [camera, new].compactMap { $0 }.joined(separator: " \u{00B7} ")
    }

    /// Spec 2.4: while the card is read.
    private var checking: some View {
        VStack(alignment: .leading, spacing: Spacing.m) {
            HStack(spacing: Spacing.xs) {
                ProgressView().controlSize(.small)
                Text("Checking the card\u{2026}").font(.subheadline.weight(.semibold))
            }
            .padding(.horizontal, Spacing.screen)
            .accessibilityElement(children: .combine)
            ImportList {
                ImportFigureRow(label: "Found So Far", value: ImportCountWording.files(model.scanCounts.found))
                Divider().padding(.leading, Spacing.screen)
                ImportFigureRow(label: "New So Far", value: ImportCountWording.files(model.scanCounts.new))
            }
        }
    }

    private var choices: some View {
        let remembered = model.rememberedChoices
        let provenance = ImportOptionsWording.provenance(current: model.currentChoices, remembered: remembered)
        let warning = carriedOverWarning
        return VStack(alignment: .leading, spacing: Spacing.s) {
            ImportList {
                if model.options.destination == .photos {
                    Button {
                        showAlbum = true
                    } label: {
                        ImportChevronRow(label: "Album", value: albumValue)
                    }
                    .buttonStyle(.plain)
                    Divider().padding(.leading, Spacing.screen)
                }
                Button {
                    withAnimation(.easeInOut(duration: 0.2)) { optionsOpen.toggle() }
                } label: {
                    if optionsOpen {
                        ImportChevronRow(label: "Options", value: provenance.label, chevron: "chevron.up", bold: true)
                    } else {
                        ImportChevronRow(label: "Options", value: nil,
                                         footnote: ImportOptionsWording.summary(model.options, newOnly: model.filter.notYetImported,
                                                                                       rejectedToo: model.filter.includeRejectedEarlier && !model.rejectedEarlierIDs.isEmpty),
                                         chevron: "chevron.down", warns: warning != nil)
                    }
                }
                .buttonStyle(.plain)
                .accessibilityValue(optionsOpen ? "Expanded" : "Collapsed")
                if optionsOpen {
                    optionRows
                }
            }
            if optionsOpen {
                VStack(alignment: .leading, spacing: Spacing.s) {
                    if let warning {
                        Label {
                            Text(warning).fixedSize(horizontal: false, vertical: true)
                        } icon: {
                            Image(systemName: "exclamationmark.circle.fill").foregroundStyle(StatusStyle.amber)
                        }
                        .font(.subheadline)
                    }
                    // The delete sentence only where Delete is offered (a camera or card that allows it).
                    let deleteOffered = model.options.allowsDelete
                        && !(model.options.destination == .photos && !PhotoAccess.canReadOwnAssets)
                    let deleteNote = deleteOffered
                        ? "Deleting originals from the card is never remembered. It is off until you turn it on for one import." : nil
                    let lastUsed = remembered == nil ? nil : "These are the options last used with \(cardName)."
                    let footer = [lastUsed, deleteNote].compactMap({ $0 }).joined(separator: " ")
                    if !footer.isEmpty {
                    Text(footer)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(.horizontal, Spacing.screen + Spacing.xs)
            }
        }
    }

    @ViewBuilder
    private var optionRows: some View {
        Divider().padding(.leading, Spacing.screen)
        ImportPickerRow(label: "Import", selection: Binding(
            get: { model.filter.notYetImported },
            set: { model.filter.notYetImported = $0; model.optionsTouched = true }),
                        values: [(true, "New Photos Only"), (false, "All Photos")])
            .equatable()
        if !model.rejectedEarlierIDs.isEmpty {
            Divider().padding(.leading, Spacing.screen)
            VStack(alignment: .leading, spacing: Spacing.xs) {
                Toggle(isOn: Binding(
                    get: { model.filter.includeRejectedEarlier },
                    set: { model.filter.includeRejectedEarlier = $0; model.optionsTouched = true })) {
                    Text("Import Rejected Too").font(.body)
                }
                Text(ImportRejectedWording.footnote(files: model.rejectedEarlierIDs.count))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, Spacing.screen)
            .padding(.vertical, Spacing.s)
            .frame(minHeight: HitTarget.minimum)
        }
        Divider().padding(.leading, Spacing.screen)
        ImportPickerRow(label: "RAW + JPEG", selection: Binding(
            get: { ImportRawChoice(model.options) },
            set: { ImportOptionsWording.apply($0, to: &model.options); model.optionsTouched = true }),
                        values: ImportRawChoice.allCases.map { ($0, $0.label) })
            .equatable()
        Divider().padding(.leading, Spacing.screen)
        Toggle(isOn: Binding(
            get: { ImportOptionsWording.includesVideos(model.options) },
            set: { ImportOptionsWording.setVideos($0, in: &model.options); model.optionsTouched = true })) {
            Text("Include Videos").font(.body)
        }
        .disabled(ImportRawChoice(model.options) == .jpegOnly || ImportRawChoice(model.options) == .rawOnly)
        .padding(.horizontal, Spacing.screen)
        .frame(minHeight: HitTarget.minimum)
        if let note = ImportOptionsWording.videosFootnote(model.options) {
            // Dimmed, it says why (E1-06).
            Text(note)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, Spacing.screen)
                .padding(.bottom, Spacing.s)
        }
        if model.options.allowsDelete && model.options.destination == .photos && !PhotoAccess.canReadOwnAssets {
            // Add Photos Only: nothing can be read back, so nothing is ever verified for deletion.
            Divider().padding(.leading, Spacing.screen)
            Text("Originals stay on the card: this app can only add to Photos, so it can\u{2019}t check what Photos kept.")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, Spacing.screen)
                .padding(.vertical, Spacing.s)
        } else if model.options.allowsDelete {
            Divider().padding(.leading, Spacing.screen)
            ImportPickerRow(label: "Originals After Import", selection: Binding(
                get: { model.options.deleteAfterImport },
                set: { model.options.deleteAfterImport = $0; model.optionsTouched = true }),
                            values: [(false, "Keep on Card"), (true, "Delete After Verifying\u{2026}")])
            .equatable()
        }
        Divider().padding(.leading, Spacing.screen)
        ImportPickerRow(label: "Add To", selection: Binding(
            get: { model.options.destination },
            set: { model.options.destination = $0; model.optionsTouched = true }),
                        values: [(.photos, "Photos"), (.appFolder, "This App\u{2019}s Folder"), (.share, "Share Sheet")])
            .equatable()
        ImportAutoImportToggle(model: model, sourceID: sourceID)
    }

    private var figures: some View {
        let facts = self.facts
        let alreadyInPhotos = model.alreadyInPhotosCount
        return ImportList {
            ImportFigureRow(label: "Already Imported", value: ImportCountWording.photos(alreadyInPhotos))
            Divider().padding(.leading, Spacing.screen)
            if facts.spaceIsShort {
                ImportFigureRow(label: "Available Storage",
                                value: "\(facts.available.map(ImportFormat.bytes) ?? "Unknown") \u{00B7} needs \(ImportFormat.bytes(facts.bytesNeeded))",
                                footnote: facts.photosThatFit == 0 ? "Nothing fits on this \(DeviceWords.word) yet."
                                    : "Not everything fits on this \(DeviceWords.word).")
            } else {
                ImportFigureRow(label: "Available Storage", value: facts.available.map(ImportFormat.bytes) ?? "Unknown",
                                footnote: "This import needs about \(ImportFormat.bytes(facts.bytesNeeded))")
            }
        }
    }

    /// The bottom bar. Never empty and never over the rows: it is full width on the sheet's background,
    /// and when space is short it says how much is needed and free (`ImportStartSlotPlan`).
    @ViewBuilder
    private var slot: some View {
        let plan = isChecking ? nil : ImportStartSlotPlan.make(facts, device: DeviceWords.word)
        VStack(alignment: .leading, spacing: Spacing.xs) {
            if let line = plan?.spaceLine {
                Label(line, systemImage: "exclamationmark.triangle.fill")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .symbolRenderingMode(.multicolor)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityIdentifier("import.start.space")
            }
            if isShort && typeSize < .accessibility3 {
                // Landscape: Select Photos… beside the main button, one low row; stacked when it does not fit.
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: Spacing.m) {
                        if plan?.showsSecondarySelect ?? true { selectPhotosButton.fixedSize() }
                        mainButton(plan, height: HitTarget.minimum)
                    }
                    stackedButtons(plan)
                }
            } else {
                stackedButtons(plan)
            }
        }
        .padding(.horizontal, Spacing.screen)
        .padding(.bottom, Spacing.xs)
        .frame(maxWidth: .infinity)
    }

    private func stackedButtons(_ plan: ImportStartSlotPlan?) -> some View {
        VStack(spacing: Spacing.xs) {
            mainButton(plan, height: isShort ? HitTarget.minimum : 54)
            if plan?.showsSecondarySelect ?? true { selectPhotosButton }
        }
    }

    private var selectPhotosButton: some View {
        Button("Select Photos\u{2026}") { selectPhotos() }
            .font(.body)
            .frame(minHeight: HitTarget.minimum)
            .disabled(isChecking)
    }

    private func selectPhotos() {
        dismiss()
        onSelectPhotos()
    }

    @ViewBuilder
    private func mainButton(_ plan: ImportStartSlotPlan?, height: CGFloat) -> some View {
        let facts = self.facts
        if isChecking {
            // Dimmed until the card is checked; the line above says it is being checked.
            Text("Import")
                .font(.headline)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, minHeight: height)
                .background(Color.dsFill, in: Capsule())
                .accessibilityAddTraits(.isButton)
                .accessibilityHint("Import is possible once the card has been checked.")
        } else if let plan {
            Button {
                if plan.primary == .selectPhotos { selectPhotos() } else { start(facts) }
            } label: {
                Text(plan.primaryTitle)
                    .font(.headline)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .foregroundStyle(Color.dsOnAccent)
                    .frame(maxWidth: .infinity, minHeight: height)
                    .padding(.horizontal, 20)
                    .background(Color.accentColor, in: Capsule())
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("import.start.main")
            .accessibilityHint(plan.primary == .selectPhotos
                               ? "Opens the photos so you can choose fewer that fit."
                               : "Imports the new photos with the options shown.")
        }
    }

    // MARK: Values

    private var albumValue: String {
        _ = (albumEnabled, albumTitle, accessMode)
        let inEffect = PhotoAlbums.isEnabled() && PhotoAccess.hasFullLibrary()
        return inEffect ? PhotoAlbums.chosenTitle() : "None"
    }

    private var carriedOverWarning: String? {
        let files = model.items
        return ImportOptionsWording.carriedOverWarning(model.options, remembered: model.rememberedChoices != nil,
                                                       rawFiles: files.filter { $0.kind == .raw }.count,
                                                       jpegFiles: files.filter(\.isJPEG).count,
                                                       videos: files.filter { $0.kind == .video }.count)
    }

    private func start(_ facts: ImportStartFacts) {
        if let fit = facts.photosThatFit {
            // Only what fits, in import order.
            model.setSelection(Set(units.prefix(fit).flatMap(\.items).map(\.id)))
        } else {
            model.setSelection([])
        }
        if let id = model.currentSourceID { model.optionsShownFor.insert(id) }
        model.startSheetSourceID = nil
        model.startImport()
        dismiss()
        onStarted()
    }

    private func close() {
        model.startSheetSourceID = nil
        dismiss()
    }
}

/// The 5 newest new photos, full bleed, "+727" on the last (spec 2.2).
struct ImportStartStrip: View {
    let model: ImporterModel
    let units: [ImportUnit]

    var body: some View {
        let newest = Array(units.suffix(5).reversed())
        let more = units.count - newest.count
        HStack(spacing: 2) {
            ForEach(Array(newest.enumerated()), id: \.element.id) { index, unit in
                ImportStripThumb(model: model, item: unit.primary)
                    .overlay {
                        if index == newest.count - 1, more > 0 {
                            ZStack {
                                Color.black.opacity(0.55)
                                Text("+\(more.formatted())")
                                    .font(.headline)
                                    .monospaced()
                                    .foregroundStyle(.white)
                            }
                        }
                    }
            }
        }
        .frame(height: 76)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("The newest new photos")
    }
}

struct ImportStripThumb: View {
    let model: ImporterModel
    let item: ImportItem
    @State private var image: UIImage?

    var body: some View {
        Color.dsFill
            .overlay {
                if let image {
                    Image(uiImage: image).resizable().scaledToFill()
                }
            }
            .frame(maxWidth: .infinity)
            .clipped()
            .task(id: item.id) {
                if let cached = model.thumbnails.cached(item, size: 200) {
                    image = cached
                } else {
                    image = await model.thumbnails.image(for: item, size: 200)
                }
            }
    }
}

/// An inset grouped list section (system look, without a List so it sits in one scroll view).
struct ImportList<Content: View>: View {
    @ViewBuilder var content: Content
    @Environment(\.importCardSurface) private var surface

    var body: some View {
        VStack(spacing: 0) {
            content
        }
        .background(surface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .padding(.horizontal, Spacing.screen)
    }
}

struct ImportChevronRow: View {
    let label: String
    var value: String?
    var footnote: String?
    var chevron = "chevron.right"
    var bold = false
    var warns = false

    var body: some View {
        HStack(alignment: .center, spacing: Spacing.m) {
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                Text(label).font(bold ? .body.weight(.semibold) : .body)
                if let footnote {
                    HStack(alignment: .firstTextBaseline, spacing: Spacing.xxs) {
                        if warns {
                            Image(systemName: "exclamationmark.circle.fill")
                                .foregroundStyle(StatusStyle.amber)
                                .accessibilityLabel("Check")
                        }
                        Text(footnote)
                    }
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: Spacing.s)
            if let value {
                Text(value).font(.body).foregroundStyle(.secondary).lineLimit(2).multilineTextAlignment(.trailing)
            }
            Image(systemName: chevron).font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
                .accessibilityHidden(true)
        }
        .padding(.horizontal, Spacing.screen)
        .padding(.vertical, 11)
        .frame(minHeight: HitTarget.minimum)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

/// A row whose value is chosen from a menu.
struct ImportPickerRow<Value: Hashable>: View, Equatable {
    let label: String
    @Binding var selection: Value
    let values: [(Value, String)]

    /// Rebuilt only when what it shows changes, so the start sheet re-rendering for other values (card
    /// scan counts, space figures) cannot close an open menu. Use with `.equatable()`.
    static func == (lhs: ImportPickerRow, rhs: ImportPickerRow) -> Bool {
        lhs.label == rhs.label && lhs.selection == rhs.selection
            && lhs.values.map { $0.1 } == rhs.values.map { $0.1 }
    }

    var body: some View {
        Menu {
            Picker(label, selection: $selection) {
                ForEach(values.indices, id: \.self) { index in
                    Text(values[index].1).tag(values[index].0)
                }
            }
        } label: {
            ImportChevronRow(label: label, value: values.first { $0.0 == selection }?.1, chevron: "chevron.up.chevron.down")
                .foregroundStyle(.primary)
        }
    }
}

/// Album choice inside the start sheet: the existing album rows (access, on/off, the picker).
struct ImportAlbumChoiceScreen: View {
    @Bindable var model: ImporterModel
    @State private var showPicker = false
    @AppStorage(SettingsKey.importAlbumTitle) private var albumTitle = ""

    var body: some View {
        Form {
            Section {
                AlbumChoiceRows(importer: model, showPicker: $showPicker)
            } footer: {
                Text("New photos from this card go into this album. It is remembered for this card.")
            }
        }
        .navigationTitle("Album")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .navigationDestination(isPresented: $showPicker) {
            PhotoAlbumPicker { title in
                albumTitle = title
                model.optionsTouched = true
            }
        }
        .onDisappear { model.optionsTouched = true }
    }
}
