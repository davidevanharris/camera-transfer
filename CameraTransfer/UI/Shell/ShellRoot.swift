import SwiftUI

/// Everything the app shell adds at the root: activity reporting, the welcome, "What's new", the
/// keyboard shortcuts sheet, quick actions and App Shortcuts, and the appearance setting.
struct ShellRootModifier: ViewModifier {
    @Bindable var app: AppModel
    @State private var launched = false
    private let router = ShellRouter.shared
    private let intents = FeatureIntentRouter.shared

    func body(content: Content) -> some View {
        content
            .activityBridge(app: app)
            .watchLink(app: app)
            .focusedSceneValue(\.shellApp, app)
            .preferredColorScheme(InstrumentTheme.colorScheme)
            .importReviewRoute(app: app)
            .sheet(isPresented: $app.showShortcuts) { KeyboardShortcutsSheet() }
            // The tab in front, for the "?" sheet (screens over it say which they are themselves).
            .onChange(of: app.selectedTab, initial: true) { _, tab in
                ShortcutCenter.shared.base = ShortcutTabs.contexts(for: tab)
            }
            .sheet(isPresented: $app.showHistory) {
                NavigationStack {
                    HistoryTimelineView(openImport: {
                        app.showHistory = false
                        app.selectedTab = .importer
                    })
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) { CloseButton { app.showHistory = false } }
                    }
                }
            }
            .sheet(item: $app.whatsNew) { entry in
                WhatsNewSheet(entry: entry) {
                    app.whatsNew = nil
                    Task { @MainActor in
                        try? await Task.sleep(nanoseconds: 450_000_000)
                        app.settingsPath = [.supportedCameras]
                        app.showSettings = true
                    }
                }
            }
            .fullScreenCover(isPresented: $app.showWelcome) {
                WelcomeView {
                    WelcomeGate.markSeen()
                    app.showWelcome = false
                }
            }
            .onChange(of: router.pending, initial: true) { _, action in
                guard let action else { return }
                router.pending = nil
                app.perform(action)
            }
            .onChange(of: intents.requestCount, initial: true) { _, _ in
                switch intents.consume() {
                case .startImport?: app.perform(.importCard)
                case .openCulling?: app.selectedTab = .cull
                case nil: break
                }
            }
            .task {
                guard !launched else { return }
                launched = true
                guard !SampleMode.isActive else { return }
                ShellRouter.installQuickActions()
                let isNew = WelcomeGate.shouldShow()
                app.showWelcome = isNew
                let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0"
                app.whatsNew = WhatsNew.entryToShow(entries: WhatsNew.bundled(), build: WhatsNew.currentBuild(),
                                                    version: version, isNewInstall: isNew)
            }
    }
}

/// What the slot above the tab bar shows (design rules 9 and 10). Pure, so it is unit-tested
/// (`UIFixesLayoutTests`): an immersive workspace (a screen that hides the tab bar, such as the
/// Cull review, or a tab whose open workspace owns the bottom edge) never gets the slot, so the pill can
/// never sit on Keep / Reject, Review / Finish or Next Burst.
enum ShellAccessoryMode: Equatable {
    /// Nothing: no inset, no pill, no ring.
    case hidden
    /// The activity pill.
    case pill
    /// The Undo message alone.
    case undo
    /// The Undo message with activity shrunk to a ring at its end.
    case undoWithRing
    /// Activity shrunk to a ring at the row's end: the screen has its own main button at the bottom.
    case ring
}

enum ShellAccessoryPolicy {
    /// Priority (STATUS-LANGUAGE "Bottom stack"): the Undo message, then the screen's own main button,
    /// then the activity pill. When the screen has a main button (`shellHasMainButton()`), the pill
    /// never takes a full row there: activity shrinks to a ring.
    /// Phone landscape (`compactHeight`): the pill would be a second floating bar over the tab bar on a 400-point
    /// screen, so activity is the ring, floating at the bottom corner instead of taking a row.
    static func mode(immersive: Bool, hasUndo: Bool, hasActivity: Bool, screenHasMainButton: Bool = false,
                     compactHeight: Bool = false) -> ShellAccessoryMode {
        if immersive { return .hidden }
        if hasUndo { return hasActivity ? .undoWithRing : .undo }
        guard hasActivity else { return .hidden }
        // A screen with its own main button keeps the bottom edge: on the owner's iPhone the slot's row was
        // drawn over Import's Done button (the screen's own inset did not stack with the slot's; `ShellStackInset`
        // now makes them stack, and the pill still steps aside so the screen's button stays the one action). Activity
        // stays on Home, the Lock Screen and its own screen. In phone landscape only the ring in the side
        // margin shows (`ShellBottomAccessory`).
        if screenHasMainButton { return compactHeight ? .ring : .hidden }
        return compactHeight ? .ring : .pill
    }

    /// In phone landscape the slot floats over the content's bottom corner instead of insetting it by a row.
    static func floats(compactHeight: Bool) -> Bool { compactHeight }

    /// The slot never repeats work that the tab on show already shows itself (Cull's own "159 of 1,940
    /// analyzed" line): such work leaves the slot on its own tab.
    @MainActor
    static func showsInSlot(_ place: ActivityPlace, onTab tab: AppTab) -> Bool {
        AppModel.tab(for: place) != tab
    }

    /// Whether the open screens of `tab` form an immersive workspace that the tab itself knows about.
    /// On iPhone / On iPad while selecting: the selection bar replaces the tab bar. (Cull declares itself
    /// with `shellImmersive()` while a source is open: the burst list and review own the bottom edge.)
    static func isImmersive(tab: AppTab, librarySelecting: Bool) -> Bool {
        tab == .onDevice && librarySelecting
    }
}

/// The slot above the tab bar (design spec v2, "bottom stack"): at most one row. Undo message first;
/// otherwise the activity pill. When Undo takes the row and something runs, activity shrinks to a ring
/// at the row's end. The pill leaves out work whose own screen is the tab on show, and the whole slot
/// (with its inset) goes away in an immersive workspace (`ShellAccessoryPolicy`).
struct ShellBottomAccessory: View {
    let app: AppModel
    let tab: AppTab
    var immersive = false
    /// The screen on show has its own main button at the bottom (`shellHasMainButton()`).
    var screenHasMainButton = false
    /// Phone landscape: the ring instead of the pill (`ShellAccessoryPolicy`).
    var compactHeight = false
    var center: ActivityCenter = .shared
    var undo: UndoCenter = .shared
    @State private var showActivity = false
    @State private var asksToEndImport = false
    @State private var trailingSafeArea: CGFloat = 0

    private var ringInSideMargin: Bool {
        CompactHeightLayout.activityRingInSideMargin(compactHeight: compactHeight, trailingSafeArea: Double(trailingSafeArea))
    }

    /// Pause, Resume and End Import… from the pill: the same actions as on the Import screen.
    private var importActions: ActivityImportActions {
        ActivityImportActions(pause: { app.importer.pause() },
                              resume: { app.importer.resume() },
                              askToEnd: { asksToEndImport = true })
    }

    var body: some View {
        let items = center.activities.filter { ShellAccessoryPolicy.showsInSlot($0.place, onTab: tab) }
        let mode = ShellAccessoryPolicy.mode(immersive: immersive, hasUndo: undo.current != nil, hasActivity: !items.isEmpty,
                                             screenHasMainButton: screenHasMainButton, compactHeight: compactHeight)
        Group {
            switch mode {
            case .undo, .undoWithRing:
                HStack(spacing: Spacing.s) {
                    UndoBanner(center: undo, commandZ: tab != .cull, horizontalPadding: 0)
                    if mode == .undoWithRing {
                        ActivityRingButton(items: items) { showActivity = true }
                    }
                }
                .padding(.horizontal, Spacing.l)
                .padding(.bottom, Spacing.s)
            case .pill:
                ActivityPill(items: items, open: { place in app.open(place) }, importActions: importActions)
                    .padding(.horizontal, Spacing.l)
                    .padding(.bottom, Spacing.s)
            case .ring:
                if ringInSideMargin {
                    // Phone landscape: in the empty margin beside the screen's edge (the Dynamic Island side's
                    // safe area), where no row reaches, so it never covers a row's chevron or button.
                    HStack {
                        Spacer(minLength: 0)
                        ActivityRingButton(items: items) { showActivity = true }
                            .padding(.trailing, CGFloat(CompactHeightLayout.activityRingSideMarginPadding))
                    }
                    .ignoresSafeArea(edges: .trailing)
                    .padding(.bottom, Spacing.l)
                } else if screenHasMainButton {
                    // No margin to sit in: nothing is drawn over the screen's button.
                    EmptyView()
                } else {
                    // Its own row under the screen's bar, at the end, so it never sits on the screen's button.
                    HStack {
                        Spacer(minLength: 0)
                        ActivityRingButton(items: items) { showActivity = true }
                    }
                    .padding(.horizontal, Spacing.l)
                    .padding(.bottom, Spacing.s)
                }
            case .hidden:
                EmptyView()
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.safeAreaInsets.trailing } action: { trailingSafeArea = $0 }
        // What this row draws over the screen, the tab's navigation stacks reserve (`ShellStackInset`): the
        // SwiftUI inset around the tab does not reach the screens in them, so no screen's button is ever under it.
        .background {
            ShellStackInset(reserves: Self.reserves(mode, ringInSideMargin: ringInSideMargin, screenHasMainButton: screenHasMainButton))
                .accessibilityHidden(true)
        }
        .animation(.default, value: items.map(\.id))
        .animation(.default, value: immersive)
        .animation(.default, value: screenHasMainButton)
        .sheet(isPresented: $showActivity) {
            ActivityList(items: items, importActions: importActions) { place in
                showActivity = false
                app.open(place)
            }
            .presentationDetents([.medium, .large])
        }
        .alert(ImportEndWording.title, isPresented: $asksToEndImport) {
            // Not red: ending keeps everything (red is only for deletion and failure).
            Button("End Import") { app.importer.endImport() }
            Button("Cancel", role: .cancel) {}
        } message: {
            let counts = app.importer.pillEndCounts
            Text(ImportEndWording.message(added: counts.added, left: counts.left, cardName: app.importer.pillEndCardName))
        }
    }
}

extension ShellBottomAccessory {
    /// Whether the row draws something over the screen's bottom edge: the Undo message, the pill, or the
    /// ring on its own row. The ring in phone landscape's side margin covers nothing; on a screen with its
    /// own main button the ring alone is not drawn.
    static func reserves(_ mode: ShellAccessoryMode, ringInSideMargin: Bool, screenHasMainButton: Bool) -> Bool {
        switch mode {
        case .undo, .undoWithRing, .pill: return true
        case .ring: return !ringInSideMargin && !screenHasMainButton
        case .hidden: return false
        }
    }
}

/// Activity as a 54 pt ring, when the slot is taken (same accessibility label as the pill).
struct ActivityRingButton: View {
    let items: [ActivityItem]
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            ZStack {
                Circle().fill(.regularMaterial)
                if let progress = ActivityCenter.overallProgress(items) {
                    ProgressRing(progress: progress, lineWidth: 3).padding(Spacing.m)
                } else if let status = ActivityCenter.leadingStatus(items) {
                    Image(systemName: status.symbol).font(.title3).foregroundStyle(StatusStyle.color(status))
                }
            }
            .frame(width: 54, height: 54)
        }
        .buttonStyle(.plain)
        .accessibilityLabel([ActivityCenter.summary(items), ActivityCenter.summaryDetail(items)].compactMap { $0 }.joined(separator: ", "))
        .accessibilityHint("Opens Activity")
        .accessibilityAddTraits(.updatesFrequently)
    }
}

extension View {
    func shellRoot(app: AppModel) -> some View {
        modifier(ShellRootModifier(app: app))
    }

    /// The Undo banner and activity pill above the tab bar of `tab`. The slot and its inset go away while
    /// the screen declares itself immersive (`shellImmersive()`) or `immersive` is set by the tab itself.
    func shellAccessory(app: AppModel, tab: AppTab, immersive: Bool = false) -> some View {
        modifier(ShellAccessoryModifier(app: app, tab: tab, forcedImmersive: immersive))
    }
}

/// The shortcut screens of each tab, for the "?" sheet.
enum ShortcutTabs {
    static func contexts(for tab: AppTab) -> [ShortcutContext] {
        switch tab {
        case .home: return []
        case .importer: return [.importer]
        case .cull: return []
        case .onDevice: return [.library]
        case .learn: return [.learn]
        }
    }
}
