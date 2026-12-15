import AppIntents

// App Shortcuts (Shortcuts app, Spotlight, Siri): each opens the app and routes like the Home Screen
// quick action of the same name. Listed in `CameraTransferShortcuts` (the app's one provider).
// Nothing runs in the background and nothing uses the network.

struct ImportCardIntent: AppIntent {
    static let title: LocalizedStringResource = "Import Card"
    static let description = IntentDescription("Opens Import for a card reader or a camera on a cable.")
    static let openAppWhenRun = true

    @MainActor
    func perform() async throws -> some IntentResult {
        ShellRouter.shared.pending = .importCard
        return .result()
    }
}

struct CullLatestIntent: AppIntent {
    static let title: LocalizedStringResource = "Cull Latest"
    static let description = IntentDescription("Opens Cull with the most recent photos.")
    static let openAppWhenRun = true

    @MainActor
    func perform() async throws -> some IntentResult {
        ShellRouter.shared.pending = .cullLatest
        return .result()
    }
}

struct BestOfTodayIntent: AppIntent {
    static let title: LocalizedStringResource = "Best of Today"
    static let description = IntentDescription("Opens Cull's Best of the Day for today.")
    static let openAppWhenRun = true

    @MainActor
    func perform() async throws -> some IntentResult {
        ShellRouter.shared.pending = .bestOfToday
        return .result()
    }
}
