import XCTest
@testable import CameraTransfer

/// Culling v3: format badges, camera filter, the culling / import seam, XMP sidecar ratings, album
/// readiness. Synthetic file names only.
final class CullV3Tests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_750_000_000)

    private func file(_ path: String, size: Int64 = 1000, date: Date? = nil) -> CullFileRef {
        let name = (path as NSString).lastPathComponent
        let role: CullFileRole = RawPairing.role(of: name) == .raw ? .raw : .jpeg
        return CullFileRef(url: URL(fileURLWithPath: "/tmp/card/" + path), relativePath: path, role: role, size: size,
                           modified: t0, id: .file(filename: name, captureDate: date ?? t0, size: size))
    }

    private func shot(_ paths: [String], camera: String? = "OM-3", offset: TimeInterval = 0) -> CullItem {
        let date = t0.addingTimeInterval(offset)
        let files = paths.map { file($0, date: date) }
        return CullItem(id: files[0].id, name: RawPairing.stem(of: files[0].filename), files: files, captureDate: date,
                        cameraKey: camera ?? "unknown", totalSize: files.reduce(0) { $0 + $1.size }, cameraName: camera)
    }

    // MARK: Format badge

    func testFormatBadgeForPairsRawOnlyAndJPEG() {
        let pair = CullFormat.of(extensions: ["JPG", "ORI", "ORF"])
        XCTAssertEqual(pair.badge, "RAW+J")
        XCTAssertEqual(pair.rawTypes, ["ORF", "ORI"], "the ORF comes first")
        XCTAssertEqual(pair.detail, "RAW (ORF, ORI) + JPEG")
        XCTAssertEqual(pair.accessibilityLabel, "RAW and JPEG")

        let raw = CullFormat.of(extensions: ["arw"])
        XCTAssertEqual(raw.badge, "RAW")
        XCTAssertEqual(raw.detail, "RAW (ARW) only")
        XCTAssertEqual(raw.accessibilityLabel, "RAW only")

        let jpeg = CullFormat.of(extensions: ["jpg"])
        XCTAssertNil(jpeg.badge, "a plain JPEG has no badge")
        XCTAssertEqual(jpeg.detail, "JPEG")

        XCTAssertEqual(CullFormat.of(extensions: ["HEIC", "DNG"]).badge, "RAW+H")
        XCTAssertEqual(CullFormat.of(extensions: ["JPG", "PEF"]).detail, "RAW (PEF) + JPEG")
    }

    func testFormatOfItems() {
        XCTAssertEqual(shot(["DCIM/100OMSYS/P1010001.JPG", "DCIM/100OMSYS/P1010001.ORF"]).format.badge, "RAW+J")
        XCTAssertNil(shot(["DCIM/100OMSYS/P1010002.JPG"]).format.badge)
        let photos = CullItem(id: .photosAsset("a"), name: "P1", assetIdentifier: "a", captureDate: t0, photosHasRAWAndJPEG: true)
        XCTAssertEqual(photos.format.badge, "RAW+J")
        XCTAssertEqual(photos.format.detail, "RAW + JPEG")
        let photosKnown = CullItem(id: .photosAsset("b"), name: "DSC1", assetIdentifier: "b", captureDate: t0,
                                   photosHasRAWAndJPEG: true, photosExtensions: ["JPG", "ARW"])
        XCTAssertEqual(photosKnown.format.detail, "RAW (ARW) + JPEG")
    }

    // MARK: Camera names and filter

    func testCameraDisplayNames() {
        XCTAssertEqual(CullCameraNaming.displayName(make: "OM Digital Solutions", model: "OM-3"), "OM-3")
        XCTAssertEqual(CullCameraNaming.displayName(make: "SONY", model: "ILCE-7CR"), "Sony ILCE-7CR")
        XCTAssertEqual(CullCameraNaming.displayName(make: "RICOH IMAGING COMPANY, LTD.", model: "RICOH GR IV"), "RICOH GR IV")
        XCTAssertEqual(CullCameraNaming.displayName(make: "DJI", model: "Osmo Action 6"), "DJI Osmo Action 6")
        XCTAssertEqual(CullCameraNaming.displayName(make: nil, model: "OM-5"), "OM-5")
        XCTAssertNil(CullCameraNaming.displayName(make: "SONY", model: " "))
        XCTAssertEqual(CullCameraNaming.photosCamera(linked: .sony, extensions: ["JPG"]), "Sony A7CR")
        XCTAssertEqual(CullCameraNaming.photosCamera(linked: nil, extensions: ["JPG", "ORF"]), "OM System / Olympus (by RAW type)")
        XCTAssertNil(CullCameraNaming.photosCamera(linked: nil, extensions: ["HEIC"]))
    }

    func testCameraCountsAndApply() {
        let items = [shot(["A/P1.JPG"], camera: "OM-3"), shot(["A/P2.JPG"], camera: "OM-3", offset: 1),
                     shot(["A/D1.ARW"], camera: "Sony ILCE-7CR", offset: 2), shot(["A/X1.JPG"], camera: nil, offset: 3)]
        let counts = CullCameraFilter.counts(items)
        XCTAssertEqual(counts.map(\.name), ["OM-3", "Sony ILCE-7CR", CullCameraFilter.unknownCamera])
        XCTAssertEqual(counts.map(\.count), [2, 1, 1])
        XCTAssertEqual(CullCameraFilter.apply(.all, to: items).count, 4)
        let sony = CullCameraFilter.apply(CullCameraSelection(cameras: ["Sony ILCE-7CR"]), to: items)
        XCTAssertEqual(sony.map(\.name), ["D1"])
        // A choice made for cameras that are not on this card means all.
        XCTAssertEqual(CullCameraFilter.apply(CullCameraSelection(cameras: ["Other"]), to: items).count, 4)
        XCTAssertTrue(CullCameraFilter.shouldAsk(counts: counts, hasRememberedChoice: false))
        XCTAssertFalse(CullCameraFilter.shouldAsk(counts: counts, hasRememberedChoice: true))
        XCTAssertFalse(CullCameraFilter.shouldAsk(counts: Array(counts.prefix(1)), hasRememberedChoice: false))
    }

    func testCameraSelectionToggling() {
        let available = ["OM-3", "Sony ILCE-7CR", "RICOH GR IV"]
        var selection = CullCameraSelection.all
        selection = selection.toggling("OM-3", available: available)
        XCTAssertEqual(selection.cameras, ["OM-3"], "from all, a tap chooses only that camera")
        XCTAssertEqual(selection.toggling("OM-3", available: available), selection, "the last camera stays")
        selection = selection.toggling("RICOH GR IV", available: available)
        XCTAssertEqual(selection.cameras, ["OM-3", "RICOH GR IV"])
        XCTAssertEqual(selection.label(available: available), "OM-3 + 1 more")
        XCTAssertTrue(selection.toggling("Sony ILCE-7CR", available: available).isAll, "all chosen = all")
        XCTAssertEqual(CullCameraSelection.all.label(available: available), "All cameras")
    }

    func testCameraFilterStoreRemembersPerSource() throws {
        let suite = "CullV3Tests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = CullCameraFilterStore(defaults: defaults)
        XCTAssertFalse(store.hasChoice(for: "folder|/card"))
        store.save(CullCameraSelection(cameras: ["OM-3"]), for: "folder|/card")
        store.save(.all, for: "photos|Latest 500 photos")
        XCTAssertTrue(store.hasChoice(for: "folder|/card"))
        XCTAssertEqual(store.selection(for: "folder|/card").cameras, ["OM-3"])
        XCTAssertTrue(store.hasChoice(for: "photos|Latest 500 photos"), "choosing all is remembered too")
        XCTAssertTrue(store.selection(for: "photos|Latest 500 photos").isAll)
    }

    // MARK: Culling and import

    func testVerdicts() {
        XCTAssertEqual(CullImportMode.keepersOnly.verdict(for: .keep), .importUnit)
        XCTAssertEqual(CullImportMode.keepersOnly.verdict(for: .undecided), .skip)
        XCTAssertEqual(CullImportMode.keepersOnly.verdict(for: .reject), .skip)
        XCTAssertEqual(CullImportMode.keepersOnly.verdict(for: nil), .skip)
        XCTAssertEqual(CullImportMode.allButRejects.verdict(for: .reject), .skip)
        XCTAssertEqual(CullImportMode.allButRejects.verdict(for: .undecided), .importUnit)
        XCTAssertEqual(CullImportMode.allButRejects.verdict(for: .keep), .importUnit)
        XCTAssertEqual(CullImportMode.allButRejects.verdict(for: nil), .notCulled)
    }

    func testMatcherByPathBelowDCIMThenNameAndSize() {
        let item = shot(["Card/DCIM/100OMSYS/P1010001.JPG", "Card/DCIM/100OMSYS/P1010001.ORF"])
        let matcher = CullImportMatcher(items: [item])
        XCTAssertEqual(CullImportMatcher.pathKey("Card/DCIM/100omsys/p1010001.jpg"), "DCIM/100OMSYS/P1010001.JPG")
        let byPath = ImportItem(id: "x", filename: "P1010001.ORF", relativePath: "DCIM/100OMSYS/P1010001.ORF", kind: .raw, size: 1)
        XCTAssertEqual(matcher.cullID(for: byPath), item.id, "path below DCIM matches whatever the size")
        let byName = ImportItem(id: "y", filename: "P1010001.JPG", relativePath: "elsewhere/P1010001.JPG", kind: .photo, size: 1000)
        XCTAssertEqual(matcher.cullID(for: byName), item.id)
        let other = ImportItem(id: "z", filename: "P1010001.JPG", relativePath: "elsewhere/P1010001.JPG", kind: .photo, size: 999)
        XCTAssertNil(matcher.cullID(for: other))
    }

    func testUnitsKeepJPEGAndOneRAWTogether() {
        let item = shot(["DCIM/100OMSYS/P1010001.JPG", "DCIM/100OMSYS/P1010001.ORI", "DCIM/100OMSYS/P1010001.ORF"])
        let units = CullImportPlanner.units(for: [item])
        XCTAssertEqual(units.count, 1)
        XCTAssertEqual(units[0].items.map(\.filename), ["P1010001.JPG", "P1010001.ORF"], "JPEG first, ORF preferred over ORI")
        XCTAssertEqual(units[0].items.map(\.id), ["DCIM/100OMSYS/P1010001.JPG", "DCIM/100OMSYS/P1010001.ORF"])
        XCTAssertEqual(units[0].items.map(\.kind), [.photo, .raw])
        XCTAssertEqual(units[0].primary.captureDate, item.captureDate)
        XCTAssertEqual(CullImportPlanner.urls(for: [item]).count, 3)
    }

    @MainActor
    func testQueueBeforeImportTakesOnlyKeepers() async {
        let items = (0..<4).map { shot(["DCIM/100/P\($0).JPG", "DCIM/100/P\($0).ORF"], offset: Double($0)) }
        var decisions: [CullContentID: CullDecision] = [items[0].id: .keep, items[1].id: .reject, items[3].id: .keep]
        let feed = CullDecisionsFeed(mode: .keepersOnly, items: items) { decisions[$0] }
        let importer = FakeImporter()
        let queue = CullImportQueue(units: CullImportPlanner.units(for: items), importer: importer, feed: feed)
        let result = await queue.run(isCancelled: { false }, progress: { _ in })
        XCTAssertEqual(importer.imported, [CullImportPlanner.units(for: [items[0]])[0].id, CullImportPlanner.units(for: [items[3]])[0].id])
        XCTAssertEqual(result.imported, 2)
        XCTAssertEqual(result.skippedByCull, 2)
        XCTAssertTrue(result.finished)
        decisions[items[0].id] = .reject
        XCTAssertEqual(feed.rejectedAfterImport(), ["asset-P0.JPG"])
    }

    @MainActor
    func testQueueDuringImportAppliesDecisionsMadeWhileItRuns() async {
        let items = (0..<4).map { shot(["DCIM/100/P\($0).JPG"], offset: Double($0)) }
        let decisions = DecisionBox()
        let feed = CullDecisionsFeed(mode: .allButRejects, items: items) { decisions.values[$0] }
        let importer = FakeImporter()
        // While the first photo is being imported, the user rejects the third and the first.
        importer.onImport = { unit in
            if unit.primary.filename == "P0.JPG" {
                decisions.values[items[2].id] = .reject
                decisions.values[items[0].id] = .reject
            }
        }
        let units = CullImportPlanner.units(for: items)
        let queue = CullImportQueue(units: units, importer: importer, feed: feed)
        var lastProgress = CullImportProgress()
        let result = await queue.run(isCancelled: { false }, progress: { lastProgress = $0 })
        XCTAssertEqual(importer.imported.map { ($0 as NSString).lastPathComponent }, ["P0.JPG", "P1.JPG", "P3.JPG"],
                       "the third photo was rejected before its turn and is left out")
        XCTAssertEqual(result.skippedByCull, 1)
        XCTAssertEqual(result.imported, 3)
        XCTAssertEqual(lastProgress.done, 4)
        XCTAssertEqual(feed.rejectedAfterImport(), ["asset-P0.JPG"], "already imported: it goes to the Rejects album, not deleted")
        XCTAssertEqual(feed.importedShots.count, 3)
    }

    @MainActor
    func testQueueStopsWhenCancelled() async {
        let items = (0..<5).map { shot(["DCIM/100/P\($0).JPG"], offset: Double($0)) }
        let feed = CullDecisionsFeed(mode: .allButRejects, items: items) { _ in nil }
        let importer = FakeImporter()
        let queue = CullImportQueue(units: CullImportPlanner.units(for: items), importer: importer, feed: feed)
        let result = await queue.run(isCancelled: { importer.imported.count >= 2 }, progress: { _ in })
        XCTAssertTrue(result.cancelled)
        XCTAssertEqual(importer.imported.count, 2)
    }

    func testLateRejectAlbumSync() {
        var sync = CullLateRejectSync()
        var plan = sync.plan(rejected: ["a", "b"])
        XCTAssertEqual(plan.add, ["a", "b"])
        XCTAssertEqual(plan.remove, [])
        sync.applied(add: plan.add, remove: plan.remove)
        plan = sync.plan(rejected: ["b", "c"])
        XCTAssertEqual(plan.add, ["c"])
        XCTAssertEqual(plan.remove, ["a"], "un-rejected after being put in the album: taken out again")
    }

    // MARK: XMP sidecars

    func testSidecarRatings() {
        let best = shot(["DCIM/100/P1.JPG", "DCIM/100/P1.ORF"])
        let other = shot(["DCIM/100/P2.JPG", "DCIM/100/P2.ORF"], offset: 1)
        let rejected = shot(["DCIM/100/P3.JPG"], offset: 2)
        let undecided = shot(["DCIM/100/P4.JPG"], offset: 3)
        let decisions: [CullContentID: CullDecision] = [best.id: .keep, other.id: .keep, rejected.id: .reject]
        let records = CullSidecarPlanner.records(items: [best, other, rejected, undecided],
                                                 bursts: [[best.id, other.id, rejected.id, undecided.id]],
                                                 scores: [best.id: 0.9, other.id: 0.5, rejected.id: 0.1],
                                                 decisions: decisions)
        let ratings = Dictionary(records.map { ($0.relativePath, $0.rating) }, uniquingKeysWith: { a, _ in a })
        XCTAssertEqual(ratings["DCIM/100/P1.ORF"], 5)
        XCTAssertEqual(ratings["DCIM/100/P2.JPG"], 4)
        XCTAssertEqual(ratings["DCIM/100/P3.JPG"], -1)
        XCTAssertNil(ratings["DCIM/100/P4.JPG"], "undecided shots get no sidecar")
        let planned = CullSidecarPlanner.plan(records)
        XCTAssertEqual(planned.map(\.relativePath), ["DCIM/100/P1.xmp", "DCIM/100/P2.xmp", "DCIM/100/P3.xmp"], "a pair shares one sidecar")
        XCTAssertTrue(planned[0].text.contains("xmp:Rating=\"5\""))
        XCTAssertTrue(planned[2].text.contains("xmp:Rating=\"-1\""))
    }

    func testSidecarWriteNeverReplacesUnlessAsked() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("cullv3-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let existing = root.appendingPathComponent("DCIM/100/P1.xmp")
        try FileManager.default.createDirectory(at: existing.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("mine".utf8).write(to: existing)
        let planned = CullSidecarPlanner.plan([RatingRecord(relativePath: "DCIM/100/P1.ORF", rating: 5),
                                               RatingRecord(relativePath: "DCIM/100/P2.ORF", rating: 4)])
        let outcome = CullSidecarPlanner.outcome(XMPSidecar.write(planned, into: root))
        XCTAssertEqual(outcome.written, 1)
        XCTAssertEqual(outcome.skippedExisting, 1)
        XCTAssertEqual(try String(contentsOf: existing, encoding: .utf8), "mine")
    }

    // MARK: Albums on the Apply screen

    func testAlbumReadiness() {
        XCTAssertEqual(CullAlbumReadiness.of(mode: .fullLibrary, status: .authorized), .ready)
        XCTAssertEqual(CullAlbumReadiness.of(mode: .addOnly, status: .authorized), .needsFullLibraryMode,
                       "iOS Full Access but the app's mode is Add only: offer the switch")
        XCTAssertEqual(CullAlbumReadiness.of(mode: .fullLibrary, status: .limited), .limitedAccess)
        XCTAssertEqual(CullAlbumReadiness.of(mode: .addOnly, status: .notDetermined), .notAsked)
        XCTAssertEqual(CullAlbumReadiness.of(mode: .fullLibrary, status: .denied), .denied)
    }
}

@MainActor
private final class FakeImporter: CullUnitImporting {
    var imported: [String] = []
    var onImport: ((ImportUnit) -> Void)?

    func begin(units: [ImportUnit]) throws {}

    func importUnit(_ unit: ImportUnit, isCancelled: @escaping () -> Bool, bytes: @escaping (Int64) -> Void) async -> CullUnitOutcome {
        imported.append(unit.id)
        onImport?(unit)
        bytes(unit.totalSize)
        return .imported(assetIdentifier: "asset-" + unit.primary.filename)
    }
}

private final class DecisionBox {
    var values: [CullContentID: CullDecision] = [:]
}
