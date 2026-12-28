import XCTest
import PDFKit
@testable import CameraTransfer

/// Review 1228 (Learn, camera guides, Fix Times, Match Locations, Trips, Wildlife Log): stored lists that must
/// never be lost or overwritten, and the results that must stay right. All data is synthetic.
final class LearnManualListSafetyTests: XCTestCase {
    private var directory: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("ManualSafety-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    private var manualsFolder: URL { directory.appendingPathComponent("Manuals") }
    private var listURL: URL { manualsFolder.appendingPathComponent("manuals.json") }

    private func addTwo() throws -> (LearnManual, LearnManual) {
        let library = LearnManualLibrary(directory: manualsFolder)
        let first = directory.appendingPathComponent("first.pdf")
        let second = directory.appendingPathComponent("second.pdf")
        try makeLearnTestPDF(title: "Test manual one", pages: ["Page one"], to: first)
        try makeLearnTestPDF(title: "Test manual two", pages: ["Page two", "Page three"], to: second)
        let a = try library.add(from: first, catalog: nil).manual
        let b = try library.add(from: second, catalog: nil).manual
        return (a, b)
    }

    /// One entry this build cannot read lost every manual: the list read as empty, tidying deleted every PDF and
    /// the next change wrote the empty list over the file.
    func testOneUnreadableEntryKeepsTheOthersAndTheirPDFs() throws {
        let (a, b) = try addTwo()
        // Damage the second entry (a required field missing).
        var elements = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: listURL)) as? [[String: Any]])
        let index = try XCTUnwrap(elements.firstIndex { $0["id"] as? String == b.id.uuidString })
        elements[index]["size"] = nil
        try JSONSerialization.data(withJSONObject: elements).write(to: listURL)

        let reopened = LearnManualLibrary(directory: manualsFolder)
        XCTAssertEqual(reopened.manuals().map(\.id), [a.id], "the readable manual is still listed")
        reopened.removeLeftovers()
        XCTAssertTrue(FileManager.default.fileExists(atPath: manualsFolder.appendingPathComponent(a.fileName).path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: manualsFolder.appendingPathComponent(b.fileName).path),
                      "the PDF of the entry that could not be read is not a leftover")

        reopened.setLastPage(a.id, page: 1)
        let saved = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: listURL)) as? [[String: Any]])
        XCTAssertEqual(saved.count, 2, "the unreadable entry is written back as it was")
        XCTAssertTrue(saved.contains { $0["id"] as? String == b.id.uuidString })
    }

    func testAnUnreadableListIsKeptAsideAndNothingIsRemoved() throws {
        let (a, b) = try addTwo()
        try Data("{ cut short".utf8).write(to: listURL)

        let reopened = LearnManualLibrary(directory: manualsFolder)
        XCTAssertTrue(reopened.manuals().isEmpty)
        reopened.removeLeftovers()
        XCTAssertTrue(FileManager.default.fileExists(atPath: manualsFolder.appendingPathComponent(a.fileName).path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: manualsFolder.appendingPathComponent(b.fileName).path))
        reopened.rename(a.id, to: "Renamed")
        XCTAssertEqual(try String(contentsOf: listURL, encoding: .utf8), "{ cut short", "never written over")
        XCTAssertTrue(FileManager.default.fileExists(atPath: manualsFolder.appendingPathComponent("manuals.unreadable.json").path))

        // A new manual can't be listed now: the add says so and leaves no copy behind.
        let third = directory.appendingPathComponent("third.pdf")
        try makeLearnTestPDF(title: "Test manual three", pages: ["Page"], to: third)
        XCTAssertThrowsError(try reopened.add(from: third, catalog: nil))
        let pdfs = try FileManager.default.contentsOfDirectory(atPath: manualsFolder.path).filter { $0.hasSuffix(".pdf") }
        XCTAssertEqual(Set(pdfs), [a.fileName, b.fileName])
    }

    /// A damaged PDF's outline that nests without end overflowed the stack.
    func testADeepOutlineStopsAtTheLimit() throws {
        let url = directory.appendingPathComponent("deep.pdf")
        try makeLearnTestPDF(title: "Deep", pages: ["One"], to: url)
        let document = try XCTUnwrap(PDFDocument(url: url))
        let page = try XCTUnwrap(document.page(at: 0))
        let root = PDFOutline()
        var parent = root
        for level in 0..<200 {
            let child = PDFOutline()
            child.label = "Level \(level)"
            child.destination = PDFDestination(page: page, at: .zero)
            parent.insertChild(child, at: 0)
            parent = child
        }
        document.outlineRoot = root
        let outline = LearnManualIndexStore.outline(of: document)
        XCTAssertEqual(outline.count, LearnManualIndexStore.outlineDepthLimit)
        XCTAssertLessThan(outline.map(\.depth).max() ?? 0, LearnManualIndexStore.outlineDepthLimit)
    }
}

final class WildlifeNotesSafetyTests: XCTestCase {
    private var directory: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("WildlifeNotes-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    /// A truncated notes file was read as no notes, then written over with the one note being saved.
    func testAnUnreadableFileIsKeptAsideBeforeANewNote() throws {
        let store = WildlifeLogStore(directory: directory)
        try Data(#"{"b1":{"notes":"Two herons"#.utf8).write(to: store.url)
        store.set(WildlifeNote(kind: .bird, notes: "New"), for: "b2")
        let aside = store.url.deletingPathExtension().appendingPathExtension("unreadable.json")
        XCTAssertEqual(try String(contentsOf: aside, encoding: .utf8), #"{"b1":{"notes":"Two herons"#)
        XCTAssertEqual(store.all()["b2"]?.notes, "New")

        // Unreadable again while the first is still kept aside: nothing is written over.
        try Data("garbage".utf8).write(to: store.url)
        store.set(WildlifeNote(notes: "Other"), for: "b3")
        XCTAssertEqual(try String(contentsOf: store.url, encoding: .utf8), "garbage")
    }

    func testANoteThisBuildCannotReadIsKept() throws {
        let store = WildlifeLogStore(directory: directory)
        try Data(#"{"b1":"not a note","b2":{"notes":"Fox"}}"#.utf8).write(to: store.url)
        XCTAssertEqual(store.all()["b2"]?.notes, "Fox")
        store.set(WildlifeNote(notes: "Owl"), for: "b3")
        let saved = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: store.url)) as? [String: Any])
        XCTAssertEqual(saved["b1"] as? String, "not a note")
        XCTAssertEqual(store.all()["b3"]?.notes, "Owl")
        store.set(nil, for: "b2")
        XCTAssertNil(store.all()["b2"])
    }

    /// Swiping the entry sheet away dropped typed notes and the species name.
    func testTypedNotesAreSavedOnlyWhenChanged() {
        let saved = WildlifeNote(kind: .bird, notes: "Old", species: "Heron", count: 2)
        XCTAssertNil(WildlifeLog.typed(saved, notes: "Old", species: " Heron "), "nothing changed: nothing to save")
        let typed = WildlifeLog.typed(saved, notes: "Two on the bank", species: "Heron")
        XCTAssertEqual(typed?.notes, "Two on the bank")
        XCTAssertEqual(typed?.kind, .bird, "the rest of the note stays")
        XCTAssertEqual(typed?.count, 2)
        XCTAssertNil(WildlifeLog.typed(nil, notes: "", species: ""))
        XCTAssertEqual(WildlifeLog.typed(nil, notes: "", species: "Fox")?.species, "Fox")
    }

    /// A note's bursts stay together when the grouping changes later.
    func testANotedEntryKeepsItsBursts() {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        let bursts = [
            WildlifeBurst(id: "a", date: start, frames: 5, kept: 1, kind: .bird, bestFrame: "x"),
            WildlifeBurst(id: "b", date: start.addingTimeInterval(600), frames: 5, kept: 1, kind: .bird, bestFrame: "y"),
        ]
        let entry = WildlifeLog.entries(bursts)[0]
        XCTAssertEqual(entry.bursts.map(\.id), ["a", "b"])
        let note = WildlifeLog.covering(WildlifeNote(notes: "Pair"), entry)
        // Later the rule would split them (here: a shorter gap).
        XCTAssertEqual(WildlifeLog.entries(bursts, gap: 60).count, 2)
        let regrouped = WildlifeLog.entries(bursts, notes: ["a": note], gap: 60)
        XCTAssertEqual(regrouped.map { $0.bursts.map(\.id) }, [["a", "b"]])
    }
}

final class TravelStoreReviewTests: XCTestCase {
    private var directory: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("TravelReview-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    private let base = Date(timeIntervalSince1970: 1_800_000_000)

    /// runs.json that exists but can't be read was taken as no runs and replaced by the new one.
    func testARunsFileThatCannotBeReadIsNeverReplaced() throws {
        let store = TravelChangeStore(directory: directory)
        let runsURL = directory.appendingPathComponent("runs.json")
        try Data("[]".utf8).write(to: runsURL)
        // It exists, and reading it fails (an atomic write could still replace it).
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: runsURL.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: runsURL.path) }
        guard (try? Data(contentsOf: runsURL)) == nil else { throw XCTSkip("this file system lets the file be read") }
        XCTAssertFalse(store.save(TravelRun(scopeTitle: "Test", items: [])), "nothing may be written to Photos")

        let metadataURL = directory.appendingPathComponent("metadata-changes.json")
        try Data("[]".utf8).write(to: metadataURL)
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: metadataURL.path)
        let metadata = MetadataChangeStore(fileURL: metadataURL)
        metadata.record(MetadataChangeRecord(sessionID: "s", kind: .location, locationChanges: [.init(assetID: "a", latitude: 1, longitude: 2)]))
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: metadataURL.path)
        XCTAssertEqual(try String(contentsOf: metadataURL, encoding: .utf8), "[]", "left alone")
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: runsURL.path)
        XCTAssertEqual(try String(contentsOf: runsURL, encoding: .utf8), "[]")
    }

    private func sampleRun() -> TravelRun {
        TravelRun(id: "run1", appliedAt: base, scopeTitle: "Import from TEST", sessionID: "s1", items: [
            TravelItemRecord(assetID: "p1", previousDate: base, appliedDate: base.addingTimeInterval(3600),
                             latitude: 10, longitude: 20, radiusMetres: 500, addedToAlbum: false),
            TravelItemRecord(assetID: "p2", previousDate: base, appliedDate: base.addingTimeInterval(7200),
                             latitude: nil, longitude: nil, radiusMetres: nil, addedToAlbum: false),
        ])
    }

    /// Undoing a Fix Times change in History left its run applied: later previews called those photos
    /// "changed by hand" and the estimated locations stayed marked.
    func testHistoryUndoUpdatesTheRun() throws {
        let store = TravelChangeStore(directory: directory)
        let run = sampleRun()
        XCTAssertTrue(store.save(run))
        var plan = TravelPlan()
        plan.changes = [
            TravelChange(id: "p1", previousDate: base, newDate: base.addingTimeInterval(3600), localOffsetApproximate: false,
                         location: TravelApproxLocation(latitude: 10, longitude: 20, radiusMetres: 500, method: .nearest, timeGap: 0)),
            TravelChange(id: "p2", previousDate: base, newDate: base.addingTimeInterval(7200), localOffsetApproximate: false),
        ]
        let records = TravelPhotoLibrary.historyRecords(run, plan: plan, sessionID: "s1")
        XCTAssertEqual(records.map(\.travelRunID), ["run1", "run1"])
        let times = try XCTUnwrap(records.first { $0.kind == .captureTime })
        XCTAssertNil(times.shiftMinutes, "two different shifts: none is named")
        XCTAssertEqual(times.title, "Fixed the capture time of 2 photos")
        let places = try XCTUnwrap(records.first { $0.kind == .location })

        XCTAssertEqual(store.approximateLocationIDs(), ["p1"])
        store.historyUndid(places)
        XCTAssertTrue(store.approximateLocationIDs().isEmpty, "the location History took back is no longer estimated here")
        XCTAssertEqual(store.runs().first?.state, .applied, "its times are still applied")
        XCTAssertEqual(store.runs().first?.dateCount, 2)

        store.historyUndid(times)
        XCTAssertEqual(store.runs().first?.state, .undone)
        XCTAssertEqual(store.runs().first?.dateCount, 0)
    }

    func testOneShiftForEveryPhotoIsNamed() {
        let run = TravelRun(id: "r", scopeTitle: "T", sessionID: "s", items: [
            TravelItemRecord(assetID: "p1", previousDate: base, appliedDate: base.addingTimeInterval(3600),
                             latitude: nil, longitude: nil, radiusMetres: nil, addedToAlbum: false),
        ])
        var plan = TravelPlan()
        plan.changes = [TravelChange(id: "p1", previousDate: base, newDate: base.addingTimeInterval(3600), localOffsetApproximate: false)]
        XCTAssertEqual(TravelPhotoLibrary.historyRecords(run, plan: plan, sessionID: "s").first?.shiftMinutes, 60)
    }

    /// Match Locations and Adjust Capture Time compared with this app's own imports and with locations only
    /// estimated before.
    func testPhoneSamplesLeaveOutImportsAndEstimates() {
        var undone = MetadataChangeRecord(sessionID: "s", kind: .location, locationChanges: [.init(assetID: "u", latitude: 1, longitude: 1)])
        undone.undoneAt = base
        let records = [
            MetadataChangeRecord(sessionID: "s", kind: .location, locationChanges: [.init(assetID: "m", latitude: 1, longitude: 1)]),
            undone,
            MetadataChangeRecord(sessionID: "s", kind: .captureTime, dateChanges: [.init(assetID: "t", previous: base, applied: base)]),
        ]
        XCTAssertEqual(TravelPhotoLibrary.notPhoneSamples(linked: ["l"], approximate: ["a"], records: records), ["l", "a", "m"])
    }

    func testDriftReadsWithoutZeroSeconds() {
        XCTAssertEqual(TravelWording.drift(60), "1 min fast")
        XCTAssertEqual(TravelWording.drift(-130), "2 min 10 s slow")
        XCTAssertEqual(TravelWording.drift(40), "40 s fast")
    }

    func testTheEXIFReadIgnoresDataAfterItEnds() {
        let state = TravelEXIFReader.ReadState()
        let chunk = Data(count: 1 << 20)
        // Reads are tried at growing sizes; past the maximum the read stops.
        for _ in 0..<(2 * TravelEXIFReader.maximum / chunk.count) { state.append(chunk) }
        // Enough was read before the cancel was known: it runs at once.
        let cancelled = expectation(description: "cancelled")
        state.setOnEnough { cancelled.fulfill() }
        wait(for: [cancelled], timeout: 1)
        XCTAssertNil(state.close())
        state.append(chunk)
        state.finish()
        XCTAssertNil(state.close())
    }
}

/// A library whose reading of phone photos runs until it is stopped.
private final class EndlessTimelineLibrary: TravelLibraryProviding, @unchecked Sendable {
    let sample = TravelSampleLibrary()
    private let lock = NSLock()
    private var _started = false
    private var _stopped = false
    var started: Bool { lock.lock(); defer { lock.unlock() }; return _started }
    var stopped: Bool { lock.lock(); defer { lock.unlock() }; return _stopped }

    func timeline(from start: Date, to end: Date, progress: @escaping @Sendable (String) -> Void) async -> TravelTimeline {
        lock.lock(); _started = true; lock.unlock()
        while !Task.isCancelled { try? await Task.sleep(nanoseconds: 10_000_000) }
        lock.lock(); _stopped = true; lock.unlock()
        return TravelTimeline(samples: [])
    }

    func items(_ scope: TravelScope) async -> [TravelItem] { await sample.items(scope) }
    func years() async -> [TravelYear] { await sample.years() }
    func suggestion(cameraKey: String) async -> CameraClockSuggestion? { nil }
    func apply(_ plan: TravelPlan, scopeTitle: String, sessionID: String?, useAlbum: Bool,
               progress: @escaping @Sendable (Int) -> Void) async throws -> TravelRun {
        try await sample.apply(plan, scopeTitle: scopeTitle, sessionID: sessionID, useAlbum: useAlbum, progress: progress)
    }
    func undo(_ run: TravelRun) async -> String { "" }
    func redo(_ run: TravelRun) async -> String { "" }
}

@MainActor
final class TravelPreviewStopTests: XCTestCase {
    /// Leaving Fix Times kept reading phone photos (seconds each) in the background.
    func testStoppingThePreviewStopsTheReading() async throws {
        let library = EndlessTimelineLibrary()
        let model = TravelTimesModel(library: library, mode: .library,
                                     defaults: try XCTUnwrap(UserDefaults(suiteName: "travel-preview-stop")), clocks: [:])
        model.startPreview()
        for _ in 0..<300 where !library.started { try await Task.sleep(nanoseconds: 10_000_000) }
        XCTAssertTrue(library.started)
        model.stopPreview()
        for _ in 0..<300 where !library.stopped || model.phase != .idle { try await Task.sleep(nanoseconds: 10_000_000) }
        XCTAssertTrue(library.stopped)
        XCTAssertEqual(model.phase, .idle)
        XCTAssertNil(model.plan)
    }
}

final class TripNameReviewTests: XCTestCase {
    private func day(_ text: String) -> TripDayFacts {
        var facts = TripDayFacts(day: BestDayKey(text: text)!)
        facts.imported = 5
        return facts
    }

    /// A trip named while it started on 12 Dec lost its name once photos from 11 Dec were added.
    func testANameSurvivesAnEarlierFirstDay() {
        var edits = TripEdits()
        let trip = TripGrouping.group([day("2026-12-12"), day("2026-12-13")])[0]
        edits.rename(trip, to: "Coast")
        let longer = TripGrouping.group([day("2026-12-11"), day("2026-12-12"), day("2026-12-13")], edits: edits)
        XCTAssertEqual(longer.count, 1)
        XCTAssertEqual(longer[0].name, "Coast")

        // Renaming moves it to the new first day; no name is left behind.
        edits.rename(longer[0], to: "Coast week")
        XCTAssertEqual(edits.names, ["2026-12-11": "Coast week"])
    }

    func testSplittingKeepsTheNameOnTheEarlierPart() {
        let days = [day("2026-12-11"), day("2026-12-12"), day("2026-12-13")]
        var edits = TripEdits()
        edits.names["2026-12-12"] = "Coast"   // kept from when the trip started on 12 Dec
        let trip = TripGrouping.group(days, edits: edits)[0]
        edits.split(trip, before: BestDayKey(text: "2026-12-13")!)
        let trips = TripGrouping.group(days, edits: edits)
        XCTAssertEqual(trips.map(\.name), [nil, "Coast"])
    }
}

@MainActor
final class TripsModelReloadTests: XCTestCase {
    /// Coming back to Trips read edits.json again, and a save still on its way brought back the older edits.
    func testEditsAreNotReadAgainOverNewerOnes() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("TripsReload-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = TripEditsStore(directory: folder)
        let model = TripsModel(store: store)
        await model.load()
        var facts = TripDayFacts(day: BestDayKey(text: "2026-12-12")!)
        facts.imported = 3
        model.rename(Trip(days: [facts]), to: "Coast")
        try await Task.sleep(nanoseconds: 300_000_000)
        // An older file (the save not yet written when the list came back).
        XCTAssertTrue(store.save(TripEdits()))
        await model.load()
        XCTAssertEqual(model.edits.names["2026-12-12"], "Coast")
    }
}

final class LearnReadOnceTests: XCTestCase {
    /// Two reads at once (the Learn tab and the overnight run) counted the same photos twice.
    func testReadsRunOneAfterAnother() async {
        let gate = LearnSerialGate()
        let log = LogBox()
        let first = gate.enqueue {
            log.add("first start")
            try? await Task.sleep(nanoseconds: 200_000_000)
            log.add("first end")
        }
        let second = gate.enqueue { log.add("second start") }
        _ = await (first.value, second.value)
        XCTAssertEqual(log.lines, ["first start", "first end", "second start"])
    }

    /// The read marks and the profile are written in one step.
    func testAChunkIsMarkedReadWithItsCounts() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("LearnCommit-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = LearnStore(directory: folder)
        store.commit(read: ["id-1", "id-2"], countedShots: [7]) { $0.unreadPhotos = 3 }
        let reopened = LearnStore(directory: folder)
        XCTAssertTrue(reopened.hasRead("id-1"))
        XCTAssertTrue(reopened.hasCountedShot(7))
        XCTAssertEqual(reopened.load().unreadPhotos, 3)
    }

    /// After many photos were deleted, the read list outnumbered the library and Read More was hidden.
    @MainActor
    func testUnreadCountIsTheLastReadsCount() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("LearnUnread-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = LearnStore(directory: folder)
        store.markRead((0..<150).map { "deleted-\($0)" })
        store.update { $0.libraryPhotoCount = 100; $0.unreadPhotos = 20 }
        let model = LearnModel(store: store, library: LearnManualLibrary(directory: folder.appendingPathComponent("Manuals")))
        model.load()
        XCTAssertEqual(model.unreadInLibrary, 20)
    }
}

private final class LogBox: @unchecked Sendable {
    private let lock = NSLock()
    private var _lines: [String] = []
    var lines: [String] { lock.lock(); defer { lock.unlock() }; return _lines }
    func add(_ line: String) { lock.lock(); _lines.append(line); lock.unlock() }
}
