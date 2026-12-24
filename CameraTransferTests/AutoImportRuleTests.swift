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

    func testDestinationChangedByHandHolds() {
        var input = ready()
        input.currentOptions.destination = .appFolder
        XCTAssertEqual(AutoImportRule.decide(input), .hold(.destinationNeedsChoice))
    }

    func testOnePhotoIsEnough() {
        var input = ready()
        input.newPhotos = 1
        XCTAssertEqual(AutoImportRule.decide(input), .start)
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

    private func entry(_ name: String, _ outcome: ImportHistoryEntry.Outcome, wireless: Bool = false,
                       cardID: String? = nil) -> ImportHistoryEntry {
        var value = ImportHistoryEntry(id: UUID().uuidString, sourceName: name, startedAt: Date(timeIntervalSince1970: 0),
                                       endedAt: Date(timeIntervalSince1970: 60), outcome: outcome, destination: "Photos library",
                                       imported: 10, alreadyImported: 0, notImported: 0, remaining: 0, cause: nil, problems: [])
        if wireless { value.origin = "download" }
        value.cardID = cardID
        return value
    }

    func testLastImportFailedLooksAtThisCardsNewestImport() {
        let history = [entry("Card B", .stopped), entry("Card A", .finished), entry("Card A", .finishedWithProblems)]
        XCTAssertFalse(AutoImportRule.lastImportFailed(history: history, cardIDs: [], cardNames: ["Card A"]), "the newest of Card A finished")
        XCTAssertTrue(AutoImportRule.lastImportFailed(history: history, cardIDs: [], cardNames: ["Card B"]))
        XCTAssertFalse(AutoImportRule.lastImportFailed(history: history, cardIDs: [], cardNames: ["Card C"]), "never imported")
        let wireless = [entry("Card A", .stopped, wireless: true), entry("Card A", .interrupted)]
        XCTAssertTrue(AutoImportRule.lastImportFailed(history: wireless, cardIDs: [], cardNames: ["Card A"]), "Wi-Fi sessions are skipped")
        XCTAssertFalse(AutoImportRule.lastImportFailed(history: [], cardIDs: ["volumeUUID:X"], cardNames: ["Card A"]), "empty history")
    }

    func testLastImportFailedFindsARenamedCardByItsID() {
        // Imported as "Old Name" (with its id), then renamed: the failure is still this card's.
        let history = [entry("Old Name", .stopped, cardID: "volumeUUID:TEST-1")]
        XCTAssertTrue(AutoImportRule.lastImportFailed(history: history, cardIDs: ["volumeUUID:TEST-1"], cardNames: ["New Name"]))
        // A former id (the fingerprint changed when a folder was added) counts too.
        XCTAssertTrue(AutoImportRule.lastImportFailed(history: history, cardIDs: ["fingerprint:NEW", "volumeUUID:TEST-1"],
                                                      cardNames: ["New Name"]))
    }

    func testAnEntryWithAnIDNeverMatchesAnotherCardByName() {
        // Two cards with the same label: the other card's failed import is not this card's.
        let history = [entry("NO NAME", .stopped, cardID: "volumeUUID:OTHER"), entry("NO NAME", .finished, cardID: "volumeUUID:THIS")]
        XCTAssertFalse(AutoImportRule.lastImportFailed(history: history, cardIDs: ["volumeUUID:THIS"], cardNames: ["NO NAME"]))
        // Older entries without an id still match by name.
        let older = [entry("NO NAME", .interrupted)]
        XCTAssertTrue(AutoImportRule.lastImportFailed(history: older, cardIDs: ["volumeUUID:THIS"], cardNames: ["NO NAME"]))
    }

    func testHistoryEntriesKeepTheCardIDAndOlderOnesDecodeWithout() throws {
        let withID = entry("Card A", .finished, cardID: "volumeUUID:TEST-2")
        let decoded = try JSONDecoder().decode(ImportHistoryEntry.self, from: JSONEncoder().encode(withID))
        XCTAssertEqual(decoded.cardID, "volumeUUID:TEST-2")
        // An older entry: written without the key.
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(withID)) as? [String: Any])
        object.removeValue(forKey: "cardID")
        let older = try JSONDecoder().decode(ImportHistoryEntry.self, from: JSONSerialization.data(withJSONObject: object))
        XCTAssertNil(older.cardID)
        XCTAssertEqual(older.sourceName, "Card A")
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
