import XCTest
@testable import CameraTransfer

/// The format label on the large photo and in the line under it, in Apple Photos' words: exactly one of JPEG, HEIF,
/// RAW, JPEG + RAW, HEIF + RAW, from the file names (card files) or the Photos resources' names (no image data read).
final class CullFormatLabelTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_700_000_000)

    func testEveryResourceCombination() {
        let cases: [([String], String?)] = [
            (["JPG"], "JPEG"), (["jpeg"], "JPEG"),
            (["HEIC"], "HEIF"), (["hif"], "HEIF"),
            (["ORF"], "RAW"), (["DNG"], "RAW"), (["ORF", "ORI"], "RAW"),
            (["JPG", "ORF"], "JPEG + RAW"), (["ARW", "JPG"], "JPEG + RAW"), (["JPG", "ORF", "ORI"], "JPEG + RAW"),
            (["HEIC", "DNG"], "HEIF + RAW"), (["HIF", "ARW"], "HEIF + RAW"),
            // Both renditions: JPEG wins (Photos shows one).
            (["JPG", "HEIC"], "JPEG"), (["JPG", "HEIC", "CR3"], "JPEG + RAW"),
            // Nothing the label can name.
            (["MOV"], nil), ([], nil), (["PNG"], nil)
        ]
        for (extensions, label) in cases {
            XCTAssertEqual(CullFormat.of(extensions: extensions).photosLabel, label, "\(extensions)")
        }
    }

    func testOnlyTheFiveLabelsEverAppear() {
        let allowed: Set<String> = [CullFormat.jpegLabel, CullFormat.heifLabel, CullFormat.rawLabel,
                                    CullFormat.jpegPlusRAWLabel, CullFormat.heifPlusRAWLabel]
        XCTAssertEqual(allowed, ["JPEG", "HEIF", "RAW", "JPEG + RAW", "HEIF + RAW"])
        let pool = ["JPG", "HEIC", "ORF", "ORI", "DNG", "PNG", "MOV"]
        for mask in 0..<(1 << pool.count) {
            let extensions = pool.enumerated().filter { mask & (1 << $0.offset) != 0 }.map(\.element)
            if let label = CullFormat.of(extensions: extensions).photosLabel {
                XCTAssertTrue(allowed.contains(label), "\(extensions) gave \(label)")
            }
        }
    }

    func testCardShotsAndPhotosItems() {
        let pairFiles = ["SYN_0001.JPG", "SYN_0001.ORF"].map { name in
            CullFileRef(url: URL(fileURLWithPath: "/tmp/synthetic/" + name), relativePath: name,
                        role: name.hasSuffix("ORF") ? .raw : .jpeg, size: 10, modified: t0,
                        id: .file(filename: name, captureDate: t0, size: 10))
        }
        let shot = CullItem(id: pairFiles[0].id, name: "SYN_0001", files: pairFiles, captureDate: t0)
        XCTAssertEqual(shot.format.photosLabel, "JPEG + RAW")
        XCTAssertEqual(shot.format.rawTypesLine, "ORF")
        // A Photos item known to hold both, with no resource names: still JPEG + RAW.
        let photos = CullItem(id: .photosAsset("syn-a"), name: "SYN_A", assetIdentifier: "syn-a", captureDate: t0, photosHasRAWAndJPEG: true)
        XCTAssertEqual(photos.format.photosLabel, "JPEG + RAW")
        XCTAssertNil(photos.format.rawTypesLine, "the RAW type is unknown")
        let heif = CullItem(id: .photosAsset("syn-b"), name: "SYN_B", assetIdentifier: "syn-b", captureDate: t0, photosExtensions: ["HEIC"])
        XCTAssertEqual(heif.format.photosLabel, "HEIF")
    }
}
