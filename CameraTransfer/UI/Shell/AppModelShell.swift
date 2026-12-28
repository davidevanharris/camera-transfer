import SwiftUI

/// App shell routing on top of `AppModel`: activity taps, quick actions and App Shortcuts.
extension AppModel {
    /// The tab that owns a place.
    static func tab(for place: ActivityPlace) -> AppTab {
        switch place {
        case .importList, .importSource, .camera: return .importer
        case .cull: return .cull
        case .onDevice: return .onDevice
        }
    }

    /// A tap on the activity pill: the screen that owns the work.
    func open(_ place: ActivityPlace) {
        showSettings = false
        selectedTab = AppModel.tab(for: place)
        switch place {
        case .importSource(let id): importRoute = .source(id)
        case .camera(let camera): importRoute = .camera(camera)
        case .importList, .cull, .onDevice: break
        }
    }

    /// A Home Screen quick action or App Shortcut. Cull shows its tab and leaves the request in
    /// `pendingCullAction` for the Cull screen to act on (hook for the Cull area).
    /// Opens Cull on Apple Photos' photos of one capture day (Trips).
    func openCull(day: Date) {
        showSettings = false
        selectedTab = .cull
        pendingCullDay = day
    }

    func perform(_ action: ShellQuickAction) {
        showSettings = false
        switch action {
        case .importCard:
            openImporter()
        case .cullLatest, .bestOfToday, .continueReviewing:
            selectedTab = .cull
            pendingCullAction = action
        case .history:
            showHistory = true
        case .libraryAnalysis:
            selectedTab = .importer
            importRoute = .libraryAnalysis
        }
    }
}
