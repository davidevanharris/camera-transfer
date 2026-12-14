import XCTest
@testable import CameraTransfer

final class MetadataCarryOverTests: XCTestCase {

    func testEmptyAndNormalisation() {
        XCTAssertTrue(CarriedMetadata().isEmpty)
        XCTAssertTrue(CarriedMetadata(caption: "  \n").isEmpty)
        XCTAssertFalse(CarriedMetadata(caption: " Sunset ").isEmpty)
        XCTAssertEqual(CarriedMetadata(caption: " Sunset ").normalizedCaption, "Sunset")
        XCTAssertFalse(CarriedMetadata(keywords: ["bird"]).isEmpty)
        XCTAssertFalse(CarriedMetadata(stars: 3).isEmpty)
        XCTAssertEqual(CarriedMetadata(stars: 9).stars, 5)
        XCTAssertEqual(CarriedMetadata(stars: -1).stars, 0)
    }

    func testNothingMissingWhenEverythingArrived() {
        let expected = CarriedMetadata(caption: "Heron", keywords: ["bird", "lake"], stars: 4)
        let actual = CarriedMetadata(caption: "Heron ", keywords: ["lake", "bird", "extra"], stars: 4)
        XCTAssertEqual(MetadataCarryOver.missing(expected: expected, actual: actual), [])
    }

    func testEachMissingExtraIsReported() {
        let expected = CarriedMetadata(caption: "Heron", keywords: ["bird", "lake"], stars: 4)
        XCTAssertEqual(MetadataCarryOver.missing(expected: expected, actual: CarriedMetadata(keywords: ["bird", "lake"], stars: 4)), [.caption])
        XCTAssertEqual(MetadataCarryOver.missing(expected: expected, actual: CarriedMetadata(caption: "Heron", keywords: ["bird"], stars: 4)), [.keywords])
        XCTAssertEqual(MetadataCarryOver.missing(expected: expected, actual: CarriedMetadata(caption: "Heron", keywords: ["bird", "lake"])), [.rating])
        XCTAssertEqual(MetadataCarryOver.missing(expected: expected, actual: nil), [.caption, .keywords, .rating])
    }

    func testUnsetValuesAreNeverMissing() {
        XCTAssertEqual(MetadataCarryOver.missing(expected: CarriedMetadata(), actual: nil), [])
        XCTAssertEqual(MetadataCarryOver.missing(expected: CarriedMetadata(caption: ""), actual: CarriedMetadata()), [])
    }

    func testDecision() {
        XCTAssertEqual(MetadataCarryOver.decision(missing: [], keepWhenMissing: true), .replace)
        XCTAssertEqual(MetadataCarryOver.decision(missing: [], keepWhenMissing: false), .replace)
        XCTAssertEqual(MetadataCarryOver.decision(missing: [.rating], keepWhenMissing: true), .keepFieldJPEG)
        XCTAssertEqual(MetadataCarryOver.decision(missing: [.rating], keepWhenMissing: false), .replace)
    }

    func testSummaryLines() {
        let lines = MetadataCarryOver.summaryLines([.rating: ["A.ORF"], .caption: ["A.ORF", "B.ORF"], .keywords: []])
        XCTAssertEqual(lines, ["caption not copied for 2 photos", "rating not copied for 1 photo"])
        XCTAssertEqual(MetadataCarryOver.summaryLines([:]), [])
    }

    func testDefaultsForNewSettings() {
        let defaults = UserDefaults(suiteName: "MetadataCarryOverTests-\(UUID().uuidString)")!
        AppDefaults.registerAndPrepare(defaults)
        XCTAssertTrue(defaults.bool(forKey: SettingsKey.rawPairingRequireMetadata))
        XCTAssertFalse(defaults.bool(forKey: SettingsKey.rawPairingUseRAWAsOriginal))
        let options = RawPairingOptions(mode: .pairInPhotos)
        XCTAssertTrue(options.requireMetadata)
        XCTAssertFalse(options.useRAWAsOriginal)
    }

    // MARK: Planner and store

    private func link(_ state: PhotoLinkState) -> PhotoLink {
        PhotoLink(localIdentifier: "asset-\(UUID().uuidString)", camera: .olympus, originalFilename: "P1.JPG",
                  captureTime: shotTime, state: state, createdWithReadWrite: true)
    }

    private func candidate() -> RawCandidate {
        RawCandidate(id: "/c/P1.ORF", source: .file(URL(fileURLWithPath: "/c/P1.ORF")), sibling: nil,
                     captureTime: shotTime, camera: .olympus, size: nil)
    }

    /// Pairing needs a known capture time on both sides (safety review finding 6).
    private var shotTime: CaptureTime { CaptureTime(date: Date(timeIntervalSince1970: 1_760_000_000), isApproximate: false) }

    func testKeptForMetadataIsLeftAloneWhileSettingIsOn() {
        let kept = link(.keptForMetadata)
        let status = [kept.localIdentifier: TrackedAssetStatus.available]
        let on = RawPairingPlanner.plan(raws: [candidate()], links: [kept], status: status,
                                        options: RawPairingOptions(mode: .pairInPhotos, requireMetadata: true))
        XCTAssertEqual(on.entries[0].action, .alreadyPaired(kept))
        XCTAssertTrue(on.entries[0].detail.contains("caption"))
        let off = RawPairingPlanner.plan(raws: [candidate()], links: [kept], status: status,
                                         options: RawPairingOptions(mode: .pairInPhotos, requireMetadata: false))
        XCTAssertEqual(off.entries[0].action, .swap(kept))
        let storeMode = RawPairingPlanner.plan(raws: [candidate()], links: [kept], status: [:],
                                               options: RawPairingOptions(mode: .storeInApp))
        XCTAssertEqual(storeMode.entries[0].action, .alreadyPaired(kept))
    }

    func testRollbackIdentifiersPersistAndCountAsPending() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("links-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: file) }
        let store = PhotoLinkStore(fileURL: file)
        let kept = link(.jpegOnly)
        store.add(kept)
        XCTAssertTrue(store.linksWithPendingDeletion().isEmpty)
        store.update(id: kept.id) {
            $0.state = .keptForMetadata
            $0.rollbackIdentifiers = ["copy-1"]
        }
        let reloaded = PhotoLinkStore(fileURL: file)
        XCTAssertEqual(reloaded.linksWithPendingDeletion().map(\.rollbackIdentifiers), [["copy-1"]])
        // Older files without the field decode with an empty list.
        let old = PhotoLinkStore.decode(Data(#"[{"localIdentifier": "A", "originalFilename": "X.JPG"}]"#.utf8))
        XCTAssertEqual(old?.first?.rollbackIdentifiers, [])
    }
}
