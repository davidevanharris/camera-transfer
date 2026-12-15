import Foundation
import AppIntents
import Observation

// App Shortcuts (Shortcuts app, Spotlight, Siri): "Start import", "Open culling", "Show camera
// battery". The first two open the app and leave a request in `FeatureIntentRouter`, which the root
// view has to observe to switch tabs. Everything runs on this device.

/// What an intent asked the UI to do.
enum FeatureIntentAction: String, Equatable, Sendable {
    case startImport
    case openCulling
}

/// Hand-off between intents and the UI. The UI observes `pending`, acts on it and calls `consume()`.
@MainActor
@Observable
final class FeatureIntentRouter {
    static let shared = FeatureIntentRouter()

    private(set) var pending: FeatureIntentAction?
    /// Increases with every request, so the same action asked twice is seen twice.
    private(set) var requestCount = 0

    init() {}

    func request(_ action: FeatureIntentAction) {
        pending = action
        requestCount += 1
    }

    /// Returns and clears the pending action.
    @discardableResult
    func consume() -> FeatureIntentAction? {
        defer { pending = nil }
        return pending
    }
}

struct StartImportIntent: AppIntent {
    static let title: LocalizedStringResource = "Start Import"
    static var openAppWhenRun: Bool { true }

    @MainActor
    func perform() async throws -> some IntentResult {
        FeatureIntentRouter.shared.request(.startImport)
        return .result()
    }
}

struct OpenCullingIntent: AppIntent {
    static let title: LocalizedStringResource = "Open Culling"
    static var openAppWhenRun: Bool { true }

    @MainActor
    func perform() async throws -> some IntentResult {
        FeatureIntentRouter.shared.request(.openCulling)
        return .result()
    }
}

struct ShowCameraBatteryIntent: AppIntent {
    static let title: LocalizedStringResource = "Show Camera Battery"

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let text = CameraBatterySummary.text(store: CameraBatteryStore.shared, now: Date())
        return .result(dialog: "\(text)")
    }
}

/// One line per camera, from the app-wide battery store (only what this app has read recently).
enum CameraBatterySummary {
    @MainActor
    static func text(store: CameraBatteryStore, now: Date) -> String {
        lines(CameraModel.displayOrder.map { ($0, store.status(for: $0, now: now)) }).joined(separator: "\n")
    }

    static func lines(_ statuses: [(CameraModel, CameraBatteryStatus)]) -> [String] {
        statuses.map { camera, status in
            guard let reading = status.reading else { return "\(camera.shortName): \(status.placeholderText)" }
            var line = "\(camera.shortName): \(reading.valueText)"
            if reading.externalPower == true { line += ", charging" }
            if status.isStale { line += " (last known)" }
            return line
        }
    }
}

struct CameraTransferShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: StartImportIntent(),
                    phrases: ["Start import in \(.applicationName)", "Import photos with \(.applicationName)"],
                    shortTitle: "Start Import",
                    systemImageName: "square.and.arrow.down")
        AppShortcut(intent: OpenCullingIntent(),
                    phrases: ["Open culling in \(.applicationName)", "Cull photos in \(.applicationName)"],
                    shortTitle: "Open Culling",
                    systemImageName: "square.stack.3d.down.right")
        AppShortcut(intent: ShowCameraBatteryIntent(),
                    phrases: ["Show camera battery in \(.applicationName)", "Camera battery in \(.applicationName)"],
                    shortTitle: "Camera Battery",
                    systemImageName: "battery.75percent")
        // App shell quick actions (UI/Shell/ShellAppIntents.swift).
        AppShortcut(intent: ImportCardIntent(),
                    phrases: ["Import card in \(.applicationName)", "Import a card with \(.applicationName)"],
                    shortTitle: "Import Card", systemImageName: "sdcard")
        AppShortcut(intent: CullLatestIntent(),
                    phrases: ["Cull latest in \(.applicationName)", "Cull my latest photos in \(.applicationName)"],
                    shortTitle: "Cull Latest", systemImageName: "rectangle.stack.badge.minus")
        AppShortcut(intent: BestOfTodayIntent(),
                    phrases: ["Best of today in \(.applicationName)", "Show today's best in \(.applicationName)"],
                    shortTitle: "Best of Today", systemImageName: "star")
    }
}
