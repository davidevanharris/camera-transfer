import SwiftUI

/// Everything the app shell adds at the root: activity reporting, the welcome, "What's new", the
/// keyboard shortcuts sheet, quick actions and App Shortcuts, and the appearance setting.
struct ShellRootModifier: ViewModifier {
    @Bindable var app: AppModel
    @AppStorage(ShellAppearance.key) private var appearance = ShellAppearance.system
    @State private var launched = false
    private let router = ShellRouter.shared
    private let intents = FeatureIntentRouter.shared

    func body(content: Content) -> some View {
        content
            .activityBridge(app: app)
            .focusedSceneValue(\.shellApp, app)
            .preferredColorScheme(appearance.colorScheme)
            .sheet(isPresented: $app.showShortcuts) { KeyboardShortcutsSheet() }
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
}

enum ShellAccessoryPolicy {
    static func mode(immersive: Bool, hasUndo: Bool, hasActivity: Bool) -> ShellAccessoryMode {
        if immersive { return .hidden }
        if hasUndo { return hasActivity ? .undoWithRing : .undo }
        return hasActivity ? .pill : .hidden
    }

    /// Whether the open screens of `tab` form an immersive workspace that owns the bottom edge.
    /// Cull with a source open: the burst list and review (Review / Finish, Keep / Reject, Next Burst)
    /// and the analysis it runs. On iPhone / On iPad while selecting: the selection bar replaces the tab bar.
    static func isImmersive(tab: AppTab, cullSourceOpen: Bool, librarySelecting: Bool) -> Bool {
        switch tab {
        case .cull: return cullSourceOpen
        case .onDevice: return librarySelecting
        case .importer: return false
        }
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
    var center: ActivityCenter = .shared
    var undo: UndoCenter = .shared
    @State private var showActivity = false

    var body: some View {
        let items = center.activities.filter { AppModel.tab(for: $0.place) != tab }
        let mode = ShellAccessoryPolicy.mode(immersive: immersive, hasUndo: undo.current != nil, hasActivity: !items.isEmpty)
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
                ActivityPill(items: items) { place in app.open(place) }
                    .padding(.horizontal, Spacing.l)
                    .padding(.bottom, Spacing.s)
            case .hidden:
                EmptyView()
            }
        }
        .animation(.default, value: items.map(\.id))
        .animation(.default, value: immersive)
        .sheet(isPresented: $showActivity) {
            ActivityList(items: items) { place in
                showActivity = false
                app.open(place)
            }
            .presentationDetents([.medium, .large])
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
                    ProgressRing(progress: progress, lineWidth: 3).padding(12)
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

    /// The Undo banner and activity pill above the tab bar of `tab`. The content gets a matching bottom
    /// inset; with `immersive` (a workspace that hides the tab bar or owns the bottom edge) the slot and
    /// its inset go away, so nothing covers the workspace's own controls.
    func shellAccessory(app: AppModel, tab: AppTab, immersive: Bool = false) -> some View {
        safeAreaInset(edge: .bottom, spacing: 0) {
            ShellBottomAccessory(app: app, tab: tab, immersive: immersive)
        }
    }
}
