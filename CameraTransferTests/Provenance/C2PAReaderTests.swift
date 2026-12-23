import CryptoKit
import XCTest
@testable import CameraTransfer

final class C2PAReaderTests: XCTestCase {
    typealias Factory = C2PATestFactory

    private func inspect(_ data: Data, sidecar: Data? = nil) throws -> C2PAReport {
        try XCTUnwrap(C2PAReport.inspect(data, sidecar: sidecar, formatDate: Factory.formatDate))
    }

    // MARK: Valid files

    func testSignedJPEGIsIntactButSignerNotChecked() throws {
        let file = Factory.signedFile()
        let report = try inspect(file.data)
        let validation = try XCTUnwrap(report.validation)
        XCTAssertEqual(validation.assertionHashes, .passed)
        XCTAssertEqual(validation.hardBinding, .passed)
        XCTAssertEqual(validation.claimSignature, .passed)
        XCTAssertEqual(validation.trust, .notChecked("signature not checked against a trust list"))
        XCTAssertEqual(validation.level, .intactSignerNotChecked)

        XCTAssertEqual(report.summary.headline, "Captured by Example Camera X1 1.0, signed 2026-12-01T10:30:00Z; not edited")
        XCTAssertEqual(report.badge, .contentCredentials)
        XCTAssertEqual(report.summary.tone, .neutral)
        XCTAssertTrue(report.summary.verification.contains("not checked against the C2PA trust list"))
        XCTAssertFalse(report.summary.headline.lowercased().contains("verified"))
        XCTAssertTrue(report.summary.details.contains { $0.hasPrefix("Signer certificate: Example Test Signer, Example Test Org (issued by Example Test CA") })
        XCTAssertTrue(report.facts.hasContentCredentials)
    }

    func testParsedFields() throws {
        let file = Factory.signedFile()
        guard case .store(let store) = C2PAReader.read(data: file.data) else { return XCTFail("no store") }
        XCTAssertEqual(store.embedding.format, .jpeg)
        XCTAssertEqual(store.embedding.store, file.store)
        XCTAssertEqual(store.manifests.count, 1)
        let manifest = try XCTUnwrap(store.active)
        XCTAssertEqual(manifest.claimVersion, 2)
        XCTAssertEqual(manifest.claimGenerator, "Example Camera X1 1.0")
        XCTAssertEqual(manifest.actions, [C2PAAction(action: "c2pa.created", softwareAgent: nil, digitalSourceType: "digitalCapture")])
        XCTAssertEqual(manifest.signature?.algorithm, .es256)
        XCTAssertEqual(manifest.signature?.signer?.subject.commonName, "Example Test Signer")
        XCTAssertEqual(manifest.signature?.signer?.issuer.commonName, "Example Test CA")
        XCTAssertEqual(manifest.signature?.statedTime, ProvenanceDER.parseTime("20261201103000Z", generalized: true))
        guard case .data(let dataHash) = manifest.hardBinding else { return XCTFail("no data hash") }
        XCTAssertEqual(dataHash.exclusions.first?.start, Factory.jpegPrefix.count)
        XCTAssertEqual(dataHash.exclusions.first?.length, file.data.count - Factory.jpegPrefix.count - Factory.jpegSuffix.count)
    }

    func testMultiSegmentStoreIsReassembled() throws {
        let file = Factory.signedFile(wrap: { Factory.app11Segments($0, payloadPerSegment: 200) })
        guard case .found(let embedding) = C2PAContainerReader.extract(from: file.data) else { return XCTFail("not found") }
        XCTAssertGreaterThan(embedding.fileRanges.count, 3)
        XCTAssertEqual(embedding.store, file.store)
        XCTAssertEqual(try inspect(file.data).validation?.level, .intactSignerNotChecked)
    }

    func testPNGChunk() throws {
        let file = Factory.signedFile(prefix: Factory.pngPrefix, suffix: Factory.pngSuffix, wrap: { Factory.pngChunk($0) })
        XCTAssertEqual(C2PAContainerReader.format(of: file.data), .png)
        let report = try inspect(file.data)
        XCTAssertEqual(report.validation?.level, .intactSignerNotChecked)
    }

    func testSidecarChecksTheAssetBytes() throws {
        let asset = Data(Factory.jpegPrefix + Factory.jpegSuffix)
        let store = Factory.store([Factory.ManifestSpec()],
                                  dataHash: Factory.DataHashSpec(exclusion: nil, hash: Data(SHA256.hash(data: asset))))
        let sidecar = Data(store)
        XCTAssertEqual(C2PAContainerReader.format(of: sidecar), .sidecar)
        XCTAssertEqual(try inspect(asset, sidecar: sidecar).validation?.level, .intactSignerNotChecked)

        var changed = asset
        changed[changed.count - 10] ^= 0xFF
        XCTAssertEqual(try inspect(changed, sidecar: sidecar).validation?.hardBinding.isFailure, true)
    }

    func testBMFFAndTIFFExtraction() throws {
        let store = Factory.store([Factory.ManifestSpec()], dataHash: nil)
        // ISO BMFF: ftyp, then the C2PA uuid box (FullBox, purpose "manifest", 8-byte offset, store).
        let ftyp = Factory.box("ftyp", Factory.ascii("heic") + [0, 0, 0, 0] + Factory.ascii("mif1heic"))
        let uuidPayload = C2PAContainerReader.bmffUUID + [0, 0, 0, 0] + Factory.ascii("manifest") + [0] + [UInt8](repeating: 0, count: 8) + store
        let heif = Data(ftyp + Factory.box("uuid", uuidPayload) + Factory.box("mdat", [1, 2, 3]))
        guard case .found(let bmff) = C2PAContainerReader.extract(from: heif) else { return XCTFail("BMFF not found") }
        XCTAssertEqual(bmff.format, .bmff)
        XCTAssertEqual(bmff.store, store)

        // TIFF (little endian): one IFD entry, tag 0xCD41, UNDEFINED, data after the IFD.
        let dataOffset = 8 + 2 + 12 + 4
        var tiff: [UInt8] = [0x49, 0x49, 0x2A, 0x00, 0x08, 0x00, 0x00, 0x00, 0x01, 0x00]
        tiff += [0x41, 0xCD, 0x07, 0x00]
        tiff += (0..<4).map { UInt8(store.count >> ($0 * 8) & 0xFF) }
        tiff += (0..<4).map { UInt8(dataOffset >> ($0 * 8) & 0xFF) }
        tiff += [0, 0, 0, 0]
        tiff += store
        guard case .found(let tiffEmbedding) = C2PAContainerReader.extract(from: Data(tiff)) else { return XCTFail("TIFF not found") }
        XCTAssertEqual(tiffEmbedding.format, .tiff)
        XCTAssertEqual(tiffEmbedding.store, store)
    }

    // MARK: Problems

    func testNoCredentials() {
        let plain = Data(Factory.jpegPrefix + Factory.jpegSuffix)
        XCTAssertEqual(C2PAReader.read(data: plain), .none(.jpeg))
        XCTAssertNil(C2PAReport.inspect(plain))
        XCTAssertNil(C2PAReport.inspect(Data([0x00, 0x01, 0x02])))
    }

    func testTruncatedStoreIsDamaged() throws {
        let file = Factory.signedFile(wrap: { Factory.app11Segments($0, payloadPerSegment: 300) })
        guard case .found(let embedding) = C2PAContainerReader.extract(from: file.data), let last = embedding.fileRanges.last else {
            return XCTFail("not found")
        }
        var truncated = file.data
        truncated.removeSubrange(last)
        guard case .damaged(.jpeg, let reason) = C2PAReader.read(data: truncated) else { return XCTFail("expected damaged") }
        XCTAssertTrue(reason.contains("declares"))
        let report = try inspect(truncated)
        XCTAssertEqual(report.badge, .problem)
        XCTAssertEqual(report.summary.tone, .problem)
        assertPlainDamagedSummary(report.summary, reason: reason)
    }

    func testUnparseableStoreShowsAPlainMessage() throws {
        // A store that is found but is not JUMBF: the reader's reason carries the Swift error, the summary does not.
        let summary = C2PASummaryBuilder.damagedSummary(format: .jpeg, reason: "The Content Credentials could not be read (notJUMBF(\"no readable manifest\")).")
        assertPlainDamagedSummary(summary, reason: "notJUMBF")
    }

    private func assertPlainDamagedSummary(_ summary: ProvenanceSummary, reason: String, file: StaticString = #filePath, line: UInt = #line) {
        let shown = ([summary.headline, summary.verification] + summary.details).joined(separator: " ")
        XCTAssertFalse(shown.contains(reason), "the technical reason is not shown: \(shown)", file: file, line: line)
        for raw in ["(", "JUMBF", "declares", "APP11", "Error"] {
            XCTAssertFalse(shown.contains(raw), "no raw detail \"\(raw)\" in: \(shown)", file: file, line: line)
        }
        XCTAssertTrue(shown.contains("can't be read"), "says what happened", file: file, line: line)
        XCTAssertTrue(shown.contains("original source"), "says what the person can do", file: file, line: line)
    }

    func testFileEndingInsideTheStore() {
        let file = Factory.signedFile()
        let cut = file.data.prefix(Factory.jpegPrefix.count + 100)
        if case .store = C2PAReader.read(data: Data(cut)) { XCTFail("a cut file must not read as complete") }
    }

    func testChangedPixelsFailTheHashBinding() throws {
        var data = Factory.signedFile().data
        data[data.count - 20] ^= 0x01
        let report = try inspect(data)
        let validation = try XCTUnwrap(report.validation)
        XCTAssertEqual(validation.assertionHashes, .passed)
        XCTAssertEqual(validation.claimSignature, .passed)
        XCTAssertTrue(validation.hardBinding.isFailure)
        XCTAssertEqual(validation.level, .failed)
        XCTAssertEqual(report.badge, .problem)
        XCTAssertTrue(report.summary.verification.hasPrefix("Problem:"))
    }

    func testChangedAssertionFails() throws {
        var spec = Factory.ManifestSpec()
        spec.actions = [Factory.action("c2pa.created", agent: "Example Agent QQQQ", source: "digitalCapture")]
        var data = Factory.signedFile([spec]).data
        let marker = Data("QQQQ".utf8)
        let range = try XCTUnwrap(data.range(of: marker))
        data[range.lowerBound] = UInt8(ascii: "R")
        let validation = try XCTUnwrap(try inspect(data).validation)
        XCTAssertTrue(validation.assertionHashes.isFailure)
        XCTAssertEqual(validation.claimSignature, .passed)
        XCTAssertEqual(validation.level, .failed)
    }

    func testBadSignatureFails() throws {
        var spec = Factory.ManifestSpec()
        spec.corruptSignature = true
        let validation = try XCTUnwrap(try inspect(Factory.signedFile([spec]).data).validation)
        XCTAssertEqual(validation.hardBinding, .passed)
        XCTAssertTrue(validation.claimSignature.isFailure)
        XCTAssertEqual(validation.level, .failed)
    }

    func testCertificateOfAnotherKeyFails() throws {
        var spec = Factory.ManifestSpec()
        spec.mismatchedCertificate = true
        let validation = try XCTUnwrap(try inspect(Factory.signedFile([spec]).data).validation)
        XCTAssertTrue(validation.claimSignature.isFailure)
    }

    func testExclusionOutsideTheFileFails() {
        let manifest = C2PAManifest(label: "m", claimLabel: "c2pa.claim", claimBytes: Data(), claimVersion: 1, claimGenerator: nil,
                                    title: nil, format: nil, claimAlg: nil, assertionReferences: [], redactedAssertions: [],
                                    assertionBoxes: [], actions: [], ingredients: [],
                                    hardBinding: .data(C2PADataHash(exclusions: [C2PAExclusion(start: 5, length: 100)], alg: "sha256", hash: Data())),
                                    signature: nil, signatureProblem: nil)
        XCTAssertTrue(C2PAValidator.checkHardBinding(manifest, fileData: Data(count: 50)).isFailure)
        var bmff = manifest
        bmff.hardBinding = .bmff
        XCTAssertEqual(C2PAValidator.checkHardBinding(bmff, fileData: Data(count: 50)),
                       .notChecked("the HEIF/video (BMFF) hash binding is not checked by this app"))
    }

    func testExclusionHashing() {
        let data = Data((0..<100).map { UInt8($0) })
        let expected = Data(SHA256.hash(data: data[0..<10] + data[30..<100]))
        XCTAssertEqual(C2PAValidator.digest("sha256", data, excluding: [C2PAExclusion(start: 10, length: 20)]), expected)
        // Overlapping and unsorted exclusions.
        let twice = Data(SHA256.hash(data: data[0..<5] + data[40..<100]))
        XCTAssertEqual(C2PAValidator.digest("sha256", data, excluding: [C2PAExclusion(start: 20, length: 20), C2PAExclusion(start: 5, length: 20)]), twice)
        XCTAssertNil(C2PAValidator.digest("md5", data, excluding: []))
    }

    // MARK: Meaning

    func testAIMarkers() throws {
        var spec = Factory.ManifestSpec()
        spec.generatorName = "Example Generator"
        spec.actions = [Factory.action("c2pa.created", source: "trainedAlgorithmicMedia")]
        let report = try inspect(Factory.signedFile([spec]).data)
        XCTAssertEqual(report.badge, .aiContent)
        XCTAssertEqual(report.summary.tone, .attention)
        XCTAssertEqual(report.summary.headline, "Created by Example Generator 1.0, signed 2026-12-01T10:30:00Z; not edited; contains AI-generated content markers")
        XCTAssertEqual(report.history?.aiMarkers, ["trainedAlgorithmicMedia"])
    }

    func testEditHistoryAcrossManifests() throws {
        let capture = Factory.ManifestSpec()
        var edit = Factory.ManifestSpec()
        edit.label = "urn:c2pa:00000000-0000-4000-8000-000000000002"
        edit.generatorName = "Example Editor"
        edit.generatorVersion = "2.0"
        edit.actions = [Factory.action("c2pa.opened"), Factory.action("c2pa.color_adjustments", agent: "Example Editor 2.0")]
        edit.ingredients = [Factory.cmap([("dc:title", .text("frame-0001.jpg")), ("relationship", .text("parentOf")),
                                          ("activeManifest", Factory.cmap([("url", .text("self#jumbf=/c2pa/urn:c2pa:00000000-0000-4000-8000-000000000001")),
                                                                           ("hash", .bytes(Data(count: 32)))]))])]
        edit.genTime = nil
        let report = try inspect(Factory.signedFile([capture, edit]).data)
        XCTAssertEqual(report.validation?.level, .intactSignerNotChecked)
        XCTAssertEqual(report.history?.manifestCount, 2)
        XCTAssertEqual(report.summary.headline, "Captured by Example Camera X1 1.0; edited in Example Editor 2.0")
        XCTAssertTrue(report.summary.details.contains("Edit history: 2 manifests"))
        XCTAssertTrue(report.summary.details.contains("Made from: frame-0001.jpg"))
        XCTAssertTrue(report.summary.details.contains("The manifest states no signing time"))
        guard case .manifests(let store, _, _) = report.content else { return XCTFail() }
        XCTAssertEqual(store.manifests.first?.ingredients, [])
        XCTAssertEqual(store.active?.ingredients.first?.hasManifest, true)
    }

    func testHashedURIs() {
        let relative = C2PAHashedURI(url: "self#jumbf=c2pa.assertions/c2pa.actions.v2", hash: Data())
        XCTAssertNil(relative.target.manifest)
        XCTAssertEqual(relative.assertionLabel, "c2pa.actions.v2")
        let absolute = C2PAHashedURI(url: "self#jumbf=/c2pa/urn:c2pa:abc/c2pa.assertions/c2pa.hash.data", hash: Data())
        XCTAssertEqual(absolute.target.manifest, "urn:c2pa:abc")
        XCTAssertEqual(absolute.assertionLabel, "c2pa.hash.data")
        XCTAssertEqual(C2PAReader.baseLabel("c2pa.ingredient.v3__2"), "c2pa.ingredient.v3")
        XCTAssertEqual(C2PAReader.sourceTerm(Factory.iptc + "digitalCapture"), "digitalCapture")
    }

    func testHostileStoresDoNotCrash() {
        // Random garbage after a valid-looking APP11 header, and a box claiming a huge length.
        var bytes: [UInt8] = Factory.jpegPrefix
        let fakeStore: [UInt8] = [0x00, 0x00, 0x00, 0x30] + Factory.ascii("jumb") + [0x00, 0x00, 0x00, 0x28] + Factory.ascii("jumd")
            + Factory.ascii("c2pa") + [UInt8](repeating: 0xEE, count: 40)
        bytes += Factory.app11Segments(fakeStore)
        bytes += Factory.jpegSuffix
        let result = C2PAReader.read(data: Data(bytes))
        if case .store = result { XCTFail("garbage must not parse as a store") }
        XCTAssertThrowsError(try JUMBFParser.parseStore([0xFF, 0xFF, 0xFF, 0xF0] + Factory.ascii("jumb")))
    }
}
