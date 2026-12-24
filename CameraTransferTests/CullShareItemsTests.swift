import XCTest
@testable import CameraTransfer

/// Cull's shares use the one sharing flow: shots map to share items (Photos shots to assets, card and
/// app files to files). All names and data are synthetic.
final class CullShareItemsTests: XCTestCase {
    private let date = Date(timeIntervalSince1970: 1_780_000_000)

    private func file(_ name: String, role: CullFileRole) -> CullFileRef {
        let id = CullContentID.file(filename: name, captureDate: date, size: 100)
        return CullFileRef(url: URL(fileURLWithPath: "/tmp/sample/DCIM/" + name), relativePath: "DCIM/" + name,
                           role: role, size: 100, modified: date, id: id)
    }

    private func cardShot(_ files: [CullFileRef], captured: Date? = nil) -> CullItem {
        CullItem(id: files.first?.id ?? CullContentID(rawValue: "F|EMPTY"), name: "P0000001", files: files,
                 captureDate: captured ?? date)
    }

    private func photosShot(_ asset: String, paired: [String] = [], captured: Date? = nil) -> CullItem {
        CullItem(id: .photosAsset(asset), name: asset, assetIdentifier: asset, captureDate: captured ?? date,
                 pairedAssetIdentifiers: paired)
    }

    func testPhotosShotBecomesItsPrimaryAsset() {
        let shot = photosShot("ASSET-1/L0/001", paired: ["ASSET-2/L0/001"])
        XCTAssertEqual(CullShareItems.item(for: shot), .asset("ASSET-1/L0/001", isVideo: false))
    }

    func testCardShotBecomesItsJPEGFile() {
        let raw = file("P0000001.ORF", role: .raw)
        let jpeg = file("P0000001.JPG", role: .jpeg)
        let shot = cardShot([raw, jpeg])
        XCTAssertEqual(CullShareItems.item(for: shot), .file(jpeg.url, isVideo: false))
    }

    func testRAWOnlyShotSharesTheRAW() {
        let raw = file("P0000002.ORF", role: .raw)
        XCTAssertEqual(CullShareItems.item(for: cardShot([raw])), .file(raw.url, isVideo: false))
    }

    func testShotWithNothingToShareIsSkipped() {
        let empty = CullItem(id: CullContentID(rawValue: "F|EMPTY"), name: "Empty", captureDate: nil)
        XCTAssertNil(CullShareItems.item(for: empty))
    }

    func testItemsKeepOrderSkipUnknownAndDuplicates() {
        let a = photosShot("A/L0/001"), b = cardShot([file("P0000003.JPG", role: .jpeg)])
        let shots = [a.id: a, b.id: b]
        let unknown = CullContentID(rawValue: "P|GONE")
        let items = CullShareItems.items(for: [b.id, unknown, a.id, b.id]) { shots[$0] }
        XCTAssertEqual(items.map(\.id), ["F|/tmp/sample/DCIM/P0000003.JPG", "A|A/L0/001"])
        XCTAssertTrue(items.allSatisfy(\.isMedia))
        XCTAssertFalse(items.contains(where: \.isVideo))
    }

    func testCaptionFactsUseEarliestDateAndCount() {
        let early = date.addingTimeInterval(-3600)
        let a = photosShot("A/L0/001", captured: date), b = photosShot("B/L0/001", captured: early)
        let shots = [a.id: a, b.id: b]
        let facts = CullShareItems.captionFacts(for: [a.id, b.id]) { shots[$0] }
        XCTAssertEqual(facts?.date, early)
        XCTAssertEqual(facts?.photos, 2)
        XCTAssertEqual(facts?.videos, 0)
        XCTAssertTrue(facts?.scenes.isEmpty ?? false)
    }

    func testCaptionFactsNilWhenNothingShares() {
        XCTAssertNil(CullShareItems.captionFacts(for: [CullContentID(rawValue: "P|GONE")]) { _ in nil })
    }

    func testButtonWording() {
        XCTAssertEqual(CullShareWording.favorites(1), "Share 1 Favorite\u{2026}")
        XCTAssertEqual(CullShareWording.favorites(12), "Share 12 Favorites\u{2026}")
        XCTAssertEqual(CullShareWording.kept(42), "Share 42 Kept\u{2026}")
    }
}

/// A Cull share fetches from iCloud only while Cull's "allow iCloud download" setting is on.
final class CullShareNetworkRuleTests: XCTestCase {
    func testCullShareFollowsTheSetting() {
        XCTAssertTrue(CullShareNetworkRule.allowsNetwork(fromCull: true, setting: true))
        XCTAssertFalse(CullShareNetworkRule.allowsNetwork(fromCull: true, setting: false))
    }

    func testOtherSharesStayOnThisDevice() {
        XCTAssertFalse(CullShareNetworkRule.allowsNetwork(fromCull: false, setting: true))
        XCTAssertFalse(CullShareNetworkRule.allowsNetwork(fromCull: false, setting: false))
    }
}
