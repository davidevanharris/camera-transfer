import XCTest
@testable import CameraTransfer

/// What runs while the app's first screen is built (also on a launch in the background with the phone locked,
/// where iOS ends an app whose first screen takes more than a few seconds) reads no large store.
extension MainThreadHangTests {

    /// Made with the app's model, before the first frame: the Photos links are not read there (30,000 links took
    /// most of a second on the main thread), only afterwards, off it.
    @MainActor
    func testRawPairingModelDoesNotReadTheLinksWhenMade() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("RawPairingLaunch-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("links.json")
        let writer = PhotoLinkStore(fileURL: url)
        for index in 0..<3 {
            writer.add(PhotoLink(localIdentifier: "SYNTH-\(index)/L0/001", camera: .ricoh, originalFilename: "R0000\(index).JPG",
                                 captureTime: nil, state: .paired, createdWithReadWrite: true,
                                 rawFilename: "R0000\(index).DNG", replacedIdentifiers: ["SYNTH-OLD-\(index)/L0/001"]),
                       save: index == 2)
        }
        let model = RawPairingViewModel(linkStore: PhotoLinkStore(fileURL: url))
        XCTAssertEqual(model.pendingDeletionCount, 0, "read while the first screen was being built")
        await model.startLoad?.value
        XCTAssertEqual(model.pendingDeletionCount, 3, "read once the screen is up")
    }

    /// A read made on the main thread while the first read is under way is newer and stays.
    @MainActor
    func testRawPairingLaterReadWins() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("RawPairingLaunch-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = PhotoLinkStore(fileURL: folder.appendingPathComponent("links.json"))
        let model = RawPairingViewModel(linkStore: store)
        store.add(PhotoLink(localIdentifier: "SYNTH-9/L0/001", camera: .ricoh, originalFilename: "R00009.JPG",
                            captureTime: nil, state: .paired, createdWithReadWrite: true,
                            rawFilename: "R00009.DNG", replacedIdentifiers: ["SYNTH-OLD-9/L0/001"]))
        model.refreshPending()
        await model.startLoad?.value
        XCTAssertEqual(model.pendingDeletionCount, 1)
    }

    /// Registering the Library Analysis background task at launch does not open the analysis database (it checks
    /// the whole file when opened); only a run does, on the task's thread.
    func testLibraryAnalysisBackgroundDoesNotOpenTheStoreAtLaunch() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("LALaunch-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let runStore = LibraryAnalysisRunStore(directory: folder)
        runStore.update { $0.phase = .paused }
        final class Counter: @unchecked Sendable {
            private let lock = NSLock()
            private var value = 0
            func add() { lock.lock(); value += 1; lock.unlock() }
            var count: Int { lock.lock(); defer { lock.unlock() }; return value }
        }
        let made = Counter()
        let controller = LibraryAnalysisBackground.makeController(runStore: runStore, scheduler: LAFakeScheduler(), runner: {
            made.add()
            return LibraryAnalysisRunner(store: LibraryAnalysisStore(directory: folder), runStore: runStore)
        })
        controller.scheduleNext()
        XCTAssertEqual(made.count, 0, "the runner (and its database) was made at launch")
        withExtendedLifetime(controller) {}
    }
}
