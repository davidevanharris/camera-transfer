import XCTest
@testable import CameraTransfer

final class ProvenanceRulesTests: XCTestCase {
    private let credentials = ProvenanceFacts(hasContentCredentials: true, referenceImage: .absent)
    private let reference = ProvenanceFacts(referenceImage: .present)
    private let plain = ProvenanceFacts(referenceImage: .absent)
    private let unknownFromCamera = ProvenanceFacts(referenceImage: .unknown, createdByThisApp: true)
    private let unknownOther = ProvenanceFacts(referenceImage: .unknown)

    func testImportKeepsEverything() {
        for facts in [credentials, reference, plain, unknownOther] {
            XCTAssertEqual(ProvenanceGuard.decide(.importToPhotos, facts), .proceed)
        }
    }

    func testRAWPairingNeverReplacesAReferenceImage() {
        guard case .skip(let reason) = ProvenanceGuard.decide(.rawPairingReplace, reference) else { return XCTFail("must skip") }
        XCTAssertTrue(reason.contains("Apple Reference Image"))
        if case .skip = ProvenanceGuard.decide(.rawPairingReplace, unknownOther) {} else { XCTFail("unknown and not ours: skip") }
        XCTAssertEqual(ProvenanceGuard.decide(.rawPairingReplace, unknownFromCamera), .proceed)
        XCTAssertEqual(ProvenanceGuard.decide(.rawPairingReplace, credentials), .proceed, "the card files keep their own credentials")
    }

    func testCullDeleteWarnsOnlyForReferenceImages() {
        guard case .warn(let message) = ProvenanceGuard.decide(.cullDelete, reference) else { return XCTFail("must warn") }
        XCTAssertTrue(message.contains("Recently Deleted"))
        XCTAssertEqual(ProvenanceGuard.decide(.cullDelete, credentials), .proceed)
        XCTAssertEqual(ProvenanceGuard.decide(.cullDelete, plain), .proceed)
    }

    func testNewFilesSayWhatTheyLose() {
        XCTAssertEqual(ProvenanceGuard.decide(.groupComposite, credentials),
                       .warn("The composite is a new picture without Content Credentials. The original keeps them; share or keep the original to preserve them."))
        let both = ProvenanceFacts(hasContentCredentials: true, referenceImage: .present)
        XCTAssertEqual(ProvenanceGuard.decide(.quickShareResize, both),
                       .warn("The smaller copy is a new file without Content Credentials or an Apple Reference Image. The original keeps them; share or keep the original to preserve them."))
        XCTAssertEqual(ProvenanceGuard.decide(.quickShareResize, plain), .proceed)
        XCTAssertEqual(ProvenanceGuard.decide(.groupComposite, unknownOther), .proceed)
    }

    func testBatchDecision() {
        let batch = ProvenanceGuard.decide(.cullDelete, batch: [plain, reference, credentials, reference])
        XCTAssertEqual(batch.warned, [1, 3])
        XCTAssertEqual(batch.skipped, [])
        XCTAssertTrue(batch.message?.hasPrefix("2 of 4 photos need attention.") == true)
        XCTAssertTrue(ProvenanceGuard.decide(.cullDelete, batch: [plain, credentials]).canProceedSilently)

        let pairing = ProvenanceGuard.decide(.rawPairingReplace, batch: [reference])
        XCTAssertEqual(pairing.skipped, [0])
        XCTAssertEqual(pairing.message, ProvenanceGuard.decide(.rawPairingReplace, reference).message)
    }

    func testBadgesAndFacts() throws {
        let c2pa = try XCTUnwrap(C2PAReport.inspect(C2PATestFactory.signedFile().data))
        let apple = AppleReferenceImageReport(presence: .present)
        XCTAssertEqual(ProvenanceBadge.decide([apple, c2pa]), .contentCredentials)
        XCTAssertEqual(ProvenanceBadge.decide([apple]), .appleReferenceImage)
        XCTAssertEqual(ProvenanceBadge.decide([]), ProvenanceBadge.none)
        XCTAssertNil(ProvenanceBadge.none.symbolName)
        for badge in [ProvenanceBadge.appleReferenceImage, .contentCredentials, .aiContent, .problem] {
            XCTAssertFalse(badge.symbolName?.contains("checkmark") ?? true, "no badge looks like a verified check")
        }

        let facts = ProvenanceFacts.merge([c2pa, apple], createdByThisApp: false)
        XCTAssertEqual(facts, ProvenanceFacts(hasContentCredentials: true, referenceImage: .present))
        XCTAssertEqual(ProvenanceFacts.merge([c2pa]).referenceImage, .unknown)
        XCTAssertEqual(ProvenanceFacts.merge([AppleReferenceImageReport(presence: .absent)]).referenceImage, .absent)
    }

    func testAppleReferenceImageSummaryNeverClaimsVerification() {
        let present = AppleReferenceImageReport(presence: .present)
        XCTAssertEqual(present.summary.headline, "Apple Reference Image present; verified by iOS: unknown")
        XCTAssertEqual(present.badge, .appleReferenceImage)
        XCTAssertEqual(present.facts.referenceImage, .present)
        XCTAssertEqual(AppleReferenceImageReport(presence: .absent).badge, ProvenanceBadge.none)
        XCTAssertEqual(AppleReferenceImageReport(presence: .unknown).summary.headline, "Apple Reference Image: unknown")
    }

    func testDetectorOnASyntheticFile() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("provenance-\(UUID().uuidString).jpg")
        try Data(C2PATestFactory.jpegPrefix + C2PATestFactory.jpegSuffix).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        let presence = await AppleReferenceImageDetector.presence(ofFileAt: url)
        XCTAssertNotEqual(presence, .present)
        if !AppleReferenceImageDetector.isAvailable {
            XCTAssertEqual(presence, .unknown)
        }
        let reports = await ProvenanceInspector.reports(forFileAt: url)
        XCTAssertTrue(reports.isEmpty)
    }
}

/// The finding "imports keep the original bytes" as a property CI checks: the import and RAW pairing
/// paths hand files to Photos by URL and never re-encode, and the two features that do make new files
/// (composite, quick share) are the ones the guard warns about.
final class ProvenancePreservationScanTests: XCTestCase {
    private func source(_ relativePath: String) throws -> String {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("CameraTransfer", isDirectory: true)
            .appendingPathComponent(relativePath)
        return try String(contentsOf: url, encoding: .utf8)
    }

    func testImportPathAddsOriginalFilesUnchanged() throws {
        let exporter = try source("Core/PhotoExporter.swift")
        XCTAssertTrue(exporter.contains("addResource(with: .photo, fileURL:"))
        XCTAssertTrue(exporter.contains("shouldMoveFile = false"))
        let pairing = try source("Core/RawPairingExecutor.swift")
        XCTAssertTrue(pairing.contains("addResource(with: .photo, fileURL:"))
        let engine = try source("Core/Import/ImportEngine.swift")
        // The importer adds staged originals through the exporter's batch call (one Photos change
        // per block, each item from its file URL).
        XCTAssertTrue(engine.contains("PhotoExporter.addBatch("))
        XCTAssertTrue(exporter.contains("static func addBatch("))
        let reencoders = ["CGImageDestination", "jpegData(", "heicData(", "pngData(", "PHContentEditingOutput", "fileURL: nil", "data: Data"]
        for (name, text) in [("PhotoExporter", exporter), ("RawPairingExecutor", pairing), ("ImportEngine", engine)] {
            for token in reencoders {
                XCTAssertFalse(text.contains(token), "\(name) contains \(token)")
            }
            XCTAssertFalse(text.contains("addResource(with: .photo, data:"), "\(name) adds re-encoded data")
        }
    }

    func testFeaturesThatMakeNewFilesAreTheOnesGuarded() throws {
        XCTAssertTrue(try source("Core/Features/QuickShare.swift").contains("CGImageDestinationAddImage"))
        XCTAssertTrue(try source("Core/Culling/GroupCompositeRenderer.swift").contains("CGImageDestinationAddImage"))
    }
}
