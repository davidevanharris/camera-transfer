import XCTest
@testable import CameraTransfer

/// Audit 9: reloads of the On iPhone tab that arrive together are folded into one more pass.
@MainActor
final class LibraryReloadCoalescingTests: XCTestCase {
    func testOverlappingReloadsRunAtMostOneExtraPass() async {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("lib-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: base) }
        let store = LibraryStore(documentsURL: base.appendingPathComponent("Documents"), indexDirectory: base.appendingPathComponent("Index"))
        let model = LibraryViewModel(store: store)
        async let a: Void = model.reload()
        async let b: Void = model.reload()
        async let c: Void = model.reload()
        async let d: Void = model.reload()
        _ = await (a, b, c, d)
        XCTAssertLessThanOrEqual(model.reloadPasses, 2, "four requests, one pass plus one more")
        XCTAssertGreaterThanOrEqual(model.reloadPasses, 1)
        XCTAssertFalse(model.isLoading)
        await model.reload()
        XCTAssertLessThanOrEqual(model.reloadPasses, 3)
    }
}
