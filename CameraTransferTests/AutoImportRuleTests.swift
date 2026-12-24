import XCTest
@testable import CameraTransfer

final class AutoImportRuleTests: XCTestCase {
    private func saved(_ change: (inout ImportOptions) -> Void = { _ in }) -> RememberedImportChoices {
        var options = ImportOptions()
        change(&options)
        return RememberedImportChoices(options: options, newOnly: true, albumEnabled: false, albumID: nil, albumTitle: nil)
    }

    /// Everything allows an automatic start.
    private func ready() -> AutoImportInput {
        let choices = saved()
        return AutoImportInput(switchOn: true, newPhotos: 120, hasUnfinishedImport: false, lastImportFailed: false,
                               importRunning: false, otherCardWaiting: false, spaceShort: false,
                               savedChoices: choices, currentOptions: choices.options, photosCannotAdd: false)
    }

    func testStartsWhenEverythingAllows() {
        XCTAssertEqual(AutoImportRule.decide(ready()), .start)
    }

    func testOffByDefaultAndNothingNew() {
        var input = ready()
        input.switchOn = false
        XCTAssertEqual(AutoImportRule.decide(input), .off)
        input = ready()
        input.newPhotos = 0
        XCTAssertEqual(AutoImportRule.decide(input), .nothingNew)
    }

    func testNeverDeletesAutomatically() {
        var input = ready()
        input.savedChoices = saved { $0.deleteAfterImport = true }
        XCTAssertEqual(AutoImportRule.decide(input), .hold(.deletesFromCard))
        input = ready()
        input.currentOptions.rememberDelete = true
        XCTAssertEqual(AutoImportRule.decide(input), .hold(.deletesFromCard))
        // Deleting wins over every other reason.
        input.hasUnfinishedImport = true
        input.savedChoices = nil
        XCTAssertEqual(AutoImportRule.decide(input), .hold(.deletesFromCard))
    }

    func testHoldsForUnfinishedFailedRunningOrWaitingImports() {
        var input = ready()
        input.hasUnfinishedImport = true
        XCTAssertEqual(AutoImportRule.decide(input), .hold(.unfinishedImport))
        input = ready()
        input.lastImportFailed = true
        XCTAssertEqual(AutoImportRule.decide(input), .hold(.lastImportFailed))
        input = ready()
        input.importRunning = true
        XCTAssertEqual(AutoImportRule.decide(input), .hold(.importRunning))
        input = ready()
        input.otherCardWaiting = true
        XCTAssertEqual(AutoImportRule.decide(input), .hold(.otherCardWaiting))
    }

    func testHoldsWithoutSavedChoicesOrWhenTheDestinationNeedsAChoice() {
        var input = ready()
        input.savedChoices = nil
        XCTAssertEqual(AutoImportRule.decide(input), .hold(.noSavedChoices))
        input = ready()
        input.savedChoices = saved { $0.destination = .share }
        input.currentOptions.destination = .share
        XCTAssertEqual(AutoImportRule.decide(input), .hold(.destinationNeedsChoice))
        input = ready()
        input.photosCannotAdd = true
        XCTAssertEqual(AutoImportRule.decide(input), .hold(.destinationNeedsChoice))
        input = ready()
        input.savedChoices = saved { $0.destination = .appFolder }
        input.currentOptions.destination = .appFolder
        input.photosCannotAdd = true
        XCTAssertEqual(AutoImportRule.decide(input), .start, "this app's folder needs no Photos access")
    }

    func testHoldsWhenSpaceIsShort() {
        var input = ready()
        input.spaceShort = true
        XCTAssertEqual(AutoImportRule.decide(input), .hold(.spaceShort))
    }

    func testEveryHoldSaysWhy() {
        let holds: [AutoImportHold] = [.deletesFromCard, .unfinishedImport, .lastImportFailed, .importRunning,
                                       .otherCardWaiting, .noSavedChoices, .destinationNeedsChoice, .spaceShort]
        for hold in holds {
            XCTAssertTrue(hold.note.hasPrefix("Not imported automatically:"), "\(hold)")
        }
    }

    // MARK: History

    private func entry(_ name: String, _ outcome: ImportHistoryEntry.Outcome, wireless: Bool = false) -> ImportHistoryEntry {
        var value = ImportHistoryEntry(id: UUID().uuidString, sourceName: name, startedAt: Date(timeIntervalSince1970: 0),
                                       endedAt: Date(timeIntervalSince1970: 60), outcome: outcome, destination: "Photos library",
                                       imported: 10, alreadyImported: 0, notImported: 0, remaining: 0, cause: nil, problems: [])
        if wireless { value.origin = "download" }
        return value
    }

    func testLastImportFailedLooksAtThisCardsNewestImport() {
        let history = [entry("Card B", .stopped), entry("Card A", .finished), entry("Card A", .finishedWithProblems)]
        XCTAssertFalse(AutoImportRule.lastImportFailed(history: history, cardNames: ["Card A"]), "the newest of Card A finished")
        XCTAssertTrue(AutoImportRule.lastImportFailed(history: history, cardNames: ["Card B"]))
        XCTAssertFalse(AutoImportRule.lastImportFailed(history: history, cardNames: ["Card C"]), "never imported")
        let wireless = [entry("Card A", .stopped, wireless: true), entry("Card A", .interrupted)]
        XCTAssertTrue(AutoImportRule.lastImportFailed(history: wireless, cardNames: ["Card A"]), "Wi-Fi sessions are skipped")
    }

    // MARK: Stored with the card record

    func testSwitchIsStoredWithTheCardRecord() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("auto-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = CardNicknameStore(fileURL: directory.appendingPathComponent("cards.json"))
        let info = CardVolumeInfo(volumeName: "NO NAME", volumeUUID: "TEST-UUID-0001", totalCapacity: 64_000_000_000)
        let record = store.see(info)
        XCTAssertNil(record.autoImport, "off by default")
        store.setAutoImport(true, for: record.id)
        XCTAssertEqual(store.records().first?.autoImport, true)
        let again = store.see(info)
        XCTAssertEqual(again.autoImport, true, "kept across sightings")
        store.setAutoImport(false, for: record.id)
        XCTAssertNil(store.records().first?.autoImport)
    }

    func testOlderRecordsWithoutTheSwitchStillDecode() throws {
        let json = #"[{"identity":{"kind":"volumeUUID","key":"X"},"lastVolumeName":"NO NAME","dcimFolders":[],"firstSeen":"2026-01-01T00:00:00Z","lastSeen":"2026-01-01T00:00:00Z"}]"#
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let records = try decoder.decode([CardRecord].self, from: Data(json.utf8))
        XCTAssertEqual(records.count, 1)
        XCTAssertNil(records[0].autoImport)
    }
}
