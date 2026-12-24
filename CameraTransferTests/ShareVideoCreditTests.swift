import XCTest
import AVFoundation
@testable import CameraTransfer

/// A shared video copy without location still carries the creator and copyright: the sharing metadata filter
/// drops personal items (the creator among them) from the source, but the credit is set on the export itself,
/// which the filter does not touch. Synthetic video and names only.
final class ShareVideoCreditTests: XCTestCase {
    private var folder: URL!
    private let sample = CreatorCredit(creator: "Sample Photographer", copyright: "\u{00A9} 2026 Sample Photographer")

    override func setUpWithError() throws {
        folder = try VideoEditorTestMedia.folder()
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: folder)
        super.tearDown()
    }

    /// A short synthetic video with a location and an old author in its metadata.
    private func sourceVideo() async throws -> URL {
        let plain = folder.appendingPathComponent("plain.mov")
        try await VideoEditorTestMedia.video(at: plain, seconds: 0.5)
        let location = AVMutableMetadataItem()
        location.identifier = .quickTimeMetadataLocationISO6709
        location.value = "+10.0000+020.0000/" as NSString
        let author = AVMutableMetadataItem()
        author.identifier = .quickTimeMetadataAuthor
        author.value = "Old Author" as NSString
        let tagged = folder.appendingPathComponent("tagged.mov")
        let session = try XCTUnwrap(AVAssetExportSession(asset: AVURLAsset(url: plain), presetName: AVAssetExportPresetPassthrough))
        session.metadata = [location, author]
        session.outputURL = tagged
        session.outputFileType = .mov
        await session.export()
        XCTAssertEqual(session.status, .completed, "\(String(describing: session.error))")
        return tagged
    }

    private func metadata(of url: URL) async throws -> (strings: [String], identifiers: [AVMetadataIdentifier]) {
        let items = try await AVURLAsset(url: url).load(.metadata)
        var strings: [String] = []
        for item in items {
            if let value = try? await item.load(.stringValue) { strings.append(value) }
        }
        return (strings, items.compactMap(\.identifier))
    }

    func testCreditIsKeptWhenLocationIsRemoved() async throws {
        let source = try await sourceVideo()
        let copy = folder.appendingPathComponent("shared.mov")
        let ok = await ShareCopies.exportVideo(AVURLAsset(url: source), to: copy, keepLocation: false, credit: sample)
        XCTAssertTrue(ok)
        let out = try await metadata(of: copy)
        XCTAssertTrue(out.strings.contains(sample.cleanCreator), "creator kept: \(out.strings)")
        XCTAssertTrue(out.strings.contains(sample.cleanCopyright), "copyright kept: \(out.strings)")
        XCTAssertFalse(out.strings.contains("Old Author"), "the credit replaces the old author")
        XCTAssertFalse(out.identifiers.contains(.quickTimeMetadataLocationISO6709), "location removed")
    }

    func testCreditIsWrittenWhenLocationIsKept() async throws {
        let source = try await sourceVideo()
        let copy = folder.appendingPathComponent("shared-with-place.mov")
        let ok = await ShareCopies.exportVideo(AVURLAsset(url: source), to: copy, keepLocation: true, credit: sample)
        XCTAssertTrue(ok)
        let out = try await metadata(of: copy)
        XCTAssertTrue(out.strings.contains(sample.cleanCreator))
        XCTAssertTrue(out.identifiers.contains(.quickTimeMetadataLocationISO6709), "location kept when asked")
    }

    func testNoCreditLeavesTheCopyWithoutOne() async throws {
        let source = try await sourceVideo()
        let copy = folder.appendingPathComponent("shared-plain.mov")
        let ok = await ShareCopies.exportVideo(AVURLAsset(url: source), to: copy, keepLocation: false, credit: CreatorCredit())
        XCTAssertTrue(ok)
        let out = try await metadata(of: copy)
        XCTAssertFalse(out.strings.contains(sample.cleanCreator))
        XCTAssertFalse(out.identifiers.contains(.quickTimeMetadataLocationISO6709))
    }
}
