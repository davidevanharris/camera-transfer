import XCTest
import CoreImage
import ImageIO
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

    // MARK: Group composite (pure parts)

    func testCompositeOffsetsAndTransforms() {
        let offset = GroupCompositeMath.normalizedOffset(tx: 20, ty: 10, width: 2000, height: 1000)
        XCTAssertEqual(offset.dx, 0.01, accuracy: 1e-12)
        XCTAssertEqual(offset.dy, -0.01, accuracy: 1e-12, "up in Core Image is towards the top: a smaller top-left y")
        let transform = GroupCompositeMath.translation(dx: offset.dx, dy: offset.dy, width: 2000, height: 1000)
        XCTAssertEqual(transform.tx, 20, accuracy: 1e-9)
        XCTAssertEqual(transform.ty, 10, accuracy: 1e-9)
        XCTAssertEqual(GroupCompositeMath.candidates(tx: 3, ty: 0).count, 2)
        XCTAssertEqual(GroupCompositeMath.candidates(tx: 0, ty: 0).count, 1)
        XCTAssertEqual(GroupCompositeMath.candidates(tx: 3, ty: 4).count, 4)
    }

    func testCompositeRefusesNonTranslationWarps() {
        let shift: [Double] = [1, 0, 12, 0, 1, -7, 0, 0, 1]
        XCTAssertTrue(GroupCompositeMath.isNearTranslation(shift, width: 2000, height: 1500))
        let rotated: [Double] = [0.995, -0.0998, 0, 0.0998, 0.995, 0, 0, 0, 1]
        XCTAssertFalse(GroupCompositeMath.isNearTranslation(rotated, width: 2000, height: 1500))
        let perspective: [Double] = [1, 0, 0, 0, 1, 0, 0.00002, 0, 1]
        XCTAssertFalse(GroupCompositeMath.isNearTranslation(perspective, width: 2000, height: 1500))
        XCTAssertFalse(GroupCompositeMath.isNearTranslation([1, 0, 0], width: 10, height: 10))
    }

    func testCompositeMaskGeometry() {
        let region = NormRect(x: 0.1, y: 0.2, width: 0.2, height: 0.4)
        let mask = GroupCompositeMath.maskGeometry(region: region, width: 1000, height: 500)
        XCTAssertEqual(mask.outer.minX, 100, accuracy: 1e-9)
        XCTAssertEqual(mask.outer.minY, 200, accuracy: 1e-9, "bottom-left origin: 1 - 0.2 - 0.4 = 0.4 of 500")
        XCTAssertEqual(mask.outer.width, 200, accuracy: 1e-9)
        XCTAssertEqual(mask.outer.height, 200, accuracy: 1e-9)
        XCTAssertTrue(mask.outer.contains(mask.inner))
        XCTAssertEqual(mask.inner.width, 160, accuracy: 1e-9, "feather 20% of the smaller side")
        XCTAssertGreaterThan(mask.blurRadius, 0)
        XCTAssertEqual(GroupCompositeMath.caption(frames: 3), "Composite of 3 frames")
        XCTAssertEqual(GroupComposite.filename(base: "P1010001", frames: 3), "P1010001 Composite of 3 frames.jpg")
    }

    func testCompositeRenderBlendsOnlyTheFaceRegion() throws {
        // Two flat synthetic frames: the composite takes the second frame's colour inside the region only.
        func flat(_ value: UInt8) -> CGImage {
            let width = 64, height = 64
            var bytes = [UInt8](repeating: value, count: width * height * 4)
            for index in stride(from: 3, to: bytes.count, by: 4) { bytes[index] = 255 }
            let provider = CGDataProvider(data: Data(bytes) as CFData)!
            return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
                           space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                           provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)!
        }
        let base = CullContentID(rawValue: "F|BASE")
        let other = CullContentID(rawValue: "F|OTHER")
        let plan = GroupComposite.Plan(base: base, replacements: [
            GroupComposite.Replacement(baseFace: 0, sourceFrame: other, region: NormRect(x: 0.25, y: 0.25, width: 0.5, height: 0.5))
        ])
        let output = try GroupCompositeRenderer.render(plan: plan, images: [base: flat(0), other: flat(255)],
                                                       offsets: [base: (0, 0), other: (0, 0)], context: CIContext())
        XCTAssertEqual(output.width, 64)
        let data = try XCTUnwrap(output.dataProvider?.data as Data?)
        func value(x: Int, y: Int) -> UInt8 { data[y * output.bytesPerRow + x * 4] }
        XCTAssertGreaterThan(value(x: 32, y: 32), 200, "centre of the face region comes from the other frame")
        XCTAssertLessThan(value(x: 2, y: 2), 30, "outside the region stays the base frame")
        let jpeg = try GroupCompositeRenderer.jpeg(output, frames: 2, captureDate: t0)
        let source = try XCTUnwrap(CGImageSourceCreateWithData(jpeg as CFData, nil))
        let properties = try XCTUnwrap(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])
        let tiff = properties[kCGImagePropertyTIFFDictionary] as? [CFString: Any]
        XCTAssertEqual(tiff?[kCGImagePropertyTIFFImageDescription] as? String, "Composite of 2 frames")
    }

    // MARK: Whole bursts

    func testRejectWholeBurst() {
        let ids = (0..<4).map { CullContentID(rawValue: "F|W\($0)") }
        var decisions = CullWholeBurst.rejectAll(ids)
        XCTAssertEqual(decisions.count, 4)
        XCTAssertTrue(decisions.values.allSatisfy { $0 == .reject })
        XCTAssertTrue(CullWholeBurst.isFullyRejected(ids, decisions: decisions))
        let other = [CullContentID(rawValue: "F|X0"), CullContentID(rawValue: "F|X1")]
        let single = [CullContentID(rawValue: "F|S0")]
        decisions[single[0]] = .reject
        XCTAssertEqual(CullWholeBurst.fullyRejectedCount([ids, other, single], decisions: decisions), 1, "singles are not bursts")
        decisions[ids[1]] = .keep
        XCTAssertFalse(CullWholeBurst.isFullyRejected(ids, decisions: decisions))
        XCTAssertNil(CullWholeBurst.summary(0))
        XCTAssertEqual(CullWholeBurst.summary(3), "3 bursts rejected entirely")
        XCTAssertEqual(CullWholeBurst.summary(1), "1 burst rejected entirely")
    }

    // MARK: Runner-up explanations

    private func analysis(sharpness: Double, print: [Float]? = nil, edge: Bool = false) -> FrameAnalysis {
        var a = FrameAnalysis()
        a.subjectSharpness = sharpness
        a.featurePrint = print.map(FeaturePrintMath.quantize)
        a.subjectTouchesEdge = edge
        return a
    }

    private func rank(_ suggestion: CullSuggestion, score: Double, eye: EyeState? = nil) -> FrameRank {
        FrameRank(score: score, relativeSharpness: 1, sharpnessRank: 1, suggestion: suggestion, eye: eye)
    }

    /// Words that would describe something the app does not measure.
    private let unmeasured = ["wing", "expression", "lighting", "composition", "head turn", "better pose", "nicer"]

    func testEveryKeptFrameGetsAMeasuredExplanation() {
        let ids = (0..<5).map { CullContentID(rawValue: "F|R\($0)") }
        let base: [Float] = (0..<16).map { Float($0 % 5) }
        let moved: [Float] = (0..<16).map { Float(($0 * 7) % 11) - 5 }
        let analyses: [CullContentID: FrameAnalysis] = [
            ids[0]: analysis(sharpness: 1.0, print: base),
            ids[1]: analysis(sharpness: 0.9, print: moved),             // different look
            ids[2]: analysis(sharpness: 0.98, print: base),             // almost identical
            ids[3]: analysis(sharpness: 0.8, print: base),              // kept by the user
            ids[4]: analysis(sharpness: 0.5, print: base)               // rejected
        ]
        let ranks: [CullContentID: FrameRank] = [
            ids[0]: rank(.best, score: 1.0, eye: .closed),
            ids[1]: rank(.best, score: 0.9, eye: .open),
            ids[2]: rank(.keep, score: 0.95),
            ids[3]: rank(.soft, score: 0.6),
            ids[4]: rank(.soft, score: 0.4)
        ]
        let dates = Dictionary(uniqueKeysWithValues: ids.enumerated().map { ($1, t0.addingTimeInterval(Double($0) * 0.4)) })
        let decisions: [CullContentID: CullDecision] = [ids[3]: .keep, ids[4]: .reject]
        let captions = CullRunnerUpExplainer.captions(frameIDs: ids, picks: [ids[0], ids[1]], decisions: decisions,
                                                      analyses: analyses, ranks: ranks, dates: dates, config: CullConfig())
        XCTAssertEqual(Set(captions.keys), [ids[1], ids[2], ids[3]], "every kept frame except the pick, nothing for rejects")
        for (_, text) in captions {
            XCTAssertTrue((1...2).contains(CullExplainer.sentenceCount(text)), text)
            for word in unmeasured { XCTAssertFalse(text.lowercased().contains(word), text) }
        }
        let second = captions[ids[1]] ?? ""
        XCTAssertTrue(second.hasPrefix("Second choice: slightly softer on the subject than the pick, but "), second)
        XCTAssertTrue(second.contains("eye open"), second)
        XCTAssertTrue(second.contains("a different pose or framing"), second)
        XCTAssertTrue(second.contains("a different moment 0.4 s later"), second)
        let third = captions[ids[2]] ?? ""
        XCTAssertTrue(third.hasPrefix("Third choice: as sharp on the subject as the pick, with a different moment 0.8 s later"), third)
        XCTAssertFalse(third.contains("pose"), "same feature print: no pose claim")
        XCTAssertTrue((captions[ids[3]] ?? "").hasPrefix("Kept by you. "))
    }

    func testBackupWhenNothingMeasuredSetsItApart() {
        let config = CullConfig()
        let identical = CullRunnerUpFacts(choice: 1, sharpnessVsPick: 0.92, distanceToPick: 0.02, secondsAfterPick: 0.1)
        XCTAssertEqual(CullRunnerUpExplainer.explanation(identical, config: config),
                       "Kept as a backup: almost identical to the pick, slightly softer.")
        let unknown = CullRunnerUpFacts(choice: 2)
        let text = CullRunnerUpExplainer.explanation(unknown, config: config)
        XCTAssertEqual(text, "Kept as a backup: nothing measured sets it apart from the pick (no sharpness difference measured).")
        XCTAssertEqual(CullExplainer.sentenceCount(text), 1)
        // An uncertain eye never counts as open; no measured difference means no claimed difference.
        let uncertain = CullRunnerUpFacts(choice: 1, sharpnessVsPick: 0.99, distanceToPick: 0.05, eye: .uncertain, pickEye: .closed)
        XCTAssertTrue(CullRunnerUpExplainer.explanation(uncertain, config: config).hasPrefix("Kept as a backup"))
        let people = CullRunnerUpFacts(choice: 1, sharpnessVsPick: 0.9, smilingEyesOpen: 4, pickSmilingEyesOpen: 3)
        XCTAssertEqual(CullRunnerUpExplainer.explanation(people, config: config),
                       "Second choice: slightly softer on the subject than the pick, but more people smiling with eyes open (4 instead of 3).")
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
