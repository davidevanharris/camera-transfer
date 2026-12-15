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

/// The slot above the tab bar (design spec v2, "bottom stack"): at most one row. Undo message first;
/// otherwise the activity pill. When Undo takes the row and something runs, activity shrinks to a ring
/// at the row's end. The pill leaves out work whose own screen is the tab on show.
struct ShellBottomAccessory: View {
    let app: AppModel
    let tab: AppTab
    var center: ActivityCenter = .shared
    var undo: UndoCenter = .shared
    @State private var showActivity = false

    var body: some View {
        let items = center.activities.filter { AppModel.tab(for: $0.place) != tab }
        Group {
            if undo.current != nil {
                HStack(spacing: Spacing.s) {
                    UndoBanner(center: undo, commandZ: tab != .cull, horizontalPadding: 0)
                    if !items.isEmpty {
                        ActivityRingButton(items: items) { showActivity = true }
                    }
                }
                .padding(.horizontal, Spacing.l)
            } else {
                ActivityPill(items: items) { place in app.open(place) }
                    .padding(.horizontal, Spacing.l)
            }
        }
        .padding(.bottom, items.isEmpty && undo.current == nil ? 0 : Spacing.s)
        .animation(.default, value: items.map(\.id))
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

    /// The Undo banner and activity pill above the tab bar of `tab`.
    /// Steps aside while the screen declares itself immersive (`shellImmersive()`).
    func shellAccessory(app: AppModel, tab: AppTab) -> some View {
        modifier(ShellAccessoryModifier(app: app, tab: tab))
    }
}
