import XCTest
@testable import CameraTransfer

/// The Import screen's start-up read (every journal, the ledger check, orphan copies, the Photos index) runs off the
/// main thread (crash audit C1). What depends on it waits for it: an import tapped meanwhile starts only after it,
/// the card's statuses say "checking" until then, and it runs once. Synthetic data only.
@MainActor
final class ImportStartupLoadTests: XCTestCase {
    private var directory: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("startup-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    private final class Gate: @unchecked Sendable {
        private let semaphore = DispatchSemaphore(value: 0)
        private let lock = NSLock()
        private var reads = 0
        private var opened = false
        func read() {
            lock.withLock { reads += 1 }
            semaphore.wait()
        }
        var readCount: Int { lock.withLock { reads } }
        func open() {
            lock.withLock { opened = true }
            semaphore.signal()
        }
        var isOpen: Bool { lock.withLock { opened } }
        func openLater(_ seconds: Double = 30) {
            DispatchQueue.global().asyncAfter(deadline: .now() + seconds) { [self] in if !isOpen { open() } }
        }
    }

    private func makeEngine(_ source: ImportSource) -> ImportEngine {
        let engine = ImportEngine(source: source, destination: FakeBatchDestination(),
                                  journal: ImportJournal(directory: directory.appendingPathComponent("journal")),
                                  ledger: ImportLedger(fileURL: directory.appendingPathComponent("ledger.jsonl")),
                                  log: ImportLog(fileURL: directory.appendingPathComponent("log.txt")),
                                  stagingRoot: directory.appendingPathComponent("staging"), freeSpace: { nil })
        engine.inFlightRecheckDelays = [0.01]
        return engine
    }

    private func cardSource() -> InMemoryImportSource {
        let data = Data(repeating: 3, count: 120)
        let item = ImportItem(id: "DCIM/100/A.JPG", filename: "A.JPG", relativePath: "DCIM/100/A.JPG", kind: .photo,
                              size: 120, captureDate: Date(timeIntervalSince1970: 1_700_000_000))
        return InMemoryImportSource(id: "card", items: [item], files: [item.id: data])
    }

    func testAnImportTappedBeforeTheStartReadIsInWaitsForIt() async throws {
        let source = cardSource()
        let model = ImporterModel()
        var enginesMade = 0
        var madeBeforeTheReadWasIn = false
        model.engineFactory = { [unowned self, unowned model] source, _ in
            enginesMade += 1
            if model.startupLoadPending { madeBeforeTheReadWasIn = true }
            return self.makeEngine(source)
        }
        model.useExtraSource(source)
        await model.untilIdle()
        XCTAssertEqual(model.scanStatus(for: "DCIM/100/A.JPG"), .new)

        let gate = Gate()
        gate.openLater()
        model.beginStartupLoad {
            gate.read()
            return ImportStartupLoad()
        }
        XCTAssertTrue(model.startupLoadPending)
        XCTAssertEqual(model.scanStatus(for: "DCIM/100/A.JPG"), .checking, "not called new while earlier imports are read")
        model.startImport()
        await Task.yield()
        XCTAssertEqual(enginesMade, 0, "nothing begins before what was imported before is known")
        XCTAssertFalse(model.isImporting)
        XCTAssertFalse(gate.isOpen, "the main actor was free while the read ran")

        gate.open()
        await model.startupLoadTask?.value
        // The deferred start runs on the next turn of the main actor.
        for _ in 0..<50 where enginesMade == 0 { try await Task.sleep(nanoseconds: 20_000_000) }
        await model.untilIdle()
        XCTAssertEqual(enginesMade, 1, "the import tapped meanwhile started once, after the read")
        XCTAssertFalse(madeBeforeTheReadWasIn)
        XCTAssertNotNil(model.summary)
    }

    func testTheStartReadRunsOnceAndItsRecoveryIsSaid() async {
        let model = ImporterModel()
        let gate = Gate()
        gate.open()
        let reader: @Sendable () -> ImportStartupLoad = {
            gate.read()
            var load = ImportStartupLoad()
            load.recovered = 2
            return load
        }
        model.beginStartupLoad(reader: reader)
        model.beginStartupLoad(reader: reader)  // a second start() (device browsing turned on)
        await model.startupLoadTask?.value
        XCTAssertEqual(gate.readCount, 1, "journals are read and orphan copies recovered once per run")
        XCTAssertFalse(model.startupLoadPending)
        XCTAssertTrue(model.message?.hasPrefix("2 files copied off a card by an earlier import never reached Photos") == true,
                      model.message ?? "no message")
    }
}
