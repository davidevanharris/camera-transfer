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
            .sheet(item: $app.whatsNew) { entry in WhatsNewSheet(entry: entry) }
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

/// Above the tab bar: the Undo banner and the activity pill. The pill leaves out work whose own
/// screen is the tab on show (that screen shows its progress itself).
struct ShellBottomAccessory: View {
    let app: AppModel
    let tab: AppTab
    var center: ActivityCenter = .shared
    var undo: UndoCenter = .shared

    var body: some View {
        let items = center.activities.filter { AppModel.tab(for: $0.place) != tab }
        VStack(spacing: Spacing.s) {
            UndoBanner(center: undo, commandZ: tab != .cull)
            ActivityPill(items: items) { place in app.open(place) }
                .padding(.horizontal, Spacing.l)
        }
        .padding(.bottom, items.isEmpty && undo.current == nil ? 0 : Spacing.s)
        .animation(.default, value: items.map(\.id))
    }
}

extension View {
    func shellRoot(app: AppModel) -> some View {
        modifier(ShellRootModifier(app: app))
    }

    /// The Undo banner and activity pill above the tab bar of `tab`.
    func shellAccessory(app: AppModel, tab: AppTab) -> some View {
        safeAreaInset(edge: .bottom, spacing: 0) {
            ShellBottomAccessory(app: app, tab: tab)
        }
    }
}
