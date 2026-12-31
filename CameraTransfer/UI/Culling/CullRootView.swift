import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// The Cull tab. It leads with what to do next ("Continue where you left off", the card that is
/// connected), then the other places to cull from; "Best of the Day" is the clearly labelled second
/// view. With a source open: the burst list beside the review on wide layouts, a push on narrow ones,
/// where the one-handed review is the default (the full review is one tap away, "Inspect").
struct CullRootView: View {
    var importer: ImporterModel? = nil
    var openSettings: (() -> Void)? = nil
    @State private var model: CullSessionModel
    @State private var columns: NavigationSplitViewVisibility = .all
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.dynamicTypeSize) private var typeSize
    /// On narrow widths: show the full review instead of the one-handed one.
    @AppStorage("cullInspectOnPhone") private var inspectOnPhone = false
    /// The automatic "continue where you left off" happens once per launch.
    @MainActor static var didAutoOpen = false

    /// The app (shell): quick actions in `pendingCullAction`, the root More menu.
    var app: AppModel? = nil
    /// "Best of Today" quick action.
    @State private var showBestOfToday = false
    /// The Cull tab's own session (not a sample or another flow's): its log is the one in Settings.
    private var ownsSession = false

    init(importer: ImporterModel? = nil, openSettings: (() -> Void)? = nil, session: CullSessionModel? = nil,
         app: AppModel? = nil) {
        self.importer = importer
        self.openSettings = openSettings
        self.app = app
        let created = session ?? CullSessionModel()
        // The Cull tab's own session remembers what it had open (a sample or another flow's session does not).
        ownsSession = session == nil
        if session == nil {
            created.lastSourceStore = .shared
            if !SampleMode.isActive { created.sessionIndex = .shared }
        }
        _model = State(initialValue: created)
    }

    var body: some View {
        NavigationSplitView(columnVisibility: $columns) {
            Group {
                if model.hasSession {
                    CullBurstListView(model: model)
                } else {
                    CullSourceChooserView(model: model, importer: importer, openSettings: openSettings, app: app)
                }
            }
            // Wider at the accessibility text sizes, so the list's words are not broken one per line.
            .navigationSplitViewColumnWidth(min: typeSize.isAccessibilitySize ? 360 : 300,
                                            ideal: typeSize.isAccessibilitySize ? 460 : 360,
                                            max: typeSize.isAccessibilitySize ? 560 : 440)
        } detail: {
            if model.hasSession, model.oneHandedCoverOpen {
                // One-Handed Review is open over everything: no second reviewer underneath it.
                Color.clear.cullWorkspace()
            } else if model.hasSession, let id = model.selectedBurstID {
                review(id)
            } else if model.hasSession {
                ContentUnavailableView("Pick a Burst", systemImage: "photo.stack",
                                       description: Text("Bursts appear in the list as soon as they are analyzed."))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .cullWorkspace()
            } else {
                ContentUnavailableView("Cull Bursts", systemImage: "rectangle.stack.badge.minus",
                                       description: Text("Choose a card, a folder, photos in Photos or the photos kept in this app."))
            }
        }
        .onAppear {
            if ownsSession { CullLogCenter.tabSession = model }
            // The open cull's photos are made ready offline first.
            if ownsSession, !SampleMode.isActive {
                OfflineReviewLive.cullModel = model
                OfflineReviewPreparer.shared.kick()
            }
            // The Cull tab opens on what was open last time (a card or folder when it is still there, the
            // photos kept in this app, an Apple Photos scope, and the burst that was open): decisions and
            // analysis are saved, so this is quick. Once per launch; Close returns to the list of sources.
            guard !CullRootView.didAutoOpen, !model.hasSession, !SampleMode.isActive else { return }
            CullRootView.didAutoOpen = true
            restoreLastSource(userAsked: false)
        }
        // With a source open, Cull is a workspace with its own bottom controls: the shell's slot row
        // (activity pill, Undo message) steps aside, and the reviews show the Undo message themselves.
        .shellImmersive(model.hasSession)
        .onAppear { perform(app?.pendingCullAction) }
        .onChange(of: app?.pendingCullAction) { _, action in perform(action) }
        .onAppear { openPendingDay() }
        .onChange(of: app?.pendingCullDay) { _, _ in openPendingDay() }
        .fullScreenCover(isPresented: $showBestOfToday) {
            BestPhotosView(onClose: { showBestOfToday = false })
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background {
                // The session itself stops its analysis and lets its images go (didEnterBackground).
                model.decisionStore.flushBeforeSuspending()
                CullAnalysisCache.shared.flush()
                model.noteSessionProgressNow()
                NightAnalysis.scheduleNext()
            } else if phase == .inactive {
                // Results are written as they come; this also covers the app switcher and a call.
                CullAnalysisCache.shared.flush()
            } else if phase == .active {
                model.resumeIfPaused()
            }
        }
        .onChange(of: model.selectedBurstID) { _, _ in model.rememberOpenBurst() }
        // Settings › Cull Settings changed the tuning: re-rank the open cull (CullSettingsPage.swift).
        .onReceive(NotificationCenter.default.publisher(for: .cullTuningChangedInSettings)) { _ in
            if model.hasSession { model.applyTuning() }
        }
    }

    /// Reopens what was open last time when it is reachable (see `CullRestore`). Never starts a source the
    /// person did not open before; reopening only reads.
    private func restoreLastSource(userAsked: Bool) {
        let last = CullLastSourceStore.shared.load()
        let folder = CullFolderBookmark.resolve().flatMap { CullFolderBookmark.isReachable($0) ? $0 : nil }
        let action = CullRestore.decide(last: last, folderReachable: folder != nil,
                                        photosCanRead: CullPhotosAccess.level.canRead, userAsked: userAsked)
        let burst = last?.openBurst.map { CullContentID(rawValue: $0) }
        let frame = last?.openFrame.map { CullContentID(rawValue: $0) }
        switch action {
        case .none:
            break
        case .openFolder:
            if let folder { model.start(FileCullSource(folder: folder), openBurst: burst, openFrame: frame) }
        case .openLibrary:
            model.start(FileCullSource(), openBurst: burst, openFrame: frame)
        case .openPhotos(let scope, let excludeFavorites):
            model.start(PhotosCullSource(scope: scope, excludeFavorites: excludeFavorites), openBurst: burst, openFrame: frame)
        }
    }

    /// Home Screen quick actions and App Shortcuts (shell): "Cull Latest" continues the open source at the
    /// next burst that needs review, or reopens the last card or folder; "Best of Today" opens Best Photos
    /// on today.
    private func perform(_ action: ShellQuickAction?) {
        guard let action, let app else { return }
        app.pendingCullAction = nil
        switch action {
        case .cullLatest:
            if model.hasSession {
                model.selectedBurstID = model.nextBurstNeedingReview(after: nil) ?? model.visibleBursts.first?.id
            } else {
                CullRootView.didAutoOpen = true
                restoreLastSource(userAsked: true)
            }
        case .bestOfToday:
            showBestOfToday = true
        case .continueReviewing:
            // The reminder was tapped: the list of culls, unless a cull is open (it is left as it is).
            CullRootView.didAutoOpen = true
            if !model.hasSession { CullContinueList.shared.showRequested = true }
        case .importCard, .history, .libraryAnalysis:
            break
        }
    }

    /// Trips asked for one capture day: Apple Photos' photos of that day open (the cull that was open is
    /// closed first, its marks saved, as when a row of Continue Reviewing is opened).
    private func openPendingDay() {
        guard let app, let day = app.pendingCullDay else { return }
        app.pendingCullDay = nil
        guard CullPhotosAccess.level.canRead else { return }
        CullRootView.didAutoOpen = true
        model.start(PhotosCullSource(scope: .day(day), excludeFavorites: false))
    }

    /// Narrow: one-handed review unless the person chose Inspect. Wide: the full review.
    @ViewBuilder
    private func review(_ id: CullContentID) -> some View {
        if sizeClass == .compact && !inspectOnPhone {
            CullQuickReviewView(model: model)
                // The review owns the bottom of the screen: Keep and Reject sit where the tab bar was.
                .toolbar(.hidden, for: .tabBar)
                .toolbar {
                    ToolbarItem(placement: .secondaryAction) {
                        Button {
                            inspectOnPhone = true
                        } label: {
                            Label("Inspect (Full Review)", systemImage: "rectangle.split.2x1")
                        }
                    }
                }
        } else {
            // The review is immersive on every size: no tab bar floating over the photo (Close returns).
            BurstReviewView(model: model, burstID: id)
                .toolbar(.hidden, for: .tabBar)
                .toolbar {
                    if sizeClass == .compact {
                        ToolbarItem(placement: .secondaryAction) {
                            Button {
                                inspectOnPhone = false
                            } label: {
                                Label("One-Handed Review", systemImage: "hand.point.up.left")
                            }
                        }
                    }
                }
        }
    }
}

// MARK: - Source chooser

/// What to cull: "Continue where you left off", the connected card, then every other source.
/// "Best of the Day" is the second view, chosen at the top.
struct CullSourceChooserView: View {
    let model: CullSessionModel
    var importer: ImporterModel? = nil
    var openSettings: (() -> Void)? = nil
    /// The app (shell), for the root More menu.
    var app: AppModel? = nil

    enum Page: String, CaseIterable, Identifiable {
        case bursts = "Bursts"
        // Raw values are stored (SceneStorage); the title is what shows.
        case best = "Best of the Day"
        var id: String { rawValue }
        var title: String { self == .best ? "Best Photos" : rawValue }
    }

    @SceneStorage("cullPage") private var page: Page = .bursts
    @State private var showFolderPicker = false
    @State private var rememberedFolder: URL?
    @State private var showTuning = false
    @State private var photosLevel = CullPhotosAccess.level
    @State private var limitedPicked: [String] = []
    @State private var photosMessage: String?
    @State private var showCullImport = false
    @State private var collections: CollectionsDestination?
    @State private var storyEntry: StoryEntryDestination?
    @State private var cullImportFolder: URL?
    /// Ranked Days and Cards (BestPhotosDaysAndCards.swift): the overnight days in two taps from Cull.
    @State private var showDaysAndCards = false
    /// Continue Reviewing: unfinished culls (CullContinueReviewing.swift).
    private let continueList = CullContinueList.shared
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var scenePhase

    /// The card or folder open in the Import tab, when it is a folder culling can read.
    private var importFolder: URL? {
        (importer?.currentSource as? FolderImportSource)?.root
    }

    var body: some View {
        List {
            Section {
                Picker("View", selection: $page) {
                    ForEach(Page.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets())
            }
            switch page {
            case .bursts:
                burstSources
            case .best:
                CollectionsEntrySection(destination: $collections)
                BestPhotosDaysAndCardsRow { showDaysAndCards = true }
                StoryEditEntrySection(destination: $storyEntry)
            }
            if let message = model.message {
                Section {
                    Text(message).font(.footnote)
                }
            }
        }
        // The last row and its footer scroll clear of the tab bar and the activity pill (as on Import).
        .contentMargins(.bottom, Spacing.xxl + Spacing.xl, for: .scrollContent)
        .navigationTitle("Cull")
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                if let app {
                    // The shell's root More menu: Cull's own items, then Settings, History, What's New, Help.
                    RootMoreMenu(app: app) {
                        Button { showTuning = true } label: { Label("Cull Settings\u{2026}", systemImage: "slider.horizontal.3") }
                    }
                } else {
                    Menu {
                        Button { showTuning = true } label: { Label("Cull Settings\u{2026}", systemImage: "slider.horizontal.3") }
                    } label: {
                        Label("More", systemImage: "ellipsis.circle")
                    }
                }
                if app == nil, let openSettings {
                    Button(action: openSettings) {
                        Label("Settings", systemImage: "gearshape")
                    }
                }
            }
        }
        .fileImporter(isPresented: $showFolderPicker, allowedContentTypes: [.folder]) { result in
            switch result {
            case .success(let url):
                CullFolderBookmark.remember(url)
                rememberedFolder = url
                model.start(FileCullSource(folder: url))
            case .failure(let error):
                model.appendLog("Folder picker failed: \(error.localizedDescription)")
                model.message = "Couldn't open that folder. Nothing was changed. Choose the card or folder again in Files."
            }
        }
        .sheet(isPresented: $showTuning) {
            CullTuningView(model: model)
        }
        .fullScreenCover(isPresented: $showCullImport) {
            CullImportEntryView(initialFolder: cullImportFolder, onClose: { showCullImport = false })
        }
        // Collections and Story Edit open from the list's root, not from their rows: the page picker above
        // swaps those rows out, and a cover attached to a row goes with it.
        .collectionsCovers($collections)
        .bestPhotosDaysAndCardsCover(isPresented: $showDaysAndCards)
        .storyCovers($storyEntry)
        .onAppear {
            rememberedFolder = CullFolderBookmark.resolve()
            photosLevel = CullPhotosAccess.level
            showContinueIfRequested()
        }
        .task { await continueList.reload() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                photosLevel = CullPhotosAccess.level
                Task { await continueList.reload() }
            }
        }
        .onChange(of: continueList.showRequested) { _, _ in showContinueIfRequested() }
    }

    // MARK: Bursts

    /// The overnight reminder was tapped: the Bursts page, where Continue Reviewing is.
    private func showContinueIfRequested() {
        guard continueList.showRequested else { return }
        continueList.showRequested = false
        page = .bursts
        Task { await continueList.reload() }
    }

    @ViewBuilder
    private var burstSources: some View {
        let rows = startRows
        CullContinueReviewingSection(list: continueList, model: model, rememberedName: rows.rememberedRow) {
            if let rememberedFolder { model.start(FileCullSource(folder: rememberedFolder)) }
        }
        Section {
            Button {
                cullImportFolder = importFolder
                showCullImport = true
            } label: {
                Label(rows.cardRowTitle, systemImage: rows.card == .chooseCard ? "square.and.arrow.down.on.square" : "sdcard")
                    .frame(minHeight: HitTarget.minimum)
            }
            .accessibilityHint(rows.cardRowHint)
            Button {
                showFolderPicker = true
            } label: {
                Label("Card or Folder\u{2026}", systemImage: "folder")
                    .frame(minHeight: HitTarget.minimum)
            }
            Button {
                model.start(FileCullSource())
            } label: {
                Label("Photos Kept in This App", systemImage: AppTab.onDevice.symbol)
                    .frame(minHeight: HitTarget.minimum)
            }
        } header: {
            Text("Cull From").sectionLabel()
        } footer: {
            Text("Nothing is rejected or deleted unless you decide. A RAW and its JPEG are one photo.")
        }
        photosSection
    }

    /// Which rows show (`CullStartRows`): the remembered card inside Continue Reviewing, one Cull Before Importing row.
    private var startRows: CullStartRows {
        CullStartRows.decide(rememberedFolderName: rememberedFolder?.lastPathComponent,
                             savedFolderTitles: continueList.records.filter { $0.kind == .folder }.map(\.title),
                             hasSavedCulls: !continueList.records.isEmpty, hasNotice: continueList.notice != nil,
                             importFolderName: importFolder?.lastPathComponent)
    }

    @ViewBuilder
    private var photosSection: some View {
        Section {
            switch photosLevel {
            case .full:
                NavigationLink {
                    CullPhotosBrowserView(model: model)
                } label: {
                    Label("Choose Photos to Cull\u{2026}", systemImage: "photo.on.rectangle.angled")
                }
            case .limited:
                Button {
                    Task {
                        let picked = await CullPhotosAccess.presentLimitedPicker()
                        if !picked.isEmpty { limitedPicked = picked }
                        photosMessage = picked.isEmpty ? "No new photos were picked." : "\(CountText.of(picked.count, "photo").capitalizedFirst) picked."
                    }
                } label: {
                    Label("Pick Photos to Cull\u{2026}", systemImage: "photo.badge.plus")
                }
                if !limitedPicked.isEmpty {
                    Button {
                        model.start(PhotosCullSource(scope: .assets(limitedPicked, title: "Picked photos"), excludeFavorites: false))
                    } label: {
                        Label("Cull the \(limitedPicked.count) Photos You Picked", systemImage: "play")
                    }
                }
                Button {
                    model.start(PhotosCullSource(scope: .allVisible, excludeFavorites: false))
                } label: {
                    Label("Cull All Photos This App Can See", systemImage: "photo.stack")
                }
            case .notDetermined, .denied:
                Text("To cull photos that are already in Photos, this app needs to see them: only the ones you pick, or all. It stays offline either way.")
                    .font(.footnote)
                if photosLevel == .notDetermined {
                    Button {
                        Task { photosLevel = await CullPhotosAccess.request() }
                    } label: {
                        Label("Allow Access to Photos\u{2026}", systemImage: "lock.open")
                    }
                    PhotoSafetyLink()
                } else {
                    Button {
                        if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                    } label: {
                        Label("Open iOS Settings", systemImage: "gear")
                    }
                }
            case .restricted:
                Text("Photos access is restricted on this device.").font(.footnote)
            }
            if let photosMessage {
                Text(photosMessage).font(.footnote).foregroundStyle(.secondary)
            }
        } header: {
            Text("In Photos").sectionLabel()
        } footer: {
            Text("Photos stored only in iCloud are judged from a smaller copy on this device.")
        }
    }
}

/// A visual row that leads the Cull screen: a source and the one thing to do with it.
struct CullLeadRow: View {
    let title: String
    let subtitle: String
    let symbol: String
    let action: String

    var body: some View {
        HStack(spacing: Spacing.m) {
            Image(systemName: symbol)
                .font(.title2)
                .foregroundStyle(.secondary)
                .frame(width: 36)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                Text(title).font(.headline)
                Text(subtitle).font(.footnote).foregroundStyle(.secondary)
            }
            Spacer(minLength: Spacing.s)
            Text(action)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Color.accentColor)
        }
        .frame(minHeight: 56)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }
}

/// The remembered card/folder (security-scoped bookmark).
enum CullFolderBookmark {
    static func remember(_ url: URL) {
        let accessing = url.startAccessingSecurityScopedResource()
        defer { if accessing { url.stopAccessingSecurityScopedResource() } }
        if let data = try? url.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil) {
            UserDefaults.standard.set(data, forKey: SettingsKey.cullFolderBookmark)
        }
    }

    /// Whether the folder is there now. Access is opened for the check: an unopened card can look absent.
    static func isReachable(_ url: URL) -> Bool {
        let accessing = url.startAccessingSecurityScopedResource()
        defer { if accessing { url.stopAccessingSecurityScopedResource() } }
        return FileManager.default.fileExists(atPath: url.path)
    }

    static func resolve() -> URL? {
        guard let data = UserDefaults.standard.data(forKey: SettingsKey.cullFolderBookmark) else { return nil }
        var stale = false
        guard let url = try? URL(resolvingBookmarkData: data, options: [], relativeTo: nil, bookmarkDataIsStale: &stale) else {
            return nil
        }
        if stale { remember(url) }
        return url
    }
}

// MARK: - Burst list

struct CullBurstListView: View {
    @Bindable var model: CullSessionModel
    @State private var showTuning = false
    @State private var showActions = false
    @State private var confirmClose = false
    @State private var quickReview = false
    @State private var showWeeklyPicks = false
    @State private var showShareResults = false
    @State private var showKeepExactly = false
    @State private var confirmStopAnalysis = false
    @State private var confirmReviewAll = false
    @State private var showFilterChoices = false
    @State private var clipBurst: GroupCompositeTarget?
    @State private var keepOnePlan: CullKeepOnePerBurst.Plan?
    /// Files waiting in the card's set-aside folder (Finish can move them back).
    @State private var setAsideCount = 0
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.isCompactHeight) private var compactHeight

    /// Phone on its side: Review and Finish in the top bar (`CompactHeightLayout.cullListActionsInTopBar`).
    private var actionsInTopBar: Bool { CompactHeightLayout.cullListActionsInTopBar(compactHeight: compactHeight) }

    private struct MoreKey: Equatable {
        let canReview: Bool
        let canStop: Bool
        /// Finish is in the menu (largest text sizes, where the bar pins Review alone).
        let finishInMenu: Bool
        let finishEnabled: Bool
    }

    /// Finish stays in the bottom bar beside Review, except from AX3, where only Review is pinned.
    private var finishInBar: Bool {
        BottomActionPairLayout.pinsSecondary(sizeIndex: typeSize.layoutIndex)
    }

    private var burstListTitle: some View {
        Text(model.effectiveFilter == .all ? "Bursts" : model.filterTitle).sectionLabel()
    }

    /// With the "Reviewed earlier" filter on: every one of them again, after a confirmation.
    private var reviewAllButton: some View {
        Button("Review All Again") { confirmReviewAll = true }
            .font(.subheadline.weight(.semibold))
            .textCase(nil)
            .frame(minHeight: 44)
    }

    /// A plain button; the choices come from a dialog on the list's root. This sits in a list header that is
    /// rebuilt on every analysis update, and a menu there closes again a moment after it opens.
    private var burstFilterMenu: some View {
        Button {
            showFilterChoices = true
        } label: {
            Label("Show", systemImage: model.effectiveFilter == .all ? "line.3.horizontal.decrease.circle" : "line.3.horizontal.decrease.circle.fill")
                .labelStyle(.iconOnly)
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .accessibilityLabel("Show: \(model.filterTitle)")
    }

    var body: some View {
        let _ = SampleTicker.watch()
        List(selection: $model.selectedBurstID) {
            if model.phase == .choosingCameras {
                Section {
                    CullCameraChooserCard(model: model)
                }
            }
            Section {
                CullProgressHeader(model: model)
                if model.cameraCounts.count > 1 && model.phase != .choosingCameras {
                    CullCameraChips(model: model)
                }
            }
            Section {
                if let sections = model.speciesSections {
                    // "Group by species": a small header over each species' bursts.
                    ForEach(Array(sections.enumerated()), id: \.offset) { _, section in
                        Text(section.title)
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .accessibilityAddTraits(.isHeader)
                            .selectionDisabled()
                        ForEach(section.bursts) { burst in burstRow(burst) }
                    }
                } else {
                    ForEach(model.filteredBursts) { burst in burstRow(burst) }
                }
            } header: {
                // The title, then (Reviewed earlier filter on) Review All Again, then the filter menu: on one
                // line when they fit, else the title and the menu above the action.
                let showsReviewAll = model.effectiveFilter == .reviewedEarlier && !model.reviewedEarlierBursts.isEmpty
                ViewThatFits(in: .horizontal) {
                    HStack {
                        burstListTitle.lineLimit(1).fixedSize()
                        Spacer(minLength: Spacing.s)
                        if showsReviewAll { reviewAllButton.fixedSize() }
                        burstFilterMenu
                    }
                    VStack(alignment: .leading, spacing: 0) {
                        HStack {
                            burstListTitle.fixedSize(horizontal: false, vertical: true)
                            Spacer(minLength: Spacing.s)
                            burstFilterMenu
                        }
                        if showsReviewAll { reviewAllButton }
                    }
                }
            } footer: {
                if !model.showSingles {
                    VStack(alignment: .leading, spacing: Spacing.xs) {
                        Text(CullScreenWording.singlesFooter(count: model.hiddenSinglesCount))
                        if model.hiddenSinglesCount > 0 {
                            Button(CullScreenWording.showSinglesButton(count: model.hiddenSinglesCount)) {
                                model.showSinglesForThisSource()
                            }
                            .buttonStyle(.borderless)
                            .frame(minHeight: 44)
                        }
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        // Phone on its side: no bottom bar under the list (Review and Finish are in the top bar), so the last
        // rows scroll clear of the floating tab bar by themselves, as on the Cull root.
        .contentMargins(.bottom, CGFloat(CompactHeightLayout.cullListBottomMargin(actionsInTopBar: actionsInTopBar)),
                        for: .scrollContent)
        // The burst list is part of the dark, neutral Cull workspace, like the review beside it.
        .scrollContentBackground(.hidden)
        .cullWorkspace()
        .navigationTitle(model.sourceTitle)
        // Inline: the bar's dark colour scheme does not reach a large title.
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button("Close") { confirmClose = true }
            }
            ToolbarItemGroup(placement: .topBarTrailing) {
                if actionsInTopBar { topBarActions }
                // Rebuilt only when what it offers changes, not for every analysis update.
                StableMenu(key: MoreKey(canReview: !model.visibleBursts.isEmpty,
                                        canStop: model.isRunning || model.pausedByYou,
                                        finishInMenu: !finishInBar,
                                        finishEnabled: finishState != .disabled)) {
                    if !finishInBar {
                        Button {
                            presentAfterMenu { showActions = true }
                        } label: {
                            Label(CullFinishWording.buttonTitle, systemImage: "checkmark.circle")
                        }
                        .disabled(finishState == .disabled)
                    }
                    Button {
                        presentAfterMenu { quickReview = true }
                    } label: {
                        Label("One-Handed Review", systemImage: "hand.point.up.left")
                    }
                    .disabled(model.visibleBursts.isEmpty)
                    CullKeepOnePerBurstButton(model: model, plan: $keepOnePlan)
                    if model.isRunning || model.pausedByYou {
                        Button(role: .destructive) {
                            presentAfterMenu { confirmStopAnalysis = true }
                        } label: {
                            Label("Stop Analysis\u{2026}", systemImage: "stop.circle")
                        }
                    }
                    Button {
                        presentAfterMenu { showKeepExactly = true }
                    } label: {
                        Label(CullKeepExactlyWording.menuTitle, systemImage: "number.circle")
                    }
                    .disabled(model.visibleBursts.isEmpty)
                    Button {
                        presentAfterMenu { showWeeklyPicks = true }
                    } label: {
                        Label("Family Picks\u{2026}", systemImage: "person.2")
                    }
                    Button {
                        presentAfterMenu { showShareResults = true }
                    } label: {
                        Label(ResultsSyncWording.menuTitle, systemImage: "arrow.triangle.2.circlepath")
                    }
                    Button {
                        presentAfterMenu { showTuning = true }
                    } label: {
                        Label("Cull Settings\u{2026}", systemImage: "slider.horizontal.3")
                    }
                } label: {
                    Label("More", systemImage: "ellipsis.circle")
                }
                .equatable()
            }
        }
        // Review and Finish at the bottom, in thumb reach, on iPhone and in the iPad's list column alike (the
        // column's title bar has no room for Finish beside Close, the title and More).
        .safeAreaInset(edge: .bottom, spacing: 0) {
            // Part of the dark Cull workspace, like the list above it (a light bar under the dark list was a slab).
            if !actionsInTopBar {
                BottomActionBar { actionPair }
                    .environment(\.colorScheme, .dark)
            }
        }
        .cullKeepOnePerBurstConfirmation(model: model, plan: $keepOnePlan)
        .sheet(isPresented: $showWeeklyPicks) {
            CullWeeklyPicksView(model: model)
        }
        .sheet(isPresented: $showShareResults) {
            ResultsSyncSheet { showShareResults = false }
        }
        .sheet(isPresented: $showKeepExactly) {
            CullKeepExactlyView(model: model)
        }
        .sheet(item: $clipBurst) { target in
            BurstVideoSheet(model: model, burstID: target.id)
        }
        .task {
            // Screenshot mode only: the chooser open once Group by species is offered.
            guard SampleMode.screen == .cullSpeciesChooser else { return }
            for _ in 0..<480 where !model.speciesOrderOffered {
                try? await Task.sleep(nanoseconds: 250_000_000)
            }
            try? await Task.sleep(nanoseconds: 500_000_000)
            showFilterChoices = true
        }
        .confirmationDialog("Show", isPresented: $showFilterChoices, titleVisibility: .visible) {
            ForEach(model.availableFilters) { filter in
                let current = filter == model.effectiveFilter && (filter != .wildlifeAndPlants || model.wildlifeNarrow == nil)
                Button(current ? "\(filter.rawValue) \u{2713}" : filter.rawValue) {
                    model.filter = filter
                    model.wildlifeNarrow = nil
                }
            }
            // Species on: the wildlife filter narrowed to one kind or one species seen in this cull.
            if model.availableFilters.contains(.wildlifeAndPlants) {
                ForEach(model.wildlifeNarrowChoices, id: \.choice) { entry in
                    let current = model.effectiveFilter == .wildlifeAndPlants && model.wildlifeNarrow == entry.choice
                    let title = "\(entry.choice.title) (\(entry.count))"
                    Button(current ? "\(title) \u{2713}" : title) {
                        model.filter = .wildlifeAndPlants
                        model.wildlifeNarrow = entry.choice
                    }
                }
            }
            // Species in use and two or more names: the list (whatever it shows) grouped by species. Picking it
            // again turns it off.
            if model.speciesOrderOffered {
                let title = CullSpeciesOrder.choiceTitle
                Button(model.groupsBySpecies ? "\(title) \u{2713}" : title) {
                    model.groupBySpecies.toggle()
                }
            }
            Button("Cancel", role: .cancel) {}
        }
        .confirmationDialog("Review \(CountText.of(model.reviewedEarlierBursts.count, "burst")) again?",
                            isPresented: $confirmReviewAll, titleVisibility: .visible) {
            Button("Review All Again") { model.reopenAllReviewedEarlier() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("They are offered for review like new bursts. Your earlier Keep and Reject marks stay.")
        }
        .confirmationDialog("Stop the analysis?", isPresented: $confirmStopAnalysis, titleVisibility: .visible) {
            Button("Stop Analysis", role: .destructive) { model.cancelAnalysis() }
            Button("Keep Analyzing", role: .cancel) {}
        } message: {
            Text("Results so far are kept. Suggestions for the rest appear only after you open this source again.")
        }
        .confirmationDialog("Close \(model.sourceTitle)?", isPresented: $confirmClose, titleVisibility: .visible) {
            Button("Close") { model.closeByUser() }
        } message: {
            Text("Your Keep and Reject marks are saved. Open it again to continue where you left off.")
        }
        .sheet(isPresented: $showTuning) {
            CullTuningView(model: model)
        }
        .sheet(isPresented: $showActions, onDismiss: refreshSetAside) {
            CullActionsView(model: model)
        }
        .task(id: "\(model.sourceTitle)|\(model.items.isEmpty)") { refreshSetAside() }
        .fullScreenCover(isPresented: $quickReview) {
            NavigationStack {
                CullQuickReviewView(model: model, onClose: { quickReview = false })
            }
        }
        .onChange(of: quickReview) { _, open in model.oneHandedCoverOpen = open }
    }

    /// Review is the bar's one main action (filled, wider); Finish… is the second (tinted, narrower), greyed
    /// out until there is something to finish. Sizes and stacking: `BottomActionPairLayout`, placed by
    /// `CullBottomActionPair` in the width the bar offers.
    private var actionPair: some View {
        CullBottomActionPair(primary: reviewAction, secondary: finishAction)
    }

    private var reviewAction: BottomPairAction {
        BottomPairAction(title: "Review", symbol: "play.fill", isEnabled: !model.visibleBursts.isEmpty,
                         accessibilityHint: "Opens the next burst that needs review.") {
            if let next = model.nextBurstNeedingReview(after: nil) ?? model.visibleBursts.first?.id {
                model.selectedBurstID = next
            }
        }
    }

    private var finishAction: BottomPairAction {
        let state = finishState
        return BottomPairAction(title: CullFinishWording.buttonTitle, isEnabled: state != .disabled,
                                accessibilityHint: CullFinishWording.accessibilityHint(state)) {
            showActions = true
        }
    }

    /// The same two actions in the top bar on a phone on its side, where the bottom bar and the tab bar together
    /// left the list of bursts about a third of the short screen.
    @ViewBuilder
    private var topBarActions: some View {
        let review = reviewAction
        let finish = finishAction
        Button(action: review.action) {
            // Words and symbol (a toolbar shows a Label as its symbol only), in the bar's own style: a filled
            // style drew an empty white capsule there.
            HStack(spacing: Spacing.xs) {
                Image(systemName: "play.fill").accessibilityHidden(true)
                Text(review.title)
            }
            .font(.headline)
        }
        .disabled(!review.isEnabled)
        .accessibilityHint(review.accessibilityHint ?? "")
        if finishInBar {
            Button(finish.title, action: finish.action)
                .disabled(!finish.isEnabled)
                .accessibilityHint(finish.accessibilityHint ?? "")
        }
    }

    /// Finish's state: greyed out until something is marked, prominent once there are marks to apply.
    private var finishState: CullFinishWording.ButtonState {
        let totals = model.totals
        return CullFinishWording.buttonState(kept: totals.keep, rejected: totals.reject,
                                             setAside: setAsideCount, pendingFavorites: model.pendingFavorites.count)
    }

    /// Files set aside on the card earlier: Finish stays usable so they can be moved back.
    private func refreshSetAside() {
        setAsideCount = (model.source as? FileCullSource)?.rejectedFileCount() ?? 0
    }

    /// One burst in the list, with its swipe actions and long-press menu.
    @ViewBuilder
    private func burstRow(_ burst: CullBurstState) -> some View {
        CullBurstRow(model: model, burst: burst)
            .swipeActions(edge: .leading, allowsFullSwipe: false) {
                if model.isReviewedEarlier(burst) {
                    Button {
                        model.reopen(burst)
                    } label: {
                        Label("Review Again", systemImage: "arrow.counterclockwise")
                    }
                    .tint(Color.dsFill)
                }
            }
            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                if model.canRejectWholeBurst(burst) {
                    Button {
                        rejectWholeBurst(burst)
                    } label: {
                        Label("Reject Burst", systemImage: "xmark.square")
                    }
                    .tint(.red)
                }
            }
            .cullQuickLook(model: model, id: burst.bestID) {
                if burst.count > 1 {
                    Button(role: .destructive) {
                        rejectWholeBurst(burst)
                    } label: {
                        Label("Reject Whole Burst (\(model.wholeBurstRejectCount(burst)) Photos)", systemImage: "xmark.square")
                    }
                    .disabled(!model.canRejectWholeBurst(burst))
                }
                if model.isReviewedEarlier(burst) {
                    Button {
                        model.reopen(burst)
                    } label: {
                        Label("Review Again", systemImage: "arrow.counterclockwise")
                    }
                }
                // Hidden when a keep button of the burst does exactly the same (`CullKeepChoices.acceptIsRedundant`).
                if model.showsAcceptSuggestions(burst) {
                Button {
                    listAction("Suggestions accepted for this burst", burst: burst, haptic: CullHaptics.burstDone) {
                        model.acceptSuggestions(burst)
                    }
                } label: {
                    // What it does, with live counts: "Accept: Keep 2, Reject 14".
                    Label(model.acceptSuggestionsTitle(burst), systemImage: "wand.and.stars")
                }
                .disabled(!burst.isReady || !model.hasSuggestionsToAccept(burst))
                }
                if burst.count > 1 {
                    Button {
                        clipBurst = GroupCompositeTarget(id: burst.id)
                    } label: {
                        Label("Burst to Video\u{2026}", systemImage: "film.stack")
                    }
                }
            }
    }

    private func rejectWholeBurst(_ burst: CullBurstState) {
        listAction("Rejected the burst (\(model.wholeBurstRejectCount(burst)) photos)", burst: burst, haptic: { CullHaptics.decided(.reject) }) {
            model.rejectWholeBurst(burst)
        }
    }

    /// A whole-burst action from the list, as in the review screens: a haptic and the shell's Undo message (read
    /// aloud by VoiceOver), only when something changed (the Undo would otherwise undo an earlier change).
    private func listAction(_ message: String, burst: CullBurstState, haptic: () -> Void, _ change: () -> Void) {
        let before = burst.frameIDs.map { model.decision($0) }
        change()
        guard burst.frameIDs.map({ model.decision($0) }) != before else { return }
        haptic()
        model.postUndo(message)
    }
}

struct CullProgressHeader: View {
    let model: CullSessionModel
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            switch model.phase {
            case .loading:
                HStack(spacing: 8) {
                    ProgressView()
                    Text("Reading \(model.sourceTitle)\u{2026} \(CullProgressWording.readCount(model.loadedCount, of: model.loadedTotal)) files")
                }
                .font(.subheadline)
            case .choosingCameras:
                Text("\(CountText.of(model.items.count, "photo").capitalizedFirst) found. Choose the cameras to cull.").font(.subheadline)
            case .analysing:
                if model.speciesTotal > 0 {
                    ProgressView(value: Double(model.speciesDone), total: Double(max(1, model.speciesTotal)))
                } else if model.checkingSavedAnalysis {
                    ProgressView()
                } else {
                    ProgressView(value: Double(model.progressDone), total: Double(max(1, model.progressTotal)))
                }
                // Side by side; at the accessibility sizes Pause goes under the lines, so neither is broken
                // one word per line ("Paus/e").
                let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: Spacing.s))
                                                          : AnyLayout(HStackLayout())
                layout {
                    VStack(alignment: .leading, spacing: 2) {
                        if model.speciesTotal > 0 {
                            Text(CullScreenWording.identifying(done: model.speciesDone, total: model.speciesTotal))
                                .monospaced()
                            Text("The bursts are listed below; the names are added as they are found.")
                        } else {
                            Text(CullProgressWording.headline(checkingSaved: model.checkingSavedAnalysis,
                                                              done: model.progressDone, total: model.progressTotal))
                                .monospaced()
                            if !model.checkingSavedAnalysis,
                               let saved = CullProgressWording.savedLine(saved: model.savedAnalysedCount, total: model.progressTotal) {
                                Text(saved).monospaced()
                            }
                            if !model.checkingSavedAnalysis,
                               let singles = CullProgressWording.singlesLine(analyzed: model.progressTotal, allPhotos: model.scopedItems.count) {
                                Text(singles).font(.footnote)
                            }
                            if !model.checkingSavedAnalysis { TimeEstimateText(estimate: model.analysisEstimate, emphasized: true) }
                        }
                    }
                    // The lines in the label colour: secondary grey on the card is under 4.5:1 in light mode.
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
                    if !typeSize.isAccessibilitySize { Spacer(minLength: Spacing.s) }
                    // Pause is direct; Stop Analysis is in More and asks first (status rules). In the accent colour,
                    // on its own (not under the lines' style), so it reads as a button.
                    Button {
                        model.pauseAnalysis()
                    } label: {
                        // Not a Label: in a list row a Label's title can be dropped, leaving a bare symbol.
                        HStack(spacing: Spacing.xs) {
                            Image(systemName: "pause.fill").accessibilityHidden(true)
                            Text("Pause")
                        }
                            .font(.subheadline.weight(.semibold))
                            .lineLimit(1)
                            .fixedSize()
                    }
                    .buttonStyle(.bordered)
                    .buttonBorderShape(.roundedRectangle(radius: Radius.button))
                    .tint(.accentColor)
                    .frame(minHeight: HitTarget.minimum)
                }
                .font(.footnote)
            case .finished, .idle:
                if model.pausedByYou {
                    HStack {
                        Label("Paused \u{00B7} \(max(0, model.progressTotal - model.progressDone).formatted()) left to analyze", systemImage: StatusKind.paused.symbol)
                            .monospaced()
                        Spacer()
                        Button("Resume Analysis") { model.resumeAnalysis() }
                            .buttonStyle(.borderless)
                            .frame(minHeight: 44)
                    }
                    .font(.footnote)
                }
                let needs = model.visibleBursts.filter { model.needsReview($0) }.count
                let notReady = model.visibleBursts.filter { model.isNotReadyForReview($0) }.count
                let all = model.visibleBursts.count
                Text(CullScreenWording.reviewHeadline(toReview: needs, notReady: notReady, total: all))
                    .font(.headline)
                if model.analysisIsIncomplete {
                    // Paused by iOS (background time ended) is not stopped: it goes on by itself.
                    Text(model.pausedInBackground
                         ? CullScreenWording.paused(done: model.progressDone, total: model.progressTotal)
                         : CullScreenWording.stopped(done: model.progressDone, total: model.progressTotal))
                        .font(.footnote)
                        .foregroundStyle(model.pausedInBackground ? Color.secondary : Color.orange)
                    Button(CullScreenWording.continueAnalysis) { model.continueAnalysis() }
                        .font(.footnote)
                        .buttonStyle(.borderless)
                        .frame(minHeight: 44)
                }
                if all > 0 {
                    let reviewed = CullScreenWording.reviewedCount(toReview: needs, notReady: notReady, total: all)
                    ProgressView(value: Double(reviewed), total: Double(all))
                        .accessibilityLabel("Bursts reviewed")
                        .accessibilityValue("\(reviewed) of \(all)")
                        .padding(.vertical, Spacing.xxs)
                }
                let totals = model.totals
                Text("\(totals.keep) kept \u{00B7} \(totals.reject) rejected \u{00B7} \(totals.undecided) not reviewed")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .monospaced()
                if model.source is PhotosCullSource, let id = model.sessionIdentity()?.id,
                   let status = OfflineReviewPreparer.shared.statuses[id] {
                    OfflineReviewStatusLine(status: status)
                }
                if !model.failures.isEmpty {
                    Text(model.failures.count == 1 ? "1 photo could not be analyzed." : "\(model.failures.count.formatted()) photos could not be analyzed.")
                        .font(.footnote)
                        .foregroundStyle(.orange)
                    Button(model.failures.count == 1 ? "Try 1 Photo Again" : "Try \(model.failures.count.formatted()) Photos Again") {
                        model.retryFailures()
                    }
                    .font(.footnote)
                    .buttonStyle(.borderless)
                    .frame(minHeight: 44)
                }
            }
            if let updating = model.updatingLine {
                // Photos shown with their earlier analysis (an app update changed it) while they are analysed again.
                Text(updating).font(.footnote).foregroundStyle(.secondary).monospaced()
            }
            if model.phase != .loading, model.phase != .choosingCameras {
                // What the list leaves out is said here, with a way to bring it back.
                if model.photosHiddenByCameras > 0,
                   let note = CullScreenWording.cameraNote(shown: model.scopedItems.count, total: model.items.count,
                                                           cameras: model.cameraSelection.label(available: model.cameraCounts.map(\.name))) {
                    Text(note).font(.footnote).foregroundStyle(.secondary)
                    Button(CullScreenWording.showAllCameras) { model.showAllCameras() }
                        .font(.footnote)
                        .buttonStyle(.borderless)
                        .frame(minHeight: 44)
                }
                if model.burstsHiddenByFilter > 0,
                   let note = CullScreenWording.filterNote(shown: model.filteredBursts.count, of: model.visibleBursts.count,
                                                           filter: model.filterTitle) {
                    Text(note).font(.footnote).foregroundStyle(.secondary)
                    Button(CullScreenWording.showAllBursts) { model.showAllBursts() }
                        .font(.footnote)
                        .buttonStyle(.borderless)
                        .frame(minHeight: 44)
                }
            }
            if let message = model.message {
                Text(message).font(.footnote).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 2)
    }
}

struct CullBurstRow: View {
    let model: CullSessionModel
    let burst: CullBurstState
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let counts = model.counts(burst)
        VStack(alignment: .leading, spacing: Spacing.xxs) {
        // Thumbnails beside the lines; at the accessibility sizes above them, so the lines get the row's
        // whole width instead of breaking one word per line ("6:26:40 A/M").
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: Spacing.s))
                                                  : AnyLayout(HStackLayout(spacing: Spacing.m))
        layout {
            HStack(spacing: 3) {
                ForEach(Array(thumbIDs.enumerated()), id: \.offset) { _, id in
                    CullThumbnail(model: model, id: id, size: 56, showsFormat: false)
                        .overlay(CullDecisionBorder(decision: model.decision(id), lineWidth: 2))
                        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                }
            }
            VStack(alignment: .leading, spacing: 2) {
                // A time is never broken across lines: it shrinks a little first.
                Text(timeText)
                    .font(.subheadline.monospaced().weight(.semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                Text(burst.label)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if let species = model.speciesLine(for: burst) {
                    Text(species)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .accessibilityIdentifier("cull.species")
                }
                if let rare = model.rareSightingNote(for: burst) {
                    Label(rare, systemImage: "star")
                        .font(.caption)
                        .foregroundStyle(.orange)
                        .accessibilityIdentifier("cull.rareSpecies")
                }
                if let stack = burst.stack {
                    Label(CaptureGroupWording.listLabel(stack),
                          systemImage: stack.isExposureBracket ? "plusminus.circle" : "square.stack.3d.down.right")
                        .font(.caption)
                        .foregroundStyle(.purple)
                }
                statusLine(counts: counts)
                if burst.isReady, let caption = model.caption(for: burst.bestID) {
                    Text(caption)
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                }
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("cull.burstRow")
            // A visible way to open a burst decided on earlier (the swipe and the context menu stay).
            // Its decisions stay; it is only offered for review again.
            if model.isReviewedEarlier(burst) {
                Button {
                    model.reopen(burst)
                } label: {
                    HStack(alignment: .firstTextBaseline, spacing: Spacing.xs) {
                        Image(systemName: "arrow.counterclockwise").accessibilityHidden(true)
                        Text("Review Again")
                    }
                    .font(.subheadline.weight(.semibold))
                    .frame(minHeight: HitTarget.minimum, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .accessibilityHint("Offers this burst for review again. Your earlier decisions stay.")
            }
        }
        .padding(.vertical, Spacing.xs)
        .opacity(burst.count > 1 && model.isFullyRejected(burst) ? 0.6 : 1)
    }

    private var thumbIDs: [CullContentID] {
        burst.thumbnailIDs
    }

    private var timeText: String {
        guard let date = model.item(burst.id)?.captureDate else { return model.item(burst.id)?.name ?? "" }
        return date.formatted(date: .omitted, time: .standard)
    }

    @ViewBuilder
    private func statusLine(counts: (kept: Int, rejected: Int)) -> some View {
        if burst.count > 1 && model.isFullyRejected(burst) {
            status("Whole burst rejected", symbol: "xmark.circle.fill", tint: .dsDanger)
        } else if model.isReviewedEarlier(burst) {
            // Decided on in an earlier session: not new, not to review (open it to review again).
            status(CullReviewedEarlier.statusLine(kept: counts.kept, rejected: counts.rejected),
                   symbol: "clock.arrow.circlepath", tint: .secondary)
        } else if !burst.isReady {
            // The header above the list says what the analysis is doing; the row only says it is not ready.
            status("Not ready yet", symbol: "hourglass", tint: .secondary)
        } else if model.couldNotBeAnalyzed(burst) {
            // Every unmarked frame failed (unreadable files): not reviewed, and nothing to suggest.
            status("Could not be analyzed \u{00B7} review by eye", symbol: "exclamationmark.triangle", tint: .secondary)
        } else if model.needsReview(burst) {
            status("Needs review" + (counts.kept + counts.rejected > 0 ? " \u{00B7} \(counts.kept) kept \u{00B7} \(counts.rejected) rejected" : ""),
                   symbol: "circle.dashed", tint: .dsWarning)
        } else {
            status("Reviewed \u{00B7} \(counts.kept) kept \u{00B7} \(counts.rejected) rejected", symbol: "checkmark.circle.fill", tint: .dsSuccess)
        }
    }

    /// A status in words with a tinted symbol: the colour is on the symbol only, so a long list stays calm.
    private func status(_ text: String, symbol: String, tint: Color) -> some View {
        // Not a Label: in a list row a Label puts its icon in the row's icon column, off the text's line.
        // On the first line's baseline: centred, the symbol sank below the text once it wrapped (large sizes).
        HStack(alignment: .firstTextBaseline, spacing: Spacing.xs) {
            Image(systemName: symbol).foregroundStyle(tint).accessibilityHidden(true)
            Text(text).foregroundStyle(.secondary)
        }
        .font(.caption)
        .lineLimit(typeSize.isAccessibilitySize ? 3 : 1)
    }
}
