import XCTest
@testable import CameraTransfer

final class FakeVolumeRenamer: VolumeRenaming {
    var answer: VolumeRenameAttempt = .renamed("X")
    private(set) var labels: [String] = []
    func renameVolume(at url: URL, to label: String) -> VolumeRenameAttempt {
        labels.append(label)
        if case .renamed = answer { return .renamed(label) }
        return answer
    }
}

final class FeatureCardNamingTests: XCTestCase {
    private let may1 = Date(timeIntervalSince1970: 1_777_645_805)  // 2026-05-01
    private var directory: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("cards-\(UUID().uuidString)", isDirectory: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    private func card(_ name: String = "NO NAME", uuid: String? = nil, capacity: Int64? = 127_865_454_592,
                      fs: CardFileSystem = .fat, folders: [String] = ["100OMSYS"]) -> CardVolumeInfo {
        CardVolumeInfo(volumeName: name, volumeUUID: uuid, totalCapacity: capacity, fileSystem: fs, dcimFolders: folders)
    }

    // MARK: Labels

    func testFileSystemFromDescription() {
        XCTAssertEqual(CardFileSystem.from(formatDescription: "MS-DOS (FAT32)"), .fat)
        XCTAssertEqual(CardFileSystem.from(formatDescription: "ExFAT"), .exFAT)
        XCTAssertEqual(CardFileSystem.from(formatDescription: "APFS"), .apfs)
        XCTAssertEqual(CardFileSystem.from(formatDescription: "Mac OS Extended (Journaled)"), .hfs)
        XCTAssertEqual(CardFileSystem.from(formatDescription: nil), .other)
    }

    func testLabelIssues() {
        XCTAssertEqual(VolumeLabelRules.issues("my card", fileSystem: .fat), [.willBeUppercased])
        XCTAssertEqual(VolumeLabelRules.issues("CARD.ONE", fileSystem: .fat), [.illegalCharacters(".")])
        XCTAssertEqual(VolumeLabelRules.issues("ABCDEFGHIJKL", fileSystem: .exFAT), [.tooLong(limit: 11)])
        XCTAssertEqual(VolumeLabelRules.issues("Trip a", fileSystem: .exFAT), [])
        XCTAssertEqual(VolumeLabelRules.issues("  ", fileSystem: .fat), [.empty])
        XCTAssertEqual(VolumeLabelRules.issues("Café", fileSystem: .fat), [.nonASCII, .willBeUppercased])
        XCTAssertEqual(VolumeLabelRules.issues("a:b", fileSystem: .apfs), [.illegalCharacters(":")])
    }

    func testLabelNormalisation() {
        XCTAssertEqual(VolumeLabelRules.normalized("OM-3 Card A", fileSystem: .fat), "OM-3 CARD A")
        XCTAssertEqual(VolumeLabelRules.normalized("GR IV Card A", fileSystem: .fat), "GR IV CARD")
        XCTAssertEqual(VolumeLabelRules.normalized("Été: trip", fileSystem: .fat), "ETE_ TRIP")
        XCTAssertEqual(VolumeLabelRules.normalized("a.b,c", fileSystem: .fat), "ABC")
        XCTAssertEqual(VolumeLabelRules.normalized("Trip: 2026/05", fileSystem: .exFAT), "Trip_ 2026_")
        XCTAssertEqual(VolumeLabelRules.normalized("Long name for a drive", fileSystem: .apfs), "Long name for a drive")
        XCTAssertNil(VolumeLabelRules.normalized("   ", fileSystem: .fat))
        for text in ["OM-3 Card A", "Été: trip", "Trip: 2026/05", "x*y?z"] {
            for fs in [CardFileSystem.fat, .exFAT, .apfs] {
                if let label = VolumeLabelRules.normalized(text, fileSystem: fs) {
                    XCTAssertEqual(VolumeLabelRules.issues(label, fileSystem: fs), [], "\(text) on \(fs)")
                }
            }
        }
    }

    // MARK: Suggestions

    func testGenericNames() {
        XCTAssertTrue(CardNameSuggester.isGeneric("NO NAME"))
        XCTAssertTrue(CardNameSuggester.isGeneric("Untitled 2"))
        XCTAssertTrue(CardNameSuggester.isGeneric("EOS_DIGITAL"))
        XCTAssertTrue(CardNameSuggester.isGeneric(""))
        XCTAssertFalse(CardNameSuggester.isGeneric("OM-3 Card A"))
    }

    func testCamerasAndCapacity() {
        XCTAssertEqual(CardNameSuggester.cameras(fromDCIMFolders: ["100OMSYS", "101RICOH", "100MSDCF", "DJI_001", "102OMSYS"]),
                       [.olympus, .ricoh, .sony, .djiAction6])
        XCTAssertEqual(CardNameSuggester.capacityText(127_865_454_592), "128GB")
        XCTAssertEqual(CardNameSuggester.capacityText(63_864_569_856), "64GB")
        XCTAssertEqual(CardNameSuggester.capacityText(1_950_000_000_000), "2TB")
        XCTAssertNil(CardNameSuggester.capacityText(nil))
    }

    func testSuggestionsFromCameraCapacityAndDates() {
        let suggestions = CardNameSuggester.suggestions(for: card(), cameraNames: ["OM-3"],
                                                        captureDates: [may1, may1.addingTimeInterval(2 * 86400)],
                                                        existingNicknames: ["OM-3 Card A"])
        XCTAssertEqual(suggestions.map(\.nickname), ["OM-3 Card B", "OM-3 128GB", "OM-3 May 2026"])
        XCTAssertEqual(suggestions.map(\.volumeLabel), ["OM-3 CARD B", "OM-3 128GB", "OM-3 MAY 20"])
    }

    func testSuggestionsFallBackToFoldersAndAvoidDuplicates() {
        let ricoh = CardNameSuggester.suggestions(for: card(folders: ["101RICOH"]), existingNicknames: [])
        XCTAssertEqual(ricoh.first?.nickname, "GR IV Card A")
        let plain = CardNameSuggester.suggestions(for: card("PHOTOS", capacity: 63_864_569_856, fs: .exFAT, folders: []),
                                                  existingNicknames: ["card a", "Card 64GB"])
        XCTAssertEqual(plain.map(\.nickname), ["Card B", "Card 64GB 2", "PHOTOS"])
        XCTAssertEqual(plain.first?.volumeLabel, "Card B")
        let limited = CardNameSuggester.suggestions(for: card(), cameraNames: ["OM-3"], existingNicknames: [], limit: 1)
        XCTAssertEqual(limited.count, 1)
    }

    func testMonthRange() {
        XCTAssertEqual(CardNameSuggester.monthRange(may1, may1.addingTimeInterval(35 * 86400)), "May-Jun 2026")
        let dec = Date(timeIntervalSince1970: 1_766_000_000)  // 2025-12-17
        XCTAssertEqual(CardNameSuggester.monthRange(dec, may1), "Dec 2025-May 2026")
    }

    // MARK: Identity and store

    func testIdentityPrefersUUID() {
        XCTAssertEqual(CardIdentity(card(uuid: "abcd-1234")), CardIdentity(kind: .volumeUUID, key: "ABCD-1234"))
        let a = CardIdentity(card())
        XCTAssertEqual(a.kind, .fingerprint)
        XCTAssertEqual(a, CardIdentity(card()), "stable")
        XCTAssertNotEqual(a, CardIdentity(card(capacity: 1)))
    }

    func testRegistryRecognisesACardWithANewFolder() {
        let record = CardRecord(identity: CardIdentity(card()), nickname: "OM-3 Card A", lastVolumeName: "NO NAME",
                                totalCapacity: 127_865_454_592, dcimFolders: ["100OMSYS"], firstSeen: may1, lastSeen: may1)
        XCTAssertEqual(CardRegistry.match(card(folders: ["100OMSYS", "101OMSYS"]), in: [record])?.nickname, "OM-3 Card A")
        XCTAssertNil(CardRegistry.match(card(capacity: 63_864_569_856, folders: ["100OMSYS", "101OMSYS"]), in: [record]))
        XCTAssertNil(CardRegistry.match(card(folders: ["100RICOH"]), in: [record]))
        var twin = record
        twin.identity = CardIdentity(kind: .fingerprint, key: "other")
        XCTAssertNil(CardRegistry.match(card(folders: ["100OMSYS", "101OMSYS"]), in: [record, twin]), "ambiguous: no guess")
    }

    /// A card with no volume UUID gets a new fingerprint when the camera adds a DCIM folder. An import
    /// begun under the old one still resumes on it; a different card is still refused.
    func testResumeKnowsACardWhoseFingerprintChangedWithANewFolder() {
        let store = CardNicknameStore(fileURL: directory.appendingPathComponent("cards.json"))
        let before = store.see(card(), now: may1)
        let recorded = before.id
        let after = store.see(card(folders: ["100OMSYS", "101OMSYS"]), now: may1.addingTimeInterval(60))
        XCTAssertNotEqual(after.id, recorded, "the fingerprint changed")
        XCTAssertEqual(after.formerIDs, [recorded])
        XCTAssertFalse(ImportResumeUnits.isDifferentCard(recorded: recorded, current: after.id, knownCards: store.records()),
                       "the same card: Resume is not refused")
        XCTAssertTrue(ImportResumeUnits.isDifferentCard(recorded: recorded, current: after.id, knownCards: []),
                      "without the registry's evidence it stays refused")
        let other = store.see(card(capacity: 63_864_569_856, folders: ["100OMSYS", "101OMSYS"]), now: may1)
        XCTAssertTrue(ImportResumeUnits.isDifferentCard(recorded: recorded, current: other.id, knownCards: store.records()),
                      "another card (other capacity) is still another card")
        XCTAssertFalse(ImportResumeUnits.isDifferentCard(recorded: recorded, current: nil, knownCards: store.records()))
    }

    func testStoreKeepsNicknameAcrossSightings() {
        let store = CardNicknameStore(fileURL: directory.appendingPathComponent("cards.json"))
        let first = store.see(card(), now: may1)
        store.setNickname("  OM-3 Card A ", for: first.id)
        let again = store.see(card(folders: ["100OMSYS", "101OMSYS"]), now: may1.addingTimeInterval(60))
        XCTAssertEqual(again.nickname, "OM-3 Card A")
        XCTAssertEqual(again.displayName, "OM-3 Card A")
        XCTAssertEqual(store.records().count, 1)
        XCTAssertEqual(store.records().first?.firstSeen, may1)
        store.setNickname("", for: again.id)
        XCTAssertEqual(store.records().first?.displayName, "NO NAME")
    }

    // MARK: Renaming

    func testNamerReportsWhatHappened() {
        let store = CardNicknameStore(fileURL: directory.appendingPathComponent("cards.json"))
        let record = store.see(card(), now: may1)
        let renamer = FakeVolumeRenamer()
        let namer = CardNamer(store: store, renamer: renamer)
        let volume = URL(fileURLWithPath: "/Volumes/TEST")

        XCTAssertEqual(namer.apply(nickname: "OM-3 Card B", to: record, volumeURL: volume, fileSystem: .fat, renameVolume: false),
                       .nicknameOnly(reason: "Saved as a name in this app; the card itself was not changed."))
        XCTAssertEqual(renamer.labels, [], "no write without the user's confirmation")

        XCTAssertEqual(namer.apply(nickname: "OM-3 Card B", to: record, volumeURL: volume, fileSystem: .fat, renameVolume: true),
                       .volumeRenamed(label: "OM-3 CARD B"))
        renamer.answer = .refused("not allowed")
        guard case .nicknameOnly(let reason) = namer.apply(nickname: "OM-3 Card C", to: record, volumeURL: volume,
                                                           fileSystem: .fat, renameVolume: true) else {
            return XCTFail("expected nickname only")
        }
        XCTAssertTrue(reason.contains("not allowed"))
        XCTAssertEqual(store.records().first?.nickname, "OM-3 Card C")
        XCTAssertEqual(namer.apply(nickname: " ", to: record, volumeURL: volume, fileSystem: .fat, renameVolume: true), .invalid([.empty]))
        guard case .nicknameOnly = namer.apply(nickname: "X", to: record, volumeURL: nil, fileSystem: .fat, renameVolume: true) else {
            return XCTFail("no volume: nickname only")
        }
    }
}
