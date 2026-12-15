import XCTest
@testable import CameraTransfer

/// Upgrade from data written by older builds (main of 2026-12-13, acbdb24, and 2026-12-14, 9933974):
/// the single-session import journal ("Importer/Session/"), ledger lines without the later checksum
/// fields, history entries without the later summary fields, settings keys, the cull Taste file
/// (format 1, added 12-14), and video editor projects of format 1 (clip volume on the clip). The
/// fixtures are built in the older layout here (keys the older builds did not write are removed), then
/// read by the current code: nothing lost, unfinished imports still resumable, settings preserved.
/// These run in the normal suite too (they are fast and need no Photos access).
final class QAMigrationTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = try QA.temporaryFolder("migration")
    }

    override func tearDownWithError() throws {
        if let root { try? FileManager.default.removeItem(at: root) }
    }

    /// JSON of `value` as the current code writes it, minus keys the older builds did not have.
    private func oldJSON<T: Encodable>(_ value: T, dropping keys: Set<String>) throws -> Data {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        let object = try JSONSerialization.jsonObject(with: encoder.encode(value))
        func strip(_ any: Any) -> Any {
            if let dictionary = any as? [String: Any] {
                var copy: [String: Any] = [:]
                for (key, value) in dictionary where !keys.contains(key) { copy[key] = strip(value) }
                return copy
            }
            if let array = any as? [Any] { return array.map(strip) }
            return any
        }
        return try JSONSerialization.data(withJSONObject: strip(object), options: [.sortedKeys])
    }

    private func item(_ index: Int, raw: Bool) -> ImportItem {
        let name = "OLD_\(index).\(raw ? "ORF" : "JPG")"
        return ImportItem(id: "DCIM/100OMSYS/\(name)", filename: name, relativePath: "DCIM/100OMSYS/\(name)", kind: raw ? .raw : .photo,
                          size: raw ? 20_000_000 : 6_000_000, captureDate: Date(timeIntervalSince1970: 1_765_000_000 + Double(index) * 5))
    }

    // MARK: Import journal of 12-13 (one session folder), unfinished

    func testUnfinishedImportFromTheOldSingleSessionJournalIsStillResumable() throws {
        let units = (0..<10).map { [item($0, raw: false).id, item($0, raw: true).id] }
        let header = ImportSessionState.Header(sessionID: "6F3C0D2E-0000-4000-8000-00000000QA13", sourceID: "folder::/OM SYSTEM",
                                               sourceName: "OM SYSTEM", options: ImportOptions(), units: units,
                                               unitNames: (0..<10).map { "OLD_\($0)" }, startedAt: Date(timeIntervalSince1970: 1_765_100_000))
        let legacy = root.appendingPathComponent("Session", isDirectory: true)
        try FileManager.default.createDirectory(at: legacy, withIntermediateDirectories: true)
        try oldJSON(header, dropping: ["sourceVolume"]).write(to: legacy.appendingPathComponent("header.json"))
        var lines = Data()
        func add(_ event: ImportSessionState.Event) throws {
            lines.append(try oldJSON(event, dropping: ["copySHA256"]))
            lines.append(0x0A)
        }
        let unitIDs = units.map { $0.joined(separator: "+") }
        for index in 0..<4 { try add(ImportSessionState.Event(unitID: unitIDs[index], status: .done(assetIdentifier: "OLD-\(index)/L0/001"))) }
        for index in 4..<6 {
            let files = [StagedFileRecord(item: item(index, raw: false), stagedPath: "s/\(index).JPG", sha256: nil),
                         StagedFileRecord(item: item(index, raw: true), stagedPath: "s/\(index).ORF", sha256: nil)]
            try add(ImportSessionState.Event(unitID: unitIDs[index], status: .staged(StagedUnitRecord(files: files))))
        }
        try add(ImportSessionState.Event(unitID: unitIDs[6], status: .delivering(assetIdentifier: nil)))
        try add(ImportSessionState.Event(unitID: unitIDs[7], status: .failed("Photos could not add it")))
        try lines.write(to: legacy.appendingPathComponent("events.jsonl"))

        let journal = ImportJournal(directory: root.appendingPathComponent("Sessions", isDirectory: true), legacyDirectory: legacy)
        let sessions = journal.loadAll()
        XCTAssertEqual(sessions.count, 1, "the old session is found")
        let state = try XCTUnwrap(sessions.first)
        XCTAssertFalse(state.isComplete, "still unfinished")
        XCTAssertEqual(state.header.sourceName, "OM SYSTEM")
        XCTAssertEqual(Set(state.stagedAwaitingIDs), Set(unitIDs[4..<6]), "staged pairs still go to Photos on Resume")
        XCTAssertTrue(state.mayAlreadyBeInDestination.contains(unitIDs[6]), "the unit in flight is checked before it is added again")
        XCTAssertEqual(Set(state.remaining(includingFailed: false)), Set(unitIDs[4..<10]).subtracting([unitIDs[7]]))
        XCTAssertEqual(state.doneFileRecords.count, 0, "old done units carry no file records (they were not staged in this journal)")
        XCTAssertFalse(FileManager.default.fileExists(atPath: legacy.path), "the old folder was moved, not copied")
        // New events still append to the migrated session.
        try journal.record(ImportSessionState.Event(unitID: unitIDs[8], status: .done(assetIdentifier: "NEW/L0/001")), sessionID: state.header.sessionID)
        XCTAssertEqual(journal.load(sessionID: state.header.sessionID)?.status(of: unitIDs[8]), .done(assetIdentifier: "NEW/L0/001"))
        QA.emit("migration", "journal", [("sessions", sessions.count), ("remaining", state.remaining(includingFailed: false).count),
                                         ("stagedAwaiting", state.stagedAwaitingIDs.count)])
    }

    // MARK: Ledger lines of 12-13

    func testOldLedgerEntriesStillCountAsImported() throws {
        let url = root.appendingPathComponent("ledger.jsonl")
        var lines = Data()
        for index in 0..<50 {
            let identity = ContentIdentity(filename: "OLD_\(index).JPG", size: 6_000_000, captureDate: Date(timeIntervalSince1970: 1_765_000_000 + Double(index)),
                                           path: "DCIM/100OMSYS/OLD_\(index).JPG", modified: nil)
            let entry = ImportLedger.Entry(identity: identity, importedAt: Date(timeIntervalSince1970: 1_765_200_000),
                                           destination: index % 10 == 0 ? .appFolder : .photos, assetIdentifier: "OLD-\(index)/L0/001")
            lines.append(try oldJSON(entry, dropping: ["sha256", "confirmed"]))
            lines.append(0x0A)
        }
        try lines.write(to: url)
        let ledger = ImportLedger(fileURL: url)
        XCTAssertEqual(ledger.entries().count, 50, "every old line is read")
        XCTAssertEqual(ledger.identities(forImportTo: .photos).count, 45, "Photos entries count for a Photos import")
        XCTAssertEqual(ledger.identities(forImportTo: .appFolder).count, 50)
        XCTAssertTrue(ledger.entries().allSatisfy { $0.confirmed == nil && $0.sha256 == nil })
    }

    // MARK: History of 12-13

    func testOldHistoryEntriesAreKept() throws {
        let url = root.appendingPathComponent("import-history.json")
        var entries: [ImportHistoryEntry] = []
        for index in 0..<12 {
            entries.append(ImportHistoryEntry(id: "old-\(index)", sourceName: "OM SYSTEM", startedAt: Date(timeIntervalSince1970: 1_765_000_000 + Double(index) * 3600),
                                              endedAt: Date(timeIntervalSince1970: 1_765_000_600 + Double(index) * 3600), outcome: .finished,
                                              destination: "Photos library", imported: 10, alreadyImported: 0, notImported: 0, remaining: 0,
                                              cause: nil, problems: []))
        }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let object = try JSONSerialization.jsonObject(with: encoder.encode(entries)) as? [[String: Any]] ?? []
        let dropped = object.map { $0.filter { !["summaryLine", "countsLine", "unconfirmed", "albumProblem", "origin"].contains($0.key) } }
        try JSONSerialization.data(withJSONObject: dropped).write(to: url)
        XCTAssertEqual(ImportHistoryStore(fileURL: url).entries().count, 12, "every old history entry is read")
    }

    /// Robustness finding: the history file is decoded as one array, so a single entry this build
    /// cannot read (a newer build's outcome, after going back to an older TestFlight build, or one
    /// damaged entry) hides every entry.
    func testOneUnreadableHistoryEntryDoesNotHideTheOthers() throws {
        let url = root.appendingPathComponent("import-history.json")
        let good = ImportHistoryEntry(id: "good", sourceName: "OM SYSTEM", startedAt: Date(timeIntervalSince1970: 1_765_000_000),
                                      endedAt: Date(timeIntervalSince1970: 1_765_000_600), outcome: .finished, destination: "Photos library",
                                      imported: 10, alreadyImported: 0, notImported: 0, remaining: 0, cause: nil, problems: [])
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        var object = try JSONSerialization.jsonObject(with: encoder.encode([good, good])) as? [[String: Any]] ?? []
        object[1]["id"] = "from-a-newer-build"
        object[1]["outcome"] = "finishedSomeOtherWay"
        try JSONSerialization.data(withJSONObject: object).write(to: url)
        let read = ImportHistoryStore(fileURL: url).entries()
        QA.emit("migration", "historyOneBadEntry", [("entriesRead", read.count)])
        XCTExpectFailure("QA finding (medium): ImportHistoryStore decodes the whole file as one array; one unreadable entry hides all history")
        XCTAssertEqual(read.map(\.id), ["good"], "the readable entry is still shown")
    }

    // MARK: Settings keys of 12-13 and 12-14

    func testSettingsWrittenByOlderBuildsArePreserved() throws {
        let suiteName = "qa-migration-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let old: [String: Any] = [
            SettingsKey.ricohBaseURL: "http://192.168.0.1",
            SettingsKey.olympusBaseURL: "http://192.168.0.10",
            SettingsKey.ftpPort: 2222,
            SettingsKey.ftpUsername: "qa-user",
            SettingsKey.ftpPassword: "syntheticpw",
            SettingsKey.rawPairingEnabled: true,
            SettingsKey.photoAccessMode: PhotoAccessMode.fullLibrary.rawValue,
            SettingsKey.importAlbumEnabled: false,
            SettingsKey.importAlbumTitle: "QA Imports",
            SettingsKey.lastOpenedCamera: "olympus"
        ]
        for (key, value) in old { defaults.set(value, forKey: key) }
        AppDefaults.registerAndPrepare(defaults)
        AppDefaults.registerAndPrepare(defaults)
        XCTAssertEqual(defaults.string(forKey: SettingsKey.ricohBaseURL), "http://192.168.0.1")
        XCTAssertEqual(defaults.string(forKey: SettingsKey.olympusBaseURL), "http://192.168.0.10")
        XCTAssertEqual(defaults.integer(forKey: SettingsKey.ftpPort), 2222)
        XCTAssertEqual(defaults.string(forKey: SettingsKey.ftpUsername), "qa-user")
        XCTAssertEqual(defaults.string(forKey: SettingsKey.ftpPassword), "syntheticpw", "the FTP password is not regenerated")
        XCTAssertTrue(defaults.bool(forKey: SettingsKey.rawPairingEnabled))
        XCTAssertEqual(PhotoAccess.mode(defaults), .fullLibrary)
        XCTAssertFalse(defaults.bool(forKey: SettingsKey.importAlbumEnabled))
        XCTAssertEqual(defaults.string(forKey: SettingsKey.importAlbumTitle), "QA Imports")
    }

    // MARK: Cull Taste file of 12-14 (format 1)

    func testTasteFileOfTheFirstFormatIsRead() throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        encoder.outputFormatting = [.sortedKeys]
        var data = try encoder.encode(TasteStore.Header(taste: 1))
        data.append(0x0A)
        let decisions: [TasteDecision] = [.keptOverPick, .rejectedPick, .agreed, .favorite]
        for index in 0..<40 {
            let example = TasteExample.pair(kind: index % 2 == 0 ? .animal : .person, decision: decisions[index % decisions.count],
                                            chosen: ["sharpness": 0.8, "eyes": 1], passed: ["sharpness": 0.4, "eyes": 0],
                                            scoreDifference: 0.1, date: Date(timeIntervalSince1970: 1_765_300_000 + Double(index)), id: "old-\(index)")
            data.append(try encoder.encode(example))
            data.append(0x0A)
        }
        let parsed = try XCTUnwrap(TasteStore.parse(data), "a format-1 taste file is read")
        XCTAssertEqual(parsed.count, 40)
        let directory = root.appendingPathComponent("Preferences", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try data.write(to: directory.appendingPathComponent("taste.jsonl"))
        XCTAssertEqual(TasteStore(directory: directory).examples.count, 40, "the store reads the old file")
    }

    // MARK: Video editor projects of format 1

    func testVideoEditorProjectOfFormatOneOpensWithItsClipVolumes() throws {
        var project = EditorProject(title: "Old project")
        var clip = EditorClip.video(.file("/tmp/qa-missing.mov"), range: EditorTimeRange(start: .zero, duration: EditorTime(seconds: 4)),
                                    mediaDuration: EditorTime(seconds: 4))
        clip.audio.volume = 0.4
        clip.audio.muted = true
        project.clips = [clip, EditorClip.titleClip(EditorTitle(text: "Old"), duration: EditorTime(seconds: 2))]
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: EditorProjectCoding.encode(project)) as? [String: Any])
        object["schemaVersion"] = nil
        var clips = try XCTUnwrap(object["clips"] as? [[String: Any]])
        clips[0]["audio"] = nil
        clips[0]["volume"] = 0.4
        clips[0]["muted"] = true
        clips[1]["audio"] = nil
        object["clips"] = clips
        let store = EditorProjectStore(root: root.appendingPathComponent("Projects", isDirectory: true))
        let folder = store.folder(project.id)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try JSONSerialization.data(withJSONObject: object).write(to: folder.appendingPathComponent("project.json"))
        let loaded = try store.load(project.id)
        XCTAssertEqual(loaded.clips.count, 2)
        XCTAssertEqual(loaded.clips[0].audio.volume, 0.4, accuracy: 1e-9)
        XCTAssertTrue(loaded.clips[0].audio.muted)
        XCTAssertEqual(loaded.title, "Old project")
        XCTAssertEqual(store.list().count, 1, "listed in the project browser")
        // A project from a newer build is refused, not damaged.
        object["schemaVersion"] = EditorProject.currentSchemaVersion + 1
        let newer = try JSONSerialization.data(withJSONObject: object)
        try newer.write(to: folder.appendingPathComponent("project.json"))
        XCTAssertThrowsError(try store.load(project.id))
        XCTAssertEqual(try Data(contentsOf: folder.appendingPathComponent("project.json")), newer, "the newer file is left as it was")
    }
}
