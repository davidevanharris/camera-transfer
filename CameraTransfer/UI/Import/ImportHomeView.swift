import SwiftUI

/// The Import tab: every way photos come in, in one list. What is connected right now comes first
/// (cards, cables and cameras that are connected, each with its battery where known), then the
/// person's cameras, then Browse Files. Every card or folder opens the same photo grid; each camera
/// opens its page with the battery pinned at the top. On wide layouts the list stays as a sidebar.
struct ImportHomeView: View {
    @Bindable var app: AppModel
    @SceneStorage("importRoute") private var storedRoute = ""
    @State private var restored = false
    @State private var showFolderPicker = false
    @State private var waitingForPickedSource = false
    @State private var showCameraDetails = false
    @State private var browseAfterHelp = false
    @State private var report: ImportHistoryEntry?
    @State private var camerasOpen = false
    /// "Wi-Fi Cameras" was opened (or left closed) by the rule once; after that it is the person's.
    @State private var camerasOpenDecided = false
    /// The unfinished import the person asked to remove from In Progress (confirmed before anything happens).
    @State private var removeTarget: ImportSessionState?
    @AppStorage(AutoTransferSettings.modeKey) private var autoMode: AutoTransferMode = .manual
    @AppStorage(ImporterModel.deviceBrowsingKey) private var browsingDevices = false
    @Environment(\.horizontalSizeClass) private var sizeClass
    /// Compact on iPhone in landscape: the root button is lower, so the list keeps the short screen.
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @Environment(\.dynamicTypeSize) private var typeSize

    private var importer: ImporterModel { app.importer }
    private static let sampleBottomID = "todaySampleBottom"

    var body: some View {
        let _ = SampleTicker.watch()
        NavigationSplitView {
            ScrollViewReader { scrollProxy in
            List(selection: $app.importRoute) {
                // The Today page (spec: Today, Needs You first). Each section shows only with something in it;
                // Cameras and Cards always shows, so every way to import stays one tap away.
                let page = TodayPageModel.shared.data
                let rows = inProgressRows
                let unfinished = rows.filter { $0.status != .running && $0.status != .waiting }
                let live = rows.filter { $0.status == .running || $0.status == .waiting }
                let sections = TodayPageRule.sections(unfinishedImports: unfinished.count, needs: page.needs,
                                                      numbers: page.numbers, hasTip: page.tip != nil,
                                                      hasTrips: page.hasTrips)
                if sections.contains(.needsYou) {
                    needsYouSection(unfinished: unfinished, needs: page.needs)
                } else {
                    Section { TodayAllClearRow() }
                }
                if !browsingDevices && !SampleMode.isActive {
                    // First run: the one clear first step. Cards appear by themselves only after it.
                    Section {
                        Button {
                            importer.startDeviceBrowsing()
                        } label: {
                            Label("Find Cards and Cameras on a Cable", systemImage: "cable.connector")
                        }
                        .buttonStyle(.dsPrimary)
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear)
                    } footer: {
                        Text(ImportFirstRunWording.findFooter)
                    }
                }
                connectedSection(running: live)
                numbersSection(page.numbers)
                if let analysis = page.libraryAnalysis {
                    Section {
                        NavigationLink(value: ImportRoute.libraryAnalysis) { TodayLibraryAnalysisRow(card: analysis) }
                    }
                }
                if let tip = page.tip {
                    Section {
                        TodayTipRow(tip: tip) { app.selectedTab = .learn }
                    } header: {
                        Text(TodayPageWording.learn).sectionLabel()
                    }
                }
                if sections.contains(.trips) {
                    Section {
                        NavigationLink(value: ImportRoute.trips) { TodayTripsRowLabel() }
                    }
                }
                // Screenshot mode only: the end of the page, for the today-scrolled capture.
                if SampleMode.screen == .todayScrolled {
                    Color.clear.frame(height: 1).listRowBackground(Color.clear).id(Self.sampleBottomID)
                }
            }
            .modifier(TodayPageRefresh(app: app))
            .safeAreaInset(edge: .bottom, spacing: 0) {
                // One primary action on screen: beside an open card or camera (iPad), that screen's own
                // button is the primary, so the root button steps aside.
                if let action = rootAction, !(sizeClass == .regular && app.importRoute != nil) {
                    Button {
                        perform(action)
                    } label: {
                        Text(action.label).font(.headline)
                    }
                    // The app's primary button (dark label on amber, the instrument's rounded rectangle).
                    .buttonStyle(DSButtonStyle(kind: .primary, minHeight: verticalSizeClass == .compact ? HitTarget.minimum : 54))
                    .padding(.horizontal, Spacing.screen)
                    .padding(.top, verticalSizeClass == .compact ? Spacing.xxs : 6)
                    .padding(.bottom, verticalSizeClass == .compact ? Spacing.xs : Spacing.s)
                    .background(Color.dsBackground)
                }
            }
            // The last row ("Wi-Fi Cameras") scrolls clear of the tab bar and the activity pill: the
            // list gets its own room at the bottom instead of relying on the container's inset.
            .contentMargins(.bottom, Spacing.xxl + Spacing.xl, for: .scrollContent)
            .navigationTitle(TodayPageWording.title)
            // At accessibility sizes the sidebar is wider, so card names are not cut off.
            .navigationSplitViewColumnWidth(min: typeSize.isAccessibilitySize ? 380 : 300,
                                            ideal: typeSize.isAccessibilitySize ? 440 : 360,
                                            max: typeSize.isAccessibilitySize ? 520 : 420)
            .toolbar {
                // The shell's root More menu (Settings, History, What's New, Help; the Import
                // Log is in Settings). On iPhone the collapsed split carries sidebar items onto a pushed
                // camera or card page, which has its own More: only the tab root shows this one.
                if !(sizeClass == .compact && app.importRoute != nil) {
                    ToolbarItem(placement: .topBarTrailing) {
                        RootMoreMenu(app: app)
                    }
                }
            }
            .task {
                guard SampleMode.screen == .todayScrolled else { return }
                try? await Task.sleep(nanoseconds: 1_500_000_000)
                scrollProxy.scrollTo(Self.sampleBottomID, anchor: .bottom)
            }
            }
        } detail: {
            detail
        }
        // On the screen's root, not on a row or section that is rebuilt while it is shown.
        .confirmationDialog(ImportInProgressWording.removeQuestion,
                            isPresented: Binding(get: { removeTarget != nil }, set: { if !$0 { removeTarget = nil } }),
                            titleVisibility: .visible, presenting: removeTarget) { state in
            Button(ImportSessionWording.discardButtonTitle(state), role: .destructive) {
                importer.discardUnfinished(state)
            }
            Button("Keep It", role: .cancel) {}
        } message: { state in
            Text(ImportSessionWording.discardMessage(state))
        }
        .sheet(item: $app.noCardSourceFor, onDismiss: {
            if browseAfterHelp {
                browseAfterHelp = false
                showFolderPicker = true
            }
        }) { camera in
            NoCardSourceSheet(camera: camera,
                              lookAgain: {
                                  app.noCardSourceFor = nil
                                  app.openImporter(for: camera)
                              },
                              browse: {
                                  browseAfterHelp = true
                                  app.noCardSourceFor = nil
                              },
                              cancel: { app.noCardSourceFor = nil })
        }
        .fileImporter(isPresented: $showFolderPicker, allowedContentTypes: [.folder]) { result in
            importer.folderPicked(result)
            waitingForPickedSource = true
        }
        .sheet(item: Binding(get: { importer.startSheetSourceID.map(StartSheetTarget.init) },
                             set: { importer.startSheetSourceID = $0?.id })) { target in
            ImportStartSheet(model: importer, sourceID: target.id,
                             onSelectPhotos: {
                                 app.importRoute = .source(target.id)
                                 importer.isSelecting = true
                                 importer.selectionVersion += 1
                             },
                             onStarted: { app.importRoute = .source(target.id) })
        }
        .sheet(item: $report) { entry in
            NavigationStack {
                ImportReportView(entry: entry, onResume: { importer.resumeFromHistory(entry) })
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) { CloseButton { report = nil } }
                    }
            }
        }
        .onAppear {
            importer.start()
            guard !restored else { return }
            restored = true
            if app.importRoute == nil, let route = ImportRoute(stored: storedRoute), isAvailable(route) {
                app.importRoute = route
            } else if app.importRoute == nil, sizeClass == .regular, !SampleMode.isActive {
                app.importRoute = importer.sources.first.map { .source($0.id) } ?? cameras.first.map(ImportRoute.camera)
            }
        }
        .onChange(of: app.importRoute) { _, route in
            storedRoute = route?.stored ?? ""
            if case .source(let id)? = route, id != importer.currentSourceID {
                importer.select(id)
            }
        }
        .onChange(of: importer.currentSourceID) { _, id in
            // A folder just picked (or opened again) opens straight away.
            if waitingForPickedSource, let id {
                waitingForPickedSource = false
                app.importRoute = .source(id)
            }
        }
    }

    // MARK: Sections

    /// Cameras with a live connection right now (Wi-Fi, or the Sony sending over FTP).
    private var connectedCameras: [CameraModel] {
        CameraModel.displayOrder.filter { camera in
            if let model = app.browsers[camera] { return model.isConnected || model.autoTransfer.isRunning }
            if camera.route == .ftpPush { return app.ftpController.connectedClients > 0 }
            return false
        }
    }

    /// The person's cameras that are not in "Connected".
    private var cameras: [CameraModel] {
        let connected = Set(connectedCameras)
        return CameraModel.displayOrder.filter { !connected.contains($0) }
    }

    private struct StartSheetTarget: Identifiable {
        let id: String
    }

    /// Needs You: paused, stopped and needs-you imports (the card screen's own words), then culls waiting.
    @ViewBuilder
    private func needsYouSection(unfinished: [ImportInProgressRow], needs: TodayNeeds) -> some View {
        Section {
            importRows(unfinished)
            ForEach(TodayPageRule.rows(needs)) { row in
                TodayNeedRowView(row: row) { app.perform(row.action) }
            }
        } header: {
            Text(TodayPageWording.needsYou).sectionLabel()
        }
    }

    /// Rows of imports (running, waiting or unfinished), each opening its card when it is connected.
    @ViewBuilder
    private func importRows(_ rows: [ImportInProgressRow]) -> some View {
        ForEach(rows) { row in
            let removable = removableSession(for: row)
            Group {
                if row.canOpen {
                    NavigationLink(value: ImportRoute.source(row.sourceID)) {
                        ImportProgressRow(row: row)
                    }
                } else {
                    // The card is away, so its own screen (where Discard lives) can't be opened:
                    // the row carries the way out itself.
                    HStack(spacing: Spacing.s) {
                        ImportProgressRow(row: row)
                        if let removable {
                            Spacer(minLength: 0)
                            // One action: a plain button, not a menu. A menu inside a list row is
                            // closed again each time the row is rebuilt for progress.
                            Button {
                                removeTarget = removable
                            } label: {
                                Image(systemName: "ellipsis.circle")
                                    .font(.title3)
                                    .frame(width: 44, height: 44)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.borderless)
                            .accessibilityLabel("\(ImportInProgressWording.removeTitle): \(row.name)")
                        }
                    }
                }
            }
            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                if let removable {
                    Button(ImportInProgressWording.removeShortTitle, role: .destructive) { removeTarget = removable }
                }
            }
            .contextMenu {
                if let removable {
                    Button(ImportInProgressWording.removeTitle, systemImage: "xmark.circle", role: .destructive) {
                        removeTarget = removable
                    }
                }
            }
        }
    }

    /// The unfinished import behind a row, when it can be removed now: not the one running, and not
    /// while another import runs (discarding waits for it).
    private func removableSession(for row: ImportInProgressRow) -> ImportSessionState? {
        let running = importer.isImporting ? importer.session?.header.sessionID : nil
        return ImportInProgressWording.removable(rowID: row.id, unfinishedIDs: importer.unfinishedSessions.map(\.header.sessionID),
                                                 runningID: running, importing: importer.isImporting)
            .flatMap { id in importer.unfinishedSessions.first { $0.header.sessionID == id } }
    }

    private var inProgressRows: [ImportInProgressRow] {
        _ = importer.marksVersion
        var rows: [ImportInProgressRow] = []
        var seen = Set<String>()
        if importer.isImporting, let state = importer.session {
            seen.insert(state.header.sessionID)
            let block = importer.runningBlock
            rows.append(ImportInProgressRow(id: state.header.sessionID, sourceID: state.header.sourceID,
                                            name: importer.displayName(for: state.header.sourceID) ?? state.header.sourceName,
                                            status: .running, word: "Importing",
                                            // The card's count and, once known, the time left.
                                            detail: [block?.count ?? "", importer.timeLeftText.hasPrefix("Estimating") ? "" : importer.timeLeftText]
                                                .filter { !$0.isEmpty }.joined(separator: " \u{00B7} "),
                                            canOpen: isConnected(state.header.sourceID),
                                            cardWarning: importer.cardWarning(forSource: state.header.sourceID)))
        }
        for state in importer.unfinishedSessions where !seen.contains(state.header.sessionID) {
            let added = ImporterModel.addedCount(state)
            let total = state.header.units.count
            let ended = importer.marks.mark(for: state.header.sessionID) == .ended
            // The same word as the card's own screen (Needs You, Partly Done…) when that screen describes
            // this import; Paused / Stopped otherwise.
            let block = ended ? nil : cardBlock(for: state)
            // Not open: the word the card's screen gives for why it stopped (Needs You for a pulled card).
            let fallback = ImportInProgressWording.status(stopReason: importer.history.first { $0.id == state.header.sessionID }?.stopReason,
                                                          mark: importer.marks.mark(for: state.header.sessionID))
            rows.append(ImportInProgressRow(id: state.header.sessionID, sourceID: state.header.sourceID,
                                            name: importer.displayName(for: state.header.sourceID) ?? state.header.sourceName,
                                            status: block?.status ?? fallback.status,
                                            word: block?.word ?? fallback.word,
                                            detail: "\(added.formatted()) of \(ImportCountWording.photos(total))",
                                            canOpen: isConnected(state.header.sourceID),
                                            cardWarning: importer.cardWarning(forSource: state.header.sourceID)))
        }
        for queued in importer.queuedImports {
            rows.append(ImportInProgressRow(id: queued.id.uuidString, sourceID: queued.source.id, name: queued.sourceName,
                                            status: .waiting, word: "Waiting",
                                            detail: ImportCountWording.photos(queued.units.count),
                                            canOpen: isConnected(queued.source.id)))
        }
        return rows
    }

    /// The open card's status block (`ImporterModel.statusBlock`, the one source of truth for the
    /// card's screen) when it describes `state`: the ended run of that session or its unfinished resume.
    private func cardBlock(for state: ImportSessionState) -> ImportStatusBlock? {
        let id = state.header.sessionID
        guard importer.currentSource == nil || state.header.sourceID == importer.currentSourceID,
              importer.session?.header.sessionID == id || importer.pendingResume?.header.sessionID == id,
              let block = importer.statusBlock,
              ImportInProgressWording.usesCardStatus(block.status) else { return nil }
        return block
    }

    private func isConnected(_ sourceID: String) -> Bool {
        importer.sources.contains { $0.id == sourceID }
    }

    /// Cameras and Cards: imports running now, then every connected card and camera by name, Browse Files
    /// and the Wi-Fi cameras.
    @ViewBuilder
    private func connectedSection(running: [ImportInProgressRow]) -> some View {
        let live = connectedCameras
        Section {
            importRows(running)
            if importer.sources.isEmpty && live.isEmpty && running.isEmpty {
                Text(ImportFirstRunWording.connectedEmpty)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            ForEach(importer.sources) { entry in
                NavigationLink(value: ImportRoute.source(entry.id)) {
                    ImportSourceRow(entry: entry,
                                    detail: entry.id == importer.currentSourceID ? sourceDetail : entry.kindLabel,
                                    nickname: importer.cardNames[entry.id])
                }
            }
            ForEach(live) { camera in
                NavigationLink(value: ImportRoute.camera(camera)) {
                    CameraCard(camera: camera, status: status(for: camera))
                }
            }
            // A camera asking before this device joins its Wi-Fi (CameraWiFiJoinGate): answered here too.
            ForEach(app.orderedBrowsers.filter { $0.joinPrompt != nil || $0.showsJoinFailure }, id: \.camera) { model in
                CameraWiFiJoinPromptCard(model: model)
                    .buttonStyle(.borderless)
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets())
            }
            Button {
                showFolderPicker = true
            } label: {
                Label("Browse Files\u{2026}", systemImage: "folder")
                    .frame(minHeight: HitTarget.minimum)
            }
            .disabled(!importer.canOpenAnotherSource)
            if let name = importer.rememberedFolderName, !importer.sources.contains(where: { $0.name == name }) {
                Button {
                    importer.useRememberedFolder()
                    waitingForPickedSource = true
                } label: {
                    Label("Open \u{201C}\(name)\u{201D} Again", systemImage: "clock.arrow.circlepath")
                        .frame(minHeight: HitTarget.minimum)
                }
                .disabled(!importer.canOpenAnotherSource)
            }
            // DESIGN-RULES 9: "Wi-Fi Cameras" (not connected) is a row at the end of Connected, open while
            // nothing is connected so a Wi-Fi camera is easy to find.
            DisclosureGroup(isExpanded: $camerasOpen) {
                ForEach(cameras) { camera in
                    NavigationLink(value: ImportRoute.camera(camera)) {
                        CameraCard(camera: camera, status: status(for: camera))
                    }
                }
            } label: {
                Label(ImportFirstRunWording.wifiCamerasTitle, systemImage: "camera")
                    .frame(minHeight: HitTarget.minimum)
            }
            .onAppear {
                guard !camerasOpenDecided else { return }
                camerasOpenDecided = true
                camerasOpen = ImportFirstRunWording.wifiCamerasOpenByDefault(connectedSources: importer.sources.count,
                                                                             connectedCameras: live.count)
            }
        } header: {
            Text(TodayPageWording.camerasAndCards).sectionLabel()
        } footer: {
            VStack(alignment: .leading, spacing: Spacing.s) {
                Text(ImportFirstRunWording.connectedFooter(browsing: browsingDevices || SampleMode.isActive))
                if importer.cardReadingIsOff {
                    // Camera access was refused: card reading cannot work until it is allowed.
                    Text(ImportFirstRunWording.cardReadingOff)
                    Button("Open Settings") {
                        if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                    }
                    .font(.footnote.weight(.semibold))
                    .frame(minHeight: HitTarget.minimum)
                }
            }
        }
    }

    /// Today's Numbers: imported, kept, rejected and favorites today, the strip of today's photos and the
    /// imports of today and yesterday (each opens its report). Hidden when there is nothing to show.
    @ViewBuilder
    private func numbersSection(_ numbers: TodayNumbers) -> some View {
        let recent = ImportRecentWording.recent(importer.history, now: Date())
        if !numbers.isEmpty || !recent.isEmpty {
            Section {
                if !numbers.isEmpty {
                    TodayNumbersRow(numbers: numbers)
                }
                let identifiers = ImportRecentAssets.shared.today()
                if !identifiers.isEmpty, PhotoAccess.hasFullLibrary() {
                    ImportRecentStrip(identifiers: identifiers,
                                      addedToday: ImportRecentWording.addedToday(importer.history, now: Date()))
                        .listRowInsets(EdgeInsets())
                }
                ForEach(recent) { entry in
                    Button {
                        report = entry
                    } label: {
                        ImportRecentRow(entry: entry)
                    }
                    .buttonStyle(.plain)
                }
            } header: {
                HStack(alignment: .firstTextBaseline) {
                    Text(numbers.isEmpty ? "Recent Imports" : TodayPageWording.numbers).sectionLabel()
                    Spacer()
                    Button("Import History") { app.showHistory = true }
                        .font(.subheadline)
                        .textCase(nil)
                }
            }
        }
    }

    // MARK: Root button (spec 2.1)

    private var rootAction: ImportRootAction? {
        _ = importer.marksVersion
        let resumable = importer.unfinishedSessions.first { state in
            importer.marks.mark(for: state.header.sessionID) != .ended
                && (isConnected(state.header.sourceID) || !state.stagedAwaitingIDs.isEmpty)
        }
        let single = importer.sources.count == 1 ? importer.sources.first : nil
        let planned = single.flatMap { entry -> [ImportUnit]? in
            guard entry.id == importer.currentSourceID, !importer.isScanning else { return nil }
            let units = importer.plannedUnits
            return units.isEmpty ? nil : units
        }
        return ImportRootAction.choose(isImporting: importer.isImporting,
                                       resumable: resumable.map { (card: importer.displayName(for: $0.header.sourceID) ?? $0.header.sourceName,
                                                                                  sessionID: $0.header.sessionID) },
                                       newPhotos: planned?.count, newVideos: planned?.filter(\.isVideo).count ?? 0)
    }

    private func perform(_ action: ImportRootAction) {
        switch action {
        case .resume(_, let sessionID):
            guard let state = importer.unfinishedSessions.first(where: { $0.header.sessionID == sessionID }) else { return }
            let sourceID = state.header.sourceID
            if isConnected(sourceID) {
                if importer.currentSourceID != sourceID { importer.select(sourceID) }
                app.importRoute = .source(sourceID)
            }
            importer.resume(state)
        case .importNew:
            importer.startSheetSourceID = importer.currentSourceID
        }
    }

    /// "46 new items" for the card that is open.
    private var sourceDetail: String {
        importer.isScanning && importer.scanCounts.found == 0
            ? "Finding photos\u{2026}"
            : importer.scanCounts.headline(isScanning: importer.isScanning, listIncomplete: importer.currentListIncomplete)
    }

    private func status(for camera: CameraModel) -> CameraStatusSummary {
        _ = autoMode  // refresh when the mode changes
        return CameraStatusSummary.make(app: app, camera: camera)
    }

    private func isAvailable(_ route: ImportRoute) -> Bool {
        switch route {
        case .camera, .trips, .libraryAnalysis: return true
        case .source(let id): return importer.sources.contains { $0.id == id }
        }
    }

    // MARK: Detail

    /// Phone on its side: the pushed page keeps the whole height (`CompactHeightLayout.hidesTabBarOnPushedPage`).
    private var pushedTabBar: Visibility {
        CompactHeightLayout.hidesTabBarOnPushedPage(compactHeight: verticalSizeClass == .compact,
                                                    compactWidth: sizeClass == .compact) ? .hidden : .automatic
    }

    @ViewBuilder
    private var detail: some View {
        switch app.importRoute {
        case .source(let id)?:
            NavigationStack {
                if importer.sources.contains(where: { $0.id == id }) || importer.currentSourceID == id {
                    ImportTabView(model: importer, openCull: { app.selectedTab = .cull }, leave: { app.importRoute = nil },
                                  openLearn: { app.selectedTab = .learn })
                    .toolbar(pushedTabBar, for: .tabBar)
                } else {
                    EmptyStateView(symbol: "sdcard",
                                   title: "Not connected any more",
                                   message: "Connect the card or camera again, or choose another source.")
                }
            }
        case .camera(let camera)?:
            NavigationStack {
                CameraDestination(app: app, camera: camera)
                    .toolbar(pushedTabBar, for: .tabBar)
            }
            .id(camera)
        case .trips?:
            NavigationStack {
                TripsView(app: app)
                    .toolbar(pushedTabBar, for: .tabBar)
            }
        case .libraryAnalysis?:
            NavigationStack {
                LibraryAnalysisView()
                    .toolbar(pushedTabBar, for: .tabBar)
            }
        case nil:
            EmptyStateView(symbol: "square.and.arrow.down",
                           title: "Import photos",
                           message: "Connect a card reader or a camera, or choose one of your cameras.")
        }
    }
}

/// One card, cable-connected camera or folder in the Import list.
struct ImportSourceRow: View {
    let entry: ImportSourceEntry
    let detail: String
    /// The card's name in this app, when it has one (its own name then shows below).
    var nickname: String? = nil
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        HStack(spacing: Spacing.m) {
            if !typeSize.isAccessibilitySize {
                Image(systemName: symbol)
                    .font(.title3)
                    .foregroundStyle(.secondary)
                    .frame(width: 32)
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                Text(nickname ?? entry.name).font(.body.weight(.semibold))
                    .fixedSize(horizontal: false, vertical: true)
                    .lineLimit(typeSize.isAccessibilitySize ? 3 : nil)
                    .minimumScaleFactor(typeSize.isAccessibilitySize ? 0.6 : 1)
                Text(nickname == nil ? detail : "\(entry.name) \u{00B7} \(detail)")
                    .font(.footnote).foregroundStyle(.secondary).monospaced()
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.vertical, Spacing.xxs)
        .accessibilityElement(children: .combine)
    }

    private var symbol: String {
        switch entry.kindLabel {
        case "Folder": return "folder"
        case "Card or drive": return "sdcard"
        default: return "camera"
        }
    }
}

/// "Import from the card or USB" found nothing: what to connect, per camera, and Browse Files.
struct NoCardSourceSheet: View {
    let camera: CameraModel
    let lookAgain: () -> Void
    let browse: () -> Void
    let cancel: () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Spacing.l) {
                    Label("No card or camera found", systemImage: "cable.connector.slash")
                        .font(.headline)
                    Text(CardImportRouting.noneFoundMessage(camera: camera))
                        .font(.body)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(Spacing.screen)
            }
            // Both ways forward stay in view at every text size (also AX3 on a small iPhone): the text
            // scrolls, the two buttons stay pinned in the shared bar.
            .bottomActionBar(scrollsAtLargeText: false) { actions }
            .navigationTitle("Import from Card or USB")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                // Two bottom controls: a trailing Close instead of Cancel (status language).
                ToolbarItem(placement: .confirmationAction) {
                    CloseButton(action: cancel)
                }
            }
        }
        // At accessibility sizes the text alone fills the half-height detent: open full height.
        .presentationDetents(typeSize.isAccessibilitySize ? [.large] : [.medium, .large])
        // Opaque: the busy grid behind must not show through the text.
        .presentationBackground(Color(uiColor: .systemGroupedBackground))
    }

    @ViewBuilder
    private var actions: some View {
        Button("Look Again", action: lookAgain)
            .buttonStyle(.dsPrimary)
        Button("Browse Files\u{2026}", action: browse)
            .buttonStyle(.dsSecondary)
    }
}

/// First run: what the Import list says before and after cable browsing is turned on.
enum ImportFirstRunWording {
    /// Under "Find Cards and Cameras on a Cable": why iOS asks for Camera access.
    static let findFooter = "iOS then asks to allow Camera access: that is what lets this app read a card or camera you plug in. Nothing is recorded. After that, cards appear here by themselves."

    /// Under Connected. "By itself" only once browsing is on.
    static func connectedFooter(browsing: Bool) -> String {
        browsing ? "A card reader or a camera on a cable appears here by itself. Anything in the Files app works too."
                 : "Tap Find Cards and Cameras on a Cable first; after that a card reader or camera appears here by itself. Anything in the Files app works too."
    }

    /// The row at the end of Connected that holds the cameras that join over Wi-Fi (not connected now).
    static let wifiCamerasTitle = "Wi-Fi Cameras"

    /// Connected, with nothing connected.
    static let connectedEmpty = "Plug in a card, or open a Wi-Fi camera below."

    /// "Wi-Fi Cameras" starts open while nothing is connected.
    static func wifiCamerasOpenByDefault(connectedSources: Int, connectedCameras: Int) -> Bool {
        connectedSources == 0 && connectedCameras == 0
    }

    /// Camera access (which covers card reading) was refused.
    static let cardReadingOff = "Card reading is off. Allow it in Settings: Camera. Browse Files works without it."

    /// The card screen with nothing connected.
    static func emptyMessage(browsing: Bool) -> String {
        browsing ? "Plug in a USB-C card reader, or connect the camera with a cable and switch it on. It shows up here by itself."
                 : "Plug in a USB-C card reader, or connect the camera with a cable and switch it on. Then tap Find Cards and Cameras on a Cable in Import."
    }

    /// Names the real button (Browse Files), not one that does not exist.
    static let nothingShowsUp = "Nothing shows up? Tap Browse Files and pick the card, or its DCIM folder. If the camera asks, set its USB mode to storage, MTP or PTP."
}

/// Which of the card screen's status words an In Progress row repeats: the states of an unfinished
/// import (Needs You, Partly Done, Paused, Stopped, Couldn't…). Not Done, Nothing New or Running (a
/// running import has its own row).
enum ImportInProgressWording {
    static func usesCardStatus(_ status: StatusKind) -> Bool {
        switch status {
        case .needsYou, .partlyDone, .paused, .stopped, .couldnt: return true
        default: return false
        }
    }

    /// The word for an unfinished import whose card screen is not open: the same word that screen
    /// gives for the same stop (`ImportStatusWording`): Stopped when ended, Needs You when the card was
    /// pulled or storage, Photos or folder access ran out, Paused otherwise.
    static func status(stopReason: ImportStopReason?, mark: ImportSessionMarks.Mark?) -> (status: StatusKind, word: String) {
        if mark == .ended { return (.stopped, "Stopped") }
        if mark == .paused { return (.paused, "Paused") }
        switch stopReason {
        case .sourceDisconnected?, .storageFull?, .photosAccess?, .folderAccess?: return (.needsYou, "Needs You")
        case .userStopped?, .systemPaused?, .appEnded?, .interrupted?, nil: return (.paused, "Paused")
        }
    }

    static let removeTitle = "Remove From List\u{2026}"
    static let removeShortTitle = "Remove"
    static let removeQuestion = "Remove this unfinished import?"

    /// The id of the unfinished import a row may remove now: one of the unfinished imports, never the
    /// one that is running, and none while any import runs (the discard would be ignored).
    static func removable(rowID: String, unfinishedIDs: [String], runningID: String?, importing: Bool) -> String? {
        guard !importing, rowID != runningID, unfinishedIDs.contains(rowID) else { return nil }
        return rowID
    }
}
