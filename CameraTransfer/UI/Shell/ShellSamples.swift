import SwiftUI

/// Screenshot-mode scenes of the app shell. Every value is invented (sample names, generated images).
@MainActor
enum ShellSamples {
    static func prepare(_ app: AppModel, screen: SampleScreen) {
        switch screen {
        case .welcome:
            app.selectedTab = .importer
            app.showWelcome = true
        case .activityPill, .undoBanner, .activityList:
            app.selectedTab = .onDevice
            SampleData.writeSampleLibrary()
            // Background-work reports (the model bridge only replaces its own).
            let center = ActivityCenter.shared
            center.update(.cardImport, source: .backgroundWork, title: "Importing 120 of 342",
                          detail: "From Sample Card", progress: 0.35, place: .importList)
            center.update(.cullAnalysis, source: .backgroundWork, title: "Analyzing 48 of 200",
                          detail: "Sample bursts", progress: 0.24, place: .cull)
            if screen == .undoBanner {
                UndoCenter.shared.duration = { 3600 }
                UndoCenter.shared.post("3 items deleted from this app.") {}
            }
        case .historyTimeline:
            app.selectedTab = .onDevice
        case .settingsSearch:
            app.showSettings = true
        case .shortcuts:
            app.selectedTab = .importer
            app.showShortcuts = true
        case .shortcutsEditor:
            app.selectedTab = .cull
        case .whatsNew:
            app.selectedTab = .importer
            app.whatsNew = WhatsNew.bundled().first
        default:
            break
        }
    }

    /// Shell scenes that are not the root view: welcome pages 2 and 3, Activity, an import's details.
    @ViewBuilder
    static func view(_ screen: SampleScreen, app: AppModel) -> some View {
        switch screen {
        case .welcome2:
            WelcomeView(startPage: 1, onFinish: {})
        case .welcome3:
            WelcomeView(startPage: 2, onFinish: {})
        case .activityList:
            SampleSheetHost(base: RootView(app: app)) {
                ActivityList(items: ActivityCenter.shared.activities, open: { _ in })
                    .presentationDetents([.medium, .large])
            }
        case .shortcutsEditor:
            SampleSheetHost(base: RootView(app: app)) {
                KeyboardShortcutsSheet(current: [.photoEditor])
            }
        case .historyDetail:
            NavigationStack {
                // One thumbnail per photo the entry added, as in the app (not a fixed 12).
                let entry = sampleEntries(now: Date())[0]
                HistoryEntryDetail(entry: entry, identifiers: (0..<entry.imported).map { "sample:\($0)" })
            }
        default:
            RootView(app: app)
        }
    }

    /// The search text the settings-search scene starts with.
    nonisolated static var settingsQuery: String { SampleMode.screen == .settingsSearch ? "battery" : "" }

    static let history = HistoryTimelineData(
        loadEntries: { sampleEntries(now: Date()) },
        loadIdentifiers: { entries in
            var result: [String: [String]] = [:]
            for (index, entry) in entries.enumerated() where entry.imported > 0 {
                result[entry.id] = (0..<entry.imported).map { "sample:\(index * 7 + $0)" }
            }
            return result
        })

    nonisolated static func sampleEntries(now: Date) -> [ImportHistoryEntry] {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: now)
        func at(_ dayOffset: Int, _ hour: Int, _ minute: Int) -> Date {
            let day = calendar.date(byAdding: .day, value: dayOffset, to: today) ?? today
            return calendar.date(bySettingHour: hour, minute: minute, second: 0, of: day) ?? day
        }
        var card = ImportHistoryEntry(id: "sample-1", sourceName: "OM-3 card", startedAt: at(0, 9, 2), endedAt: at(0, 9, 14),
                                      outcome: .finished, destination: "Photos library, album \u{201C}Coast Walk\u{201D}",
                                      imported: 86, alreadyImported: 4, notImported: 0, remaining: 0, cause: nil, problems: [])
        card.countsLine = "86 items (98 files: 12 RAW+JPEG pairs)"
        var wifi = ImportHistoryEntry(id: "sample-2", sourceName: "GR IV", startedAt: at(0, 7, 40), endedAt: at(0, 7, 43),
                                      outcome: .finished, destination: "Photos library",
                                      imported: 12, alreadyImported: 0, notImported: 0, remaining: 0, cause: nil, problems: [])
        wifi.origin = "download"
        wifi.summaryLine = "12 photos added to Photos"
        var paused = ImportHistoryEntry(id: "sample-3", sourceName: "Action 6 card", startedAt: at(-1, 18, 5), endedAt: at(-1, 18, 21),
                                        outcome: .stopped, destination: "Photos library, album \u{201C}Bike Day\u{201D}",
                                        imported: 40, alreadyImported: 0, notImported: 0, remaining: 22, cause: nil, problems: [])
        paused.stopReason = .systemPaused
        let problems = ImportHistoryEntry(id: "sample-4", sourceName: "A7CR card", startedAt: at(-3, 20, 30), endedAt: at(-3, 20, 52),
                                          outcome: .finishedWithProblems, destination: "Photos library, album \u{201C}Studio\u{201D}",
                                          imported: 210, alreadyImported: 0, notImported: 2, remaining: 0, cause: nil,
                                          problems: [.init(name: "DSC00012.ARW", reason: "Sample problem", cause: nil, detail: nil)])
        return [card, wifi, paused, problems]
    }
}
