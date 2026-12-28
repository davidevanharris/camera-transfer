import SwiftUI

/// One card, cable-connected camera or folder: the photo grid with one destination line and one
/// Import button. Opened from the Import tab's list (`ImportHomeView`). While a card is read, the grid
/// fills in with thumbnails, grouped into New, Already in Photos and Imported before.
struct ImportTabView: View {
    @Bindable var model: ImporterModel
    var openSettings: (() -> Void)? = nil
    /// Opens the Cull tab (culling works while an import runs).
    var openCull: (() -> Void)? = nil
    @Environment(\.horizontalSizeClass) private var sizeClass
    /// Compact on iPhone in landscape: the screen is short, so it uses its width (ImportScreenLayout).
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.openURL) private var openURL
    /// Leaves the card's screen (Resume Later).
    var leave: (() -> Void)? = nil
    /// Switches to the Learn tab (the outing recap's "Open Learn"); without it, Learn is pushed here.
    var openLearn: (() -> Void)? = nil
    @State private var showFolderPicker = false
    @State private var showFilter = false
    @State private var showHistory = false
    @State private var showCullImport = false
    @State private var showSafeToFormat = false
    @State private var showBackup = false
    @State private var showCardStatus = false
    @State private var showAdjustTime = false
    @State private var showLearn = false
    @State private var showMatchLocations = false
    @State private var showTravelTimes = false
    @State private var showRename = false
    @State private var showBarMore = false
    @AppStorage(ImporterModel.deviceBrowsingKey) private var browsingDevices = false
    /// "Review N Photos": a cull session on the photos the import just added.
    @State private var reviewSession: CullSessionModel?

    /// The picked card folder, if the current source is one (the cull-and-import flow starts there).
    private var currentFolder: URL? { (model.currentSource as? FolderImportSource)?.root }
    @State private var previewID: String?
    @State private var splitFraction: CGFloat = 0.6
    /// The card screen's width, for the layout decisions made outside its GeometryReader (ImportScreenLayout).
    @State private var contentWidth: CGFloat = 0

    /// The bar's title: the card's name; at accessibility sizes the name wraps in full in a heading below
    /// the bar, so the bar then carries a short generic title and the name shows once.
    private var barTitle: String {
        guard let name = model.displayName(for: model.currentSourceID) else { return "Import" }
        return showsNameHeading ? "Card" : name
    }

    /// At accessibility sizes the card's whole name wraps in a heading under the bar. Not in landscape:
    /// there a pinned heading would take a third of the short screen, so the bar carries the name.
    private var showsNameHeading: Bool {
        dynamicTypeSize.isAccessibilitySize && verticalSizeClass != .compact
    }

    var body: some View {
        let _ = SampleTicker.watch()
        Group {
            // One scroll view for the whole screen: the status block (pinned below the accessibility
            // sizes), its sentences and the counts scroll with the grid (as its header), so nothing is
            // ever cut off. One button in the bottom slot (in the scroll view at accessibility sizes).
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { contentWidth = $0 }
                .safeAreaInset(edge: .top, spacing: 0) {
                    VStack(spacing: 0) {
                        // The bar's title is cut at large text: the card's whole name wraps here instead.
                        if showsNameHeading, let name = model.displayName(for: model.currentSourceID) {
                            Text(name)
                                .font(.headline)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .fixedSize(horizontal: false, vertical: true)
                                .padding(.horizontal, Spacing.l)
                                .padding(.vertical, Spacing.s)
                                .background(Color(uiColor: .systemBackground))
                        }
                        if let block = model.statusBlock, screenLayout().status == .pinnedTop {
                            ImportPinnedStatus(model: model, block: block)
                        }
                    }
                }
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    if let action = model.statusBlock?.button, screenLayout().buttonInBottomSlot {
                        ImportSlotBar(action: action, secondary: model.statusBlock?.secondaryButton, perform: perform,
                                      compact: screenLayout().compactBars)
                    }
                }
                .background(Color(uiColor: .systemBackground))
                // The screen's own button comes first (pinned, or at the end of the scroll at the largest
                // sizes): the shell's activity row steps aside instead of being drawn over Done.
                .shellHasMainButton(model.statusBlock?.button != nil)
                .modifier(ImportStatusConfirmations(model: model))
                .onChange(of: model.statusBlock?.status) { _, status in
                    // Haptics: success only for Done, warning for what needs the person; and the
                    // change is announced (spec 1.2, 3).
                    guard let status, let block = model.statusBlock else { return }
                    switch status {
                    case .done:
                        UINotificationFeedbackGenerator().notificationOccurred(.success)
                    case .needsYou, .couldnt, .partlyDone:
                        UINotificationFeedbackGenerator().notificationOccurred(.warning)
                    default:
                        break
                    }
                    if [.needsYou, .couldnt, .partlyDone, .done, .paused].contains(status) {
                        AccessibilityNotification.Announcement("\(block.word). \(block.title)").post()
                    }
                }
            .navigationTitle(barTitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbarRole(.editor)
            .toolbar { toolbar }
            .fileImporter(isPresented: $showFolderPicker, allowedContentTypes: [.folder]) { result in
                model.folderPicked(result)
            }
            .sheet(item: model.missingPhotosGate.binding) { _ in
                if let id = model.missingPhotosShownSourceID {
                    MissingPhotosView(model: model, sourceID: id, onClose: { model.missingPhotosGate.close() })
                }
            }
            .background(PresentationProbe(box: model.missingPhotosGate.probe).frame(width: 0, height: 0).accessibilityHidden(true))
            .sheet(item: $model.report) { entry in
                NavigationStack {
                    ImportReportView(entry: entry, onResume: { model.resumeFromHistory(entry) })
                        .toolbar {
                            ToolbarItem(placement: .confirmationAction) { CloseButton { model.report = nil } }
                        }
                }
            }
            .fullScreenCover(isPresented: Binding(get: { reviewSession != nil }, set: { if !$0 { reviewSession = nil } })) {
                if let session = reviewSession {
                    ImportReviewCover(session: session, onClose: { reviewSession = nil })
                }
            }
            .fullScreenCover(isPresented: $showCullImport) {
                CullImportEntryView(initialFolder: currentFolder, onClose: { showCullImport = false })
            }
            .sheet(isPresented: $showHistory) {
                NavigationStack {
                    HistoryTimelineView()
                        .toolbar {
                            ToolbarItem(placement: .confirmationAction) { CloseButton { showHistory = false } }
                        }
                }
            }
            .sheet(isPresented: $showFilter) {
                ImportFilterSheet(model: model)
            }
            .navigationDestination(isPresented: $showLearn) { LearnHomeView() }
            .navigationDestination(isPresented: $showAdjustTime) {
                AdjustCaptureTimeView(model: model, cardName: model.displayName(for: model.currentSourceID) ?? "the card",
                                      assetIdentifiers: model.importedAssetIDs, sessionID: model.importedSessionID)
            }
            .navigationDestination(isPresented: $showTravelTimes) {
                TravelTimesView(model: TravelTimesModel(library: TravelPhotoLibrary(),
                                                        mode: .importSession(ids: model.importedAssetIDs, sessionID: model.importedSessionID,
                                                                             cardName: model.displayName(for: model.currentSourceID) ?? "the card")),
                                autoPreview: TravelSettings.autoStepOn())
            }
            .navigationDestination(isPresented: $showMatchLocations) {
                MatchLocationsView(model: model, cardName: model.displayName(for: model.currentSourceID) ?? "the card",
                                   assetIdentifiers: model.importedAssetIDs, sessionID: model.importedSessionID,
                                   onAdjustCaptureTime: {
                                       showMatchLocations = false
                                       Task {
                                           try? await Task.sleep(nanoseconds: 600_000_000)
                                           showAdjustTime = true
                                       }
                                   })
            }
            .sheet(isPresented: $showCardStatus) {
                if let source = model.currentSource {
                    NavigationStack {
                        CardStatusView(model: model, source: source, onCheckBeforeFormatting: {
                            showCardStatus = false
                            Task {
                                try? await Task.sleep(nanoseconds: 600_000_000)
                                showSafeToFormat = true
                            }
                        })
                        .toolbar {
                            ToolbarItem(placement: .confirmationAction) { CloseButton { showCardStatus = false } }
                        }
                    }
                }
            }
            .sheet(isPresented: $showSafeToFormat) {
                if let source = model.currentSource {
                    NavigationStack {
                        SafeToFormatView(source: source, items: model.items, stillListing: {
                            if case .listing = model.phase { return true } else { return false }
                        }())
                            .toolbar {
                                ToolbarItem(placement: .confirmationAction) { CloseButton { showSafeToFormat = false } }
                            }
                    }
                }
            }
            .sheet(isPresented: $showBackup) {
                if let folder = currentFolder, let source = model.currentSource {
                    NavigationStack {
                        // The drive folder is keyed by the card's identity, not only its name (finding 8).
                        let card = model.cardRecord(for: source.id)
                        BackupToDriveView(source: BackupSourceDescription(
                            name: model.displayName(for: source.id) ?? source.displayName,
                            root: folder,
                            folderOnDrive: BackupIdentity.folderName(cardName: model.displayName(for: source.id) ?? source.displayName,
                                                                    cardKey: card?.identity.key),
                            knownItems: model.items,
                            cardIdentity: card.map { $0.identity.kind.rawValue + ":" + $0.identity.key }))
                        .toolbar {
                            ToolbarItem(placement: .confirmationAction) { CloseButton { showBackup = false } }
                        }
                    }
                }
            }
            .sheet(isPresented: $showRename) {
                if let id = model.currentSourceID {
                    NavigationStack {
                        CardRenameView(model: model, sourceID: id)
                            .toolbar {
                                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { showRename = false } }
                            }
                    }
                }
            }
            .sheet(isPresented: $showBarMore) { barMoreSheet }
            .fullScreenCover(item: Binding(get: { previewID.map(PreviewTarget.init) }, set: { previewID = $0?.id })) { target in
                ImportPreviewScreen(model: model, currentID: target.id)
            }
            .sheet(isPresented: Binding(get: { !model.shareURLs.isEmpty }, set: { if !$0 { model.finishShare() } })) {
                ShareSheet(items: model.shareURLs)
            }
        }
        .onAppear {
            model.start()
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { model.appBecameActive() }
        }
    }

    private struct PreviewTarget: Identifiable {
        let id: String
    }

    // MARK: Pieces

    /// An import (or its result) with no card or camera open, for example files already copied off
    /// the card going on to Photos after a relaunch: only the progress, nothing about an empty grid.
    private var showsOnlyProgress: Bool {
        model.currentSource == nil && model.items.isEmpty && (model.isImporting || model.summary != nil)
    }

    /// The status and the counts, at the top of the one scrolling area.
    private func scrollHeader(showsCounts: Bool, showsState: Bool = true) -> some View {
        ImportScrollHeader(model: model, showsCounts: showsCounts, openCull: openCull, showFilter: { showFilter = true },
                           onSlot: perform, onNextStep: nextStep, showsState: showsState,
                           showsBlock: screenLayout().status == .scrolls)
            // The Import screen is on the plain background: its cards are grey, as in Settings.
            .environment(\.importCardSurface, Color(uiColor: .secondarySystemBackground))
    }

    private func nextStep(_ step: ImportNextStep) {
        switch step {
        case .backUpOriginals: showBackup = true
        case .checkBeforeFormatting: showSafeToFormat = true
        case .matchLocations: showMatchLocations = true
        case .adjustCaptureTime: showAdjustTime = true
        case .fixTravelTimes: showTravelTimes = true
        case .openLearn:
            if let openLearn { openLearn() } else { showLearn = true }
        }
    }

    /// Where the status, its button and the preview go for this screen's size (ImportScreenLayout): on
    /// iPad and in iPhone landscape a status beside the photos lives in a trailing column.
    private func screenLayout(width: CGFloat? = nil) -> ImportScreenLayout {
        ImportScreenLayout.make(width: width ?? contentWidth, regularWidth: sizeClass == .regular, short: verticalSizeClass == .compact,
                                accessibilityText: dynamicTypeSize.isAccessibilitySize,
                                hasStatus: model.statusBlock != nil, hasPhotos: !model.visible.isEmpty)
    }

    private var usesInspector: Bool { screenLayout().status == .sideColumn }

    /// The one button's action (spec 1.5).
    private func perform(_ action: ImportSlotAction) {
        switch action {
        case .pause: model.pause()
        case .resume, .importRemaining: model.resume()
        case .resumeLater:
            // Leaves the screen and keeps the unfinished import; it is not continued by itself.
            model.pause()
            leave?()
        case .resumeOther(_, let sessionID): model.resumeOther(sessionID: sessionID)
        case .openThisCard: model.openThisCard()
        case .readAgain: model.readAgainAndContinue()
        case .tryAgain: model.retryFailed()
        case .done: model.done()
        case .openSettings:
            if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
        case .review:
            // The identifiers go with the finished import: read them before Done clears it.
            let session = ImportReview.session(assetIDs: model.importedAssetIDs)
            model.done()
            if let session { reviewSession = session } else { openCull?() }
        case .checkRAWs: model.checkRAWsNow()
        case .checkRAWsAgain: model.checkRAWsAgain()
        case .exportOriginals: model.exportUnconfirmedOriginals()
        }
    }

    /// Opens the start sheet for the open card (its options, then Import).
    private func showStartSheet() {
        model.startSheetSourceID = model.currentSourceID
    }

    /// Below the progress when no card or camera is open.
    private var openSourceHint: some View {
        VStack(spacing: Spacing.m) {
            Text(model.isImporting && !model.canOpenAnotherSource
                 ? "Open a card or camera to import more once this one is off its card."
                 : (model.isImporting ? "Open a card or camera to import more: its import waits in line and starts when this one has finished."
                                      : "Open a card or camera to import more."))
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            if model.canOpenAnotherSource {
                Button {
                    showFolderPicker = true
                } label: {
                    Label("Browse Files\u{2026}", systemImage: "folder")
                }
                .buttonStyle(.dsSecondary)
            }
        }
        .padding(.horizontal, Spacing.xl)
        .padding(.top, Spacing.m)
        .frame(maxWidth: .infinity, alignment: .top)
    }

    @ViewBuilder
    private var content: some View {
        if showsOnlyProgress {
            ScrollView {
                VStack(spacing: 0) {
                    scrollHeader(showsCounts: false)
                    openSourceHint
                }
            }
        } else {
            sourceContent
        }
    }

    @ViewBuilder
    private var sourceContent: some View {
        switch model.phase {
        case .noSource:
            emptyState
        case .listing(let text):
            if model.items.isEmpty {
                ScrollView {
                    VStack(spacing: 0) {
                        scrollHeader(showsCounts: false)
                        VStack(spacing: Spacing.m) {
                            ProgressView()
                            Text(text)
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                                .multilineTextAlignment(.center)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .padding(.horizontal, Spacing.xl)
                        .padding(.top, Spacing.xxl)
                    }
                }
            } else {
                browser
            }
        case .browsing, .importing, .finished:
            browser
        }
    }

    private var emptyState: some View {
        ScrollView {
            scrollHeader(showsCounts: false)
            EmptyStateView(symbol: "sdcard",
                           title: "Not connected",
                           message: ImportFirstRunWording.emptyMessage(browsing: browsingDevices)) {
                Button {
                    showFolderPicker = true
                } label: {
                    Label("Browse Files\u{2026}", systemImage: "folder")
                }
                .buttonStyle(.dsPrimary)
                if let name = model.rememberedFolderName {
                    Button("Open \u{201C}\(name)\u{201D} again") { model.useRememberedFolder() }
                        .buttonStyle(.dsSecondary)
                }
                Button {
                    showCullImport = true
                } label: {
                    Label("Cull Before Importing\u{2026}", systemImage: "rectangle.stack.badge.minus")
                }
                .buttonStyle(.dsSecondary)
            }
            VStack(alignment: .leading, spacing: Spacing.s) {
                Footnote(ImportFirstRunWording.nothingShowsUp)
                if model.cardReadingIsOff {
                    Footnote(ImportFirstRunWording.cardReadingOff)
                    Button("Open Settings") {
                        if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                    }
                    .buttonStyle(.dsSecondary)
                } else if !model.deviceAuthorization.isEmpty {
                    Footnote("Reading cards and cameras on a cable: \(model.deviceAuthorization)")
                }
            }
            .padding(.horizontal, Spacing.xl)
            .dsReadableWidth()
        }
    }

    @ViewBuilder
    private var browser: some View {
        Group {
            if model.visible.isEmpty {
                // Nothing to show in the grid: the status, the counts and why, in one scroll view.
                ScrollView {
                    VStack(spacing: 0) {
                        scrollHeader(showsCounts: !model.items.isEmpty)
                        if model.isImporting && model.cardFinished {
                            // Step 2 needs no card: nothing to wait for here, so no spinner.
                            Color.clear.frame(height: 1)
                        } else if model.isScanning {
                            VStack(spacing: Spacing.m) {
                                ProgressView()
                                Text(model.scanningLine ?? "Finding photos\u{2026}").font(.subheadline).foregroundStyle(.secondary)
                                    .multilineTextAlignment(.center)
                                Button("Stop Reading", action: model.stopReading)
                                    .buttonStyle(.bordered)
                                    .accessibilityHint("Stops reading the card. The photos found so far stay.")
                            }
                            .padding(.top, Spacing.xxl)
                        } else {
                            gridEmptyState
                        }
                    }
                }
                .frame(maxHeight: .infinity)
            } else {
                // One grid instance in both layouts, so its scroll position, selection and zoom
                // survive a change of width (rotation, multitasking, a foldable opening).
                GeometryReader { geometry in
                    let layout = screenLayout(width: geometry.size.width)
                    let wide = layout.showsPreviewPane
                    // iPad (spec 2.17) and iPhone landscape: with a status, a trailing inspector holds it
                    // (Details open, the button at its bottom edge) instead of the photo preview.
                    let inspector = layout.status == .sideColumn
                    let inspectorWidth = ImportScreenLayout.sideColumnWidth(screenWidth: geometry.size.width,
                                                                            short: layout.compactBars)
                    HStack(spacing: 0) {
                        ImportGridView(model: model,
                                       header: AnyView(scrollHeader(showsCounts: true, showsState: !inspector)
                                        .environment(\.dynamicTypeSize, dynamicTypeSize)),
                                       headerKey: dynamicTypeSize.hashValue &+ (inspector ? 1 : 0)) { id in
                            if wide && !inspector { model.focusedID = id } else { previewID = id }
                        }
                        .frame(width: inspector ? geometry.size.width - inspectorWidth - 1
                                                : (wide ? geometry.size.width * splitFraction : geometry.size.width))
                        if inspector, let block = model.statusBlock {
                            Rectangle().fill(Color.dsSeparator).frame(width: 1)
                            ImportStatusInspector(model: model, block: block, openCull: openCull, onSlot: perform,
                                                  onNextStep: nextStep, compact: layout.compactBars)
                                .frame(width: inspectorWidth)
                        } else if wide {
                            Rectangle()
                                .fill(Color.dsSeparator)
                                .frame(width: 1)
                                .overlay(Capsule().fill(Color.secondary).frame(width: 4, height: 36))
                                // A 45 pt wide grip, and an adjustable control for VoiceOver.
                                .contentShape(Rectangle().inset(by: -22))
                                .gesture(DragGesture().onChanged { value in
                                    let fraction = (geometry.size.width * splitFraction + value.translation.width) / geometry.size.width
                                    splitFraction = min(0.8, max(0.3, fraction))
                                })
                                .accessibilityElement()
                                .accessibilityLabel("Resize")
                                .accessibilityValue("\(Int((splitFraction * 100).rounded())) percent")
                                .accessibilityAdjustableAction { direction in
                                    let step: CGFloat = direction == .increment ? 0.05 : -0.05
                                    splitFraction = min(0.8, max(0.3, splitFraction + step))
                                }
                            previewPane
                                .frame(maxWidth: .infinity)
                        }
                    }
                }
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            // No Import bar when the card shows nothing to import (the empty state says what to do).
            if model.statusBlock == nil, !(model.items.isEmpty && !model.isScanning) {
                bottomBar
            }
        }
    }

    /// The grid is empty: say why honestly (could not read the card, no files, or everything was
    /// imported before) and offer what helps.
    @ViewBuilder
    private var gridEmptyState: some View {
        let name = model.displayName(for: model.currentSourceID) ?? model.currentSource?.displayName ?? "the card"
        let expected: Int = {
            guard let pending = model.pendingResume, pending.header.sourceID == model.currentSourceID else { return 0 }
            return pending.remaining(includingFailed: false).count - pending.stagedAwaitingIDs.count
        }()
        let status = ImportEmptyWording.status(sourceName: name, listFailure: model.listFailure,
                                               found: model.items.count, expectedOnCard: expected,
                                               rejectedEarlier: model.filter.includeRejectedEarlier ? 0 : model.rejectedEarlierIDs.count,
                                               incompletePercent: model.currentSource?.incompleteListingPercent
                                                   ?? (model.readingStoppedSourceID != nil && model.readingStoppedSourceID == model.currentSourceID
                                                       ? ImportListingPart.unknown : nil),
                                               unreadable: model.currentSource?.unreadableCount ?? 0)
        // When the status block already says it (could not read, Nothing New), no second message.
        if model.statusBlock == nil {
        EmptyStateView(symbol: status.symbol, title: status.title, message: status.message) {
            switch status.action {
            case .readAgain:
                Button {
                    model.relist()
                } label: {
                    Label(model.listFailure == nil ? "Read Again" : "Try Again", systemImage: "arrow.clockwise")
                }
                .buttonStyle(.dsPrimary)
                .disabled(model.isImporting && !model.canOpenAnotherSource)
            case .showImportedBefore:
                if model.filter.notYetImported {
                    Button("Show Photos Imported Before") { model.filter.notYetImported = false }
                        .buttonStyle(.dsSecondary)
                }
            case .showRejectedEarlier:
                Button("Import Rejected Too") { model.filter.includeRejectedEarlier = true }
                    .buttonStyle(.dsSecondary)
            case .none:
                EmptyView()
            }
        }
        }
    }

    @ViewBuilder
    private var previewPane: some View {
        if let id = model.focusedID ?? model.visible.first?.id, let item = model.item(id) {
            VStack(spacing: 0) {
                ImportPreviewImage(model: model, item: item)
                    .background(Color.black)
                    .onTapGesture(count: 2) { previewID = id }
                    .accessibilityLabel(item.filename)
                    .accessibilityAddTraits(.isButton)
                    .accessibilityAction { previewID = id }
                ImportInspectorView(model: model, item: item)
                    .frame(height: 280)
            }
        } else {
            EmptyStateView(symbol: "photo", title: "No Photo Selected", message: "Tap a photo to see it here.")
        }
    }

    /// One bottom action area: where the photos go (tap to change the options), what is chosen, and
    /// one primary Import button. Cull is the second path, with a label.
    private var bottomBar: some View {
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                // Accessibility sizes: one short line (the one primary button, with More beside it; the
                // count is the screen's own header line, and the button says how many) so the grid keeps
                // the screen. Cull, the destination and the selection tools are one tap away in More.
                HStack(spacing: Spacing.s) {
                    barPrimary(fixed: false, shrinks: true)
                    barMoreButton
                }
            } else if screenLayout().compactBars {
                // Landscape iPhone: one row (where they go, the count, Cull and Import), so the photos keep
                // the short screen; the stacked forms only when one row does not fit.
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: Spacing.m) {
                        if !model.isImporting { destinationButton(lines: 1) }
                        barCount.fixedSize()
                        if model.isImporting { Spacer(minLength: Spacing.s) }
                        barButtons(fixed: true)
                    }
                    HStack(spacing: Spacing.m) {
                        if model.isImporting { barCount } else { destinationButton(lines: 1) }
                        Spacer(minLength: 0)
                        barButtons(fixed: true)
                    }
                    stackedBar
                }
            } else {
                stackedBar
            }
        }
        .padding(.leading, Spacing.l)
        .padding(.trailing, Spacing.s)
        .padding(.vertical, screenLayout().compactBars ? Spacing.xs : Spacing.s)
        .dsFloatingBar()
        .padding(.horizontal, Spacing.m)
        .padding(.bottom, Spacing.s)
        .dsReadableWidth()
    }

    /// The bar's portrait form: where they go above, the count and the buttons below.
    private var stackedBar: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            // While an import runs its destination is in Details: the bar stays small.
            if !model.isImporting { destinationButton }
            // One row when it fits; the count above the buttons when the text is large; the
            // buttons stack, full width, and their words wrap (never cut off at the edges).
            ViewThatFits(in: .horizontal) {
                HStack(spacing: Spacing.m) {
                    barCount
                    Spacer(minLength: Spacing.s)
                    barButtons(fixed: true)
                }
                VStack(alignment: .leading, spacing: Spacing.s) {
                    barCount
                    HStack(spacing: Spacing.s) {
                        barButtons(fixed: true)
                    }
                }
                VStack(alignment: .leading, spacing: Spacing.s) {
                    barCount
                    barButtons(fixed: false)
                }
            }
        }
    }

    private var barMoreButton: some View {
        Button {
            showBarMore = true
        } label: {
            Label("More", systemImage: "ellipsis.circle")
                .labelStyle(.iconOnly)
                .font(.title3)
                .frame(width: HitTarget.minimum, height: HitTarget.minimum)
        }
        .accessibilityLabel("More import choices")
        .accessibilityHint("Shows the destination, Cull and selection choices.")
    }

    /// The parts of the bottom bar that step aside at accessibility sizes.
    private var barMoreSheet: some View {
        NavigationStack {
            List {
                Section {
                    Button {
                        showBarMore = false
                        showStartSheet()
                    } label: {
                        VStack(alignment: .leading, spacing: Spacing.xxs) {
                            Text("Destination").font(.footnote).foregroundStyle(.secondary)
                            Text(ImportDestinationSummary.current(model.options))
                                .multilineTextAlignment(.leading)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .frame(maxWidth: .infinity, minHeight: HitTarget.minimum, alignment: .leading)
                    }
                    .foregroundStyle(.primary)
                    .disabled(model.isImporting)
                    .accessibilityLabel("Destination: \(ImportDestinationSummary.current(model.options))")
                    .accessibilityHint("Shows the import options.")
                    Button {
                        showBarMore = false
                        Task {
                            try? await Task.sleep(nanoseconds: 500_000_000)
                            showCullImport = true
                        }
                    } label: {
                        Label("Cull Before Importing\u{2026}", systemImage: "rectangle.stack.badge.minus")
                            .frame(maxWidth: .infinity, minHeight: HitTarget.minimum, alignment: .leading)
                    }
                    .disabled(model.isImporting)
                }
                if model.isSelecting {
                    Section {
                        Button("Select All") { model.selectAll(); showBarMore = false }
                            .frame(minHeight: HitTarget.minimum)
                        Button("Select None") { model.selectNone(); showBarMore = false }
                            .frame(minHeight: HitTarget.minimum)
                    }
                }
            }
            .navigationTitle("More")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { CloseButton { showBarMore = false } } }
        }
        .presentationDetents([.medium, .large])
    }

    private var destinationButton: some View { destinationButton(lines: 2) }

    private func destinationButton(lines: Int) -> some View {
        Button {
            showStartSheet()
        } label: {
            HStack(spacing: Spacing.xs) {
                Image(systemName: "arrow.down.to.line.compact").accessibilityHidden(true)
                Text(ImportDestinationSummary.current(model.options))
                    .lineLimit(lines)
                    .multilineTextAlignment(.leading)
                Image(systemName: "chevron.up.chevron.down").font(.caption.weight(.semibold)).accessibilityHidden(true)
            }
            .font(.footnote)
            .foregroundStyle(.primary)
            .frame(maxWidth: .infinity, minHeight: HitTarget.minimum, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Destination: \(ImportDestinationSummary.current(model.options))")
        .accessibilityHint("Shows the import options.")
    }

    private var barCount: some View {
        Text(model.isSelecting ? "\(model.selection.count.formatted()) selected" : (model.isScanning ? "Finding photos\u{2026}" : "\(model.visible.count.formatted()) shown"))
            .font(.subheadline.weight(.semibold))
            .monospaced()
            .lineLimit(1)
    }

    @ViewBuilder
    private func barButtons(fixed: Bool) -> some View {
        barSecondary(fixed: fixed)
        barPrimary(fixed: fixed)
    }

    @ViewBuilder
    private func barSecondary(fixed: Bool) -> some View {
        if model.isSelecting {
            // The bar re-renders with every progress tick; this menu does not depend on any of it.
            StableMenu(key: "selection") {
                Button("Select All") { model.selectAll() }
                Button("Select None") { model.selectNone() }
            } label: {
                Image(systemName: "checklist")
                    .frame(width: HitTarget.minimum, height: HitTarget.minimum)
            }
            .equatable()
            .accessibilityLabel("Select all or none")
        } else {
            Button {
                showCullImport = true
            } label: {
                Label("Cull", systemImage: "rectangle.stack.badge.minus")
                    .lineLimit(1)
                    .fixedSize(horizontal: fixed, vertical: false)
            }
            .buttonStyle(.ds(.secondary, fullWidth: false, compact: true))
            .disabled(model.isImporting)
            .accessibilityHint("Review the bursts before importing.")
        }
    }

    @ViewBuilder
    private func barPrimary(fixed: Bool, shrinks: Bool = false) -> some View {
        let blocked = ImportButtonWording.blockedReason(isImporting: model.isImporting, wouldQueue: model.importWouldQueue,
                                                        isScanning: model.isScanning, nothingShown: model.visible.isEmpty)
        Button {
            if model.needsOptionsFirst { showStartSheet() } else { model.startImport() }
        } label: {
            let verb = model.importWouldQueue ? "Queue" : "Import"
            let units = model.plannedUnits
            let count = model.selection.isEmpty ? units.count : model.selection.count
            let videos = units.filter(\.isVideo).count
            // Disabled, it says why (for example "Importing…" while an import runs). Worded like the
            // Import root's button ("Import 46 Photos and 3 Videos").
            Text(blocked?.label ?? ImportButtonWording.label(verb: verb, count: count, videos: videos, more: model.needsOptionsFirst))
                .lineLimit(shrinks ? 1 : (fixed ? 1 : 2))
                .minimumScaleFactor(shrinks ? 0.5 : 1)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: fixed, vertical: !fixed && !shrinks)
        }
        .buttonStyle(.ds(.primary, fullWidth: !fixed, compact: true))
        .disabled(blocked != nil)
        .accessibilityHint(blocked?.hint ?? (model.importWouldQueue ? "Starts by itself when the running import has finished." : ""))
    }

    /// What the More menu shows, as values: the menu is rebuilt only when this changes.
    private var moreState: ImportMoreMenuState {
        var state = ImportMoreMenuState()
        state.isImporting = model.isImporting
        state.canCullWhileImporting = openCull != nil
        state.canEndImport = model.endableSession != nil
        state.hasUnfinishedImport = model.pendingResume != nil
        state.hasSource = model.currentSource != nil
        state.hasFolder = currentFolder != nil
        state.canUseCardTools = model.canUseCardTools
        state.isScanning = model.isScanning
        state.hasImportedPhotos = !model.importedAssetIDs.isEmpty
        state.canReadCardAgain = model.canOpenAnotherSource
        state.hasMissingPhotos = model.missingPhotosSourceID != nil
        if let saved = model.session ?? model.pendingResume, !model.isImporting {
            state.notAddedCount = saved.stagedFailedIDs.count
        }
        if let session = model.session, !model.isImporting, session.header.options.deleteAfterImport,
           session.header.options.allowsDelete, model.deleteReport == nil {
            state.deletableCount = model.deletableItems.count
        }
        return state
    }

    @ViewBuilder
    private func moreItem(_ item: ImportMoreMenuState.Item) -> some View {
        switch item {
        case .cullWhileImporting:
            Button { openCull?() } label: { Label("Cull While Importing", systemImage: "rectangle.stack.badge.minus") }
        case .endImport:
            Button { presentAfterMenu { model.asksToEnd = true } } label: { Label("End Import\u{2026}", systemImage: "stop.fill") }
        case .discardUnfinished:
            Button(role: .destructive) { presentAfterMenu { model.asksToDiscard = true } } label: {
                Label("Discard Unfinished Import\u{2026}", systemImage: "trash")
            }
        case .selectPhotos:
            Button { model.isSelecting = true; model.selectionVersion += 1 } label: {
                Label("Select Photos\u{2026}", systemImage: "checkmark.circle")
            }
        case .importOptions:
            Button { presentAfterMenu { showStartSheet() } } label: { Label("Import Options", systemImage: "slider.horizontal.3") }
        case .cullBeforeImporting:
            Button { presentAfterMenu { showCullImport = true } } label: { Label("Cull Before Importing\u{2026}", systemImage: "rectangle.stack.badge.minus") }
        }
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItemGroup(placement: .topBarTrailing) {
            // Not on the done screen: selecting is for choosing what to import, and the import just ended
            // (its own Done button is at the bottom).
            if !model.items.isEmpty, model.isSelecting || model.statusBlock?.status != .done {
                Button(model.isSelecting ? "Done" : "Select") {
                    model.isSelecting.toggle()
                    if !model.isSelecting { model.selectNone() }
                    model.selectionVersion += 1
                }
                .fontWeight(model.isSelecting ? .semibold : .regular)
            }
            // The menu is rebuilt only when `moreState` changes: import progress changes many other values
            // several times a second and must not close it while it is open.
            StableMenu(key: moreState) {
                // Spec 1.6: the import first, then the card's tools.
                let state = moreState
                let first = state.firstSection
                if !first.isEmpty {
                    Section {
                        ForEach(first, id: \.self) { item in
                            moreItem(item)
                        }
                    }
                }
                if state.hasSource {
                    Section {
                        if state.hasFolder {
                            Button { presentAfterMenu { showBackup = true } } label: { Label("Back Up Originals\u{2026}", systemImage: "externaldrive") }
                                .disabled(state.isImporting)
                        } else {
                            Button { presentAfterMenu { showFolderPicker = true } } label: { Label("Back Up: Open the Card in Files\u{2026}", systemImage: "externaldrive") }
                                .disabled(state.isImporting)
                        }
                        Button { presentAfterMenu { showSafeToFormat = true } } label: { Label("Check Before Formatting", systemImage: "checkmark.shield") }
                            // Only on a completely read listing (finding 10).
                            .disabled(!state.canUseCardTools)
                        Button { presentAfterMenu { showCardStatus = true } } label: { Label("Card Status", systemImage: "sdcard") }
                            .disabled(state.isScanning)
                    }
                    Section {
                        Button { showAdjustTime = true } label: { Label("Adjust Capture Time", systemImage: "clock") }
                            .disabled(state.isImporting || !state.hasImportedPhotos)
                        Button { showMatchLocations = true } label: { Label("Match Locations", systemImage: "mappin.and.ellipse") }
                            .disabled(state.isImporting || !state.hasImportedPhotos)
                        Button { showTravelTimes = true } label: { Label(TravelWording.title, systemImage: "clock.badge.checkmark") }
                            .disabled(state.isImporting || !state.hasImportedPhotos)
                    }
                    Section {
                        Button { presentAfterMenu { showRename = true } } label: { Label("Rename Card\u{2026}", systemImage: "pencil") }
                            // Renaming remounts the card: never while it is being read (finding 18).
                            .disabled(!state.canUseCardTools)
                        Button { model.relist() } label: { Label("Read Card Again", systemImage: "arrow.clockwise") }
                            .disabled(!state.canReadCardAgain)
                    }
                }
                if state.hasMissingPhotos {
                    Section {
                        Button {
                            if let id = model.missingPhotosSourceID { presentAfterMenu { model.showMissingPhotos(forSource: id) } }
                        } label: {
                            Label("Show Missing Photos\u{2026}", systemImage: "exclamationmark.triangle")
                        }
                    }
                }
                if state.notAddedCount > 0 {
                    Section {
                        Button {
                            if let saved = model.session ?? model.pendingResume { model.keepFailedInAppFolder(saved) }
                        } label: {
                            Label(state.notAddedCount == 1 ? "Save the 1 Item Photos Didn\u{2019}t Take to Files" : "Save the \(state.notAddedCount.formatted()) Items Photos Didn\u{2019}t Take to Files", systemImage: "folder")
                        }
                    }
                }
                if state.deletableCount > 0 {
                    Section {
                        Button(role: .destructive) { presentAfterMenu { model.askToDeleteFromCard() } } label: {
                            Label("Delete \(ImportCountWording.files(state.deletableCount)) from the Card\u{2026}", systemImage: "trash")
                        }
                    }
                }
            } label: {
                Label("More", systemImage: "ellipsis.circle")
            }
            .equatable()
            .accessibilityIdentifier("import.more")
        }
    }
}

/// UIActivityViewController for sharing original files.
struct ShareSheet: UIViewControllerRepresentable {
    let items: [URL]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
