import XCTest
import CoreGraphics
import UIKit
@testable import CameraTransfer

/// A Photos-like destination whose change can be committed and still reported as failed, or refused at
/// commit, with add-only access (the app cannot look into Photos). Counts every real add per unit.
private final class UncertainPhotos: ImportDestination, @unchecked Sendable {
    enum Failure { case none, commitThenFail, refuseAtCommit, handedThenRefuse, refuseBeforeHanding, accessDenied, photosFull }

    let kind: ImportDestinationKind = .photos
    let keepsStagedFiles = false
    let supportsBatch = true
    private let lock = NSLock()
    private var counter = 0
    private(set) var adds: [String: Int] = [:]
    var failure: Failure = .none
    /// Only this change (0 = the first) fails as `failure` says; nil: every change does.
    var failingCall: Int?
    /// Every change from this one on fails as `failure` says (access turned off and left off).
    var failingFrom: Int?
    var canRead = false
    private var assets: Set<String> = []
    private var calls = 0
    /// Called when a change fails (before it throws): a test locks the phone here.
    var onFail: (() -> Void)?

    func deliver(_ unit: ImportUnit, stagedFiles: [URL], camera: CameraModel?) async throws -> ImportReceipt {
        let receipts = try await deliverBatch([ImportDeliveryRequest(unit: unit, stagedFiles: stagedFiles, camera: camera)],
                                              willCommit: { _ in })
        return receipts[unit.id] ?? ImportReceipt()
    }

    func deliverBatch(_ batch: [ImportDeliveryRequest],
                      willCommit: @escaping ([String: String]) -> Void) async throws -> [String: ImportReceipt] {
        let ids = batch.map(\.unit.id)
        var identifiers: [String: String] = [:]
        let call: Int = lock.withLock {
            for id in ids {
                counter += 1
                identifiers[id] = "asset-\(counter)"
            }
            calls += 1
            return calls - 1
        }
        let failure = failingFrom.map { call >= $0 ? self.failure : .none }
            ?? failingCall.map { $0 == call ? self.failure : .none } ?? self.failure
        if failure != .none { onFail?() }
        if failure == .refuseBeforeHanding {
            throw NSError(domain: "PHPhotosErrorDomain", code: -1, userInfo: [NSLocalizedDescriptionKey: "The operation couldn't be completed"])
        }
        willCommit(identifiers)
        switch failure {
        case .handedThenRefuse, .refuseBeforeHanding:
            throw NSError(domain: "PHPhotosErrorDomain", code: -1, userInfo: [NSLocalizedDescriptionKey: "The operation couldn't be completed"])
        case .accessDenied:
            throw NSError(domain: "PHPhotosErrorDomain", code: 3311, userInfo: [NSLocalizedDescriptionKey: "Access denied"])
        case .photosFull:
            throw NSError(domain: "PHPhotosErrorDomain", code: 3305, userInfo: [NSLocalizedDescriptionKey: "Not enough space"])
        case .refuseAtCommit:
            throw NSError(domain: "PHPhotosErrorDomain", code: 3302, userInfo: [NSLocalizedDescriptionKey: "Invalid resource"])
        case .commitThenFail, .none:
            lock.withLock {
                for id in ids { adds[id, default: 0] += 1 }
                assets.formUnion(identifiers.values)
            }
        }
        if failure == .commitThenFail {
            throw NSError(domain: "PHPhotosErrorDomain", code: -1, userInfo: [NSLocalizedDescriptionKey: "The operation couldn't be completed"])
        }
        return identifiers.mapValues { ImportReceipt(assetIdentifier: $0, files: []) }
    }

    func assetExists(_ identifier: String) -> Bool? { canRead ? lock.withLock { assets.contains(identifier) } : nil }

    /// An asset Photos already holds (added earlier, outside this test's adds).
    func seed(_ identifier: String) { lock.withLock { _ = assets.insert(identifier) } }
}

/// A card whose listing waits until the test lets it finish.
private final class GatedSource: ImportSource, @unchecked Sendable {
    let id = "gated"
    let displayName = "CARD_G"
    let kindLabel = "Test source"
    let supportsDelete = false
    let items: [ImportItem]
    private let lock = NSLock()
    private var waiting: CheckedContinuation<Void, Never>?
    private var released = false
    private(set) var started = false

    init(items: [ImportItem]) { self.items = items }

    func release() {
        let continuation: CheckedContinuation<Void, Never>? = lock.withLock {
            released = true
            defer { waiting = nil }
            return waiting
        }
        continuation?.resume()
    }

    var hasStarted: Bool { lock.withLock { started } }

    func listItems(progress: @escaping (Int) -> Void) async throws -> [ImportItem] {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            let now: Bool = lock.withLock {
                started = true
                if released { return true }
                waiting = continuation
                return false
            }
            if now { continuation.resume() }
        }
        return items
    }

    func enrich(_ items: [ImportItem], update: @escaping ([ImportItem]) -> Void) async {}
    func thumbnail(for item: ImportItem, maxPixelSize: Int) async -> CGImage? { nil }
    func metadata(for item: ImportItem) async -> ImportMetadata? { nil }
    func copyOriginal(_ item: ImportItem, to destination: URL, progress: @escaping (Int64) -> Void) async throws {
        throw ImportSourceError.notAvailable(displayName)
    }
    func delete(_ items: [ImportItem]) async -> ImportDeleteReport { ImportDeleteReport() }
}

final class ImportHangAndRecordTests: XCTestCase {
    private var directory: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("hang-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    private func makeSource(_ count: Int) -> InMemoryImportSource {
        var items: [ImportItem] = []
        var files: [String: Data] = [:]
        for index in 0..<count {
            let name = String(format: "IMG_%04d.JPG", index + 1)
            let data = Data(repeating: UInt8(index + 1), count: 200 + index)
            let item = ImportItem(id: "DCIM/100/" + name, filename: name, relativePath: "DCIM/100/" + name, kind: .photo,
                                  size: Int64(data.count), captureDate: Date(timeIntervalSince1970: 1_700_000_000 + Double(index * 5)))
            items.append(item)
            files[item.id] = data
        }
        return InMemoryImportSource(items: items, files: files)
    }

    private func makeEngine(_ source: ImportSource, _ destination: ImportDestination, ledger: ImportLedger? = nil) -> ImportEngine {
        let engine = ImportEngine(source: source, destination: destination,
                                  journal: ImportJournal(directory: directory.appendingPathComponent("journal")),
                                  ledger: ledger ?? ImportLedger(fileURL: directory.appendingPathComponent("ledger.jsonl")),
                                  log: ImportLog(fileURL: directory.appendingPathComponent("log.txt")),
                                  stagingRoot: directory.appendingPathComponent("staging"), freeSpace: { nil })
        engine.inFlightRecheckDelays = [0.01]
        engine.readRetry = .immediate
        engine.readSleep = { _ in }
        engine.sleep = { _ in }
        engine.appFacts = { ImportAppFacts(inForeground: true, screenLocked: false) }
        return engine
    }

    // MARK: 1. A camera that never answers

    func testOpeningACameraThatNeverAnswersEndsWithAPlainReason() async {
        let started = Date()
        do {
            try await DeviceRequestTimeout.openSession(name: "CAMERA", limit: 0.1) { _ in /* never answers */ }
            XCTFail("a camera that never answers must not be waited for for ever")
        } catch let timeout as DeviceRequestTimeout {
            XCTAssertEqual(timeout.request, .openSession)
            let text = timeout.errorDescription ?? ""
            XCTAssertTrue(text.contains("CAMERA did not answer"), text)
            // The empty grid then says it could not read the card, with Try Again.
            let empty = ImportEmptyWording.status(sourceName: "CAMERA", listFailure: CameraError.userMessage(for: timeout, baseURL: nil),
                                                  found: 0, expectedOnCard: 0)
            XCTAssertEqual(empty.action, .readAgain)
        } catch {
            XCTFail("unexpected \(error)")
        }
        XCTAssertLessThan(Date().timeIntervalSince(started), 3)
    }

    func testOpeningACameraPassesItsAnswerThroughAndIgnoresALateOne() async throws {
        try await DeviceRequestTimeout.openSession(name: "CAMERA", limit: 5) { answer in answer(nil) }
        let refused = NSError(domain: "com.apple.ImageCaptureCore", code: -9934)
        do {
            try await DeviceRequestTimeout.openSession(name: "CAMERA", limit: 5) { answer in answer(refused) }
            XCTFail("the camera's own error is passed on")
        } catch {
            XCTAssertEqual((error as NSError).code, -9934)
        }
        var late: ((Error?) -> Void)?
        do {
            try await DeviceRequestTimeout.openSession(name: "CAMERA", limit: 0.05) { answer in late = answer }
            XCTFail("no answer in time")
        } catch {
            XCTAssertTrue(error is DeviceRequestTimeout)
        }
        late?(nil)  // A late answer after the timeout changes nothing (and never resumes twice).
    }

    func testDeletingOnACameraThatNeverAnswersEnds() async {
        let started = Date()
        let error = await DeviceRequestTimeout.delete(name: "CAMERA", count: 3, limit: 0.1) { _ in }
        XCTAssertEqual((error as? DeviceRequestTimeout)?.request, .delete)
        XCTAssertLessThan(Date().timeIntervalSince(started), 3)
        let answered = await DeviceRequestTimeout.delete(name: "CAMERA", count: 3, limit: 5) { answer in answer(nil) }
        XCTAssertNil(answered)
        XCTAssertGreaterThan(DeviceRequestTimeout.deleteLimit(count: 500), DeviceRequestTimeout.deleteLimit(count: 1))
    }

    // MARK: 2. A listing cut short is never "Nothing new"

    func testACutShortListingNeverSaysNothingNewOnTheEmptyGrid() {
        for found in [0, 12] {
            let status = ImportEmptyWording.status(sourceName: "CARD_A", listFailure: nil, found: found, expectedOnCard: found == 0 ? 3 : 0,
                                                   incompletePercent: 40)
            XCTAssertNotEqual(status.title, "Nothing new to import", "\(found)")
            XCTAssertNotEqual(status.title, "No photos or videos found", "\(found)")
            XCTAssertFalse(status.title.contains("shows no photos"), "\(found)")
            XCTAssertTrue(status.message?.contains("40%") == true, status.message ?? "")
            XCTAssertEqual(status.action, .readAgain)
        }
        // Complete listings keep their wording.
        XCTAssertEqual(ImportEmptyWording.status(sourceName: "CARD_A", listFailure: nil, found: 12, expectedOnCard: 0).title,
                       "Nothing new to import")
    }

    func testACutShortListingNeverSaysNothingNewInTheStatus() throws {
        var input = ImportStatusInput(cardName: "CARD_A")
        input.stage = .ended
        input.total = 4
        input.added = 4
        input.alreadyInPhotos = 4
        input.incompleteListing = 35
        let block = try XCTUnwrap(ImportStatusWording.block(input))
        XCTAssertNotEqual(block.status, .nothingNew, block.title)
        XCTAssertFalse(block.title.lowercased().contains("nothing new"), block.title)
        XCTAssertTrue(block.title.contains("35%"), block.title)
        XCTAssertEqual(block.button, .readAgain)
        input.incompleteListing = nil
        XCTAssertEqual(ImportStatusWording.block(input)?.status, .nothingNew)
    }

    // MARK: 3. Coming back after a brief inactive spell is a return

    func testComingBackFromControlCenterRecordsTheReturn() {
        let t0 = Date(timeIntervalSince1970: 1_000)
        var facts = ImportAppFacts(inForeground: true, screenLocked: false, returnedAt: nil)
        facts.apply(.willResignActive, at: t0)
        XCTAssertTrue(ImportAwayPolicy.isAway(facts))
        facts.apply(.becameActive, at: t0.addingTimeInterval(4))
        XCTAssertEqual(facts.returnedAt, t0.addingTimeInterval(4), "Control Center never sends the app to the background")
        // A card that dropped while Control Center was open gets the same moment to come back.
        XCTAssertTrue(ImportAwayPolicy.holdsCardRead(.sourceDisconnected, unknownItem: false, facts: facts,
                                                     now: t0.addingTimeInterval(10)))
        // Launching is not a return: the app is read as not in front while it launches, then becomes active.
        var launched = ImportAppFacts(inForeground: false, screenLocked: false, returnedAt: nil)
        launched.apply(.becameActive, at: t0)
        XCTAssertNil(launched.returnedAt, "a launch would hold every card failure for 45 s")
        XCTAssertFalse(ImportAwayPolicy.holdsCardRead(.sourceDisconnected, unknownItem: false, facts: launched, now: t0.addingTimeInterval(1)))
        // An old return is not refreshed by being active again without leaving.
        facts.apply(.becameActive, at: t0.addingTimeInterval(100))
        XCTAssertEqual(facts.returnedAt, t0.addingTimeInterval(4))
        // The full trip through the background still counts.
        facts.apply(.willResignActive, at: t0.addingTimeInterval(200))
        facts.apply(.enteredBackground, at: t0.addingTimeInterval(201))
        facts.apply(.willEnterForeground, at: t0.addingTimeInterval(300))
        facts.apply(.becameActive, at: t0.addingTimeInterval(300.2))
        XCTAssertEqual(facts.returnedAt, t0.addingTimeInterval(300.2))
        facts.apply(.locked, at: t0.addingTimeInterval(400))
        XCTAssertTrue(ImportAwayPolicy.isAway(facts))
        facts.apply(.unlocked, at: t0.addingTimeInterval(500))
        XCTAssertEqual(facts.returnedAt, t0.addingTimeInterval(500))
        XCTAssertFalse(ImportAwayPolicy.isAway(facts))
    }

    // MARK: 4. The record of an import cannot be written

    /// A ledger whose file cannot be written: a folder stands where the file goes (removing it heals it).
    private func brokenLedgerURL() throws -> URL {
        let url = directory.appendingPathComponent("ledger.jsonl")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    func testAFailedRecordIsNotAFailedPhotoAndNeverLeadsToASecondCopy() async throws {
        let url = try brokenLedgerURL()
        let ledger = ImportLedger(fileURL: url)
        let source = makeSource(3)
        let destination = UncertainPhotos()
        destination.canRead = true
        let engine = makeEngine(source, destination, ledger: ledger)
        let units = ImportPlanner.units(for: source.items, options: ImportOptions())
        let begun = try engine.begin(units: units, options: ImportOptions())
        let (summary, after) = await engine.run(state: begun, units: units, isCancelled: { false }, onProgress: { _, _ in })
        XCTAssertEqual(summary.imported, 3)
        XCTAssertTrue(summary.failed.isEmpty, "they are in Photos; never reported as could not be added: \(summary.failed)")
        XCTAssertEqual(summary.notRecorded, 3)
        XCTAssertFalse(summary.isSuccess, "a run whose record is missing is never claimed a success")
        XCTAssertTrue(ledger.hasUnsaved)

        // The screen says they are in Photos, never that they could not be added, and is not Done.
        var input = ImportStatusInput(cardName: "CARD_A")
        input.stage = .ended
        input.total = 3
        input.added = 3
        input.newlyAdded = summary.imported
        input.notRecorded = summary.notRecorded
        input.failed = summary.failed.count
        let block = try XCTUnwrap(ImportStatusWording.block(input))
        XCTAssertNotEqual(block.status, .done)
        XCTAssertNotEqual(block.status, .partlyDone)
        XCTAssertFalse(block.sentences.joined().contains("could not be added"), "\(block.sentences)")
        XCTAssertTrue(block.sentences.first?.contains("in Photos") == true, "\(block.sentences)")
        let note = try XCTUnwrap(ImportNotificationWording.content(card: "CARD_A", block: block, input: input))
        XCTAssertFalse(note.body.contains("stopped"), "it did not stop: \(note.body)")

        // The same card imported again in this launch: nothing added twice.
        let again = makeEngine(source, destination, ledger: ledger)
        let second = try again.begin(units: units, options: ImportOptions())
        let (summary2, _) = await again.run(state: second, units: units, isCancelled: { false }, onProgress: { _, _ in })
        XCTAssertEqual(summary2.imported, 0)
        XCTAssertEqual(summary2.skippedAlreadyImported, 3)
        XCTAssertTrue(destination.adds.values.allSatisfy { $0 == 1 }, "\(destination.adds)")

        // After a relaunch (the record is still unwritten), the journal writes it before the same card is
        // imported a third time.
        try FileManager.default.removeItem(at: url)
        let relaunched = ImportLedger(fileURL: url)
        XCTAssertFalse(relaunched.hasUnsaved)
        XCTAssertTrue(ImporterModel.ledgerRestored(from: after, ledger: relaunched))
        XCTAssertEqual(relaunched.entries().count, 3)
        let third = makeEngine(source, destination, ledger: relaunched)
        let begunThird = try third.begin(units: units, options: ImportOptions())
        let (summary3, _) = await third.run(state: begunThird, units: units, isCancelled: { false }, onProgress: { _, _ in })
        XCTAssertEqual(summary3.imported, 0)
        XCTAssertTrue(destination.adds.values.allSatisfy { $0 == 1 }, "\(destination.adds)")
        // Restoring again adds nothing.
        XCTAssertEqual(try relaunched.restore(from: after), 0)
    }

    func testAnUnsavedRecordIsWrittenWithTheNextAppend() throws {
        let url = try brokenLedgerURL()
        let ledger = ImportLedger(fileURL: url)
        let item = ImportItem(id: "DCIM/100/A.JPG", filename: "A.JPG", relativePath: "DCIM/100/A.JPG", kind: .photo, size: 10,
                              captureDate: Date(timeIntervalSince1970: 1_700_000_000))
        let entry = ImportLedger.Entry(identity: item.identity, importedAt: Date(), destination: .photos)
        XCTAssertThrowsError(try ledger.append([entry]))
        XCTAssertEqual(ledger.identities(forImportTo: .photos).count, 1, "counts as imported in this launch")
        try FileManager.default.removeItem(at: url)
        let other = ImportItem(id: "DCIM/100/B.JPG", filename: "B.JPG", relativePath: "DCIM/100/B.JPG", kind: .photo, size: 11,
                               captureDate: Date(timeIntervalSince1970: 1_700_000_001))
        try ledger.append([ImportLedger.Entry(identity: other.identity, importedAt: Date(), destination: .photos)])
        XCTAssertFalse(ledger.hasUnsaved)
        XCTAssertEqual(ImportLedger(fileURL: url).entries().count, 2, "both on disk")
    }

    // MARK: 5. Add-only access: a Photos error after the change was handed over

    func testAPhotosErrorWithAddOnlyAccessNeverLeadsToASecondCopy() async throws {
        for (mode, batch) in [(ImportPipelineMode.oneAtATime, 1), (.oneAtATime, 2), (.pipelined, 2), (.pipelined, 1)] {
            try? FileManager.default.removeItem(at: directory)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let source = makeSource(4)
            let destination = UncertainPhotos()
            destination.failure = .commitThenFail
            let engine = makeEngine(source, destination)
            engine.batchUnits = batch
            let units = ImportPlanner.units(for: source.items, options: ImportOptions())
            let begun = try engine.begin(units: units, options: ImportOptions())
            let (first, after) = await engine.run(state: begun, units: units, mode: mode, isCancelled: { false }, onProgress: { _, _ in })
            XCTAssertTrue(destination.adds.values.allSatisfy { $0 == 1 }, "\(mode) \(batch): one try per photo: \(destination.adds)")
            XCTAssertEqual(first.failed.count, 4, "\(mode) \(batch)")
            for unit in units {
                XCTAssertTrue(after.mayAlreadyBeInDestination.contains(unit.id), "\(mode) \(batch) \(unit.id): \(after.status(of: unit.id))")
            }
            // Try Again never adds a second copy on its own.
            destination.failure = .none
            let (retry, _) = await engine.run(state: after, units: units, includeFailed: true, mode: mode,
                                              isCancelled: { false }, onProgress: { _, _ in })
            XCTAssertTrue(destination.adds.values.allSatisfy { $0 == 1 }, "\(mode) \(batch): \(destination.adds)")
            XCTAssertEqual(retry.imported, 0, "\(mode) \(batch)")
            XCTAssertEqual(retry.failed.first?.reason, ImportDuplicateGuard.notRetriedReason)
        }
    }

    func testAChangePhotosRefusedIsStillTriedAgain() async throws {
        let source = makeSource(2)
        let destination = UncertainPhotos()
        destination.failure = .refuseAtCommit
        let engine = makeEngine(source, destination)
        let units = ImportPlanner.units(for: source.items, options: ImportOptions())
        let begun = try engine.begin(units: units, options: ImportOptions())
        let (first, after) = await engine.run(state: begun, units: units, isCancelled: { false }, onProgress: { _, _ in })
        XCTAssertEqual(first.failed.count, 2)
        XCTAssertTrue(after.mayAlreadyBeInDestination.isEmpty, "Photos refused the change: nothing of it is in Photos")
        destination.failure = .none
        let (retry, _) = await engine.run(state: after, units: units, includeFailed: true, isCancelled: { false }, onProgress: { _, _ in })
        XCTAssertEqual(retry.imported, 2)
        XCTAssertTrue(destination.adds.values.allSatisfy { $0 == 1 }, "\(destination.adds)")
    }

    // MARK: Time left after a skip of many files at once

    func testASkipOfHalfTheCardIsNeverTakenForSpeed() {
        // A resume: half of 100 GB was copied before (skipped in the first second), the card then reads
        // 50 MB a second, so about 1,000 s of reading are left; Photos takes the copies already here fast.
        let start = Date(timeIntervalSinceReferenceDate: 0)
        let total: Int64 = 100_000_000_000
        let half: Int64 = 50_000_000_000
        var left = ImportStageTimeLeft()
        for tick in 0...240 {
            let t = Double(tick)
            let card = t < 1 ? 0 : half + Int64((t - 1) * 50_000_000)
            let photos = min(card, Int64(t * 500_000_000))
            left.add(cardBytesDone: card, photosBytesDone: photos, bytesTotal: total, cardFinished: false,
                     at: start.addingTimeInterval(t), cardBytesSkipped: t < 1 ? 0 : half, photosBytesSkipped: 0)
            let trulyLeft = Double(total - card) / 50_000_000
            if let seconds = left.seconds, trulyLeft > 300 {
                XCTAssertGreaterThan(seconds, trulyLeft / 3, "at \(tick) s: \(left.text) with \(Int(trulyLeft)) s of reading left")
                XCTAssertNotEqual(left.text, "Less than a minute left", "at \(tick) s")
            }
        }
        XCTAssertNotNil(left.seconds)
    }

    func testTheEngineReportsWhatItSkippedWithoutWork() async throws {
        let source = makeSource(4)
        let destination = UncertainPhotos()
        destination.canRead = true
        let ledger = ImportLedger(fileURL: directory.appendingPathComponent("ledger.jsonl"))
        let units = ImportPlanner.units(for: source.items, options: ImportOptions())
        // The first photo was imported before (in the ledger).
        try ledger.append(units[0].items.map { ImportLedger.Entry(identity: $0.identity, importedAt: Date(), destination: .photos) })
        let engine = makeEngine(source, destination, ledger: ledger)
        let begun = try engine.begin(units: units, options: ImportOptions())
        var last = ImportProgressSnapshot()
        let lock = NSLock()
        let (summary, _) = await engine.run(state: begun, units: units, isCancelled: { false }, onProgress: { snapshot, _ in
            lock.withLock { if snapshot.sequence >= last.sequence { last = snapshot } }
        })
        XCTAssertEqual(summary.skippedAlreadyImported, 1)
        let final = lock.withLock { last }
        XCTAssertEqual(final.cardBytesSkipped, units[0].totalSize)
        XCTAssertEqual(final.bytesSkipped, units[0].totalSize)
        XCTAssertEqual(final.bytesDone, final.bytesTotal)
    }

    // MARK: A connected card whose list lacks photos is never "disconnected"

    @MainActor
    func testACardWhoseListLacksPhotosIsNotCalledDisconnectedOrNotFoundWhenTheListWasCutShort() async throws {
        for cutShort in [false, true] {
            try? FileManager.default.removeItem(at: directory)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let full = makeSource(2)
            let units = ImportPlanner.units(for: full.items, options: ImportOptions())
            let destination = UncertainPhotos()
            destination.canRead = true
            let begun = try makeEngine(full, destination).begin(units: units, options: ImportOptions())
            // The card lists only the first photo now.
            let listed = InMemoryImportSource(items: [full.items[0]], files: [full.items[0].id: full.files[full.items[0].id]!])
            listed.incompleteListingPercent = cutShort ? 50 : nil
            let model = ImporterModel()
            model.engineFactory = { [unowned self] source, _ in self.makeEngine(source, destination) }
            model.useExtraSource(listed)
            await model.untilIdle()
            model.unfinishedSessions = [begun]
            model.pendingResume = begun
            model.resume(begun)
            await model.untilIdle()
            let block = try XCTUnwrap(model.statusBlock, "\(cutShort)")
            let text = ([block.title] + block.sentences).joined(separator: " ")
            XCTAssertFalse(text.contains("Reconnect"), "\(cutShort): the card is connected: \(text)")
            XCTAssertFalse(text.contains("was disconnected"), "\(cutShort): \(text)")
            if cutShort {
                XCTAssertFalse(text.contains("not found"), text)
                XCTAssertTrue(block.title.contains("50%"), block.title)
            }
            XCTAssertEqual(block.button, .readAgain, "\(cutShort)")
            XCTAssertEqual(destination.adds.count, 1, "\(cutShort)")
        }
    }

    // MARK: The clock set back during an import

    func testAClockSetBackDoesNotFreezeTheTimeLeft() {
        let start = Date(timeIntervalSinceReferenceDate: 100_000)
        var estimate = TimeEstimate()
        var done = 0.0
        for second in 0...60 {
            done = Double(second) * 10
            estimate.add(done: done, total: 10_000, at: start.addingTimeInterval(Double(second)))
        }
        XCTAssertNotNil(estimate.shownSeconds)
        // The clock goes back an hour; the work goes on at the same speed.
        let back = start.addingTimeInterval(61 - 3_600)
        for second in 0...120 {
            done = Double(61 + second) * 10
            estimate.add(done: done, total: 10_000, at: back.addingTimeInterval(Double(second)))
        }
        let trulyLeft = (10_000 - done) / 10
        let shown = try? XCTUnwrap(estimate.shownSeconds)
        XCTAssertLessThan(abs((shown ?? 0) - trulyLeft), 60, "the figure follows the work after the clock change: \(String(describing: shown)) vs \(trulyLeft)")
    }

    // MARK: Progress that cannot be saved

    func testAJournalThatCannotBeWrittenForLackOfSpaceSaysSo() throws {
        let full = NSError(domain: NSCocoaErrorDomain, code: NSFileWriteOutOfSpaceError)
        XCTAssertEqual(ImportEngine.journalFailureCause(full), .storageFull(needed: nil, free: nil))
        let other = NSError(domain: NSCocoaErrorDomain, code: NSFileNoSuchFileError)
        if case .unknown = ImportEngine.journalFailureCause(other) {} else { XCTFail("other errors stay themselves") }
        XCTAssertEqual(ImportStopReason.resolve(cancelled: false, request: nil, stopCause: ImportEngine.journalFailureCause(full)), .storageFull)
    }

    func testAnImportThatStoppedForAnotherReasonNeverSaysTheAppWasClosed() throws {
        var input = ImportStatusInput(cardName: "CARD_A")
        input.stage = .ended
        input.total = 10
        input.added = 4
        input.pauseCause = ImportStatusWording.pauseCause(.interrupted)
        let block = try XCTUnwrap(ImportStatusWording.block(input))
        XCTAssertFalse(block.sentences.joined(separator: " ").contains("app was closed"), "\(block.sentences)")
        XCTAssertEqual(block.button, .resume)
        input.pauseCause = ImportStatusWording.pauseCause(.appEnded)
        XCTAssertTrue(ImportStatusWording.block(input)?.sentences.first?.contains("app was closed") == true)
    }

    func testAnUnwritableJournalNeverEndsAsTheAppWasClosed() async throws {
        let source = makeSource(3)
        let destination = UncertainPhotos()
        destination.canRead = true
        let engine = makeEngine(source, destination)
        let units = ImportPlanner.units(for: source.items, options: ImportOptions())
        let state = try engine.begin(units: units, options: ImportOptions())
        let record = directory.appendingPathComponent("journal").appendingPathComponent(ImportJournal.folderName(state.header.sessionID))
        source.beforeCopy = { item in
            if item.filename == "IMG_0002.JPG" { try? FileManager.default.removeItem(at: record) }
        }
        let (summary, after) = await engine.run(state: state, units: units, mode: .oneAtATime, isCancelled: { false }, onProgress: { _, _ in })
        XCTAssertNotNil(summary.stopReason)
        var input = ImportStatusInput(cardName: "CARD_A")
        input.stage = .ended
        input.total = units.count
        input.added = ImportJournalCounts(after).added
        input.pauseCause = ImportStatusWording.pauseCause(summary.stopReason)
        let block = try XCTUnwrap(ImportStatusWording.block(input))
        XCTAssertFalse(block.sentences.joined(separator: " ").contains("app was closed"), "\(block.sentences)")
    }

    // MARK: A card pulled out while it is read

    @MainActor
    func testACardPulledOutWhileItIsReadLeavesNoFilesOnTheScreen() async throws {
        let source = GatedSource(items: makeSource(3).items)
        let model = ImporterModel()
        model.useExtraSource(source)
        for _ in 0..<2_000 where !source.hasStarted { await Task.yield() }
        XCTAssertTrue(source.hasStarted)
        XCTAssertTrue(model.isScanning)
        model.useExtraSource(nil)  // pulled out
        source.release()           // its listing ends late
        await model.untilIdle()
        for _ in 0..<200 { await Task.yield() }
        XCTAssertNil(model.currentSourceID)
        XCTAssertTrue(model.items.isEmpty, "the files of a card that is gone are never shown: \(model.items.map(\.filename))")
    }

    func testTheReasonForNotAddingAgainNamesTheButtonOnTheScreen() {
        XCTAssertTrue(ImportDuplicateGuard.notRetriedReason.contains(ImportDuplicateGuard.addAnywayTitle))
        XCTAssertEqual(ImportDuplicateGuard.addAnywayQuestion(1), "Add 1 photo anyway?")
        XCTAssertEqual(ImportDuplicateGuard.addAnywayQuestion(3), "Add 3 photos anyway?")
    }

    // MARK: Photos slow between its blocks while the card is nearly read

    func testTheTimeLeftDoesNotDropToTheCardsFigureBetweenTwoSlowPhotosBlocks() {
        // The card is read in 70 s; Photos takes a block of 400 MB every 20 s (20 MB/s), so it needs
        // about 50 min for 60 GB. Copies wait for it all the time.
        let start = Date(timeIntervalSinceReferenceDate: 0)
        let total: Int64 = 60_000_000_000
        var left = ImportStageTimeLeft()
        var lessThanAMinute: [Int] = []
        for tick in 0...(4 * 70) {
            let t = Double(tick) / 4
            let card = min(total, Int64(t * Double(total) / 70))
            let photos = Int64(Int(t / 20)) * 400_000_000
            left.add(cardBytesDone: card, photosBytesDone: photos, bytesTotal: total, cardFinished: false,
                     at: start.addingTimeInterval(t), photosHasWork: true)
            if t > 35, left.text == "Less than a minute left" { lessThanAMinute.append(tick) }
        }
        XCTAssertTrue(lessThanAMinute.isEmpty, "said \"Less than a minute\" with about 50 min of Photos left, at ticks \(lessThanAMinute)")
    }

    // MARK: Part of a card that cannot be read

    func testAFolderTheCardWillNotLetBeReadIsCountedNotHidden() throws {
        let root = directory.appendingPathComponent("CARD", isDirectory: true)
        let good = root.appendingPathComponent("DCIM/100TEST", isDirectory: true)
        let bad = root.appendingPathComponent("DCIM/101TEST", isDirectory: true)
        try FileManager.default.createDirectory(at: good, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: bad, withIntermediateDirectories: true)
        try Data(repeating: 1, count: 100).write(to: good.appendingPathComponent("IMG_0001.JPG"))
        try Data(repeating: 2, count: 100).write(to: bad.appendingPathComponent("IMG_0002.JPG"))
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: bad.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: bad.path) }
        let scan = try CardScanner.scan(root: root)
        XCTAssertEqual(scan.files.map(\.relativePath.lastPathComponentForTest), ["IMG_0001.JPG"])
        XCTAssertGreaterThan(scan.unreadable, 0, "the folder that could not be read is counted")
        let empty = ImportEmptyWording.status(sourceName: "CARD", listFailure: nil, found: 1, expectedOnCard: 0,
                                              unreadable: scan.unreadable)
        XCTAssertNotEqual(empty.title, "Nothing new to import")
        XCTAssertEqual(empty.action, .readAgain)
        // And the result after an import that found nothing new says so (Needs You, never Nothing New).
        var input = ImportStatusInput(cardName: "CARD")
        input.stage = .ended
        input.total = 1
        input.added = 1
        input.exclusions = ImportExclusions(alreadyInPhotos: 1, unreadable: scan.unreadable)
        XCTAssertNotEqual(ImportStatusWording.block(input)?.status, .nothingNew)
    }

    // MARK: Sweep: Photos reports an error after taking each change in turn (add-only access)

    func testAPhotosErrorAfterAnyOneChangeThenTryAgainNeverMakesASecondCopy() async throws {
        let count = 5
        for mode in [ImportPipelineMode.oneAtATime, .pipelined] {
            for batch in [1, 2, 3] {
                for failing in 0..<(count + 2) {
                    try? FileManager.default.removeItem(at: directory)
                    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                    let context = "\(mode), blocks of \(batch), change \(failing) fails"
                    let source = makeSource(count)
                    let destination = UncertainPhotos()
                    destination.failure = .commitThenFail
                    destination.failingCall = failing
                    let engine = makeEngine(source, destination)
                    engine.batchUnits = batch
                    let units = ImportPlanner.units(for: source.items, options: ImportOptions())
                    let begun = try engine.begin(units: units, options: ImportOptions())
                    let (first, after) = await engine.run(state: begun, units: units, mode: mode, isCancelled: { false }, onProgress: { _, _ in })
                    for unit in units {
                        let adds = destination.adds[unit.id] ?? 0
                        XCTAssertLessThanOrEqual(adds, 1, "\(context): \(unit.name)")
                        switch after.status(of: unit.id) {
                        case .done: XCTAssertEqual(adds, 1, "\(context): \(unit.name) done without being in Photos")
                        case .failed: XCTAssertTrue(after.mayAlreadyBeInDestination.contains(unit.id), "\(context): \(unit.name)")
                        default: XCTFail("\(context): \(unit.name) is \(after.status(of: unit.id))")
                        }
                    }
                    XCTAssertEqual(first.imported + first.failed.count, count, context)
                    // Try Again, with Photos working: never a second copy.
                    destination.failingCall = nil
                    destination.failure = .none
                    let (_, retried) = await engine.run(state: after, units: units, includeFailed: true, mode: mode,
                                                         isCancelled: { false }, onProgress: { _, _ in })
                    XCTAssertTrue(destination.adds.values.allSatisfy { $0 == 1 }, "\(context): \(destination.adds)")
                    XCTAssertEqual(destination.adds.count, count, context)
                    // Add Anyway is the person's choice: it adds what may be missing, once more each.
                    let (anyway, final) = await engine.run(state: retried, units: units, includeFailed: true, mode: mode,
                                                           retryUncertain: true, isCancelled: { false }, onProgress: { _, _ in })
                    XCTAssertTrue(final.isComplete, context)
                    XCTAssertEqual(anyway.imported, first.failed.count, context)
                }
            }
        }
    }

    // MARK: A connected card that shows none of what is left is not read again and again

    @MainActor
    func testAConnectedCardThatShowsNoneOfWhatIsLeftIsNotReadAgainByItself() async throws {
        try XCTSkipUnless(UIApplication.shared.applicationState == .active, "auto-resume runs only with the app in front")
        let full = makeSource(2)
        let units = ImportPlanner.units(for: full.items, options: ImportOptions())
        let begun = try makeEngine(full, UncertainPhotos()).begin(units: units, options: ImportOptions())
        let empty = InMemoryImportSource(items: [], files: [:])  // the same card id, read to the end, none of them
        let model = ImporterModel()
        model.useExtraSource(empty)
        await model.untilIdle()
        XCTAssertEqual(empty.listCount, 1)
        model.unfinishedSessions = [begun]
        var entry = ImportHistoryEntry(id: begun.header.sessionID, sourceName: "Memory card", startedAt: Date(), endedAt: Date(),
                                       outcome: .stopped, destination: "Photos", imported: 0, alreadyImported: 0,
                                       notImported: 0, remaining: 2, cause: .sourceDisconnected, problems: [])
        entry.stopReason = .sourceDisconnected
        model.history = [entry]
        XCTAssertTrue(model.cardShowsNoneOf(begun))
        model.resumeReturnedSource(trigger: "test")
        await model.untilIdle()
        XCTAssertEqual(empty.listCount, 1, "not read again by itself: nothing on it can change the answer")
    }

    func testTheGridHeadlineNeverSaysNothingNewForAnIncompleteList() {
        var counts = ImportScanCounts()
        counts.found = 10
        counts.importedByApp = 10
        XCTAssertEqual(counts.headline(isScanning: false), "Nothing new")
        XCTAssertNotEqual(counts.headline(isScanning: false, listIncomplete: true), "Nothing new")
        XCTAssertNotEqual(ImportScanCounts().headline(isScanning: false, listIncomplete: true), "No photos or videos")
    }

    func testTheGridSaysTheListIsIncompleteBeforeAnythingIsImported() {
        XCTAssertNil(ImportListingWording.incompleteNote(percent: nil, unreadable: 0))
        XCTAssertEqual(ImportListingWording.incompleteNote(percent: 40, unreadable: 0), "only 40% of the card could be read")
        XCTAssertEqual(ImportListingWording.incompleteNote(percent: nil, unreadable: 2), "2 folders or files couldn\u{2019}t be read")
    }

    // MARK: Sweep: the record of imports stops being writable after each photo in turn

    func testTheRecordBreakingAfterAnyPhotoNeverLeadsToASecondCopyNowOrAfterARelaunch() async throws {
        let count = 5
        for mode in [ImportPipelineMode.oneAtATime, .pipelined] {
            for breakAfter in 0...count {
                try? FileManager.default.removeItem(at: directory)
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                let context = "\(mode), record breaks after \(breakAfter)"
                let url = directory.appendingPathComponent("ledger.jsonl")
                let ledger = ImportLedger(fileURL: url)
                let source = makeSource(count)
                let destination = UncertainPhotos()
                destination.canRead = true
                var copies = 0
                source.beforeCopy = { _ in
                    copies += 1
                    if copies == breakAfter + 1 {
                        // The record can no longer be written from here on (a folder stands where it goes).
                        try? FileManager.default.removeItem(at: url)
                        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
                    }
                }
                let engine = makeEngine(source, destination, ledger: ledger)
                let units = ImportPlanner.units(for: source.items, options: ImportOptions())
                let (first, after) = await engine.run(state: try engine.begin(units: units, options: ImportOptions()), units: units,
                                                      mode: mode, isCancelled: { false }, onProgress: { _, _ in })
                XCTAssertEqual(first.imported, count, context)
                XCTAssertTrue(first.failed.isEmpty, context)
                XCTAssertEqual(first.isSuccess, first.notRecorded == 0, context)
                // Imported again in this launch: nothing twice.
                source.beforeCopy = nil
                let again = makeEngine(source, destination, ledger: ledger)
                let (second, _) = await again.run(state: try again.begin(units: units, options: ImportOptions()), units: units,
                                                  mode: mode, isCancelled: { false }, onProgress: { _, _ in })
                XCTAssertEqual(second.imported, 0, context)
                // Relaunch with the record writable again: the journal restores what is missing first.
                try? FileManager.default.removeItem(at: url)
                let relaunched = ImportLedger(fileURL: url)
                XCTAssertTrue(ImporterModel.ledgerRestored(from: after, ledger: relaunched), context)
                let third = makeEngine(source, destination, ledger: relaunched)
                let (thirdSummary, _) = await third.run(state: try third.begin(units: units, options: ImportOptions()), units: units,
                                                        mode: mode, isCancelled: { false }, onProgress: { _, _ in })
                XCTAssertEqual(thirdSummary.imported, 0, context)
                XCTAssertTrue(destination.adds.values.allSatisfy { $0 == 1 }, "\(context): \(destination.adds)")
                XCTAssertEqual(destination.adds.count, count, context)
            }
        }
    }
}

private extension String {
    var lastPathComponentForTest: String { (self as NSString).lastPathComponent }
}


/// The phone locks inside any one Photos change, with add-only or full access, and Photos fails it in every
/// way it can: committed and then an error, handed over and refused, refused before it was handed over.
final class ImportLockedPhotosSweepTests: XCTestCase {
    private var directory: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("lockswp-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    func testALockInsideAnyPhotosChangeNeverMakesASecondCopyAndStillAddsWhatPhotosRefused() async throws {
        let count = 4
        let failures: [UncertainPhotos.Failure] = [.commitThenFail, .handedThenRefuse, .refuseBeforeHanding]
        for canRead in [false, true] {
            for failure in failures {
                for mode in [ImportPipelineMode.oneAtATime, .pipelined] {
                    for batch in [1, 2] {
                        for failing in 0..<count {
                            try? FileManager.default.removeItem(at: directory)
                            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                            let context = "\(canRead ? "full" : "add-only") access, \(failure), \(mode), blocks of \(batch), change \(failing)"
                            var items: [ImportItem] = []
                            var files: [String: Data] = [:]
                            for index in 0..<count {
                                let name = String(format: "L_%04d.JPG", index + 1)
                                let item = ImportItem(id: "DCIM/100/" + name, filename: name, relativePath: "DCIM/100/" + name, kind: .photo,
                                                      size: 100, captureDate: Date(timeIntervalSince1970: 1_700_000_000 + Double(index * 5)))
                                items.append(item)
                                files[item.id] = Data(repeating: UInt8(index + 1), count: 100)
                            }
                            let source = InMemoryImportSource(items: items, files: files)
                            let destination = UncertainPhotos()
                            destination.canRead = canRead
                            destination.failure = failure
                            destination.failingCall = failing
                            let locked = LockedFlag()
                            destination.onFail = { locked.set(true) }
                            let engine = ImportEngine(source: source, destination: destination,
                                                      journal: ImportJournal(directory: directory.appendingPathComponent("journal")),
                                                      ledger: ImportLedger(fileURL: directory.appendingPathComponent("ledger.jsonl")),
                                                      log: ImportLog(fileURL: directory.appendingPathComponent("log.txt")),
                                                      stagingRoot: directory.appendingPathComponent("staging"), freeSpace: { nil })
                            engine.inFlightRecheckDelays = [0.01]
                            engine.readRetry = .immediate
                            engine.sleep = { _ in }
                            engine.batchUnits = batch
                            // The phone is unlocked a moment after the change failed.
                            engine.readSleep = { _ in locked.set(false) }
                            engine.appFacts = { ImportAppFacts(inForeground: !locked.value, screenLocked: locked.value) }
                            let units = ImportPlanner.units(for: source.items, options: ImportOptions())
                            let begun = try engine.begin(units: units, options: ImportOptions())
                            let (first, after) = await engine.run(state: begun, units: units, mode: mode,
                                                                  isCancelled: { false }, onProgress: { _, _ in })
                            for unit in units {
                                let adds = destination.adds[unit.id] ?? 0
                                XCTAssertLessThanOrEqual(adds, 1, "\(context): \(unit.name) added twice")
                                switch after.status(of: unit.id) {
                                case .done: XCTAssertEqual(adds, 1, "\(context): \(unit.name) done without being in Photos")
                                case .failed:
                                    XCTAssertTrue(after.mayAlreadyBeInDestination.contains(unit.id), "\(context): \(unit.name)")
                                    XCTAssertFalse(canRead, "\(context): with full access the app looks instead of guessing")
                                default: XCTFail("\(context): \(unit.name) is \(after.status(of: unit.id))")
                                }
                            }
                            if canRead || failure == .refuseBeforeHanding {
                                // Photos can be asked, or the change never reached it: everything ends in Photos once.
                                XCTAssertEqual(first.imported, count, context)
                                XCTAssertTrue(first.failed.isEmpty, "\(context): \(first.failed)")
                            }
                            // Try Again never adds a second copy on its own.
                            destination.failingCall = nil
                            destination.failure = .none
                            let (_, retried) = await engine.run(state: after, units: units, includeFailed: true, mode: mode,
                                                                 isCancelled: { false }, onProgress: { _, _ in })
                            XCTAssertTrue(destination.adds.values.allSatisfy { $0 == 1 }, "\(context): \(destination.adds)")
                            _ = retried
                        }
                    }
                }
            }
        }
    }

    func testPhotosAccessTurnedOffInsideAnyChangeStopsCleanlyAndResumeAddsTheRestOnce() async throws {
        let count = 4
        for canRead in [false, true] {
            for mode in [ImportPipelineMode.oneAtATime, .pipelined] {
                for batch in [1, 2] {
                    for failing in 0..<(count / batch) {
                        try? FileManager.default.removeItem(at: directory)
                        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                        let context = "\(canRead ? "full" : "add-only"), \(mode), blocks of \(batch), access off from change \(failing)"
                        var items: [ImportItem] = []
                        var files: [String: Data] = [:]
                        for index in 0..<count {
                            let name = String(format: "R_%04d.JPG", index + 1)
                            let item = ImportItem(id: "DCIM/100/" + name, filename: name, relativePath: "DCIM/100/" + name, kind: .photo,
                                                  size: 100, captureDate: Date(timeIntervalSince1970: 1_700_000_000 + Double(index * 5)))
                            items.append(item)
                            files[item.id] = Data(repeating: UInt8(index + 1), count: 100)
                        }
                        let source = InMemoryImportSource(items: items, files: files)
                        let destination = UncertainPhotos()
                        destination.canRead = canRead
                        destination.failure = .accessDenied
                        destination.failingFrom = failing
                        let engine = ImportEngine(source: source, destination: destination,
                                                  journal: ImportJournal(directory: directory.appendingPathComponent("journal")),
                                                  ledger: ImportLedger(fileURL: directory.appendingPathComponent("ledger.jsonl")),
                                                  log: ImportLog(fileURL: directory.appendingPathComponent("log.txt")),
                                                  stagingRoot: directory.appendingPathComponent("staging"), freeSpace: { nil })
                        engine.inFlightRecheckDelays = [0.01]
                        engine.readRetry = .immediate
                        engine.sleep = { _ in }
                        engine.readSleep = { _ in }
                        engine.batchUnits = batch
                        engine.appFacts = { ImportAppFacts(inForeground: true, screenLocked: false) }
                        let units = ImportPlanner.units(for: source.items, options: ImportOptions())
                        let (first, after) = await engine.run(state: try engine.begin(units: units, options: ImportOptions()), units: units,
                                                              mode: mode, isCancelled: { false }, onProgress: { _, _ in })
                        XCTAssertEqual(first.stopReason, .photosAccess, context)
                        XCTAssertTrue(after.mayAlreadyBeInDestination.isEmpty, "\(context): Photos refused the change itself")
                        // Access is given back; Resume adds what is left, each photo once in all.
                        destination.failingFrom = nil
                        destination.failure = .none
                        let (_, final) = await engine.run(state: after, units: units, includeFailed: true, mode: mode,
                                                          isCancelled: { false }, onProgress: { _, _ in })
                        XCTAssertTrue(final.isComplete, context)
                        XCTAssertEqual(destination.adds.count, count, "\(context): \(destination.adds)")
                        XCTAssertTrue(destination.adds.values.allSatisfy { $0 == 1 }, "\(context): \(destination.adds)")
                    }
                }
            }
        }
    }

    func testAKillWhileAHandedChangeIsHeldNeverAddsItBlindOnTheNextRun() async throws {
        var items: [ImportItem] = []
        var files: [String: Data] = [:]
        for index in 0..<2 {
            let name = String(format: "K_%04d.JPG", index + 1)
            let item = ImportItem(id: "DCIM/100/" + name, filename: name, relativePath: "DCIM/100/" + name, kind: .photo,
                                  size: 100, captureDate: Date(timeIntervalSince1970: 1_700_000_000 + Double(index * 5)))
            items.append(item)
            files[item.id] = Data(repeating: UInt8(index + 1), count: 100)
        }
        let source = InMemoryImportSource(items: items, files: files)
        let destination = UncertainPhotos()
        destination.failure = .commitThenFail
        destination.failingCall = 0
        let locked = LockedFlag()
        destination.onFail = { locked.set(true) }
        let stopped = LockedFlag()
        func engine() -> ImportEngine {
            let engine = ImportEngine(source: source, destination: destination,
                                      journal: ImportJournal(directory: directory.appendingPathComponent("journal")),
                                      ledger: ImportLedger(fileURL: directory.appendingPathComponent("ledger.jsonl")),
                                      log: ImportLog(fileURL: directory.appendingPathComponent("log.txt")),
                                      stagingRoot: directory.appendingPathComponent("staging"), freeSpace: { nil })
            engine.inFlightRecheckDelays = [0.01]
            engine.readRetry = .immediate
            engine.sleep = { _ in }
            engine.batchUnits = 1
            // Still locked when iOS ends the app's time: the held change is never tried again in this run.
            engine.readSleep = { _ in stopped.set(true) }
            engine.appFacts = { ImportAppFacts(inForeground: !locked.value, screenLocked: locked.value) }
            return engine
        }
        let first = engine()
        let units = ImportPlanner.units(for: source.items, options: ImportOptions())
        let begun = try first.begin(units: units, options: ImportOptions())
        let (_, after) = await first.run(state: begun, units: units, mode: .oneAtATime,
                                         isCancelled: { stopped.value }, onProgress: { _, _ in })
        XCTAssertEqual(destination.adds[units[0].id], 1)
        // Next launch, phone unlocked, Photos working, add-only access.
        locked.set(false)
        destination.failingCall = nil
        destination.failure = .none
        let second = engine()
        let (_, final) = await second.run(state: after, units: units, includeFailed: true, mode: .oneAtATime,
                                          isCancelled: { false }, onProgress: { _, _ in })
        XCTAssertEqual(destination.adds[units[0].id], 1, "never added blind after the kill: \(final.status(of: units[0].id))")
        XCTAssertEqual(destination.adds[units[1].id], 1)
    }
}

private final class LockedFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var flag = false
    var value: Bool { lock.withLock { flag } }
    func set(_ value: Bool) { lock.withLock { flag = value } }
}


// MARK: - Pass two

final class ImportPassTwoTests: XCTestCase {
    private var directory: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("pass2-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    private func makeSource(_ count: Int, prefix: String = "IMG") -> InMemoryImportSource {
        var items: [ImportItem] = []
        var files: [String: Data] = [:]
        for index in 0..<count {
            let name = String(format: "\(prefix)_%04d.JPG", index + 1)
            let data = Data(repeating: UInt8(index % 250 + 1), count: 200 + index % 50)
            let item = ImportItem(id: "DCIM/100/" + name, filename: name, relativePath: "DCIM/100/" + name, kind: .photo,
                                  size: Int64(data.count), captureDate: Date(timeIntervalSince1970: 1_700_000_000 + Double(index * 5)))
            items.append(item)
            files[item.id] = data
        }
        return InMemoryImportSource(items: items, files: files)
    }

    private func makeEngine(_ source: ImportSource, _ destination: ImportDestination, ledger: ImportLedger? = nil) -> ImportEngine {
        let engine = ImportEngine(source: source, destination: destination,
                                  journal: ImportJournal(directory: directory.appendingPathComponent("journal")),
                                  ledger: ledger ?? ImportLedger(fileURL: directory.appendingPathComponent("ledger.jsonl")),
                                  log: ImportLog(fileURL: directory.appendingPathComponent("log.txt")),
                                  stagingRoot: directory.appendingPathComponent("staging"), freeSpace: { nil })
        engine.inFlightRecheckDelays = [0.01]
        engine.readRetry = .immediate
        engine.readSleep = { _ in }
        engine.sleep = { _ in }
        engine.appFacts = { ImportAppFacts(inForeground: true, screenLocked: false) }
        return engine
    }

    // MARK: 2. A clock change never cuts a download short or stretches a stall wait

    func testTheStallGuardUsesAMonotonicClock() {
        let uptime = ProcessInfo.processInfo.systemUptime
        XCTAssertEqual(StallGuard.monotonic(), uptime, accuracy: 1)
        XCTAssertGreaterThan(abs(StallGuard.monotonic() - Date().timeIntervalSince1970), 1_000_000, "not the wall clock")
    }

    func testAClockJumpingForwardNeverCutsARequestShort() async throws {
        let offset = OffsetClock()
        let started = Date()
        let value: Int = try await StallGuard.run(limit: 0.5, poll: 0.02, clock: offset.read, onStall: {}) { _, finish in
            offset.jump(by: 3_600)  // the phone's clock is set an hour forward just after the request starts
            DispatchQueue.global().asyncAfter(deadline: .now() + 0.3) {
                offset.jump(by: 86_400)
                DispatchQueue.global().asyncAfter(deadline: .now() + 0.05) { finish(.success(7)) }
            }
        }
        XCTAssertEqual(value, 7, "answered in 0.35 s with a 0.5 s limit: not a stall")
        XCTAssertLessThan(Date().timeIntervalSince(started), 3)
    }

    func testAClockJumpingBackNeverStretchesAStallWait() async {
        let offset = OffsetClock()
        let started = Date()
        do {
            let _: Int = try await StallGuard.run(limit: 0.3, poll: 0.02, clock: offset.read, onStall: {}) { _, _ in
                offset.jump(by: -3_600)  // set an hour back: a wall-clock guard would wait an hour more
            }
            XCTFail("a request that never answers is a stall")
        } catch {
            XCTAssertTrue(error is DeviceDownloadStall)
        }
        XCTAssertLessThan(Date().timeIntervalSince(started), 3, "the wait is the limit, not the hour the clock went back")
    }

    // MARK: 5. A slow camera that is working is not given up on

    func testOpeningASlowCameraThatShowsSignsOfLifeIsWaitedFor() async throws {
        let signs = SignCounter()
        let started = Date()
        // No answer for 0.8 s with a 0.2 s limit, but the catalogue keeps filling in.
        try await DeviceRequestTimeout.openSession(name: "CAMERA", limit: 0.2, signsOfLife: { signs.next() }) { answer in
            DispatchQueue.global().asyncAfter(deadline: .now() + 0.8) { answer(nil) }
        }
        XCTAssertGreaterThan(Date().timeIntervalSince(started), 0.7)
        // The same camera with no sign of life is given up on after the limit.
        do {
            try await DeviceRequestTimeout.openSession(name: "CAMERA", limit: 0.2, signsOfLife: { 5 }) { answer in
                DispatchQueue.global().asyncAfter(deadline: .now() + 2) { answer(nil) }
            }
            XCTFail("no sign of life: given up on")
        } catch {
            XCTAssertEqual((error as? DeviceRequestTimeout)?.request, .openSession)
        }
        // A camera that keeps showing life but never answers still ends, at the total.
        let begun = Date()
        do {
            try await DeviceRequestTimeout.openSession(name: "CAMERA", limit: 0.2, total: 0.6, signsOfLife: { signs.next() }) { _ in }
            XCTFail("never answers: ends at the total")
        } catch {
            XCTAssertTrue(error is DeviceRequestTimeout)
        }
        XCTAssertLessThan(Date().timeIntervalSince(begun), 3)
    }

    // MARK: 3. A listing cut short: bounded, said, and stoppable

    func testTheCatalogueIsWaitedForWhileItGrowsAndCutShortWhenItStops() {
        var wait = DeviceListingWait(now: 0)
        var sign: Int64 = 0
        // A slow, working camera: progress every 30 s for 12 minutes is never cut short.
        for t in stride(from: 0.0, through: 720, by: 30) {
            sign += 1
            XCTAssertFalse(wait.shouldStop(now: t, signOfLife: sign), "\(t)")
        }
        // Then nothing for a minute: cut short.
        XCTAssertFalse(wait.shouldStop(now: 750, signOfLife: sign))
        XCTAssertTrue(wait.shouldStop(now: 781, signOfLife: sign))
        XCTAssertTrue(wait.reason.contains("no progress"), wait.reason)
        // Growing for ever still ends at the total.
        var endless = DeviceListingWait(now: 0)
        var stopped: TimeInterval?
        for t in stride(from: 0.0, through: 2_000, by: 10) where stopped == nil {
            if endless.shouldStop(now: t, signOfLife: Int64(t)) { stopped = t }
        }
        XCTAssertEqual(stopped, DeviceListingWait.total)
        // A clock that goes back restarts the quiet time; it never waits longer than the quiet limit after it.
        var back = DeviceListingWait(now: 1_000)
        XCTAssertFalse(back.shouldStop(now: 1_000, signOfLife: 1))
        XCTAssertFalse(back.shouldStop(now: 10, signOfLife: 1))
        XCTAssertTrue(back.shouldStop(now: 71, signOfLife: 1))
    }

    func testACardWhoseListWasCutShortIsReadAgainByItselfOnceAtMost() {
        func input(_ soFar: Int, cutShort: Bool, stopped: Bool = false) -> ImportAutoResumeDecision.Input {
            ImportAutoResumeDecision.Input(appActive: true, isImporting: false, isScanning: false, resumeAlreadyWaiting: false,
                                           markedByPerson: false, sessionHasWorkLeft: true, stopReason: .sourceDisconnected,
                                           sourceListed: true, lastListingCutShort: cutShort, readingStoppedByPerson: stopped,
                                           sourceReachable: true, sameVolume: true, autoResumesSoFar: soFar,
                                           secondsSinceLastAutoResume: nil)
        }
        XCTAssertEqual(ImportAutoResumeDecision.decide(input(0, cutShort: true)), .reopenAndResume)
        XCTAssertEqual(ImportAutoResumeDecision.decide(input(1, cutShort: true)), .none, "once at most")
        XCTAssertEqual(ImportAutoResumeDecision.decide(input(1, cutShort: false)), .reopenAndResume, "a card that came back is still followed")
        XCTAssertEqual(ImportAutoResumeDecision.decide(input(0, cutShort: false, stopped: true)), .none, "stopped by the person")
        // In all: one automatic read after a cut-short list, each at most the total wait.
        XCTAssertLessThanOrEqual(Double(ImportAutoResumeDecision.maxAutoReadsAfterCutShort + 1) * DeviceListingWait.total, 30 * 60)
    }

    func testTheReadingLineSaysWhenTheAppReadsTheCardAgainByItself() {
        XCTAssertEqual(ImportListingWording.line(sourceName: "X-T5", count: -40, again: true), "Reading X-T5 again\u{2026} 40%")
        XCTAssertEqual(ImportListingWording.line(sourceName: "X-T5", count: 0), "Reading X-T5\u{2026}")
        XCTAssertEqual(ImportListingWording.incompleteNote(percent: nil, unreadable: 0, stopped: true),
                       "reading was stopped, so this is only part of the card")
    }

    @MainActor
    func testStopEndsAReadingThatTakesTooLongAndTheListSaysItIsIncomplete() async throws {
        let source = makeSource(3)
        let gated = GatedSourceForStop(items: source.items)
        let model = ImporterModel()
        model.useExtraSource(gated)
        for _ in 0..<2_000 where !gated.hasStarted { await Task.yield() }
        XCTAssertTrue(model.isScanning)
        model.stopReading()
        XCTAssertFalse(model.isScanning)
        XCTAssertTrue(model.currentListIncomplete, "the list is only part of the card")
        XCTAssertEqual(model.readingStoppedSourceID, gated.id)
        gated.release()  // a late end of the listing changes nothing
        await model.untilIdle()
        for _ in 0..<200 { await Task.yield() }
        XCTAssertFalse(model.isScanning)
        XCTAssertTrue(model.items.isEmpty, "the stopped listing's late result is not taken")
        // Read Again reads it again, and the list is no longer called incomplete for that reason.
        gated.reset()
        model.relist()
        XCTAssertNil(model.readingStoppedSourceID)
    }

    // MARK: 4. Items found in Photos by their asset alone can be recorded again after a relaunch

    func testAnItemFoundInPhotosByItsAssetWhoseRecordFailedIsRecordedAfterARelaunch() async throws {
        let source = makeSource(2)
        let destination = UncertainPhotos()
        destination.canRead = true
        destination.seed("seeded-1")
        let url = directory.appendingPathComponent("ledger.jsonl")
        let engine = makeEngine(source, destination)
        let units = ImportPlanner.units(for: source.items, options: ImportOptions())
        var state = try engine.begin(units: units, options: ImportOptions())
        // An earlier run handed the first photo to Photos, and the app ended (its copy is gone).
        let event = ImportSessionState.Event(unitID: units[0].id, status: .delivering(assetIdentifier: "seeded-1"))
        state.apply(event)
        try ImportJournal(directory: directory.appendingPathComponent("journal")).record(event, sessionID: state.header.sessionID)
        // The record cannot be written in this run.
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        let broken = makeEngine(source, destination, ledger: ImportLedger(fileURL: url))
        let (summary, after) = await broken.run(state: state, units: units, isCancelled: { false }, onProgress: { _, _ in })
        XCTAssertEqual(summary.imported, 2)
        XCTAssertEqual(destination.adds[units[0].id], nil, "found in Photos, not added")
        // Relaunch: the record can be written again, and is rebuilt from the journal.
        try FileManager.default.removeItem(at: url)
        let reloaded = try XCTUnwrap(ImportJournal(directory: directory.appendingPathComponent("journal")).loadAll()
            .first { $0.header.sessionID == after.header.sessionID })
        let relaunched = ImportLedger(fileURL: url)
        XCTAssertTrue(relaunched.unrecordableUnitNames(for: reloaded).isEmpty, "every item's details are in the journal")
        XCTAssertTrue(ImporterModel.ledgerRestored(from: reloaded, ledger: relaunched))
        // The card again: nothing is added a second time.
        let next = makeEngine(source, destination, ledger: relaunched)
        let (again, _) = await next.run(state: try next.begin(units: units, options: ImportOptions()), units: units,
                                        isCancelled: { false }, onProgress: { _, _ in })
        XCTAssertEqual(again.imported, 0)
        XCTAssertNil(destination.adds[units[0].id], "never a second copy of the photo Photos already had")
        XCTAssertEqual(destination.adds[units[1].id], 1)
    }

    func testARecordThatCannotBeRebuiltIsSaidNotHidden() throws {
        let units = ImportPlanner.units(for: makeSource(1).items, options: ImportOptions())
        var state = ImportSessionState(header: .init(sessionID: "s", sourceID: "c", sourceName: "CARD_A", options: ImportOptions(),
                                                     units: units.map { $0.items.map(\.id) }, unitNames: units.map(\.name),
                                                     startedAt: Date()))
        state.apply(.init(unitID: units[0].id, status: .done(assetIdentifier: "a-1")))
        let ledger = ImportLedger(fileURL: directory.appendingPathComponent("ledger.jsonl"))
        XCTAssertEqual(ledger.unrecordableUnitNames(for: state), [units[0].name])
        let text = ImportNotRecordedWording.afterRelaunch(count: 1, card: "CARD_A")
        XCTAssertTrue(text.contains("1 item imported earlier from “CARD_A”"), text)
        XCTAssertTrue(text.contains("They are in Photos"), text)
    }
}

private final class OffsetClock: @unchecked Sendable {
    private let lock = NSLock()
    private var offset: TimeInterval = 0
    func jump(by seconds: TimeInterval) { lock.withLock { offset += seconds } }
    var read: @Sendable () -> TimeInterval {
        { [self] in ProcessInfo.processInfo.systemUptime + lock.withLock { offset } }
    }
}

private final class SignCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Int64 = 0
    func next() -> Int64? { lock.withLock { value += 1; return value } }
}

/// A card whose listing waits until the test lets it finish (and can be read again after).
private final class GatedSourceForStop: ImportSource, @unchecked Sendable {
    let id = "gated-stop"
    let displayName = "CARD_S"
    let kindLabel = "Test source"
    let supportsDelete = false
    let items: [ImportItem]
    private let lock = NSLock()
    private var waiting: [CheckedContinuation<Void, Never>] = []
    private var released = false
    private var started = false

    init(items: [ImportItem]) { self.items = items }

    var hasStarted: Bool { lock.withLock { started } }

    func release() {
        let all: [CheckedContinuation<Void, Never>] = lock.withLock {
            released = true
            defer { waiting = [] }
            return waiting
        }
        all.forEach { $0.resume() }
    }

    func reset() { lock.withLock { released = true } }

    func listItems(progress: @escaping (Int) -> Void) async throws -> [ImportItem] {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            let now: Bool = lock.withLock {
                started = true
                if released { return true }
                waiting.append(continuation)
                return false
            }
            if now { continuation.resume() }
        }
        return items
    }

    func enrich(_ items: [ImportItem], update: @escaping ([ImportItem]) -> Void) async {}
    func thumbnail(for item: ImportItem, maxPixelSize: Int) async -> CGImage? { nil }
    func metadata(for item: ImportItem) async -> ImportMetadata? { nil }
    func copyOriginal(_ item: ImportItem, to destination: URL, progress: @escaping (Int64) -> Void) async throws {
        throw ImportSourceError.notAvailable(displayName)
    }
    func delete(_ items: [ImportItem]) async -> ImportDeleteReport { ImportDeleteReport() }
}


// MARK: - Pass three: a full iPhone

final class ImportFullDeviceTests: XCTestCase {
    private var directory: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("full-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    private func items(_ count: Int, video: Int64? = nil) -> (InMemoryImportSource, [ImportItem]) {
        var items: [ImportItem] = []
        var files: [String: Data] = [:]
        for index in 0..<count {
            let name = String(format: "F_%04d.JPG", index + 1)
            let item = ImportItem(id: "DCIM/100/" + name, filename: name, relativePath: "DCIM/100/" + name, kind: .photo,
                                  size: 100, captureDate: Date(timeIntervalSince1970: 1_700_000_000 + Double(index * 5)))
            items.append(item)
            files[item.id] = Data(repeating: UInt8(index + 1), count: 100)
        }
        if let video {
            let item = ImportItem(id: "DCIM/100/F_9999.MOV", filename: "F_9999.MOV", relativePath: "DCIM/100/F_9999.MOV", kind: .video,
                                  size: video, captureDate: Date(timeIntervalSince1970: 1_700_000_000 + 999))
            items.append(item)
            files[item.id] = Data(repeating: 9, count: 10)
        }
        return (InMemoryImportSource(items: items, files: files), items)
    }

    private func engine(_ source: ImportSource, _ destination: ImportDestination, free: @escaping () -> Int64?) -> ImportEngine {
        let engine = ImportEngine(source: source, destination: destination,
                                  journal: ImportJournal(directory: directory.appendingPathComponent("journal")),
                                  ledger: ImportLedger(fileURL: directory.appendingPathComponent("ledger.jsonl")),
                                  log: ImportLog(fileURL: directory.appendingPathComponent("log.txt")),
                                  stagingRoot: directory.appendingPathComponent("staging"), freeSpace: free)
        engine.inFlightRecheckDelays = [0.01]
        engine.readRetry = .immediate
        engine.readSleep = { _ in }
        engine.sleep = { _ in }
        engine.appFacts = { ImportAppFacts(inForeground: true, screenLocked: false) }
        return engine
    }

    func testAFullIPhoneStopsTheImportSaysSoLosesNothingAndResumeCarriesOnOnceThereIsSpace() async throws {
        for mode in [ImportPipelineMode.oneAtATime, .pipelined] {
            try? FileManager.default.removeItem(at: directory)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let (source, _) = items(4)
            let destination = UncertainPhotos()
            destination.canRead = true
            let full = engine(source, destination, free: { 50 * 1024 * 1024 })
            let units = ImportPlanner.units(for: source.items, options: ImportOptions())
            let (stopped, after) = await full.run(state: try full.begin(units: units, options: ImportOptions()), units: units,
                                                  mode: mode, isCancelled: { false }, onProgress: { _, _ in })
            XCTAssertEqual(stopped.stopReason, .storageFull, "\(mode)")
            XCTAssertEqual(stopped.stopReason?.sentence, "Stopped: this device is out of space.")
            XCTAssertTrue(stopped.skippedForSpace.isEmpty, "\(mode): not every photo \"skipped\" in turn: \(stopped.skippedForSpace.count)")
            XCTAssertTrue(stopped.failed.isEmpty, "\(mode)")
            XCTAssertFalse(stopped.isSuccess)
            XCTAssertEqual(after.remaining(includingFailed: false).count, 4, "\(mode): everything stays to do")
            XCTAssertTrue(source.copyCount.isEmpty, "\(mode): nothing was copied onto a full device")
            // Space is freed: Resume carries on, each photo once.
            let roomy = engine(source, destination, free: { 20 * 1024 * 1024 * 1024 })
            let (resumed, final) = await roomy.run(state: after, units: units, mode: mode, isCancelled: { false }, onProgress: { _, _ in })
            XCTAssertEqual(resumed.imported, 4, "\(mode)")
            XCTAssertTrue(final.isComplete, "\(mode)")
            XCTAssertTrue(destination.adds.values.allSatisfy { $0 == 1 } && destination.adds.count == 4, "\(mode): \(destination.adds)")
        }
    }

    func testOneLargeVideoThatDoesNotFitIsSkippedWhilePhotosStillGoIn() async throws {
        let (source, _) = items(2, video: 600 * 1024 * 1024)
        let destination = UncertainPhotos()
        let run = engine(source, destination, free: { 1024 * 1024 * 1024 })
        let units = ImportPlanner.units(for: source.items, options: ImportOptions())
        let (summary, _) = await run.run(state: try run.begin(units: units, options: ImportOptions()), units: units,
                                         isCancelled: { false }, onProgress: { _, _ in })
        XCTAssertNil(summary.stopReason, "a device with room for photos is not full")
        XCTAssertEqual(summary.imported, 2)
        XCTAssertEqual(summary.skippedForSpace.count, 1, "the video that does not fit is skipped, and said")
    }

    func testPhotosRunningOutOfSpaceStopsAndResumeAddsEachPhotoOnce() async throws {
        for canRead in [false, true] {
            try? FileManager.default.removeItem(at: directory)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let (source, _) = items(4)
            let destination = UncertainPhotos()
            destination.canRead = canRead
            destination.failure = .photosFull
            destination.failingFrom = 1
            let run = engine(source, destination, free: { nil })
            run.batchUnits = 1
            let units = ImportPlanner.units(for: source.items, options: ImportOptions())
            let (stopped, after) = await run.run(state: try run.begin(units: units, options: ImportOptions()), units: units,
                                                 isCancelled: { false }, onProgress: { _, _ in })
            XCTAssertEqual(stopped.stopReason, .storageFull, "\(canRead)")
            XCTAssertTrue(after.mayAlreadyBeInDestination.isEmpty, "Photos refused the change: nothing of it is in Photos")
            destination.failingFrom = nil
            destination.failure = .none
            let (_, final) = await run.run(state: after, units: units, includeFailed: true, isCancelled: { false }, onProgress: { _, _ in })
            XCTAssertTrue(final.isComplete, "\(canRead)")
            XCTAssertTrue(destination.adds.values.allSatisfy { $0 == 1 } && destination.adds.count == 4, "\(canRead): \(destination.adds)")
        }
    }
}

// MARK: - Pass three: a listing still running or stopped is partial everywhere

final class ImportPartialListingTests: XCTestCase {
    private func items(_ count: Int) -> [ImportItem] {
        (0..<count).map { index in
            let name = String(format: "Q_%04d.JPG", index + 1)
            return ImportItem(id: "DCIM/100/" + name, filename: name, relativePath: "DCIM/100/" + name, kind: .photo,
                              size: 100, captureDate: Date(timeIntervalSince1970: 1_700_000_000 + Double(index)))
        }
    }

    @MainActor
    func testAListingStillRunningOrStoppedIsNeverTakenForTheWholeCard() async throws {
        let gated = GatedSourceForStop(items: items(3))
        let model = ImporterModel()
        model.useExtraSource(gated)
        for _ in 0..<2_000 where !gated.hasStarted { await Task.yield() }
        XCTAssertTrue(model.isScanning)
        // Still being read: partial for every line that would call the card removable.
        XCTAssertEqual(model.cardListingIncomplete(forSource: gated.id), ImportListingPart.unknown)
        model.stopReading()
        XCTAssertEqual(model.cardListingIncomplete(forSource: gated.id), ImportListingPart.unknown, "stopped: partial")
        // The lines that read it never say "you can remove it".
        let done = ImportCardStage.message(notCopied: 0, keepForDelete: false, cardNeeded: 0, notImported: 0,
                                           incompleteListing: ImportListingPart.unknown)
        XCTAssertFalse(done.contains("you can remove it"), done)
        XCTAssertTrue(done.contains("Not all of the card has been read"), done)
        let note = CardRemovalWording.doneNotification(added: 3, verdict: .safe, incompleteListing: ImportListingPart.unknown)
        XCTAssertFalse(note.contains(CardRemovalWording.copiedLine), note)
        let empty = ImportEmptyWording.status(sourceName: "CARD_S", listFailure: nil, found: 0, expectedOnCard: 0,
                                              incompletePercent: ImportListingPart.unknown)
        let message = empty.message ?? ""
        XCTAssertTrue(message.contains("Only part of CARD_S was read"), message)
        XCTAssertFalse(message.contains("0%"), message)
        // A folder that could not be read keeps its own words on the empty grid (no "0%").
        let unreadable = ImportEmptyWording.status(sourceName: "CARD_S", listFailure: nil, found: 0, expectedOnCard: 0, unreadable: 2)
        XCTAssertTrue(unreadable.title.contains("couldn\u{2019}t be read"), unreadable.title)
        // Delete from Card is never offered from a list still being read.
        gated.reset()
        model.relist()
        XCTAssertTrue(model.isScanning || model.items.count == 3)
        model.askToDeleteFromCard()
        XCTAssertFalse(model.asksToDeleteFromCard)
        await model.untilIdle()
        XCTAssertNil(model.cardListingIncomplete(forSource: gated.id), "read to the end: complete")
        model.useExtraSource(nil)
    }

    func testAFolderFoundNotToBeTheMovedCardIsLookedAtAgainAfterAMinute() {
        XCTAssertEqual(ImportCardRematch.recheckAfter, 60)
    }
}
