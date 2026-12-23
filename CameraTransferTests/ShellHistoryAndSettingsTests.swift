import XCTest
@testable import CameraTransfer

final class ShellHistoryAndSettingsTests: XCTestCase {
    private var calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }()

    private func entry(_ id: String, source: String, ended: String, destination: String = "Photos library",
                       wireless: Bool = false) -> ImportHistoryEntry {
        let formatter = ISO8601DateFormatter()
        let end = formatter.date(from: ended)!
        var entry = ImportHistoryEntry(id: id, sourceName: source, startedAt: end.addingTimeInterval(-600), endedAt: end,
                                       outcome: .finished, destination: destination, imported: 5, alreadyImported: 1,
                                       notImported: 0, remaining: 0, cause: nil, problems: [])
        if wireless { entry.origin = "download" }
        return entry
    }

    private var sample: [ImportHistoryEntry] {
        [entry("1", source: "OM-3 card", ended: "2026-12-12T09:00:00Z", destination: "Photos library, album \u{201C}Coast Walk\u{201D}"),
         entry("2", source: "GR IV", ended: "2026-12-12T18:30:00Z", wireless: true),
         entry("3", source: "A7CR card", ended: "2026-12-10T20:00:00Z", destination: "Photos library, album \u{201C}Studio\u{201D}")]
    }

    func testGroupsByDayNewestFirst() {
        let days = HistoryTimeline.group(sample, calendar: calendar)
        XCTAssertEqual(days.count, 2)
        XCTAssertEqual(days[0].entries.map(\.id), ["2", "1"], "newest first within the day")
        XCTAssertEqual(days[1].entries.map(\.id), ["3"])
        XCTAssertTrue(HistoryTimeline.group([], calendar: calendar).isEmpty)
    }

    func testDayTitles() {
        let now = ISO8601DateFormatter().date(from: "2026-12-12T12:00:00Z")!
        let days = HistoryTimeline.group(sample, calendar: calendar)
        XCTAssertEqual(HistoryTimeline.dayTitle(days[0].date, now: now, calendar: calendar), "Today")
        let yesterday = ISO8601DateFormatter().date(from: "2026-12-11T00:00:00Z")!
        XCTAssertEqual(HistoryTimeline.dayTitle(yesterday, now: now, calendar: calendar), "Yesterday")
    }

    func testSearchByDateCameraAndAlbum() {
        let locale = Locale(identifier: "en_US")
        func ids(_ query: String) -> [String] {
            HistoryTimeline.search(sample, query: query, calendar: calendar, locale: locale).map(\.id)
        }
        XCTAssertEqual(ids("coast"), ["1"], "album")
        XCTAssertEqual(ids("gr iv"), ["2"], "camera")
        XCTAssertEqual(ids("Ricoh"), ["2"], "camera's full name")
        XCTAssertEqual(ids("2026-12-10"), ["3"], "ISO date")
        XCTAssertEqual(ids("2026-12-12"), ["1", "2"], "a day")
        XCTAssertEqual(ids("thursday"), ["3"], "weekday")
        XCTAssertEqual(ids("wifi"), ["2"])
        XCTAssertEqual(ids(""), ["1", "2", "3"])
        XCTAssertEqual(ids("studio om-3"), [], "every word must match")
        XCTAssertEqual(HistoryTimeline.album(of: sample[0]), "Coast Walk")
        XCTAssertNil(HistoryTimeline.album(of: sample[1]))
        XCTAssertEqual(HistoryTimeline.wentTo(sample[0]), "Photos \u{203A} Coast Walk")
        XCTAssertEqual(HistoryTimeline.camera(of: sample[2]), .sony)
    }

    func testItemsOfASessionByTime() {
        let e = sample[0]
        let ledger = [(date: e.startedAt.addingTimeInterval(10), identifier: "a"),
                      (date: e.startedAt.addingTimeInterval(-3600), identifier: "old"),
                      (date: e.endedAt.addingTimeInterval(5), identifier: "b")]
        let ids = HistoryTimeline.assetIdentifiers(for: e, ledger: ledger, links: [(date: e.startedAt, identifier: "a")])
        XCTAssertEqual(ids, ["a", "b"], "inside the session's time, no duplicates")
    }

    func testSettingsSearch() {
        XCTAssertEqual(SettingsCatalog.search("").count, 0)
        XCTAssertEqual(SettingsCatalog.search("keep a copy").first?.id, SettingsCatalog.keepCopy)
        XCTAssertEqual(SettingsCatalog.search("Logs").first?.id, "diagnostics", "title prefix first")
        XCTAssertTrue(SettingsCatalog.search("diagnostics").contains { $0.id == "diagnostics" }, "old name still finds it")
        XCTAssertTrue(SettingsCatalog.search("battery").contains { $0.id == SettingsCatalog.unknownBattery })
        XCTAssertTrue(SettingsCatalog.search("dark mode").contains { $0.id == SettingsCatalog.appearance }, "keywords")
        XCTAssertTrue(SettingsCatalog.search("ftp password").contains { $0.id == "sonyReceiver" })
        XCTAssertTrue(SettingsCatalog.search("zzzz").isEmpty)
        XCTAssertEqual(SettingsCatalog.search("import defaults").first?.id, SettingsCatalog.importDefaults)
        XCTAssertTrue(SettingsCatalog.search("new card").contains { $0.id == SettingsCatalog.importDefaults }, "keywords")
        XCTAssertEqual(SettingsCatalog.entry(SettingsCatalog.importDefaults)?.place, .page(.importDefaults))
        XCTAssertEqual(SettingsRoute(.importDefaults), .importDefaults)
    }

    func testEverySettingHasAShortExplanationAndUniqueID() {
        let ids = SettingsCatalog.entries.map(\.id)
        XCTAssertEqual(Set(ids).count, ids.count)
        for entry in SettingsCatalog.entries {
            XCTAssertFalse(entry.explanation.isEmpty, entry.id)
            XCTAssertLessThanOrEqual(entry.explanation.count, 90, "one line: \(entry.id)")
        }
        let advanced = SettingsCatalog.entries.filter { $0.group == .advanced }.map(\.id)
        XCTAssertEqual(Set(advanced), ["sonyReceiver", "downloadHistory", "firmware", "diagnostics"])
        XCTAssertEqual(SettingsCatalog.path(SettingsCatalog.entry("sonyReceiver")!), "Advanced \u{203A} Camera Receiver")
    }

    func testWelcomeGateAndWhatsNew() throws {
        let suite = "shell-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        WelcomeGate.prepare(defaults)
        XCTAssertTrue(WelcomeGate.shouldShow(defaults), "new install")
        WelcomeGate.markSeen(defaults)
        XCTAssertFalse(WelcomeGate.shouldShow(defaults))

        let old = try XCTUnwrap(UserDefaults(suiteName: suite + "-old"))
        defer { old.removePersistentDomain(forName: suite + "-old") }
        old.set("secret", forKey: SettingsKey.ftpPassword)
        WelcomeGate.prepare(old)
        XCTAssertFalse(WelcomeGate.shouldShow(old), "people who used the app before skip it")

        let entries = [WhatsNewEntry(version: "1.0", title: "T", changes: ["a"], unverified: ["b"])]
        XCTAssertNil(WhatsNew.entryToShow(entries: entries, build: "1.0 (1)", version: "1.0", isNewInstall: true, defaults: defaults))
        XCTAssertNil(WhatsNew.entryToShow(entries: entries, build: "1.0 (1)", version: "1.0", isNewInstall: false, defaults: defaults),
                     "same build")
        // A new build of the same version (each TestFlight build) shows nothing; a new version does.
        XCTAssertNil(WhatsNew.entryToShow(entries: entries, build: "1.0 (2)", version: "1.0", isNewInstall: false, defaults: defaults))
        let twoVersions = entries + [WhatsNewEntry(version: "1.1", title: "U", changes: ["c"], unverified: [])]
        XCTAssertEqual(WhatsNew.entryToShow(entries: twoVersions, build: "1.1 (3)", version: "1.1", isNewInstall: false, defaults: defaults)?.title, "U")
        XCTAssertNil(WhatsNew.entryToShow(entries: twoVersions, build: "1.1 (4)", version: "1.1", isNewInstall: false, defaults: defaults))
        // No entry for a new version: no stale card from an older one.
        XCTAssertNil(WhatsNew.entryToShow(entries: entries, build: "1.2 (5)", version: "1.2", isNewInstall: false, defaults: defaults))
    }

    /// Someone updating from a build that recorded "1.0 (12)" has seen 1.0 already.
    func testWhatsNewReadsTheOldBuildKey() throws {
        let suite = "whatsnew-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set("1.0 (12)", forKey: WhatsNew.lastSeenKey)
        let entries = [WhatsNewEntry(version: "1.0", title: "T", changes: ["a"], unverified: [])]
        XCTAssertNil(WhatsNew.entryToShow(entries: entries, build: "1.0 (13)", version: "1.0", isNewInstall: false, defaults: defaults))
        XCTAssertEqual(defaults.string(forKey: WhatsNew.lastSeenVersionKey), "1.0")
    }

    /// docs/WHATS-NEW.json is the source; the bundled copy must match it and decode.
    func testWhatsNewJSONIsBundledAndCurrent() throws {
        let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let docs = try Data(contentsOf: repo.appendingPathComponent("docs/WHATS-NEW.json"))
        let bundled = try Data(contentsOf: repo.appendingPathComponent("CameraTransfer/Resources/WHATS-NEW.json"))
        XCTAssertEqual(docs, bundled, "copy docs/WHATS-NEW.json to CameraTransfer/Resources/")
        let entries = WhatsNew.decode(docs)
        XCTAssertFalse(entries.isEmpty)
        XCTAssertTrue(entries.allSatisfy { !$0.changes.isEmpty })
        XCTAssertTrue(entries.allSatisfy { $0.unverified.isEmpty }, "unverified notes are not for a release build")
    }

    func testHistoryFilterAndMeta() {
        XCTAssertEqual(HistoryTimeline.filter(sample, kind: .wifi).map(\.id), ["2"])
        XCTAssertEqual(HistoryTimeline.filter(sample, kind: .cards).map(\.id), ["1", "3"])
        XCTAssertTrue(HistoryTimeline.metaLine(sample[1]).contains("from GR IV over Wi-Fi"))
        XCTAssertTrue(HistoryTimeline.spokenSummary(sample[0], status: "Done").hasPrefix("Done. "))
    }

    func testQuickActionTypesRoundTrip() {
        for action in ShellQuickAction.allCases {
            XCTAssertEqual(ShellQuickAction(type: action.type), action)
        }
        XCTAssertNil(ShellQuickAction(type: "other.importCard"))
    }

    func testLibrarySizeLineNeverSaysZeroTwice() {
        XCTAssertEqual(LibraryWording.sizeLine(files: 0, camera: "GR IV", cameraBytes: 0, totalBytes: 0), "No files from the GR IV")
        let one = LibraryWording.sizeLine(files: 1, camera: "GR IV", cameraBytes: 2_000, totalBytes: 2_000)
        XCTAssertTrue(one.hasPrefix("1 file from the GR IV \u{00B7} "), one)
        XCTAssertFalse(one.contains("all cameras"), one)
        let several = LibraryWording.sizeLine(files: 18, camera: "GR IV", cameraBytes: 427_000, totalBytes: 780_000)
        XCTAssertTrue(several.hasSuffix("for all cameras"), several)
        XCTAssertFalse(several.contains("Zero"), several)
        XCTAssertFalse(LibraryWording.sizeLine(files: 0, camera: "GR IV", cameraBytes: 0, totalBytes: 5_000).contains("Zero"))
    }

    func testRouteNamesKeepTheirCapitalsInASentence() {
        XCTAssertEqual(SupportedCameraWording.inSentence("Card reader"), "card reader")
        XCTAssertEqual(SupportedCameraWording.inSentence("USB"), "USB")
        XCTAssertEqual(SupportedCameraWording.inSentence("Wi-Fi"), "Wi-Fi")
    }

    func testHistoryPlusCountIsTheSessionsOwnCount() {
        // 86 imported, 24 thumbnails found, 5 shown: "+81", not "+19".
        XCTAssertEqual(HistoryTimeline.moreCount(shown: 5, identifiers: 24, total: 86), 81)
        XCTAssertEqual(HistoryTimeline.moreCount(shown: 5, identifiers: 40, total: 40), 35)
        XCTAssertNil(HistoryTimeline.moreCount(shown: 3, identifiers: 3, total: 3))
        XCTAssertNil(HistoryTimeline.moreCount(shown: 0, identifiers: 0, total: 0))
        // More found than counted (a RAW+JPEG pair seen twice): never fewer than the thumbnails.
        XCTAssertEqual(HistoryTimeline.moreCount(shown: 5, identifiers: 12, total: 10), 7)
    }
}

/// Audit M5: the safety pages list the bulk metadata rewrites and album removals.
@MainActor
final class PhotoSafetyListingTests: XCTestCase {
    func testYourPhotosListsMetadataAndAlbumChanges() {
        let titles = PhotoSafetyView.detailRows.map(\.title)
        XCTAssertTrue(titles.contains { $0.contains("capture time") })
        XCTAssertTrue(titles.contains { $0.contains("locations") })
        XCTAssertTrue(titles.contains { $0.contains("out of albums") })
        for row in PhotoSafetyView.detailRows {
            XCTAssertTrue(row.detail.contains("stay in your library") || row.detail.contains("not to the image file"), row.title)
            XCTAssertFalse(row.detail.lowercased().contains("never changes a photo"), "design rules section 5")
        }
    }

    func testPrivacyPageNamesCaptureTimeLocationAndAlbumRemovals() {
        let text = PrivacyOfflinePage.changes.map { $0.kind + ": " + $0.text }.joined(separator: "\n")
        XCTAssertTrue(text.contains("Adjust Capture Time"), text)
        XCTAssertTrue(text.contains("Match Locations"), text)
        XCTAssertTrue(text.contains("Undo appears right after"), text)
        XCTAssertTrue(text.contains("Takes photos out of an album"), text)
        XCTAssertFalse(text.contains("Nothing is removed from your library."), "the old, incomplete album line is gone")
    }
}
