import XCTest
@testable import CameraTransfer

/// Audit 3: an album add that stops part-way (Pause or a Photos error) still knows exactly what it added,
/// so Undo can take that out again.
final class LibraryToolsPartialAddTests: XCTestCase {
    private final class Writer: LTAlbumWriting, @unchecked Sendable {
        var members: [String: [String]] = [:]
        var failOnAdd: Int? = nil
        var addCalls = 0
        func findAlbum(title: String, inFolder folder: String?) async -> String? { members[title] == nil ? nil : title }
        func createAlbum(title: String, inFolder folder: String?) async throws -> String { members[title] = []; return title }
        func members(ofAlbum albumID: String, among identifiers: [String]) async -> Set<String> {
            Set(members[albumID] ?? []).intersection(identifiers)
        }
        var refused: Set<String> = []
        func add(_ identifiers: [String], toAlbum albumID: String) async throws -> [String] {
            addCalls += 1
            if addCalls == failOnAdd { throw CocoaError(.fileWriteUnknown) }
            let taken = identifiers.filter { !refused.contains($0) }
            members[albumID, default: []].append(contentsOf: taken)
            return taken
        }
        func remove(_ identifiers: [String], fromAlbum albumID: String) async throws {
            members[albumID]?.removeAll { identifiers.contains($0) }
        }
        func removeAlbumIfEmpty(_ albumID: String) async throws -> Bool {
            guard members[albumID]?.isEmpty == true else { return false }
            members[albumID] = nil
            return true
        }
    }

    func testPauseKeepsWhatWasAddedForUndo() async throws {
        let writer = Writer()
        writer.members["Old"] = ["x"]
        let ledger = LTAlbumAddLedger()
        // The first album finishes; the second is paused after two chunks.
        let first = try await LTAlbumAdder.add(["a", "b"], toAlbumTitled: "Old", writer: writer, soFar: { ledger.update($0) })
        ledger.finishCurrent()
        XCTAssertEqual(first.added, 2)
        var checks = 0
        do {
            _ = try await LTAlbumAdder.add((0..<10).map { "n\($0)" }, toAlbumTitled: "New", writer: writer, chunkSize: 2,
                                           isCancelled: { checks += 1; return checks > 2 }, soFar: { ledger.update($0) })
            XCTFail("expected a stop")
        } catch {
            XCTAssertTrue(error is CancellationError)
        }
        let results = ledger.results
        XCTAssertEqual(results.map(\.albumTitle), ["Old", "New"])
        XCTAssertEqual(results.map(\.added), [2, 4])
        XCTAssertEqual(LTUndoWording.stopped(results, total: 12), "Stopped. 6 of 12 photos added to 2 albums.")
        _ = try await LTAlbumAdder.undo(results, writer: writer)
        XCTAssertEqual(writer.members["Old"], ["x"], "only what this run added comes out")
        XCTAssertNil(writer.members["New"], "the album the run created is removed once empty")
    }

    func testFailurePartWayKeepsTheChunksThatWentIn() async throws {
        let writer = Writer()
        writer.failOnAdd = 3
        let ledger = LTAlbumAddLedger()
        do {
            _ = try await LTAlbumAdder.add((0..<10).map { "p\($0)" }, toAlbumTitled: "Review Album", writer: writer,
                                           chunkSize: 3, soFar: { ledger.update($0) })
            XCTFail("expected the write error")
        } catch {
            XCTAssertFalse(error is CancellationError)
        }
        XCTAssertEqual(ledger.results.first?.added, 6)
        XCTAssertEqual(LTUndoWording.stopped(ledger.results, total: 10), "Stopped. 6 of 10 photos added to Review Album.")
    }

    /// Audit 21: items Photos would not put in the album (shared, deleted) are not counted as added.
    func testItemsPhotosRefusedAreNotCounted() async throws {
        let writer = Writer()
        writer.refused = ["shared-1", "gone-2"]
        let result = try await LTAlbumAdder.add(["a", "shared-1", "b", "gone-2"], toAlbumTitled: "Review Album", writer: writer)
        XCTAssertEqual(result.addedIDs, ["a", "b"])
        XCTAssertEqual(result.notAdded, 2)
        XCTAssertEqual(LTUndoWording.message([result], subjects: false), "2 photos added to Review Album.")
    }
}
