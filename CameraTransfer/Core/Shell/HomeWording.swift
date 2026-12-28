import Foundation

// The Home tab: a small dashboard of what is going on now, one row for each other place in the app (with an
// "i" that says what you can do there), and the version line at the bottom. This file is the pure part: the
// words, which dashboard cards show, and the version line. Unit-tested in HomeWordingTests.

/// The places Home links to, in the order of its "Go To" rows.
enum HomeDestination: String, CaseIterable, Identifiable, Sendable {
    case importer
    case cull
    case bestPhotos
    case onDevice
    case learn
    case trips
    case history
    case settings

    var id: String { rawValue }
}

/// What Home shows on its dashboard, one card each, in this order. A card with nothing to say is hidden.
enum HomeCard: String, CaseIterable, Sendable {
    /// Imports running, waiting, paused or stopped (the Import list's own rows).
    case imports
    /// Other work running now (from the activity list): adding to Photos, Wi-Fi downloads, analysis...
    case running
    /// Cards and cameras connected with nothing being imported from them.
    case ready
    /// Culls waiting for you (Today's Needs You rows).
    case cull
    /// Library Analysis while it runs, or once with new results.
    case libraryAnalysis
    /// Files kept in this app (only once In This App has read its list).
    case keptInApp
}

/// Everything the dashboard decides from. Built from state the app already holds; nothing is read for it.
struct HomeDashboardState: Equatable, Sendable {
    /// Import rows (running, waiting or unfinished).
    var imports = 0
    /// Kinds of work in the activity list.
    var activityKinds: [ActivityKind] = []
    /// Names of connected cards and cameras with no import from them.
    var readyToImport: [String] = []
    var needs = TodayNeeds()
    var libraryAnalysis: TodayLibraryAnalysis?
    /// Files kept in this app; 0 while not known.
    var keptInApp = 0
    /// The Sony sending over the camera receiver is listed under Ready to Import.
    var receiverCameraReady = false
}

enum HomeDashboardRule {
    /// Activity kinds the Running Now card shows. A card import has its own card (Imports, in the Import
    /// list's words); Library Analysis too while its own card shows.
    static func runningKinds(_ state: HomeDashboardState) -> [ActivityKind] {
        let ownCard = libraryAnalysisShows(state)
        return state.activityKinds.filter { kind in
            // Step 2 of a card import (adding to Photos) is the same import, on its own card too.
            if kind == .cardImport || kind == .addingToPhotos { return false }
            if kind == .libraryAnalysis && ownCard { return false }
            if kind == .sonyReceiver && state.receiverCameraReady { return false }
            return true
        }
    }

    static func libraryAnalysisShows(_ state: HomeDashboardState) -> Bool {
        state.libraryAnalysis != nil
    }

    /// The cards to show, in order.
    static func cards(_ state: HomeDashboardState) -> [HomeCard] {
        var result: [HomeCard] = []
        if state.imports > 0 { result.append(.imports) }
        if !runningKinds(state).isEmpty { result.append(.running) }
        if !state.readyToImport.isEmpty { result.append(.ready) }
        if !TodayPageRule.rows(state.needs).isEmpty { result.append(.cull) }
        if libraryAnalysisShows(state) { result.append(.libraryAnalysis) }
        if state.keptInApp > 0 { result.append(.keptInApp) }
        return result
    }

    /// The calm line shows when nothing is running or waiting (files kept in the app are not "going on").
    static func showsNothingRunning(_ cards: [HomeCard]) -> Bool {
        cards.allSatisfy { $0 == .keptInApp }
    }
}

enum HomeWording {
    static let title = "Home"
    static let nothingRunning = "Nothing running. Connect a card or camera to import."

    // Card headers (section labels, Title Case like the rest of the app's headers).
    static let importsHeader = "Imports"
    static let runningHeader = "Running Now"
    static let readyHeader = "Ready to Import"
    static let cullHeader = "Cull"
    static let keptHeader = "In This App"
    static let goToHeader = "Go To"

    static let readyDetail = "Connected. Open Import to start."

    /// "1 file kept in this app" / "1,240 files kept in this app".
    static func kept(_ count: Int, locale: Locale = .current) -> String {
        let number = count.formatted(.number.locale(locale))
        return count == 1 ? "1 file kept in this app" : "\(number) files kept in this app"
    }

    /// "240 not in Photos yet", or nil when every file is in Photos (or that is not known).
    static func notInPhotos(_ count: Int, locale: Locale = .current) -> String? {
        count > 0 ? "\(count.formatted(.number.locale(locale))) not in Photos yet" : nil
    }

    /// "Version 1.0 (123)" from the bundle's short version and build number. Either one alone still shows
    /// ("Version 1.0", "Build 123"); nil when both are missing or blank.
    static func versionLine(short: String?, build: String?) -> String? {
        let version = short?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let number = build?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        switch (version.isEmpty, number.isEmpty) {
        case (false, false): return "Version \(version) (\(number))"
        case (false, true): return "Version \(version)"
        case (true, false): return "Build \(number)"
        case (true, true): return nil
        }
    }

    // MARK: Go To rows

    static func title(_ destination: HomeDestination) -> String {
        switch destination {
        case .importer: return ShellOptions.importTabTitle
        case .cull: return ShellOptions.cullTabTitle
        case .bestPhotos: return "Best Photos"
        case .onDevice: return ShellOptions.onDeviceTabTitle(device: AppIdentity.deviceWord)
        case .learn: return ShellOptions.learnTabTitle
        case .trips: return TripWording.title
        case .history: return "Import History"
        case .settings: return "Settings"
        }
    }

    /// One short line under the row's name: what the place is for.
    static func line(_ destination: HomeDestination) -> String {
        switch destination {
        case .importer: return "Bring photos in from cards, cables and Wi-Fi cameras"
        case .cull: return "Keep the best of each burst and reject the rest"
        case .bestPhotos: return "The best photos and videos of any dates"
        case .onDevice: return "Photos and videos kept in this app"
        case .learn: return "Tips from your photos, guides and manuals"
        case .trips: return TripWording.entrySubtitle
        case .history: return "What came in and where it went"
        case .settings: return "Import, Cull, Photos access and more"
        }
    }

    /// What you can do there: the "i" sheet's points, each a short plain sentence.
    static func bullets(_ destination: HomeDestination) -> [String] {
        switch destination {
        case .importer:
            return ["Import photos from a card reader or a camera on a cable.",
                    "Connect to a Wi-Fi camera and download its photos.",
                    "Choose Browse Files to import from a folder.",
                    "Pause an import and resume it later.",
                    "See what came in today and open each import\u{2019}s report."]
        case .cull:
            return ["Go through your bursts and keep or reject each photo.",
                    "Cull a card, a folder or photos already in Photos.",
                    "Keep the best one or two of a burst in one tap.",
                    "Pick up an unfinished cull in Continue Reviewing.",
                    "Finish applies your marks when you are done."]
        case .bestPhotos:
            return ["See the best photos and videos of any dates, judged on this device.",
                    "Pick days, a range of dates, an import or a card.",
                    "Favorite the best ones from a ranked list.",
                    "Nothing is rejected here."]
        case .onDevice:
            return ["See the photos and videos kept in this app, and which are not in Photos yet.",
                    "Add them to Photos, share, edit or delete them.",
                    "Back them up to a drive.",
                    "Use RAW Catch-Up to pair RAW files with JPEGs already in Photos.",
                    "Open Import History and Library Tools."]
        case .learn:
            return ["Read tips drawn from your own photos.",
                    "Take a short quiz so the tips fit you.",
                    "Follow short lessons with field drills.",
                    "Read camera guides and your own camera manuals."]
        case .trips:
            return ["See your photos grouped by trip and by day.",
                    "Review a day\u{2019}s bursts or see its best photos.",
                    "Rename a trip, join it with an earlier one or split it.",
                    "Save a trip album."]
        case .history:
            return ["See every import and Wi-Fi session, grouped by day.",
                    "See what came in, from where, and where it went.",
                    "Open an entry to see its photos.",
                    "Undo a capture time or location change made during an import."]
        case .settings:
            return ["Set import defaults and Auto-Transfer.",
                    "Choose Photos access and where photos are saved.",
                    "Adjust Cull Settings and RAW Pairing.",
                    "Open Library Tools and Camera Clocks.",
                    "Read about privacy and offline use, and see What\u{2019}s New."]
        }
    }

    /// The row's VoiceOver label: "Cull. Keep the best of each burst and reject the rest".
    static func rowAccessibility(_ destination: HomeDestination) -> String {
        "\(title(destination)). \(line(destination))"
    }

    /// The "i" button's VoiceOver label: "About Cull".
    static func infoAccessibility(_ destination: HomeDestination) -> String {
        "About \(title(destination))"
    }
}
