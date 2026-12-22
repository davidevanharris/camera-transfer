import XCTest
@testable import CameraTransfer

/// Audit 8: Library Tools never fetch, list, analyse or file hidden photos (an index written by an older
/// version may still hold some).
final class LibraryToolsHiddenTests: XCTestCase {
    private let june2024: Int64 = 1_718_000_000

    private func item(_ id: String, at created: Int64?, hidden: Bool = false) -> LTAsset {
        LTAsset(id: id, kind: .photo, created: created, width: 4000, height: 3000, hidden: hidden)
    }

    func testFetchLeavesHiddenOut() {
        XCTAssertFalse(LTPhotoKit.fetchOptions().includeHiddenAssets)
    }

    func testLibraryCheckSkipsHidden() {
        var accumulator = LTHealthAccumulator(now: june2024)
        accumulator.add(month: [item("secret", at: nil, hidden: true), item("mine", at: nil)])
        XCTAssertEqual(accumulator.report().items(.badDates).map(\.id), ["mine"])
    }

    func testSubjectsAndAnalysisSkipHidden() {
        let store = LTIndexStore(directory: FileManager.default.temporaryDirectory.appendingPathComponent("lt-hidden-\(UUID().uuidString)"))
        defer { try? FileManager.default.removeItem(at: store.directory) }
        var manifest = LTIndexStore.Manifest()
        store.insert([item("secret", at: june2024, hidden: true), item("mine", at: june2024 + 10)], manifest: &manifest)
        manifest.complete = true
        store.saveManifest(manifest)
        let month = LTShardKey.key(for: june2024)
        store.saveSubjects(["secret": LTSubjectResult(subject: .people, confidence: 0.9),
                            "mine": LTSubjectResult(subject: .people, confidence: 0.9)], month: month)
        XCTAssertEqual(Array(LTSubjectScan.load(scope: .whole, store: store).results.keys), ["mine"])
        let pending = LTAnalyzer.pending(.prints, scope: .whole, store: store)
        XCTAssertEqual(pending.flatMap(\.ids), ["mine"])
        let outcome = try? LTDuplicateScan.run(scope: .whole, settings: LTDuplicateSettings(), store: store)
        XCTAssertNil(outcome?.assets["secret"])
    }
}
